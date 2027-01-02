//! Shared movement components, typed cross-feature commands, errors, and deterministic math.

pub mod commands;
pub mod components;
pub mod errors;
pub mod math;
pub mod slide;

pub use commands::{
    KnockbackCmd, MovementCommand, MovementCommandQueue, SetMovementProfileCmd,
    SetSpeedMultiplierCmd,
};
pub use components::{
    JumpState, MoveIntent, MovementConfig, PredictionRing, PredictionSample, SpeedModifiers,
    VelocityState,
};
pub use errors::MovementError;
pub use math::{
    MovementStepOutput, apply_knockback, clamp_raw_input, project_camera_relative_xz,
    shortest_angle_delta, step_facing_yaw, step_kinematic_movement, wrap_angle_radians,
};
pub use slide::{KinematicCollider, SlideConfig, SlideOutput, SweepHit, solve_kinematic_slide};
