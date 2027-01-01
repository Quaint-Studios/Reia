//! Pure deterministic kinematic movement math shared identically by client prediction and server authority.

use std::f32::consts::{PI, TAU};

use crate::ecs::core::WorldPos;
use crate::ecs::features::movement::shared::components::{
    JumpState, MoveIntent, MovementConfig, SpeedModifiers, VelocityState,
};
use crate::ecs::features::movement::shared::errors::MovementError;

const DIR_EPSILON: f32 = 1e-6;
const DIR_EPSILON_SQ: f32 = DIR_EPSILON * DIR_EPSILON;

/// Deterministic output of a single kinematic movement step.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MovementStepOutput {
    pub next_pos: WorldPos,
    pub next_vel: VelocityState,
    pub next_jump: JumpState,
    pub jumped: bool,
}

/// Validates finite raw 2D input axes and clamps vector magnitude to `<= 1.0`.
pub fn clamp_raw_input(raw_x: f32, raw_y: f32) -> Result<[f32; 2], MovementError> {
    if !raw_x.is_finite() || !raw_y.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }
    let len_sq = raw_x * raw_x + raw_y * raw_y;
    if len_sq <= 1.0 {
        Ok([raw_x, raw_y])
    } else if len_sq.is_finite() {
        let len = len_sq.sqrt();
        Ok([raw_x / len, raw_y / len])
    } else {
        let x = f64::from(raw_x);
        let y = f64::from(raw_y);
        let len = (x * x + y * y).sqrt();
        Ok([(x / len) as f32, (y / len) as f32])
    }
}

/// Projects camera-space `(raw_x, raw_y)` onto a unit XZ world direction under Godot's `-Z` forward basis.
pub fn project_camera_relative_xz(
    raw_x: f32,
    raw_y: f32,
    camera_yaw: f32,
) -> Result<[f32; 3], MovementError> {
    if !camera_yaw.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }
    let [clamped_x, clamped_y] = clamp_raw_input(raw_x, raw_y)?;

    let (sin_yaw, cos_yaw) = camera_yaw.sin_cos();
    let forward_x = -sin_yaw;
    let forward_z = -cos_yaw;
    let right_x = cos_yaw;
    let right_z = -sin_yaw;

    let forward_input = -clamped_y;
    let world_x = right_x * clamped_x + forward_x * forward_input;
    let world_z = right_z * clamped_x + forward_z * forward_input;

    let len_sq = world_x * world_x + world_z * world_z;
    if len_sq <= DIR_EPSILON_SQ {
        Ok([0.0, 0.0, 0.0])
    } else {
        let len = len_sq.sqrt();
        Ok([world_x / len, 0.0, world_z / len])
    }
}

/// Wraps an angle in radians cleanly into the half-open interval `(-PI, PI]`.
#[must_use]
pub fn wrap_angle_radians(angle: f32) -> f32 {
    if !angle.is_finite() {
        return 0.0;
    }
    if angle > -PI && angle <= PI {
        return if angle == 0.0 { 0.0 } else { angle };
    }
    let mut wrapped = angle.rem_euclid(TAU);
    if wrapped > PI {
        wrapped -= TAU;
    }
    if wrapped <= -PI {
        PI
    } else if wrapped == 0.0 {
        0.0
    } else {
        wrapped
    }
}

/// Computes the signed shortest angular delta in `(-PI, PI]` from `from` to `to`.
#[must_use]
pub fn shortest_angle_delta(from: f32, to: f32) -> f32 {
    if !from.is_finite() || !to.is_finite() {
        return 0.0;
    }
    wrap_angle_radians(wrap_angle_radians(to) - wrap_angle_radians(from))
}

/// Advances character facing yaw smoothly toward camera yaw (when strafe-locked) or movement heading.
#[must_use]
pub fn step_facing_yaw(
    current_yaw: f32,
    world_dir_xz: [f32; 2],
    camera_yaw: f32,
    strafe_locked: bool,
    turn_rate: f32,
    dt: f32,
) -> f32 {
    let current = wrap_angle_radians(current_yaw);
    if !turn_rate.is_finite() || turn_rate <= 0.0 || !dt.is_finite() || dt <= 0.0 {
        return current;
    }

    let target = if strafe_locked {
        if camera_yaw.is_finite() {
            Some(wrap_angle_radians(camera_yaw))
        } else {
            None
        }
    } else if world_dir_xz[0].is_finite() && world_dir_xz[1].is_finite() {
        let len_sq = world_dir_xz[0] * world_dir_xz[0] + world_dir_xz[1] * world_dir_xz[1];
        if len_sq > DIR_EPSILON_SQ {
            Some(wrap_angle_radians(
                (-world_dir_xz[0]).atan2(-world_dir_xz[1]),
            ))
        } else {
            None
        }
    } else {
        None
    };

    match target {
        Some(target_yaw) => {
            let alpha = (1.0 - (-turn_rate * dt).exp()).clamp(0.0, 1.0);
            let delta = shortest_angle_delta(current, target_yaw);
            wrap_angle_radians(current + delta * alpha)
        }
        None => current,
    }
}

/// Applies an instantaneous velocity impulse, detaching from the floor when vertical impulse is positive.
pub fn apply_knockback(vel: &mut VelocityState, impulse: [f32; 3]) -> Result<(), MovementError> {
    if !impulse[0].is_finite() || !impulse[1].is_finite() || !impulse[2].is_finite() {
        return Err(MovementError::NonFiniteKnockback);
    }
    if !vel.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }
    let next_vx = vel.vx + impulse[0];
    let next_vy = vel.vy + impulse[1];
    let next_vz = vel.vz + impulse[2];
    if !next_vx.is_finite() || !next_vy.is_finite() || !next_vz.is_finite() {
        return Err(MovementError::NonFiniteKnockback);
    }
    vel.vx = next_vx;
    vel.vy = next_vy;
    vel.vz = next_vz;
    if impulse[1] > 0.0 {
        vel.on_floor = false;
    }
    Ok(())
}

/// Advances kinematic position, velocity, facing yaw, and jump timers by one fixed timestep `dt`.
pub fn step_kinematic_movement(
    pos: WorldPos,
    vel: VelocityState,
    jump: JumpState,
    intent: MoveIntent,
    config: &MovementConfig,
    modifiers: SpeedModifiers,
    dt: f32,
) -> Result<MovementStepOutput, MovementError> {
    if !dt.is_finite() || dt <= 0.0 {
        return Err(MovementError::InvalidDeltaTime);
    }
    if !config.is_valid() {
        return Err(MovementError::InvalidConfig);
    }
    if !modifiers.multiplier.is_finite() {
        return Err(MovementError::InvalidSpeedMultiplier);
    }
    if !pos.is_finite() || !vel.is_finite() || !jump.is_finite() || !intent.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }

    let world_dir = project_camera_relative_xz(intent.raw_x, intent.raw_y, intent.camera_yaw)?;
    let raw_len_sq = intent.raw_x * intent.raw_x + intent.raw_y * intent.raw_y;
    let input_mag = if raw_len_sq >= 1.0 {
        1.0
    } else if raw_len_sq > DIR_EPSILON_SQ {
        raw_len_sq.sqrt()
    } else {
        0.0
    };
    let has_move_input = input_mag > 0.0
        && (world_dir[0] * world_dir[0] + world_dir[2] * world_dir[2]) > DIR_EPSILON_SQ;

    let effective_mod = modifiers.effective_multiplier();
    let sprint_mult = if intent.is_sprinting() {
        config.sprint_multiplier
    } else {
        1.0
    };
    let target_speed = config.base_speed * sprint_mult * effective_mod * input_mag;
    let max_sprint_speed = config.base_speed * config.sprint_multiplier * effective_mod;

    let mut next_vel = vel;
    if vel.on_floor {
        step_ground_horizontal(
            &mut next_vel,
            [world_dir[0], world_dir[2]],
            target_speed,
            has_move_input && target_speed > 0.0,
            config,
            dt,
        );
    } else if has_move_input && target_speed > 0.0 {
        step_air_horizontal(
            &mut next_vel,
            [world_dir[0], world_dir[2]],
            target_speed,
            max_sprint_speed,
            config,
            dt,
        );
    }

    let mut next_jump = jump;
    if vel.on_floor {
        next_jump.coyote_timer = config.coyote_time;
        next_jump.jump_consumed = false;
    } else {
        next_jump.coyote_timer = (next_jump.coyote_timer - dt).max(0.0);
    }

    if intent.jump_pressed() {
        next_jump.jump_buffer_timer = config.jump_buffer_time;
    } else {
        next_jump.jump_buffer_timer = (next_jump.jump_buffer_timer - dt).max(0.0);
    }

    let wants_jump = intent.jump_pressed() || next_jump.jump_buffer_timer > 0.0;
    let can_jump = vel.on_floor || (next_jump.coyote_timer > 0.0 && !next_jump.jump_consumed);
    let jumped = wants_jump && can_jump;

    if jumped {
        next_vel.vy = config.jump_velocity;
        next_vel.on_floor = false;
        next_jump.coyote_timer = 0.0;
        next_jump.jump_buffer_timer = 0.0;
        next_jump.jump_consumed = true;
    } else if next_vel.on_floor {
        if next_vel.vy < 0.0 {
            next_vel.vy = 0.0;
        }
    } else {
        next_vel.vy = (next_vel.vy - config.gravity * dt).max(-config.max_fall_speed);
    }

    let facing_dir = if has_move_input {
        [world_dir[0], world_dir[2]]
    } else {
        [0.0, 0.0]
    };
    next_vel.facing_yaw = step_facing_yaw(
        vel.facing_yaw,
        facing_dir,
        intent.camera_yaw,
        intent.strafe_locked(),
        config.turn_rate_rad_per_sec,
        dt,
    );

    let next_pos = WorldPos::new(
        pos.x + next_vel.vx * dt,
        pos.y + next_vel.vy * dt,
        pos.z + next_vel.vz * dt,
    );
    if !next_pos.is_finite() || !next_vel.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }

    Ok(MovementStepOutput {
        next_pos,
        next_vel,
        next_jump,
        jumped,
    })
}

fn step_ground_horizontal(
    vel: &mut VelocityState,
    world_dir_xz: [f32; 2],
    target_speed: f32,
    accelerating: bool,
    config: &MovementConfig,
    dt: f32,
) {
    let desired_vx = world_dir_xz[0] * target_speed;
    let desired_vz = world_dir_xz[1] * target_speed;
    let rate = if accelerating {
        config.ground_accel
    } else {
        config.ground_decel
    };

    let dx = desired_vx - vel.vx;
    let dz = desired_vz - vel.vz;
    let dist = (dx * dx + dz * dz).sqrt();
    let max_delta = rate * dt;

    if dist <= max_delta || dist <= DIR_EPSILON {
        vel.vx = desired_vx;
        vel.vz = desired_vz;
    } else {
        let step = max_delta / dist;
        vel.vx += dx * step;
        vel.vz += dz * step;
    }
}

fn step_air_horizontal(
    vel: &mut VelocityState,
    wish_dir_xz: [f32; 2],
    wish_air_speed: f32,
    max_sprint_speed: f32,
    config: &MovementConfig,
    dt: f32,
) {
    let initial_horiz_speed = vel.horizontal_speed();
    let [wish_x, wish_z] = wish_dir_xz;

    let current_proj = vel.vx * wish_x + vel.vz * wish_z;
    let add_speed = (wish_air_speed - current_proj).max(0.0);
    let strafe_delta = (config.air_strafe_accel * dt).min(add_speed);
    vel.vx += wish_x * strafe_delta;
    vel.vz += wish_z * strafe_delta;

    // At low horizontal speeds, proportionally trim off-axis drift so platforming adjustments stay responsive.
    if initial_horiz_speed < wish_air_speed {
        let steer_weight = (1.0 - initial_horiz_speed / wish_air_speed).clamp(0.0, 1.0);
        let proj = vel.vx * wish_x + vel.vz * wish_z;
        let lat_x = vel.vx - wish_x * proj;
        let lat_z = vel.vz - wish_z * proj;
        let lat_speed = (lat_x * lat_x + lat_z * lat_z).sqrt();
        if lat_speed > DIR_EPSILON {
            let trim = (config.air_accel * steer_weight * dt).min(lat_speed);
            let keep = (lat_speed - trim) / lat_speed;
            vel.vx = wish_x * proj + lat_x * keep;
            vel.vz = wish_z * proj + lat_z * keep;
        }
    }

    let speed_cap = initial_horiz_speed.max(max_sprint_speed * config.air_speed_cap_ratio);
    let new_horiz_speed = vel.horizontal_speed();
    if new_horiz_speed > speed_cap && new_horiz_speed > DIR_EPSILON {
        let scale = speed_cap / new_horiz_speed;
        vel.vx *= scale;
        vel.vz *= scale;
    }
}
