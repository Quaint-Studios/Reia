//! Native Godot `PhysicsServer3D` Jolt RID kinematic body registry and sweep adapter.

use crate::ecs::core::{NetId, WorldPos};
use crate::ecs::features::movement::shared::{
    KinematicCollider, SlideConfig, SlideOutput, SweepHit, solve_kinematic_slide,
};
use crate::ecs::features::movement::{SlideBodyInput, WorldSlideAdapter};
use godot::classes::physics_server_3d::{BodyMode, BodyState};
use godot::classes::{PhysicsServer3D, PhysicsTestMotionParameters3D, PhysicsTestMotionResult3D};
use godot::prelude::*;
use std::{cell::RefCell, collections::HashMap, rc::Rc};

/// Default character capsule dimensions `(radius_mm, height_mm)` = `(0.35m, 1.75m)`.
pub const DEFAULT_CAPSULE_MM: (u16, u16) = (350, 1750);
/// Collision layer bit for moving players (Layer 2: `player`).
pub const PLAYER_COLLISION_LAYER: u32 = 1 << 1;
/// Collision mask bit for static world geometry (Layer 1: `world`).
pub const WORLD_COLLISION_MASK: u32 = 1 << 0;

/// Owns shared Jolt capsule shapes, per-`NetId` kinematic body RIDs, and reused sweep buffers.
#[derive(Default)]
pub struct PhysicsRidRegistry {
    space_rid: Option<Rid>,
    shapes: HashMap<(u16, u16), Rid>,
    bodies: HashMap<NetId, Rid>,
    motion_params: Option<Gd<PhysicsTestMotionParameters3D>>,
    motion_result: Option<Gd<PhysicsTestMotionResult3D>>,
}

impl PhysicsRidRegistry {
    /// Binds or unbinds the active `World3D.space` RID and re-attaches all live body RIDs.
    pub fn bind_space(&mut self, space_rid: Rid) -> bool {
        self.space_rid = space_rid.is_valid().then_some(space_rid);
        if !self.bodies.is_empty() {
            let mut srv = PhysicsServer3D::singleton();
            let target = self.space_rid.unwrap_or(Rid::Invalid);
            for &body_rid in self.bodies.values() {
                srv.body_set_space(body_rid, target);
            }
        }
        self.space_rid.is_some()
    }

    /// Ensures a kinematic body RID exists for `net_id` with feet-origin capsule `(radius_mm, height_mm)`.
    pub fn ensure_body(&mut self, net_id: NetId, origin: WorldPos, capsule_mm: (u16, u16)) -> Rid {
        let mut srv = PhysicsServer3D::singleton();
        if let Some(&existing) = self.bodies.get(&net_id) {
            set_body_position(&mut srv, existing, origin);
            return existing;
        }
        let radius_mm = capsule_mm.0.clamp(1, u16::MAX / 2);
        let height_mm = capsule_mm.1.max(radius_mm * 2);
        let shape = self.get_or_create_shape(&mut srv, (radius_mm, height_mm));
        let body = srv.body_create();
        srv.body_set_mode(body, BodyMode::KINEMATIC);
        if let Some(space) = self.space_rid {
            srv.body_set_space(body, space);
        }
        let half_h = f32::from(height_mm) * 0.0005;
        let offset = Transform3D::new(Basis::IDENTITY, Vector3::new(0.0, half_h, 0.0));
        srv.body_add_shape_ex(body, shape).transform(offset).done();
        srv.body_set_collision_layer(body, PLAYER_COLLISION_LAYER);
        srv.body_set_collision_mask(body, WORLD_COLLISION_MASK);
        set_body_position(&mut srv, body, origin);
        self.bodies.insert(net_id, body);
        body
    }

    /// Detaches and frees the kinematic body RID owned by `net_id`, returning `true` if removed.
    pub fn remove_body(&mut self, net_id: NetId) -> bool {
        let Some(body_rid) = self.bodies.remove(&net_id) else {
            return false;
        };
        free_body_rid(&mut PhysicsServer3D::singleton(), body_rid);
        true
    }

    /// Frees every body RID strictly before freeing every pooled shape RID and scratch object.
    pub fn clear_all(&mut self) {
        if !self.bodies.is_empty() || !self.shapes.is_empty() {
            let mut srv = PhysicsServer3D::singleton();
            for (_, body) in self.bodies.drain() {
                free_body_rid(&mut srv, body);
            }
            for (_, shape) in self.shapes.drain() {
                if shape.is_valid() {
                    srv.free_rid(shape);
                }
            }
        }
        self.space_rid = None;
        self.motion_params = None;
        self.motion_result = None;
    }

    /// Returns the number of currently live kinematic body RIDs.
    #[must_use]
    pub fn active_body_count(&self) -> usize {
        self.bodies.len()
    }
    /// Returns the number of currently pooled capsule shape RIDs.
    #[must_use]
    pub fn active_shape_count(&self) -> usize {
        self.shapes.len()
    }

    fn get_or_create_shape(&mut self, srv: &mut PhysicsServer3D, key: (u16, u16)) -> Rid {
        *self.shapes.entry(key).or_insert_with(|| {
            let shape = srv.capsule_shape_create();
            let mut data = VarDictionary::new();
            data.set("radius", f32::from(key.0) * 0.001);
            data.set("height", f32::from(key.1) * 0.001);
            srv.shape_set_data(shape, &data.to_variant());
            shape
        })
    }
}

impl Drop for PhysicsRidRegistry {
    fn drop(&mut self) {
        self.clear_all();
    }
}

/// Borrowed `KinematicCollider` adapter querying Godot's `PhysicsServer3D` with reused scratch objects.
pub struct JoltRidCollider<'a> {
    server: &'a mut PhysicsServer3D,
    body_rid: Rid,
    params: &'a mut Gd<PhysicsTestMotionParameters3D>,
    result: &'a mut Gd<PhysicsTestMotionResult3D>,
}

impl KinematicCollider for JoltRidCollider<'_> {
    fn sweep(&mut self, origin: [f32; 3], motion: [f32; 3], margin: f32) -> SweepHit {
        let safe_margin = margin.max(0.0);
        let from = Transform3D::new(Basis::IDENTITY, to_vec3(origin));
        self.params.set_from(from);
        self.params.set_motion(to_vec3(motion));
        self.params.set_margin(safe_margin);
        let srv = &mut *self.server;
        let res = &*self.result;
        let query = srv.body_test_motion_ex(self.body_rid, &*self.params);
        let hit = query.result(res).done();
        let mut travel = to_arr3(res.get_travel());
        if !hit || res.get_collision_count() <= 0 {
            return SweepHit::clear(travel);
        }
        let down_probe = motion[0] == 0.0 && motion[2] == 0.0 && motion[1] < 0.0;
        if down_probe && travel[1] > 0.0 && travel[1] <= safe_margin * 2.0 + 1e-4 {
            travel[1] = 0.0;
        }
        SweepHit {
            collided: true,
            travel,
            remainder: to_arr3(res.get_remainder()),
            normal: to_arr3(res.get_collision_normal()),
        }
    }
}

/// Shared `WorldSlideAdapter` wrapper delegating `SimPhase::Physics` sweeps to `PhysicsRidRegistry`.
#[derive(Clone)]
pub struct SharedPhysicsAdapter(pub Rc<RefCell<PhysicsRidRegistry>>);

impl WorldSlideAdapter for SharedPhysicsAdapter {
    fn slide_body(&mut self, input: SlideBodyInput, config: &SlideConfig) -> Option<SlideOutput> {
        let mut guard = self.0.try_borrow_mut().ok()?;
        let reg = &mut *guard;
        reg.space_rid?;
        let body_rid = *reg.bodies.get(&input.net_id)?;
        let mut srv = PhysicsServer3D::singleton();
        if input.hard_snapped {
            set_body_position(&mut srv, body_rid, input.origin);
        }
        let params = reg.motion_params.get_or_insert_with(|| {
            let mut created = PhysicsTestMotionParameters3D::new_gd();
            created.set_max_collisions(1);
            created.set_recovery_as_collision_enabled(false);
            created
        });
        let res_slot = &mut reg.motion_result;
        let result = res_slot.get_or_insert_with(PhysicsTestMotionResult3D::new_gd);
        let mut col = JoltRidCollider {
            server: &mut srv,
            body_rid,
            params,
            result,
        };
        let out = solve_kinematic_slide(
            input.origin,
            input.velocity,
            input.was_on_floor,
            input.dt,
            config,
            &mut col,
        );
        set_body_position(&mut srv, body_rid, out.pos);
        Some(out)
    }
}

fn free_body_rid(srv: &mut PhysicsServer3D, body_rid: Rid) {
    if body_rid.is_valid() {
        srv.body_set_space(body_rid, Rid::Invalid);
        srv.free_rid(body_rid);
    }
}
fn set_body_position(srv: &mut PhysicsServer3D, body_rid: Rid, pos: WorldPos) {
    if pos.is_finite() {
        let xform = Transform3D::new(Basis::IDENTITY, Vector3::new(pos.x, pos.y, pos.z));
        srv.body_set_state(body_rid, BodyState::TRANSFORM, &xform.to_variant());
    }
}
fn to_vec3(values: [f32; 3]) -> Vector3 {
    Vector3::new(values[0], values[1], values[2])
}
fn to_arr3(vec: Vector3) -> [f32; 3] {
    [vec.x, vec.y, vec.z]
}
