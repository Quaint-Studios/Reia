//! Typed cross-feature movement command payloads and FIFO command queue resource.

use std::vec::Drain;

use bevy_ecs::resource::Resource;

use crate::ecs::core::NetId;
use crate::ecs::features::movement::shared::components::MovementConfig;

/// Request to update an entity's bounded scalar speed multiplier.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SetSpeedMultiplierCmd {
    pub target: NetId,
    pub multiplier: f32,
}

/// Request to apply an instantaneous 3D velocity impulse to an entity.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct KnockbackCmd {
    pub target: NetId,
    pub impulse_x: f32,
    pub impulse_y: f32,
    pub impulse_z: f32,
}

impl KnockbackCmd {
    /// Returns `true` when all three impulse components are finite.
    #[must_use]
    pub fn is_finite(self) -> bool {
        self.impulse_x.is_finite() && self.impulse_y.is_finite() && self.impulse_z.is_finite()
    }

    /// Returns the impulse vector as `[x, y, z]`.
    #[must_use]
    pub const fn impulse(self) -> [f32; 3] {
        [self.impulse_x, self.impulse_y, self.impulse_z]
    }
}

/// Request to swap an entity's active kinematic movement profile (for example human or spirit form).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SetMovementProfileCmd {
    pub target: NetId,
    pub config: MovementConfig,
}

/// Typed cross-feature mutations accepted by movement simulation systems.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum MovementCommand {
    SetSpeedMultiplier(SetSpeedMultiplierCmd),
    Knockback(KnockbackCmd),
    SetMovementProfile(SetMovementProfileCmd),
}

impl MovementCommand {
    /// Constructs a `SetMovementProfile` command for `target`.
    #[must_use]
    pub const fn set_profile(target: NetId, config: MovementConfig) -> Self {
        Self::SetMovementProfile(SetMovementProfileCmd { target, config })
    }

    /// Constructs a `SetSpeedMultiplier` command for `target`.
    #[must_use]
    pub const fn set_speed(target: NetId, multiplier: f32) -> Self {
        Self::SetSpeedMultiplier(SetSpeedMultiplierCmd { target, multiplier })
    }

    /// Constructs a `Knockback` velocity impulse command for `target`.
    #[must_use]
    pub const fn knockback(target: NetId, impulse: [f32; 3]) -> Self {
        Self::Knockback(KnockbackCmd {
            target,
            impulse_x: impulse[0],
            impulse_y: impulse[1],
            impulse_z: impulse[2],
        })
    }

    /// Returns the target entity's `NetId` for deterministic routing and sorting.
    #[must_use]
    pub const fn target(self) -> NetId {
        match self {
            Self::SetSpeedMultiplier(cmd) => cmd.target,
            Self::Knockback(cmd) => cmd.target,
            Self::SetMovementProfile(cmd) => cmd.target,
        }
    }
}

/// FIFO queue resource buffering cross-feature movement commands until the movement phase drains them.
#[derive(Resource, Debug, Clone, PartialEq, Default)]
pub struct MovementCommandQueue {
    commands: Vec<MovementCommand>,
}

impl MovementCommandQueue {
    /// Enqueues a movement command for processing on the next movement tick.
    pub fn push(&mut self, command: MovementCommand) {
        self.commands.push(command);
    }

    /// Drains all queued commands in FIFO order.
    pub fn drain_all(&mut self) -> Drain<'_, MovementCommand> {
        self.commands.drain(..)
    }

    /// Returns the number of queued commands.
    #[must_use]
    pub fn len(&self) -> usize {
        self.commands.len()
    }

    /// Returns `true` when no commands are queued.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.commands.is_empty()
    }
}
