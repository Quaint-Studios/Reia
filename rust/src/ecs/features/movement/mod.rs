//! Movement simulation feature slice and topology-aware system registration.

pub mod client;
pub mod lifecycle;
pub mod server;
pub mod shared;

use std::{collections::HashMap, mem::take};

use bevy_ecs::{
    entity::Entity,
    query::QueryItem,
    resource::Resource,
    schedule::IntoScheduleConfigs,
    system::{NonSendMut, Query, Res, ResMut},
};

use crate::ecs::core::{DirtySync, NetId, SimKernel, SimMode, SimPhase, SimTime, WorldPos};
use client::*;
use server::*;
use shared::*;

/// Per-body sweep parameters passed into `WorldSlideAdapter::slide_body`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SlideBodyInput {
    pub net_id: NetId,
    pub origin: WorldPos,
    pub velocity: [f32; 3],
    pub was_on_floor: bool,
    pub dt: f32,
    pub hard_snapped: bool,
}

/// Engine-agnostic per-body slide hook bridging `SimPhase::Physics` to a physics backend.
pub trait WorldSlideAdapter {
    /// Resolves collision slide for `input` using `config`.
    fn slide_body(&mut self, input: SlideBodyInput, config: &SlideConfig) -> Option<SlideOutput>;
}

/// Non-Send wrapper holding the active `WorldSlideAdapter` inside `bevy_ecs::World`.
pub struct WorldSlideAdapterSlot(pub Box<dyn WorldSlideAdapter>);

/// Pre-slide entity state captured before kinematic integration for `SimPhase::Physics`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PendingSlide {
    pub net_id: NetId,
    pub origin: WorldPos,
    pub was_on_floor: bool,
    pub predicted_tick: Option<u32>,
}

/// Per-tick queue of entities waiting for sweep-and-slide resolution in `SimPhase::Physics`.
#[derive(Resource, Debug, Clone, PartialEq, Default)]
pub struct PendingPhysicsSlides(pub(crate) Vec<PendingSlide>);

/// Resource storing the active kinematic slide tuning used by `SimPhase::Physics`.
#[derive(Resource, Debug, Clone, Copy, PartialEq, Default)]
pub struct MovementSlideConfig(pub SlideConfig);

/// Inserts movement resources and registers mode-appropriate systems into `kernel`.
pub fn register_movement_systems(kernel: &mut SimKernel) {
    let world = kernel.world_mut();
    world.init_resource::<MovementCommandQueue>();
    world.init_resource::<AuthoritativeIntentInbox>();
    world.init_resource::<MovementRejectionLog>();
    world.init_resource::<ClientCorrectionInbox>();
    world.init_resource::<ClientReconciliationStats>();
    world.init_resource::<MovementSnapshotBatch>();
    world.init_resource::<PendingPhysicsSlides>();
    world.init_resource::<MovementSlideConfig>();
    let mode = world.get_resource::<SimMode>().copied().unwrap_or_default();
    let sched = kernel.schedule_mut();
    sched.add_systems((
        resolve_movement_physics_system.in_set(SimPhase::Physics),
        build_movement_snapshot_system.in_set(SimPhase::NetOut),
    ));
    if mode.is_authoritative() {
        let exec = (
            apply_movement_commands_system,
            execute_authoritative_movement_system,
        )
            .chain();
        sched.add_systems((
            validate_movement_intents_system.in_set(SimPhase::Validate),
            exec.in_set(SimPhase::Execute),
        ));
    } else {
        sched.add_systems((
            reconcile_client_predictions_system.in_set(SimPhase::NetIn),
            predict_local_movement_system.in_set(SimPhase::Execute),
        ));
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
    pub is_predicted: bool,
}

/// Shared kinematic step helper used by authoritative server execution and local client prediction.
pub(crate) fn step_entity_kinematics(
    entity: EntityKinematics<'_>,
    cfg: &MovementConfig,
    mods: SpeedModifiers,
    dt: f32,
    rejections: &mut MovementRejectionLog,
    pending: &mut PendingPhysicsSlides,
) -> Option<MoveIntent> {
    let origin = *entity.pos;
    let prev = *entity.vel;
    let input_tick = entity.intent.input_tick;
    let zero = MoveIntent::new(input_tick, 0.0, 0.0, 0.0, 0);
    let effective = if entity.blocked { zero } else { *entity.intent };
    entity.intent.flags &= !MoveIntent::FLAG_JUMP_PRESSED;
    let out = match step_kinematic_movement(origin, prev, *entity.jump, effective, cfg, mods, dt) {
        Ok(step_out) => step_out,
        Err(error) => {
            rejections.push(MovementRejection {
                net_id: entity.net_id,
                input_tick,
                error,
            });
            return None;
        }
    };
    if out.next_pos != origin || out.next_vel.facing_yaw != prev.facing_yaw {
        entity.dirty.mark(DirtySync::TRANSFORM);
    }
    let next_vel = [out.next_vel.vx, out.next_vel.vy, out.next_vel.vz];
    if next_vel != [prev.vx, prev.vy, prev.vz] || out.next_vel.on_floor != prev.on_floor {
        entity.dirty.mark(DirtySync::VELOCITY);
    }
    *entity.pos = out.next_pos;
    *entity.vel = out.next_vel;
    *entity.jump = out.next_jump;
    pending.0.push(PendingSlide {
        net_id: entity.net_id,
        origin,
        was_on_floor: prev.on_floor,
        predicted_tick: entity.is_predicted.then_some(input_tick),
    });
    Some(effective)
}

type SlideRow = (
    Entity,
    &'static NetId,
    &'static mut WorldPos,
    &'static mut VelocityState,
    &'static mut JumpState,
    &'static MovementConfig,
    Option<&'static mut PredictionRing>,
    Option<&'static ReconciliationOffset>,
    &'static mut DirtySync,
);

/// Resolves pending kinematic slides against the registered `WorldSlideAdapter` in `SimPhase::Physics`.
pub fn resolve_movement_physics_system(
    time: Res<SimTime>,
    slide_config: Res<MovementSlideConfig>,
    mut pending: ResMut<PendingPhysicsSlides>,
    adapter_slot: Option<NonSendMut<WorldSlideAdapterSlot>>,
    mut query: Query<SlideRow>,
) {
    let Some(mut slot) = adapter_slot else {
        pending.0.clear();
        return;
    };
    if pending.0.is_empty() {
        return;
    }
    let mut slides = take(&mut pending.0);
    slides.sort_by_key(|slide| slide.net_id);
    let entities: HashMap<NetId, Entity> = query.iter().map(|(ent, id, ..)| (*id, ent)).collect();
    let dt = time.fixed_dt();
    for slide in slides {
        let Some(mut row) = entities
            .get(&slide.net_id)
            .and_then(|&ent| query.get_mut(ent).ok())
        else {
            continue;
        };
        let velocity = [row.3.vx, row.3.vy, row.3.vz];
        let hard_snapped = row.7.is_some_and(|off| off.hard_snapped);
        let input = SlideBodyInput {
            net_id: slide.net_id,
            origin: slide.origin,
            velocity,
            was_on_floor: slide.was_on_floor,
            dt,
            hard_snapped,
        };
        if let Some(out) = slot.0.slide_body(input, &slide_config.0) {
            apply_slide_output(slide, out, &mut row);
        }
    }
}

fn apply_slide_output(
    slide: PendingSlide,
    out: SlideOutput,
    row: &mut QueryItem<'_, '_, SlideRow>,
) {
    if !out.pos.is_finite() || !out.velocity.iter().all(|axis| axis.is_finite()) {
        return;
    }
    let (_, _, pos, vel, jump, cfg, ring, _, dirty) = row;
    if out.pos != **pos || out.pos != slide.origin {
        dirty.mark(DirtySync::TRANSFORM);
    }
    if out.velocity != [vel.vx, vel.vy, vel.vz] || out.on_floor != vel.on_floor {
        dirty.mark(DirtySync::VELOCITY);
    }
    **pos = out.pos;
    vel.vx = out.velocity[0];
    vel.vy = out.velocity[1];
    vel.vz = out.velocity[2];
    vel.on_floor = out.on_floor;
    if out.on_floor && out.velocity[1] <= 0.0 {
        jump.coyote_timer = cfg.coyote_time;
        jump.jump_consumed = false;
    }
    let matched = slide.predicted_tick.and_then(|tick| {
        ring.as_deref_mut()?
            .latest_mut()
            .filter(|sample| sample.tick == tick)
    });
    if let Some(sample) = matched {
        sample.pos = **pos;
        sample.vel = **vel;
        sample.jump = **jump;
    }
}
