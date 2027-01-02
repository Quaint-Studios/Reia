//! Client-side local movement prediction, visual drift smoothing, and tiered server reconciliation.

use std::collections::{BTreeMap, HashMap};
use std::vec::Drain;

use bevy_ecs::component::Component;
use bevy_ecs::entity::Entity;
use bevy_ecs::query::{Has, QueryItem, With};
use bevy_ecs::resource::Resource;
use bevy_ecs::system::{Query, Res, ResMut};

use crate::ecs::core::{
    Dead, DirtySync, NetId, SimTime, Stunned, WorldPos, collect_sorted_by_net_id,
};
use crate::ecs::features::movement::server::{MovementRejection, MovementRejectionLog};
use crate::ecs::features::movement::shared::{
    JumpState, MoveIntent, MovementConfig, MovementError, PredictionRing, PredictionSample,
    SpeedModifiers, VelocityState, step_kinematic_movement,
};
use crate::ecs::features::movement::{
    EntityKinematics, PendingPhysicsSlides, step_entity_kinematics, tick_is_after,
};

pub const DEADBAND_METERS: f32 = 0.15;
pub const HARD_SNAP_METERS: f32 = 1.50;
pub const DEFAULT_BLEND_RATE: f32 = 12.0;

const OFFSET_SNAP_EPSILON_SQ: f32 = 1e-4 * 1e-4;

/// Marker component identifying the local client-predicted player entity.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct LocalPredicted;

/// Exponentially decaying visual offset, one-shot hard-snap flag, and acknowledged tick cursor.
#[derive(Component, Debug, Clone, Copy, PartialEq)]
pub struct ReconciliationOffset {
    pub x: f32,
    pub y: f32,
    pub z: f32,
    pub blend_rate: f32,
    pub hard_snapped: bool,
    pub last_ack_tick: Option<u32>,
}

impl ReconciliationOffset {
    /// Zeroes the visual correction offset without altering `blend_rate`, `hard_snapped`, or `last_ack_tick`.
    pub fn clear_offset(&mut self) {
        (self.x, self.y, self.z) = (0.0, 0.0, 0.0);
    }

    /// Returns the offset vector with any non-finite component sanitized to `0.0`.
    #[must_use]
    pub fn finite_offset(&self) -> [f32; 3] {
        let f = |v: f32| if v.is_finite() { v } else { 0.0 };
        [f(self.x), f(self.y), f(self.z)]
    }

    /// Returns `true` when all three offset axes are exactly zero.
    #[must_use]
    pub fn is_zero(self) -> bool {
        self.x == 0.0 && self.y == 0.0 && self.z == 0.0
    }

    /// Returns the Euclidean length of the visual offset in meters.
    #[must_use]
    pub fn magnitude(self) -> f32 {
        (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
    }

    /// Exponentially decays the visual offset by `dt`, snapping to zero below `1e-4` meters.
    pub fn decay(&mut self, dt: f32) -> bool {
        if !self.x.is_finite() || !self.y.is_finite() || !self.z.is_finite() {
            self.clear_offset();
            return true;
        }
        if self.is_zero() || !dt.is_finite() || dt <= 0.0 {
            return false;
        }
        let rate = if self.blend_rate.is_finite() && self.blend_rate > 0.0 {
            self.blend_rate
        } else {
            DEFAULT_BLEND_RATE
        };
        let factor = (-rate * dt).exp();
        let [nx, ny, nz] = [self.x * factor, self.y * factor, self.z * factor];
        if nx * nx + ny * ny + nz * nz < OFFSET_SNAP_EPSILON_SQ {
            self.clear_offset();
        } else {
            (self.x, self.y, self.z) = (nx, ny, nz);
        }
        true
    }
}

impl Default for ReconciliationOffset {
    fn default() -> Self {
        Self {
            x: 0.0,
            y: 0.0,
            z: 0.0,
            blend_rate: DEFAULT_BLEND_RATE,
            hard_snapped: false,
            last_ack_tick: None,
        }
    }
}

/// Server-authoritative state snapshot acknowledged for a specific client input tick.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct AuthoritativeCorrection {
    pub net_id: NetId,
    pub ack_tick: u32,
    pub server_pos: WorldPos,
    pub server_vel: VelocityState,
    pub server_jump: JumpState,
}

impl AuthoritativeCorrection {
    /// Constructs an authoritative correction from raw position, velocity, yaw, and floor contact.
    #[must_use]
    pub const fn new(
        net_id: NetId,
        ack_tick: u32,
        server_pos: WorldPos,
        vel: [f32; 3],
        facing_yaw: f32,
        on_floor: bool,
    ) -> Self {
        Self {
            net_id,
            ack_tick,
            server_pos,
            server_vel: VelocityState {
                vx: vel[0],
                vy: vel[1],
                vz: vel[2],
                facing_yaw,
                on_floor,
            },
            server_jump: JumpState {
                coyote_timer: 0.0,
                jump_buffer_timer: 0.0,
                jump_consumed: !on_floor,
            },
        }
    }

    /// Returns `true` when authoritative position, velocity, and jump timers are all finite.
    #[must_use]
    pub fn is_finite(self) -> bool {
        self.server_pos.is_finite() && self.server_vel.is_finite() && self.server_jump.is_finite()
    }
}

/// Queue resource buffering incoming authoritative corrections for local prediction reconciliation.
#[derive(Resource, Debug, Clone, PartialEq, Default)]
pub struct ClientCorrectionInbox {
    corrections: Vec<AuthoritativeCorrection>,
}

impl ClientCorrectionInbox {
    pub fn push(&mut self, correction: AuthoritativeCorrection) {
        self.corrections.push(correction);
    }

    pub fn drain_all(&mut self) -> Drain<'_, AuthoritativeCorrection> {
        self.corrections.drain(..)
    }

    #[must_use]
    pub fn len(&self) -> usize {
        self.corrections.len()
    }

    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.corrections.is_empty()
    }
}

/// Tiered outcome returned by client prediction reconciliation against an authoritative snapshot.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReconciliationOutcome {
    StaleCorrectionIgnored,
    DeadbandIgnored,
    DriftBlended,
    HardSnappedAndReplayed { replayed_ticks: usize },
    NoMatchingSampleHardSnapped,
}

/// Telemetry resource tracking reconciliation tier counts and latest outcomes per entity.
#[derive(Resource, Debug, Clone, PartialEq, Eq, Default)]
pub struct ClientReconciliationStats {
    pub stale_count: u64,
    pub deadband_count: u64,
    pub drift_count: u64,
    pub hard_snap_count: u64,
    pub last_outcome: Option<ReconciliationOutcome>,
    last_by_entity: BTreeMap<NetId, ReconciliationOutcome>,
}

impl ClientReconciliationStats {
    /// Records a reconciliation outcome for `net_id`.
    pub fn record(&mut self, net_id: NetId, outcome: ReconciliationOutcome) {
        match outcome {
            ReconciliationOutcome::StaleCorrectionIgnored => self.stale_count += 1,
            ReconciliationOutcome::DeadbandIgnored => self.deadband_count += 1,
            ReconciliationOutcome::DriftBlended => self.drift_count += 1,
            ReconciliationOutcome::HardSnappedAndReplayed { .. }
            | ReconciliationOutcome::NoMatchingSampleHardSnapped => self.hard_snap_count += 1,
        }
        self.last_outcome = Some(outcome);
        self.last_by_entity.insert(net_id, outcome);
    }

    /// Returns the most recent reconciliation outcome observed for `net_id`.
    #[must_use]
    pub fn last_outcome_for(&self, net_id: NetId) -> Option<ReconciliationOutcome> {
        self.last_by_entity.get(&net_id).copied()
    }

    /// Removes per-entity telemetry for `net_id`.
    pub fn remove(&mut self, net_id: NetId) -> Option<ReconciliationOutcome> {
        self.last_by_entity.remove(&net_id)
    }

    /// Resets all reconciliation counters and per-entity outcome records.
    pub fn clear(&mut self) {
        *self = Self::default();
    }
}

/// Mutable local predicted entity state reconciled against an authoritative server snapshot.
pub struct PredictedEntityState<'a> {
    pub pos: &'a mut WorldPos,
    pub vel: &'a mut VelocityState,
    pub jump: &'a mut JumpState,
    pub ring: &'a mut PredictionRing,
    pub offset: &'a mut ReconciliationOffset,
}

/// Reconciles local predicted state against an authoritative server state at `correction.ack_tick`.
pub fn reconcile_local_prediction(
    state: &mut PredictedEntityState<'_>,
    correction: AuthoritativeCorrection,
    config: &MovementConfig,
    modifiers: SpeedModifiers,
    dt: f32,
) -> Result<ReconciliationOutcome, MovementError> {
    if !dt.is_finite() || dt <= 0.0 {
        return Err(MovementError::InvalidDeltaTime);
    }
    if !config.is_valid() {
        return Err(MovementError::InvalidConfig);
    }
    if !modifiers.multiplier.is_finite() {
        return Err(MovementError::InvalidSpeedMultiplier);
    }
    if !correction.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }
    if state
        .offset
        .last_ack_tick
        .is_some_and(|prev| !tick_is_after(correction.ack_tick, prev))
    {
        return Ok(ReconciliationOutcome::StaleCorrectionIgnored);
    }

    let err = match state.ring.get(correction.ack_tick).copied() {
        Some(sample) => {
            if !sample.pos.is_finite() {
                return Err(MovementError::NonFiniteInput);
            }
            let dist = sample.pos.distance(correction.server_pos);
            if dist <= DEADBAND_METERS {
                state.ring.discard_up_to(correction.ack_tick);
                state.offset.last_ack_tick = Some(correction.ack_tick);
                return Ok(ReconciliationOutcome::DeadbandIgnored);
            }
            Some(dist)
        }
        None => None,
    };

    let (final_pos, final_vel, final_jump, replayed) =
        replay_after_ack(state.ring, correction, config, modifiers, dt)?;
    let replayed_ticks = replayed.len();
    state.ring.clear();
    for sample in replayed {
        state.ring.push(sample);
    }

    let outcome = match err {
        None => {
            state.offset.clear_offset();
            state.offset.hard_snapped = true;
            ReconciliationOutcome::NoMatchingSampleHardSnapped
        }
        Some(dist) if dist <= HARD_SNAP_METERS => {
            let [ox, oy, oz] = state.offset.finite_offset();
            let [dx, dy, dz] = if state.pos.is_finite() {
                clamp_offset_vector(
                    (state.pos.x + ox) - final_pos.x,
                    (state.pos.y + oy) - final_pos.y,
                    (state.pos.z + oz) - final_pos.z,
                    HARD_SNAP_METERS,
                )
            } else {
                [0.0, 0.0, 0.0]
            };
            (state.offset.x, state.offset.y, state.offset.z) = (dx, dy, dz);
            ReconciliationOutcome::DriftBlended
        }
        Some(_) => {
            state.offset.clear_offset();
            state.offset.hard_snapped = true;
            ReconciliationOutcome::HardSnappedAndReplayed { replayed_ticks }
        }
    };

    (*state.pos, *state.vel, *state.jump) = (final_pos, final_vel, final_jump);
    state.offset.last_ack_tick = Some(correction.ack_tick);
    Ok(outcome)
}

fn replay_after_ack(
    ring: &PredictionRing,
    correction: AuthoritativeCorrection,
    config: &MovementConfig,
    modifiers: SpeedModifiers,
    dt: f32,
) -> Result<(WorldPos, VelocityState, JumpState, Vec<PredictionSample>), MovementError> {
    let (mut pos, mut vel, mut jump) = (
        correction.server_pos,
        correction.server_vel,
        correction.server_jump,
    );
    let mut replayed = Vec::new();
    for sample in ring.iter_after(correction.ack_tick) {
        let out = step_kinematic_movement(pos, vel, jump, sample.intent, config, modifiers, dt)?;
        (pos, vel, jump) = (out.next_pos, out.next_vel, out.next_jump);
        replayed.push(PredictionSample {
            tick: sample.tick,
            intent: sample.intent,
            pos,
            vel,
            jump,
        });
    }
    Ok((pos, vel, jump, replayed))
}

fn clamp_offset_vector(dx: f32, dy: f32, dz: f32, max_len: f32) -> [f32; 3] {
    if !dx.is_finite() || !dy.is_finite() || !dz.is_finite() {
        return [0.0, 0.0, 0.0];
    }
    let [x, y, z] = [f64::from(dx), f64::from(dy), f64::from(dz)];
    let len = (x * x + y * y + z * z).sqrt();
    let limit = f64::from(max_len);
    if len <= limit {
        [dx, dy, dz]
    } else {
        let s = limit / len;
        [(x * s) as f32, (y * s) as f32, (z * s) as f32]
    }
}

fn select_newest_finite_correction(
    group: &[AuthoritativeCorrection],
    net_id: NetId,
    last_ack: Option<u32>,
    rejections: &mut MovementRejectionLog,
) -> Option<AuthoritativeCorrection> {
    let mut newest: Option<AuthoritativeCorrection> = None;
    for &correction in group {
        if !correction.is_finite() {
            rejections.push(MovementRejection {
                net_id,
                input_tick: correction.ack_tick,
                error: MovementError::NonFiniteInput,
            });
            continue;
        }
        let replace = newest.is_none_or(|best| {
            if let Some(prev) = last_ack {
                let (cv, bv) = (
                    tick_is_after(correction.ack_tick, prev),
                    tick_is_after(best.ack_tick, prev),
                );
                if cv != bv {
                    return cv;
                }
            }
            tick_is_after(correction.ack_tick, best.ack_tick)
        });
        if replace {
            newest = Some(correction);
        }
    }
    newest
}

type ReconcileEntityRow = (
    Entity,
    &'static NetId,
    &'static mut WorldPos,
    &'static mut VelocityState,
    &'static mut JumpState,
    &'static mut PredictionRing,
    &'static mut ReconciliationOffset,
    &'static MovementConfig,
    &'static SpeedModifiers,
    &'static mut DirtySync,
);

/// Drains `ClientCorrectionInbox` by `NetId`, rejects non-finite entries, and reconciles the newest correction per entity.
pub fn reconcile_client_predictions_system(
    time: Res<SimTime>,
    mut inbox: ResMut<ClientCorrectionInbox>,
    mut stats: ResMut<ClientReconciliationStats>,
    mut rejections: ResMut<MovementRejectionLog>,
    mut query: Query<ReconcileEntityRow, With<LocalPredicted>>,
) {
    if inbox.is_empty() {
        return;
    }

    let dt = time.fixed_dt();
    let mut pending: Vec<AuthoritativeCorrection> = inbox.drain_all().collect();
    pending.sort_by_key(|c| c.net_id);
    let by_net_id: HashMap<NetId, Entity> = query.iter().map(|(e, id, ..)| (*id, e)).collect();

    for group in pending.chunk_by(|a, b| a.net_id == b.net_id) {
        let Some(first) = group.first() else { continue };
        let net_id = first.net_id;
        let Some(&entity) = by_net_id.get(&net_id) else {
            continue;
        };
        let Ok((_, _, mut pos, mut vel, mut jump, mut ring, mut offset, cfg, mods, mut dirty)) =
            query.get_mut(entity)
        else {
            continue;
        };
        let Some(correction) =
            select_newest_finite_correction(group, net_id, offset.last_ack_tick, &mut rejections)
        else {
            continue;
        };

        let mut state = PredictedEntityState {
            pos: &mut pos,
            vel: &mut vel,
            jump: &mut jump,
            ring: &mut ring,
            offset: &mut offset,
        };
        match reconcile_local_prediction(&mut state, correction, cfg, *mods, dt) {
            Ok(outcome) => {
                stats.record(net_id, outcome);
                if !matches!(
                    outcome,
                    ReconciliationOutcome::DeadbandIgnored
                        | ReconciliationOutcome::StaleCorrectionIgnored
                ) {
                    dirty.mark(DirtySync::TRANSFORM | DirtySync::VELOCITY);
                }
            }
            Err(error) => rejections.push(MovementRejection {
                net_id,
                input_tick: correction.ack_tick,
                error,
            }),
        }
    }
}

type PredictLocalRow = (
    Entity,
    &'static NetId,
    &'static mut WorldPos,
    &'static mut VelocityState,
    &'static mut JumpState,
    &'static mut MoveIntent,
    &'static MovementConfig,
    &'static SpeedModifiers,
    &'static mut PredictionRing,
    Option<&'static mut ReconciliationOffset>,
    &'static mut DirtySync,
    Has<Dead>,
    Has<Stunned>,
);

/// Steps local client-predicted entities, records prediction ring samples, and decays visual drift offsets.
pub fn predict_local_movement_system(
    time: Res<SimTime>,
    mut rejections: ResMut<MovementRejectionLog>,
    mut pending_slides: ResMut<PendingPhysicsSlides>,
    mut query: Query<PredictLocalRow, With<LocalPredicted>>,
) {
    let dt = time.fixed_dt();
    let ordered =
        collect_sorted_by_net_id(query.iter().map(|(entity, net_id, ..)| (*net_id, entity)));
    for (net_id, entity) in ordered {
        if let Ok(mut row) = query.get_mut(entity) {
            step_local_predicted_row(net_id, &mut row, dt, &mut rejections, &mut pending_slides);
        }
    }
}

fn step_local_predicted_row(
    net_id: NetId,
    row: &mut QueryItem<'_, '_, PredictLocalRow>,
    dt: f32,
    rejections: &mut MovementRejectionLog,
    pending_slides: &mut PendingPhysicsSlides,
) {
    let (_, _, pos, vel, jump, intent, cfg, mods, ring, offset, dirty, dead, stunned) = row;
    let kinematics = EntityKinematics {
        net_id,
        pos,
        vel,
        jump,
        intent,
        dirty,
        blocked: *dead || *stunned,
        is_predicted: true,
    };
    let Some(eff) = step_entity_kinematics(kinematics, cfg, **mods, dt, rejections, pending_slides)
    else {
        return;
    };
    ring.push(PredictionSample {
        tick: eff.input_tick,
        intent: eff,
        pos: **pos,
        vel: **vel,
        jump: **jump,
    });
    if offset.as_deref_mut().is_some_and(|off| off.decay(dt)) {
        dirty.mark(DirtySync::TRANSFORM);
    }
}
