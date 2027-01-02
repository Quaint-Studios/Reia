//! Authoritative server-side movement command execution and kinematic stepping systems.

use std::collections::HashMap;

use bevy_ecs::entity::Entity;
use bevy_ecs::query::Has;
use bevy_ecs::system::{Query, Res, ResMut};

use crate::ecs::core::{
    Dead, DirtySync, NetId, SimTime, Stunned, WorldPos, collect_sorted_by_net_id,
};
use crate::ecs::features::movement::server::validators::{
    MovementRejection, MovementRejectionLog, ServerTickCursor,
};
use crate::ecs::features::movement::shared::{
    JumpState, MoveIntent, MovementCommand, MovementCommandQueue, MovementConfig, MovementError,
    SpeedModifiers, VelocityState, apply_knockback,
};
use crate::ecs::features::movement::{
    EntityKinematics, PendingPhysicsSlides, step_entity_kinematics,
};

type CommandTargetRow = (
    Entity,
    &'static NetId,
    &'static mut VelocityState,
    &'static mut JumpState,
    &'static mut MovementConfig,
    &'static mut SpeedModifiers,
    &'static mut DirtySync,
    Option<&'static ServerTickCursor>,
);

/// Drains `MovementCommandQueue` in deterministic `NetId` + FIFO order, validating and applying cross-feature mutations.
pub fn apply_movement_commands_system(
    mut queue: ResMut<MovementCommandQueue>,
    mut rejections: ResMut<MovementRejectionLog>,
    mut query: Query<CommandTargetRow>,
) {
    if queue.is_empty() {
        return;
    }

    let mut commands: Vec<MovementCommand> = queue.drain_all().collect();
    commands.sort_by_key(|cmd| cmd.target());

    let entity_by_net_id: HashMap<NetId, Entity> = query
        .iter()
        .map(|(entity, net_id, ..)| (*net_id, entity))
        .collect();

    for command in commands {
        let net_id = command.target();
        let Some(&entity) = entity_by_net_id.get(&net_id) else {
            continue;
        };
        let Ok((_, _, mut vel, mut jump, mut config, mut modifiers, mut dirty, cursor)) =
            query.get_mut(entity)
        else {
            continue;
        };
        let input_tick = cursor.and_then(|c| c.last_processed_tick).unwrap_or(0);

        match command {
            MovementCommand::SetSpeedMultiplier(cmd) => {
                match SpeedModifiers::try_new(cmd.multiplier) {
                    Ok(valid_mods) => {
                        *modifiers = valid_mods;
                        dirty.mark(DirtySync::STATUS);
                    }
                    Err(error) => {
                        rejections.push(MovementRejection {
                            net_id,
                            input_tick,
                            error,
                        });
                    }
                }
            }
            MovementCommand::Knockback(cmd) => match apply_knockback(&mut vel, cmd.impulse()) {
                Ok(()) => {
                    if cmd.impulse_y > 0.0 {
                        jump.coyote_timer = 0.0;
                        jump.jump_consumed = true;
                    }
                    dirty.mark(DirtySync::VELOCITY);
                }
                Err(error) => {
                    rejections.push(MovementRejection {
                        net_id,
                        input_tick,
                        error,
                    });
                }
            },
            MovementCommand::SetMovementProfile(cmd) => {
                if cmd.config.is_valid() {
                    *config = cmd.config;
                    dirty.mark(DirtySync::STATUS);
                } else {
                    rejections.push(MovementRejection {
                        net_id,
                        input_tick,
                        error: MovementError::InvalidConfig,
                    });
                }
            }
        }
    }
}

type AuthoritativeStepRow = (
    Entity,
    &'static NetId,
    &'static mut WorldPos,
    &'static mut VelocityState,
    &'static mut JumpState,
    &'static mut MoveIntent,
    &'static MovementConfig,
    &'static SpeedModifiers,
    &'static mut DirtySync,
    Has<Dead>,
    Has<Stunned>,
);

/// Steps authoritative kinematic movement deterministically by `NetId` and marks `DirtySync` only on state change.
pub fn execute_authoritative_movement_system(
    time: Res<SimTime>,
    mut rejections: ResMut<MovementRejectionLog>,
    mut pending_slides: ResMut<PendingPhysicsSlides>,
    mut query: Query<AuthoritativeStepRow>,
) {
    let dt = time.fixed_dt();
    let ordered =
        collect_sorted_by_net_id(query.iter().map(|(entity, net_id, ..)| (*net_id, entity)));
    for (net_id, entity) in ordered {
        if let Ok(mut row) = query.get_mut(entity) {
            step_authoritative_row(net_id, &mut row, dt, &mut rejections, &mut pending_slides);
        }
    }
}

fn step_authoritative_row(
    net_id: NetId,
    row: &mut bevy_ecs::query::QueryItem<'_, '_, AuthoritativeStepRow>,
    dt: f32,
    rejections: &mut MovementRejectionLog,
    pending_slides: &mut PendingPhysicsSlides,
) {
    let (_, _, pos, vel, jump, intent, config, modifiers, dirty, is_dead, is_stunned) = row;
    let kinematics = EntityKinematics {
        net_id,
        pos,
        vel,
        jump,
        intent,
        dirty,
        blocked: *is_dead || *is_stunned,
        is_predicted: false,
    };
    let _ = step_entity_kinematics(
        kinematics,
        config,
        **modifiers,
        dt,
        rejections,
        pending_slides,
    );
}
