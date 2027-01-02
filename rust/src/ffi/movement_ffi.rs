//! Native movement simulation host and symmetric `RustCore` movement FFI facade.

use crate::ecs::core::{NetId, SimKernel, SimMode, WorldPos};
use crate::ecs::features::movement::WorldSlideAdapterSlot;
use crate::ecs::features::movement::client::{AuthoritativeCorrection, MovementSnapshotBatch};
use crate::ecs::features::movement::lifecycle::*;
use crate::ecs::features::movement::shared::{
    MoveIntent, MovementCommand as Cmd, MovementCommandQueue, SlideConfig, SpeedModifiers,
};
use crate::ffi::core_node::RustCore;
pub use crate::ffi::movement_snapshot::MovementSnapshot;
use crate::ffi::physics_rid::{DEFAULT_CAPSULE_MM, PhysicsRidRegistry, SharedPhysicsAdapter};
use bevy_ecs::entity::Entity;
use godot::prelude::*;
use std::{cell::RefCell, collections::HashMap, rc::Rc};

/// Native FFI host owning `SimKernel`, entity map, Jolt RID registry, and cached `MovementSnapshot`.
pub struct MovementHost {
    kernel: SimKernel,
    mode: SimMode,
    entities: HashMap<NetId, Entity>,
    physics: Rc<RefCell<PhysicsRidRegistry>>,
    cache: Gd<MovementSnapshot>,
    cached_tick: Option<u64>,
}

impl MovementHost {
    /// Initializes a deterministic `SimKernel`, movement systems, and the Jolt RID slide adapter.
    pub fn init_sim(mode_id: i32, seed: i64, fixed_dt: f32) -> Option<Self> {
        let mode = sim_mode_from_id(mode_id)?;
        let physics = Rc::new(RefCell::new(PhysicsRidRegistry::default()));
        let adapter = Box::new(SharedPhysicsAdapter(Rc::clone(&physics)));
        let cfg = SlideConfig::default();
        let kernel = build_movement_kernel(mode, seed as u64, fixed_dt, cfg, adapter)?;
        Some(Self {
            kernel,
            mode,
            entities: HashMap::new(),
            physics,
            cache: MovementSnapshot::new_gd(),
            cached_tick: None,
        })
    }
    /// Explicitly frees all Jolt physics RIDs, despawns entities, and clears cached snapshot buffers.
    pub fn shutdown(&mut self) {
        let world = self.kernel.world_mut();
        world.remove_non_send::<WorldSlideAdapterSlot>();
        for (_, entity) in self.entities.drain() {
            world.despawn(entity);
        }
        self.phys_mut((), PhysicsRidRegistry::clear_all);
        let mut snap = self.cache.bind_mut();
        snap.refresh_from(&MovementSnapshotBatch::default());
        self.cached_tick = None;
    }
    /// Spawns a movement actor (`net_id != 0`) and allocates a Jolt body RID when simulated locally.
    pub fn spawn_entity(&mut self, net_id: i64, pos: Vector3, profile: i32, local: bool) -> bool {
        let ok = pos.is_finite();
        let id = NetId::from_ffi(net_id).filter(|nid| ok && !self.entities.contains_key(nid));
        let Some((id, cfg)) = id.zip(movement_profile_from_id(profile)) else {
            return false;
        };
        let wp = WorldPos::new(pos.x, pos.y, pos.z);
        if self.mode.is_authoritative() || local {
            let Ok(mut reg) = self.physics.try_borrow_mut() else {
                return false;
            };
            reg.ensure_body(id, wp, DEFAULT_CAPSULE_MM);
        }
        let ent = spawn_movement_actor(self.kernel.world_mut(), self.mode, id, wp, cfg, local);
        self.entities.insert(id, ent).is_none()
    }
    /// Despawns the ECS entity (`net_id != 0`) and frees any Jolt kinematic body RID.
    pub fn despawn_entity(&mut self, net_id: i64) -> bool {
        let pair = NetId::from_ffi(net_id).and_then(|id| Some((id, self.entities.remove(&id)?)));
        pair.is_some_and(|(id, entity)| {
            despawn_movement_actor(self.kernel.world_mut(), id, entity);
            self.phys_mut(false, |reg| reg.remove_body(id));
            true
        })
    }
    /// Returns the single cached `MovementSnapshot`, refreshing arrays in-place only on a new tick.
    pub fn get_movement_snapshot(&mut self) -> Gd<MovementSnapshot> {
        let tick = self.kernel.tick();
        if self.cached_tick != Some(tick) {
            let batch = self.kernel.world().resource::<MovementSnapshotBatch>();
            self.cache.bind_mut().refresh_from(batch);
            self.cached_tick = Some(tick);
        }
        self.cache.clone()
    }
    fn phys_mut<T>(&self, alt: T, run: impl FnOnce(&mut PhysicsRidRegistry) -> T) -> T {
        let reg = self.physics.try_borrow_mut();
        reg.map_or(alt, |mut guard| run(&mut guard))
    }
    fn push_cmd(&mut self, id: NetId, cmd: Cmd) -> bool {
        let ok = self.mode.is_authoritative() && self.entities.contains_key(&id);
        if ok {
            let world = self.kernel.world_mut();
            world.resource_mut::<MovementCommandQueue>().push(cmd);
        }
        ok
    }
}
impl Drop for MovementHost {
    fn drop(&mut self) {
        self.shutdown();
    }
}
#[godot_api(secondary)]
impl RustCore {
    /// Initializes the movement simulation host for `mode` (`0..=3`), `seed`, and `fixed_dt`.
    #[func]
    pub fn init_movement_sim(&mut self, mode: i32, seed: i64, fixed_dt: f32) -> bool {
        self.movement = None;
        self.movement = MovementHost::init_sim(mode, seed, fixed_dt);
        self.movement.is_some()
    }
    /// Shuts down the movement host and frees all active physics RIDs.
    #[func]
    pub fn shutdown_movement_sim(&mut self) {
        self.movement = None;
    }
    /// Binds the movement physics registry to a Godot `World3D.space` RID.
    #[func]
    pub fn bind_physics_space(&mut self, space_rid: Rid) -> bool {
        let bind = |reg: &mut PhysicsRidRegistry| reg.bind_space(space_rid);
        self.host_or(false, |host| host.phys_mut(false, bind))
    }
    /// Spawns a movement entity (`net_id != 0` lossless `u64` bit-cast, `profile`: `0` human, `1` spirit).
    #[func]
    pub fn spawn_entity(&mut self, net_id: i64, pos: Vector3, profile: i32, local: bool) -> bool {
        self.host_or(false, |host| host.spawn_entity(net_id, pos, profile, local))
    }
    /// Despawns the movement entity (`net_id != 0`) and releases its Jolt body RID.
    #[func]
    pub fn despawn_entity(&mut self, net_id: i64) -> bool {
        self.host_or(false, |host| host.despawn_entity(net_id))
    }
    /// Pushes a validated local movement intent for `net_id` (`net_id != 0`).
    #[func]
    pub fn push_local_move_intent(
        &mut self,
        net_id: i64,
        input_tick: i64,
        raw_x: f32,
        raw_y: f32,
        camera_yaw: f32,
        flags: i32,
    ) -> bool {
        let pair = u32::try_from(input_tick).ok().zip(u8::try_from(flags).ok());
        let cmd = pair.map(|(tick, bits)| MoveIntent::new(tick, raw_x, raw_y, camera_yaw, bits));
        let Some((nid, intent)) = NetId::from_ffi(net_id).zip(cmd) else {
            return false;
        };
        self.host_or(false, |host| {
            let mode = host.mode;
            let ent = host.entities.get(&nid).copied();
            let world = host.kernel.world_mut();
            ent.is_some_and(|entity| route_move_intent(world, mode, nid, entity, intent))
        })
    }
    /// Pushes an authoritative server correction for a local predicted entity (`net_id != 0`).
    #[func]
    pub fn push_movement_correction(
        &mut self,
        net_id: i64,
        ack_tick: i64,
        server_pos: Vector3,
        velocity: Vector3,
        facing_yaw: f32,
        on_floor: bool,
    ) -> bool {
        let Some((nid, ack)) = NetId::from_ffi(net_id).zip(u32::try_from(ack_tick).ok()) else {
            return false;
        };
        let pos = WorldPos::new(server_pos.x, server_pos.y, server_pos.z);
        let vel = [velocity.x, velocity.y, velocity.z];
        let corr = AuthoritativeCorrection::new(nid, ack, pos, vel, facing_yaw, on_floor);
        self.host_or(false, |host| {
            let ok = host.mode == SimMode::OnlineClient;
            let ent = host.entities.get(&nid).copied().filter(|_| ok);
            let world = host.kernel.world_mut();
            ent.is_some_and(|entity| enqueue_client_correction(world, entity, corr))
        })
    }
    /// Enqueues a profile change (`0` = human, `1` = spirit) for `net_id` (`net_id != 0`).
    #[func]
    pub fn queue_movement_profile(&mut self, net_id: i64, profile: i32) -> bool {
        let cmd = NetId::from_ffi(net_id)
            .zip(movement_profile_from_id(profile))
            .map(|(nid, cfg)| (nid, Cmd::set_profile(nid, cfg)));
        cmd.is_some_and(|(nid, item)| self.host_or(false, |host| host.push_cmd(nid, item)))
    }
    /// Enqueues a bounded speed multiplier command for `net_id` (`net_id != 0`).
    #[func]
    pub fn queue_speed_multiplier(&mut self, net_id: i64, mult: f32) -> bool {
        let cmd = NetId::from_ffi(net_id)
            .zip(SpeedModifiers::try_new(mult).ok())
            .map(|(nid, mods)| (nid, Cmd::set_speed(nid, mods.multiplier)));
        cmd.is_some_and(|(nid, item)| self.host_or(false, |host| host.push_cmd(nid, item)))
    }
    /// Enqueues a 3D knockback velocity impulse command for `net_id` (`net_id != 0`).
    #[func]
    pub fn queue_knockback(&mut self, net_id: i64, impulse: Vector3) -> bool {
        let vec = [impulse.x, impulse.y, impulse.z];
        let cmd = NetId::from_ffi(net_id)
            .filter(|_| impulse.is_finite())
            .map(|nid| (nid, Cmd::knockback(nid, vec)));
        cmd.is_some_and(|(nid, item)| self.host_or(false, |host| host.push_cmd(nid, item)))
    }
    /// Advances the movement simulation by one fixed tick and returns the completed tick.
    #[func]
    pub fn step_movement(&mut self) -> i64 {
        self.host_or(-1, |host| host.kernel.step().map_or(-1, |tick| tick as i64))
    }
    /// Returns the cached `MovementSnapshot` for client visual puppets.
    #[func]
    pub fn get_movement_snapshot(&mut self) -> Gd<MovementSnapshot> {
        let snap = self.host_or(None, |host| Some(host.get_movement_snapshot()));
        snap.unwrap_or_else(MovementSnapshot::new_gd)
    }
    /// Returns the count of currently live Jolt kinematic body RIDs.
    #[func]
    pub fn active_physics_body_count(&self) -> i64 {
        let host = self.movement.as_ref();
        host.and_then(|item| item.physics.try_borrow().ok())
            .map_or(0, |guard| guard.active_body_count() as i64)
    }
    /// Returns the count of currently pooled Jolt capsule shape RIDs.
    #[func]
    pub fn active_physics_shape_count(&self) -> i64 {
        let host = self.movement.as_ref();
        host.and_then(|item| item.physics.try_borrow().ok())
            .map_or(0, |guard| guard.active_shape_count() as i64)
    }
}
