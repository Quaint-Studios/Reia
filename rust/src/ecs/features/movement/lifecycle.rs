//! Pure-Rust movement host lifecycle helpers spanning simulation modes without Godot dependencies.

use bevy_ecs::entity::Entity;
use bevy_ecs::world::World;

use crate::ecs::core::{DirtySync, NetId, SimKernel, SimMode, WorldPos};
use crate::ecs::features::movement::client::{
    AuthoritativeCorrection, ClientCorrectionInbox, ClientReconciliationStats, LocalPredicted,
    ReconciliationOffset,
};
use crate::ecs::features::movement::server::{AuthoritativeIntentInbox, ServerTickCursor};
use crate::ecs::features::movement::shared::{
    JumpState, MoveIntent, MovementConfig, PredictionRing, SlideConfig, SpeedModifiers,
    VelocityState, clamp_raw_input, wrap_angle_radians,
};
use crate::ecs::features::movement::{
    MovementSlideConfig, WorldSlideAdapter, WorldSlideAdapterSlot, register_movement_systems,
};

const VALID_LOCAL_INTENT_FLAGS: u8 =
    MoveIntent::FLAG_SPRINT | MoveIntent::FLAG_JUMP_PRESSED | MoveIntent::FLAG_STRAFE_LOCK;

/// Builds, registers, and initializes a `SimKernel` with slide tuning and a physics slide adapter.
pub fn build_movement_kernel(
    mode: SimMode,
    seed: u64,
    fixed_dt: f32,
    slide_config: SlideConfig,
    adapter: Box<dyn WorldSlideAdapter>,
) -> Option<SimKernel> {
    let mut kernel = SimKernel::try_with_fixed_dt(mode, seed, fixed_dt)?;
    register_movement_systems(&mut kernel);
    let world = kernel.world_mut();
    world.insert_resource(MovementSlideConfig(slide_config));
    world.insert_non_send(WorldSlideAdapterSlot(adapter));
    kernel.initialize().ok()?;
    Some(kernel)
}

/// Spawns a mode-appropriate movement actor archetype into `world` and returns its `Entity`.
pub fn spawn_movement_actor(
    world: &mut World,
    mode: SimMode,
    net_id: NetId,
    pos: WorldPos,
    config: MovementConfig,
    is_local: bool,
) -> Entity {
    let dirty = DirtySync::from_bits(DirtySync::TRANSFORM | DirtySync::VELOCITY);
    let mut cmd = world.spawn((
        net_id,
        pos,
        VelocityState::ZERO,
        JumpState::default(),
        MoveIntent::ZERO,
        config,
        SpeedModifiers::default(),
        dirty,
    ));
    if mode.is_authoritative() {
        cmd.insert(ServerTickCursor::default());
    } else if is_local {
        cmd.insert((
            LocalPredicted,
            PredictionRing::default(),
            ReconciliationOffset::default(),
        ));
    }
    cmd.id()
}

/// Despawns `entity` from `world` and clears per-entity reconciliation telemetry for `net_id`.
pub fn despawn_movement_actor(world: &mut World, net_id: NetId, entity: Entity) {
    world.despawn(entity);
    world
        .resource_mut::<ClientReconciliationStats>()
        .remove(net_id);
}

/// Routes a finite `MoveIntent` to the server inbox or sanitizes it onto a `LocalPredicted` actor.
pub fn route_move_intent(
    world: &mut World,
    mode: SimMode,
    net_id: NetId,
    entity: Entity,
    intent: MoveIntent,
) -> bool {
    if !intent.is_finite() {
        return false;
    }
    if mode.is_authoritative() {
        world
            .resource_mut::<AuthoritativeIntentInbox>()
            .push(net_id, intent);
        return true;
    }
    let Ok([raw_x, raw_y]) = clamp_raw_input(intent.raw_x, intent.raw_y) else {
        return false;
    };
    if world.get::<LocalPredicted>(entity).is_none() {
        return false;
    }
    let Some(mut slot) = world.get_mut::<MoveIntent>(entity) else {
        return false;
    };
    let flags =
        (intent.flags & VALID_LOCAL_INTENT_FLAGS) | (slot.flags & MoveIntent::FLAG_JUMP_PRESSED);
    *slot = MoveIntent {
        input_tick: intent.input_tick,
        raw_x,
        raw_y,
        camera_yaw: wrap_angle_radians(intent.camera_yaw),
        flags,
    };
    true
}

/// Validates and enqueues a server correction for a `LocalPredicted` entity, rejecting remote entities.
pub fn enqueue_client_correction(
    world: &mut World,
    entity: Entity,
    mut correction: AuthoritativeCorrection,
) -> bool {
    if !correction.is_finite() || world.get::<LocalPredicted>(entity).is_none() {
        return false;
    }
    if correction.server_vel.on_floor {
        let coyote = world
            .get::<MovementConfig>(entity)
            .map_or(MovementConfig::human_default().coyote_time, |cfg| {
                cfg.coyote_time
            });
        correction.server_jump.coyote_timer = coyote;
        correction.server_jump.jump_consumed = false;
    }
    world
        .resource_mut::<ClientCorrectionInbox>()
        .push(correction);
    true
}

/// Maps a numeric FFI mode id (`0..=3`) into the canonical `SimMode` enum.
#[must_use]
pub const fn sim_mode_from_id(mode_id: i32) -> Option<SimMode> {
    match mode_id {
        0 => Some(SimMode::Standalone),
        1 => Some(SimMode::OnlineClient),
        2 => Some(SimMode::DedicatedServer),
        3 => Some(SimMode::ListenHost),
        _ => None,
    }
}

/// Maps a numeric FFI profile id (`0` = human, `1` = spirit) into its `MovementConfig`.
#[must_use]
pub const fn movement_profile_from_id(profile_id: i32) -> Option<MovementConfig> {
    match profile_id {
        0 => Some(MovementConfig::human_default()),
        1 => Some(MovementConfig::spirit_default()),
        _ => None,
    }
}
