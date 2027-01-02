//! Shared movement ECS components, configuration presets, and client prediction ring buffer.

use std::collections::VecDeque;

use bevy_ecs::component::Component;

use crate::ecs::core::WorldPos;
use crate::ecs::features::movement::shared::errors::MovementError;

/// Per-tick camera-relative directional intent and action flags sampled for a moving entity.
#[derive(Component, Debug, Clone, Copy, PartialEq, Default)]
pub struct MoveIntent {
    pub input_tick: u32,
    pub raw_x: f32,
    pub raw_y: f32,
    pub camera_yaw: f32,
    pub flags: u8,
}

impl MoveIntent {
    pub const FLAG_SPRINT: u8 = 1 << 0;
    pub const FLAG_JUMP_PRESSED: u8 = 1 << 1;
    pub const FLAG_STRAFE_LOCK: u8 = 1 << 2;

    pub const ZERO: Self = Self {
        input_tick: 0,
        raw_x: 0.0,
        raw_y: 0.0,
        camera_yaw: 0.0,
        flags: 0,
    };

    /// Constructs a `MoveIntent` from raw tick, camera-space axes, camera yaw, and flags.
    #[must_use]
    pub const fn new(input_tick: u32, raw_x: f32, raw_y: f32, camera_yaw: f32, flags: u8) -> Self {
        Self {
            input_tick,
            raw_x,
            raw_y,
            camera_yaw,
            flags,
        }
    }

    /// Returns `true` when directional axes and camera yaw are finite.
    #[must_use]
    pub fn is_finite(self) -> bool {
        self.raw_x.is_finite() && self.raw_y.is_finite() && self.camera_yaw.is_finite()
    }

    /// Returns `true` when the sprint flag is set.
    #[must_use]
    pub const fn is_sprinting(self) -> bool {
        (self.flags & Self::FLAG_SPRINT) != 0
    }

    /// Returns `true` when the jump press flag is set.
    #[must_use]
    pub const fn jump_pressed(self) -> bool {
        (self.flags & Self::FLAG_JUMP_PRESSED) != 0
    }

    /// Returns `true` when facing is locked to camera yaw instead of velocity direction.
    #[must_use]
    pub const fn strafe_locked(self) -> bool {
        (self.flags & Self::FLAG_STRAFE_LOCK) != 0
    }
}

/// Kinematic velocity, character facing heading, and grounded contact state.
#[derive(Component, Debug, Clone, Copy, PartialEq, Default)]
pub struct VelocityState {
    pub vx: f32,
    pub vy: f32,
    pub vz: f32,
    pub facing_yaw: f32,
    pub on_floor: bool,
}

impl VelocityState {
    pub const ZERO: Self = Self {
        vx: 0.0,
        vy: 0.0,
        vz: 0.0,
        facing_yaw: 0.0,
        on_floor: false,
    };

    /// Computes squared horizontal speed on the XZ plane.
    #[must_use]
    pub fn horizontal_speed_squared(self) -> f32 {
        self.vx * self.vx + self.vz * self.vz
    }

    /// Computes horizontal speed magnitude in meters per second on the XZ plane.
    #[must_use]
    pub fn horizontal_speed(self) -> f32 {
        self.horizontal_speed_squared().sqrt()
    }

    /// Returns `true` when all velocity components and facing yaw are finite.
    #[must_use]
    pub fn is_finite(self) -> bool {
        self.vx.is_finite()
            && self.vy.is_finite()
            && self.vz.is_finite()
            && self.facing_yaw.is_finite()
    }
}

/// Per-entity kinematic tuning parameters for ground motion, air-strafing, jumping, and turning.
#[derive(Component, Debug, Clone, Copy, PartialEq)]
pub struct MovementConfig {
    pub base_speed: f32,
    pub sprint_multiplier: f32,
    pub ground_accel: f32,
    pub ground_decel: f32,
    pub air_accel: f32,
    pub air_strafe_accel: f32,
    pub air_speed_cap_ratio: f32,
    pub gravity: f32,
    pub jump_velocity: f32,
    pub max_fall_speed: f32,
    pub coyote_time: f32,
    pub jump_buffer_time: f32,
    pub turn_rate_rad_per_sec: f32,
}

impl MovementConfig {
    /// Grounded baseline movement tuning for human form (~5.5 m/s walk, 8.25 m/s sprint, ~1.50m jump).
    #[must_use]
    pub const fn human_default() -> Self {
        Self {
            base_speed: 5.5,
            sprint_multiplier: 1.5,
            ground_accel: 42.0,
            ground_decel: 52.0,
            air_accel: 16.0,
            air_strafe_accel: 24.0,
            air_speed_cap_ratio: 1.15,
            gravity: 24.0,
            jump_velocity: 8.5,
            max_fall_speed: 36.0,
            coyote_time: 0.12,
            jump_buffer_time: 0.12,
            turn_rate_rad_per_sec: 14.0,
        }
    }

    /// Agile movement tuning for spirit form (~6.5 m/s walk, ~10.0 m/s sprint, ~1.80m jump).
    #[must_use]
    pub const fn spirit_default() -> Self {
        Self {
            base_speed: 6.5,
            sprint_multiplier: 1.5385,
            ground_accel: 55.0,
            ground_decel: 62.0,
            air_accel: 22.0,
            air_strafe_accel: 32.0,
            air_speed_cap_ratio: 1.18,
            gravity: 24.0,
            jump_velocity: 9.3,
            max_fall_speed: 38.0,
            coyote_time: 0.12,
            jump_buffer_time: 0.12,
            turn_rate_rad_per_sec: 18.0,
        }
    }

    /// Validates that all fields are finite and satisfy positive, multiplier, and timer bounds.
    #[must_use]
    pub fn is_valid(&self) -> bool {
        let positive = |v: f32| v.is_finite() && v > 0.0;
        let ge_one = |v: f32| v.is_finite() && v >= 1.0;
        let non_negative = |v: f32| v.is_finite() && v >= 0.0;

        positive(self.base_speed)
            && ge_one(self.sprint_multiplier)
            && positive(self.ground_accel)
            && positive(self.ground_decel)
            && positive(self.air_accel)
            && positive(self.air_strafe_accel)
            && ge_one(self.air_speed_cap_ratio)
            && positive(self.gravity)
            && positive(self.jump_velocity)
            && positive(self.max_fall_speed)
            && non_negative(self.coyote_time)
            && non_negative(self.jump_buffer_time)
            && positive(self.turn_rate_rad_per_sec)
    }
}

impl Default for MovementConfig {
    fn default() -> Self {
        Self::human_default()
    }
}

/// Bounded scalar speed modifier applied by buffs, debuffs, or status effects.
#[derive(Component, Debug, Clone, Copy, PartialEq)]
pub struct SpeedModifiers {
    pub multiplier: f32,
}

impl SpeedModifiers {
    pub const MIN_MULTIPLIER: f32 = 0.0;
    pub const MAX_MULTIPLIER: f32 = 2.5;

    /// Constructs a clamped `SpeedModifiers`, rejecting non-finite input.
    pub fn try_new(multiplier: f32) -> Result<Self, MovementError> {
        if !multiplier.is_finite() {
            return Err(MovementError::InvalidSpeedMultiplier);
        }
        Ok(Self {
            multiplier: multiplier.clamp(Self::MIN_MULTIPLIER, Self::MAX_MULTIPLIER),
        })
    }

    /// Constructs a `SpeedModifiers` clamped to `[0.0, 2.5]`, falling back to `1.0` if non-finite.
    #[must_use]
    pub fn clamped(multiplier: f32) -> Self {
        if multiplier.is_finite() {
            Self {
                multiplier: multiplier.clamp(Self::MIN_MULTIPLIER, Self::MAX_MULTIPLIER),
            }
        } else {
            Self::default()
        }
    }

    /// Returns the active clamped multiplier in `[0.0, 2.5]`, or `1.0` if the stored field is non-finite.
    #[must_use]
    pub fn effective_multiplier(self) -> f32 {
        if self.multiplier.is_finite() {
            self.multiplier
                .clamp(Self::MIN_MULTIPLIER, Self::MAX_MULTIPLIER)
        } else {
            1.0
        }
    }
}

impl Default for SpeedModifiers {
    fn default() -> Self {
        Self { multiplier: 1.0 }
    }
}

/// Tracks coyote-time grace, jump input buffering, and single-jump consumption across ticks.
#[derive(Component, Debug, Clone, Copy, PartialEq, Default)]
pub struct JumpState {
    pub coyote_timer: f32,
    pub jump_buffer_timer: f32,
    pub jump_consumed: bool,
}

impl JumpState {
    /// Returns `true` when both jump timers are finite.
    #[must_use]
    pub fn is_finite(self) -> bool {
        self.coyote_timer.is_finite() && self.jump_buffer_timer.is_finite()
    }
}

/// Recorded input and kinematic state for one predicted client tick.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PredictionSample {
    pub tick: u32,
    pub intent: MoveIntent,
    pub pos: WorldPos,
    pub vel: VelocityState,
    pub jump: JumpState,
}

/// Fixed-capacity ring buffer storing recent predicted ticks for client reconciliation replay.
#[derive(Component, Debug, Clone, PartialEq)]
pub struct PredictionRing {
    samples: VecDeque<PredictionSample>,
    capacity: usize,
}

impl PredictionRing {
    pub const DEFAULT_CAPACITY: usize = 128;

    /// Creates an empty prediction ring holding up to `capacity` recent samples.
    #[must_use]
    pub fn with_capacity(capacity: usize) -> Self {
        Self {
            samples: VecDeque::with_capacity(capacity),
            capacity,
        }
    }

    /// Appends a sample, replacing the newest entry if it shares the same tick or evicting the oldest when full.
    pub fn push(&mut self, sample: PredictionSample) {
        if self.capacity == 0 {
            return;
        }
        if let Some(last) = self.samples.back_mut()
            && last.tick == sample.tick
        {
            *last = sample;
            return;
        }
        if self.samples.len() == self.capacity {
            self.samples.pop_front();
        }
        self.samples.push_back(sample);
    }

    /// Looks up the predicted sample recorded for `tick`.
    #[must_use]
    pub fn get(&self, tick: u32) -> Option<&PredictionSample> {
        self.samples.iter().find(|sample| sample.tick == tick)
    }

    /// Returns a mutable reference to the most recently recorded prediction sample.
    #[must_use]
    pub fn latest_mut(&mut self) -> Option<&mut PredictionSample> {
        self.samples.back_mut()
    }

    /// Discards all samples with ticks less than or equal to `ack_tick` (wraparound-safe), returning how many were dropped.
    pub fn discard_up_to(&mut self, ack_tick: u32) -> usize {
        let before = self.samples.len();
        self.samples
            .retain(|sample| tick_is_after(sample.tick, ack_tick));
        before - self.samples.len()
    }

    /// Iterates over buffered samples strictly newer than `ack_tick` in chronological order.
    pub fn iter_after(&self, ack_tick: u32) -> impl Iterator<Item = &PredictionSample> {
        self.samples
            .iter()
            .filter(move |sample| tick_is_after(sample.tick, ack_tick))
    }

    /// Returns the number of currently buffered samples.
    #[must_use]
    pub fn len(&self) -> usize {
        self.samples.len()
    }

    /// Returns `true` when no samples are buffered.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.samples.is_empty()
    }

    /// Removes all buffered prediction samples.
    pub fn clear(&mut self) {
        self.samples.clear();
    }
}

impl Default for PredictionRing {
    fn default() -> Self {
        Self::with_capacity(Self::DEFAULT_CAPACITY)
    }
}

#[inline]
const fn tick_is_after(tick: u32, reference: u32) -> bool {
    tick != reference && tick.wrapping_sub(reference) < (1u32 << 31)
}
