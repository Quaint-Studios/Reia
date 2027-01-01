//! Typed error definitions for deterministic movement validation and stepping.

use thiserror::Error;

/// Failure modes for movement input validation, configuration checks, and stepping.
#[derive(Error, Debug, Clone, Copy, PartialEq, Eq)]
pub enum MovementError {
    #[error("movement input or state contains non-finite values")]
    NonFiniteInput,
    #[error("simulation delta time must be finite and strictly positive")]
    InvalidDeltaTime,
    #[error("movement configuration contains invalid or non-finite parameters")]
    InvalidConfig,
    #[error("knockback impulse contains non-finite values")]
    NonFiniteKnockback,
    #[error("speed multiplier must be finite")]
    InvalidSpeedMultiplier,
    #[error("actor is blocked from executing movement")]
    ActorBlocked,
    #[error("input tick is stale relative to last processed tick")]
    StaleInputTick,
    #[error("movement velocity exceeds allowed speed limit")]
    SpeedLimitExceeded,
}
