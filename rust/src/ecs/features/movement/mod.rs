//! Movement simulation feature slice and topology-aware system registration.

pub mod client;
pub mod server;
pub mod shared;

use bevy_ecs::schedule::IntoScheduleConfigs;

use crate::ecs::core::{DirtySync, NetId, SimKernel, SimMode, SimPhase, WorldPos};
use crate::ecs::features::movement::client::{
    ClientCorrectionInbox, ClientReconciliationStats, MovementSnapshotBatch,
    build_movement_snapshot_system, predict_local_movement_system,
    reconcile_client_predictions_system,
};
use crate::ecs::features::movement::server::{
    AuthoritativeIntentInbox, MovementRejection, MovementRejectionLog,
    apply_movement_commands_system, execute_authoritative_movement_system,
    validate_movement_intents_system,
};
use crate::ecs::features::movement::shared::{
    JumpState, MoveIntent, MovementCommandQueue, MovementConfig, SpeedModifiers, VelocityState,
    step_kinematic_movement,
};

/// Inserts movement resources and registers mode-appropriate systems into `kernel` with strict phase chaining.
pub fn register_movement_systems(kernel: &mut SimKernel) {
    {
        let world = kernel.world_mut();
        world.init_resource::<MovementCommandQueue>();
        world.init_resource::<AuthoritativeIntentInbox>();
        world.init_resource::<MovementRejectionLog>();
        world.init_resource::<ClientCorrectionInbox>();
        world.init_resource::<ClientReconciliationStats>();
        world.init_resource::<MovementSnapshotBatch>();
    }

    let mode = kernel
        .world()
        .get_resource::<SimMode>()
        .copied()
        .unwrap_or_default();

    match mode {
        SimMode::Standalone | SimMode::ListenHost | SimMode::DedicatedServer => {
            kernel.schedule_mut().add_systems((
                validate_movement_intents_system.in_set(SimPhase::Validate),
                (
                    apply_movement_commands_system,
                    execute_authoritative_movement_system,
                )
                    .chain()
                    .in_set(SimPhase::Execute),
                build_movement_snapshot_system.in_set(SimPhase::NetOut),
            ));
        }
        SimMode::OnlineClient => {
            kernel.schedule_mut().add_systems((
                reconcile_client_predictions_system.in_set(SimPhase::NetIn),
                predict_local_movement_system.in_set(SimPhase::Execute),
                build_movement_snapshot_system.in_set(SimPhase::NetOut),
            ));
        }
    }
}

/// RFC 1982 wrap-safe strict ordering check returning `true` when `tick` is strictly newer than `prev`.
#[inline]
pub(crate) const fn tick_is_after(tick: u32, prev: u32) -> bool {
    tick != prev && tick.wrapping_sub(prev) < (1u32 << 31)
}

/// Mutable entity kinematic references passed to the shared movement stepper.
pub(crate) struct EntityKinematics<'a> {
    pub net_id: NetId,
    pub pos: &'a mut WorldPos,
    pub vel: &'a mut VelocityState,
    pub jump: &'a mut JumpState,
    pub intent: &'a mut MoveIntent,
    pub dirty: &'a mut DirtySync,
    pub blocked: bool,
}

/// Shared kinematic step helper used by authoritative server execution and local client prediction.
pub(crate) fn step_entity_kinematics(
    entity: EntityKinematics<'_>,
    config: &MovementConfig,
    modifiers: SpeedModifiers,
    dt: f32,
    rejections: &mut MovementRejectionLog,
) -> Option<MoveIntent> {
    let effective_intent = if entity.blocked {
        MoveIntent {
            input_tick: entity.intent.input_tick,
            ..MoveIntent::ZERO
        }
    } else {
        *entity.intent
    };

    entity.intent.flags &= !MoveIntent::FLAG_JUMP_PRESSED;

    match step_kinematic_movement(
        *entity.pos,
        *entity.vel,
        *entity.jump,
        effective_intent,
        config,
        modifiers,
        dt,
    ) {
        Ok(out) => {
            let transform_changed =
                out.next_pos != *entity.pos || out.next_vel.facing_yaw != entity.vel.facing_yaw;
            let velocity_changed = out.next_vel.vx != entity.vel.vx
                || out.next_vel.vy != entity.vel.vy
                || out.next_vel.vz != entity.vel.vz
                || out.next_vel.on_floor != entity.vel.on_floor;

            *entity.pos = out.next_pos;
            *entity.vel = out.next_vel;
            *entity.jump = out.next_jump;

            if transform_changed {
                entity.dirty.mark(DirtySync::TRANSFORM);
            }
            if velocity_changed {
                entity.dirty.mark(DirtySync::VELOCITY);
            }
            Some(effective_intent)
        }
        Err(error) => {
            rejections.push(MovementRejection {
                net_id: entity.net_id,
                input_tick: effective_intent.input_tick,
                error,
            });
            None
        }
    }
}
