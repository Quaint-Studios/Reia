use std::f32::consts::{FRAC_1_SQRT_2, FRAC_PI_2, FRAC_PI_4, PI, TAU};

use bevy_ecs::world::World;

use reia_backend::ecs::core::{NetId, SimTime, WorldPos};
use reia_backend::ecs::features::movement::shared::{
    JumpState, KnockbackCmd, MoveIntent, MovementCommand, MovementCommandQueue, MovementConfig,
    MovementError, MovementStepOutput, PredictionRing, PredictionSample, SetMovementProfileCmd,
    SetSpeedMultiplierCmd, SpeedModifiers, VelocityState, apply_knockback, clamp_raw_input,
    project_camera_relative_xz, shortest_angle_delta, step_facing_yaw, step_kinematic_movement,
    wrap_angle_radians,
};

const DT: f32 = SimTime::DEFAULT_FIXED_DT;

fn assert_approx(actual: f32, expected: f32, eps: f32, label: &str) {
    assert!(
        (actual - expected).abs() <= eps,
        "{label}: expected {expected} +/- {eps}, got {actual}"
    );
}

fn make_intent(tick: u32, raw_x: f32, raw_y: f32, camera_yaw: f32, flags: u8) -> MoveIntent {
    MoveIntent {
        input_tick: tick,
        raw_x,
        raw_y,
        camera_yaw,
        flags,
    }
}

fn step_state(
    pos: &mut WorldPos,
    vel: &mut VelocityState,
    jump: &mut JumpState,
    intent: MoveIntent,
    cfg: &MovementConfig,
    mods: SpeedModifiers,
) -> MovementStepOutput {
    let out = step_kinematic_movement(*pos, *vel, *jump, intent, cfg, mods, DT)
        .expect("kinematic step should succeed");
    *pos = out.next_pos;
    *vel = out.next_vel;
    *jump = out.next_jump;
    out
}

#[test]
fn camera_relative_projection_handles_cardinals_diagonals_and_non_finite_inputs() {
    assert_eq!(clamp_raw_input(0.0, 0.0), Ok([0.0, 0.0]));
    assert_eq!(clamp_raw_input(0.3, -0.4), Ok([0.3, -0.4]));

    let diag = clamp_raw_input(1.0, -1.0).expect("finite diagonal input is valid");
    assert_approx(diag[0], FRAC_1_SQRT_2, 1e-6, "diag x");
    assert_approx(diag[1], -FRAC_1_SQRT_2, 1e-6, "diag y");

    let extreme = clamp_raw_input(f32::MAX, f32::MAX).expect("finite extreme input normalizes");
    assert_approx(extreme[0], FRAC_1_SQRT_2, 1e-5, "extreme x");
    assert_approx(extreme[1], FRAC_1_SQRT_2, 1e-5, "extreme y");

    for bad in [
        clamp_raw_input(f32::NAN, 0.0),
        clamp_raw_input(0.0, f32::INFINITY),
    ] {
        assert_eq!(bad, Err(MovementError::NonFiniteInput));
    }
    assert_eq!(
        project_camera_relative_xz(0.0, -1.0, f32::NEG_INFINITY),
        Err(MovementError::NonFiniteInput)
    );
    assert_eq!(
        project_camera_relative_xz(0.0, 0.0, 1.2),
        Ok([0.0, 0.0, 0.0])
    );

    // Table of (raw_x, raw_y, camera_yaw, expected_x, expected_z) under Godot -Z forward basis.
    let cases = [
        (0.0, -1.0, 0.0, 0.0, -1.0),
        (0.0, 1.0, 0.0, 0.0, 1.0),
        (1.0, 0.0, 0.0, 1.0, 0.0),
        (-1.0, 0.0, 0.0, -1.0, 0.0),
        (1.0, -1.0, 0.0, FRAC_1_SQRT_2, -FRAC_1_SQRT_2),
        (0.0, -1.0, FRAC_PI_2, -1.0, 0.0),
        (1.0, 0.0, FRAC_PI_2, 0.0, -1.0),
        (0.0, -1.0, PI, 0.0, 1.0),
        (0.0, -1.0, -FRAC_PI_2, 1.0, 0.0),
    ];
    for (rx, ry, yaw, ex, ez) in cases {
        let dir = project_camera_relative_xz(rx, ry, yaw).expect("valid projection");
        assert_approx(dir[0], ex, 1e-6, "projected x");
        assert_eq!(dir[1], 0.0);
        assert_approx(dir[2], ez, 1e-6, "projected z");
    }

    let fwd_45 = project_camera_relative_xz(0.0, -1.0, FRAC_PI_4).expect("yaw=pi/4 fwd");
    let right_45 = project_camera_relative_xz(1.0, 0.0, FRAC_PI_4).expect("yaw=pi/4 right");
    assert_approx(
        fwd_45[0] * right_45[0] + fwd_45[2] * right_45[2],
        0.0,
        1e-6,
        "yaw45 orthogonality",
    );
    assert_approx(
        (fwd_45[0] * fwd_45[0] + fwd_45[2] * fwd_45[2]).sqrt(),
        1.0,
        1e-6,
        "yaw45 unit length",
    );
}

#[test]
fn human_and_spirit_profiles_match_walk_sprint_decel_jump_apex_and_validation() {
    let human = MovementConfig::human_default();
    let spirit = MovementConfig::spirit_default();
    assert_eq!(MovementConfig::default(), human);
    assert!(human.is_valid());
    assert!(spirit.is_valid());

    for invalid in [
        MovementConfig {
            base_speed: 0.0,
            ..human
        },
        MovementConfig {
            sprint_multiplier: 0.9,
            ..human
        },
        MovementConfig {
            air_speed_cap_ratio: 0.99,
            ..human
        },
        MovementConfig {
            coyote_time: -0.01,
            ..human
        },
        MovementConfig {
            gravity: f32::INFINITY,
            ..human
        },
    ] {
        assert!(!invalid.is_valid());
    }

    let floor_vel = VelocityState {
        on_floor: true,
        ..VelocityState::ZERO
    };
    let mods = SpeedModifiers::default();
    assert_eq!(
        step_kinematic_movement(
            WorldPos::ZERO,
            floor_vel,
            JumpState::default(),
            MoveIntent::ZERO,
            &human,
            mods,
            0.0,
        ),
        Err(MovementError::InvalidDeltaTime)
    );
    assert_eq!(
        step_kinematic_movement(
            WorldPos::ZERO,
            floor_vel,
            JumpState::default(),
            MoveIntent::ZERO,
            &MovementConfig {
                jump_velocity: -1.0,
                ..human
            },
            mods,
            DT,
        ),
        Err(MovementError::InvalidConfig)
    );
    assert_eq!(
        step_kinematic_movement(
            WorldPos::new(f32::NAN, 0.0, 0.0),
            floor_vel,
            JumpState::default(),
            MoveIntent::ZERO,
            &human,
            mods,
            DT,
        ),
        Err(MovementError::NonFiniteInput)
    );
    assert_eq!(
        step_kinematic_movement(
            WorldPos::ZERO,
            floor_vel,
            JumpState::default(),
            MoveIntent::ZERO,
            &human,
            SpeedModifiers {
                multiplier: f32::NAN,
            },
            DT,
        ),
        Err(MovementError::InvalidSpeedMultiplier)
    );

    let run_ground_speed = |cfg: &MovementConfig, flags: u8| -> f32 {
        let (mut pos, mut vel, mut jump) = (WorldPos::ZERO, floor_vel, JumpState::default());
        for tick in 1..=30 {
            step_state(
                &mut pos,
                &mut vel,
                &mut jump,
                make_intent(tick, 0.0, -1.0, 0.0, flags),
                cfg,
                mods,
            );
        }
        vel.horizontal_speed()
    };

    assert_approx(run_ground_speed(&human, 0), 5.5, 1e-4, "human walk");
    assert_approx(
        run_ground_speed(&human, MoveIntent::FLAG_SPRINT),
        8.25,
        1e-4,
        "human sprint",
    );
    assert_approx(run_ground_speed(&spirit, 0), 6.5, 1e-4, "spirit walk");
    assert_approx(
        run_ground_speed(&spirit, MoveIntent::FLAG_SPRINT),
        10.000_25,
        1e-3,
        "spirit sprint",
    );

    // Releasing input decelerates cleanly to exact zero speed.
    let mut pos = WorldPos::ZERO;
    let mut vel = VelocityState {
        vz: -8.25,
        on_floor: true,
        ..VelocityState::ZERO
    };
    let mut jump = JumpState::default();
    for tick in 1..=20 {
        step_state(
            &mut pos,
            &mut vel,
            &mut jump,
            make_intent(tick, 0.0, 0.0, 0.0, 0),
            &human,
            mods,
        );
    }
    assert_eq!(vel.horizontal_speed(), 0.0);

    // Measure discrete jump apex and terminal fall clamp for Human vs Spirit.
    let measure_jump = |cfg: &MovementConfig| -> (f32, f32) {
        let (mut pos, mut vel, mut jump) = (WorldPos::ZERO, floor_vel, JumpState::default());
        let mut apex = 0.0f32;
        for tick in 1..=180 {
            let flags = if tick == 1 {
                MoveIntent::FLAG_JUMP_PRESSED
            } else {
                0
            };
            let out = step_state(
                &mut pos,
                &mut vel,
                &mut jump,
                make_intent(tick, 0.0, 0.0, 0.0, flags),
                cfg,
                mods,
            );
            if tick == 1 {
                assert!(out.jumped && !out.next_vel.on_floor);
                assert_eq!(out.next_vel.vy, cfg.jump_velocity);
            } else {
                assert!(!out.jumped);
            }
            apex = apex.max(pos.y);
        }
        (apex, vel.vy)
    };

    let (human_apex, human_fall_vy) = measure_jump(&human);
    let (spirit_apex, spirit_fall_vy) = measure_jump(&spirit);
    assert!(
        (1.45..=1.62).contains(&human_apex),
        "human apex ~1.50m, got {human_apex}"
    );
    assert!(
        (1.75..=1.92).contains(&spirit_apex),
        "spirit apex ~1.80m, got {spirit_apex}"
    );
    assert!(spirit_apex > human_apex + 0.25);
    assert_approx(human_fall_vy, -human.max_fall_speed, 1e-5, "human max fall");
    assert_approx(
        spirit_fall_vy,
        -spirit.max_fall_speed,
        1e-5,
        "spirit max fall",
    );
}

#[test]
fn deadlock_air_strafing_curves_preserves_momentum_and_enforces_speed_cap() {
    let cfg = MovementConfig::human_default();
    let mods = SpeedModifiers::default();
    let max_sprint = cfg.base_speed * cfg.sprint_multiplier;
    let hard_cap = max_sprint * cfg.air_speed_cap_ratio;
    let air_jump = JumpState {
        coyote_timer: 0.0,
        jump_buffer_timer: 0.0,
        jump_consumed: true,
    };

    // 120-tick continuous air-strafe curves trajectory while obeying anti-bunnyhop cap.
    let mut pos = WorldPos::ZERO;
    let mut vel = VelocityState {
        vy: cfg.jump_velocity,
        vz: -max_sprint,
        on_floor: false,
        ..VelocityState::ZERO
    };
    let mut jump = air_jump;
    let (mut yaw, mut peak_speed) = (0.0f32, 0.0f32);

    for tick in 1..=120 {
        yaw = wrap_angle_radians(yaw - 0.035);
        step_state(
            &mut pos,
            &mut vel,
            &mut jump,
            make_intent(tick, 1.0, 0.0, yaw, MoveIntent::FLAG_SPRINT),
            &cfg,
            mods,
        );
        let speed = vel.horizontal_speed();
        peak_speed = peak_speed.max(speed);
        assert!(
            speed <= hard_cap + 1e-4,
            "tick {tick}: speed {speed} exceeded cap {hard_cap}"
        );
    }
    assert!(peak_speed > max_sprint + 0.25);
    assert!(pos.x.abs() > 2.0);

    // Idle mid-air preserves horizontal momentum untouched.
    let coast_vel = VelocityState {
        vx: 3.0,
        vy: 2.0,
        vz: -6.0,
        facing_yaw: 0.0,
        on_floor: false,
    };
    let coast = step_kinematic_movement(
        WorldPos::ZERO,
        coast_vel,
        air_jump,
        MoveIntent::ZERO,
        &cfg,
        mods,
        DT,
    )
    .expect("idle air");
    assert_eq!((coast.next_vel.vx, coast.next_vel.vz), (3.0, -6.0));

    // Knockback launch preserves high momentum without truncation or runaway speed gain.
    let mut launch_pos = WorldPos::ZERO;
    let mut launch_vel = VelocityState {
        vx: 18.0,
        vy: 5.0,
        vz: 0.0,
        facing_yaw: 0.0,
        on_floor: false,
    };
    let mut launch_jump = air_jump;
    for tick in 1..=60 {
        step_state(
            &mut launch_pos,
            &mut launch_vel,
            &mut launch_jump,
            make_intent(tick, 0.0, -1.0, 0.0, MoveIntent::FLAG_SPRINT),
            &cfg,
            mods,
        );
        assert!(launch_vel.horizontal_speed() <= 18.0 + 1e-3);
    }
    assert!(launch_vel.horizontal_speed() > 17.5);
    assert!(launch_vel.vz < -1.0);

    // Low-speed air steering trims off-axis drift using air_accel.
    let slow_vel = VelocityState {
        vy: 1.0,
        vz: -2.0,
        on_floor: false,
        ..VelocityState::ZERO
    };
    let steer = step_kinematic_movement(
        WorldPos::ZERO,
        slow_vel,
        air_jump,
        make_intent(1, 1.0, 0.0, 0.0, 0),
        &cfg,
        mods,
        DT,
    )
    .expect("low-speed air steer");
    assert!(steer.next_vel.vx > 0.0 && steer.next_vel.vz.abs() < slow_vel.vz.abs());
}

#[test]
fn coyote_time_and_jump_buffer_respect_exact_window_boundaries() {
    let cfg = MovementConfig::human_default();
    let mods = SpeedModifiers::default();

    let run_coyote = |air_ticks: u32| -> MovementStepOutput {
        let mut pos = WorldPos::ZERO;
        let mut vel = VelocityState {
            on_floor: true,
            ..VelocityState::ZERO
        };
        let mut jump = JumpState::default();
        let mut last = step_state(&mut pos, &mut vel, &mut jump, MoveIntent::ZERO, &cfg, mods);
        vel.on_floor = false;
        for step in 1..=air_ticks {
            let flags = if step == air_ticks {
                MoveIntent::FLAG_JUMP_PRESSED
            } else {
                0
            };
            last = step_state(
                &mut pos,
                &mut vel,
                &mut jump,
                make_intent(step, 0.0, 0.0, 0.0, flags),
                &cfg,
                mods,
            );
        }
        last
    };

    // 7 ticks (0.1167s <= 0.12s) succeeds and blocks double-jump; 8 ticks (0.1333s) expires.
    let coyote_ok = run_coyote(7);
    assert!(coyote_ok.jumped && coyote_ok.next_jump.jump_consumed);
    assert_eq!(coyote_ok.next_vel.vy, cfg.jump_velocity);
    assert_eq!(coyote_ok.next_jump.coyote_timer, 0.0);

    let double_jump = step_kinematic_movement(
        coyote_ok.next_pos,
        coyote_ok.next_vel,
        coyote_ok.next_jump,
        make_intent(8, 0.0, 0.0, 0.0, MoveIntent::FLAG_JUMP_PRESSED),
        &cfg,
        mods,
        DT,
    )
    .expect("double jump check");
    assert!(!double_jump.jumped);
    assert!(!run_coyote(8).jumped);

    // Jump buffer: press in air, land after N ticks.
    let run_buffer = |ticks_to_land: u32| -> MovementStepOutput {
        let mut pos = WorldPos::new(0.0, 2.0, 0.0);
        let mut vel = VelocityState {
            vy: -4.0,
            on_floor: false,
            ..VelocityState::ZERO
        };
        let mut jump = JumpState {
            coyote_timer: 0.0,
            jump_buffer_timer: 0.0,
            jump_consumed: true,
        };
        let mut last = step_state(
            &mut pos,
            &mut vel,
            &mut jump,
            make_intent(1, 0.0, 0.0, 0.0, MoveIntent::FLAG_JUMP_PRESSED),
            &cfg,
            mods,
        );
        assert!(!last.jumped);
        for step in 1..=ticks_to_land {
            if step == ticks_to_land {
                vel.on_floor = true;
            }
            last = step_state(
                &mut pos,
                &mut vel,
                &mut jump,
                make_intent(1 + step, 0.0, 0.0, 0.0, 0),
                &cfg,
                mods,
            );
        }
        last
    };

    let buffered_ok = run_buffer(7);
    assert!(buffered_ok.jumped);
    assert_eq!(buffered_ok.next_vel.vy, cfg.jump_velocity);
    assert_eq!(buffered_ok.next_jump.jump_buffer_timer, 0.0);
    assert!(!run_buffer(8).jumped);

    // Zero coyote and jump-buffer timers still permit immediate grounded jumps.
    let zero_cfg = MovementConfig {
        coyote_time: 0.0,
        jump_buffer_time: 0.0,
        ..cfg
    };
    assert!(zero_cfg.is_valid());
    let immediate = step_kinematic_movement(
        WorldPos::ZERO,
        VelocityState {
            on_floor: true,
            ..VelocityState::ZERO
        },
        JumpState::default(),
        make_intent(1, 0.0, 0.0, 0.0, MoveIntent::FLAG_JUMP_PRESSED),
        &zero_cfg,
        mods,
        DT,
    )
    .expect("zero-timer jump");
    assert!(immediate.jumped);
}

#[test]
fn facing_yaw_wraps_seam_holds_idle_and_honors_strafe_lock() {
    assert_eq!(wrap_angle_radians(0.0), 0.0);
    assert_eq!(wrap_angle_radians(-0.0), 0.0);
    assert_eq!(wrap_angle_radians(PI), PI);
    assert_eq!(wrap_angle_radians(-PI), PI);
    assert_approx(wrap_angle_radians(TAU), 0.0, 1e-6, "wrap TAU");
    assert_approx(wrap_angle_radians(-TAU), 0.0, 1e-6, "wrap -TAU");
    for multiple in [3.0 * PI, -3.0 * PI] {
        let wrapped = wrap_angle_radians(multiple);
        assert!(
            wrapped > -PI && wrapped <= PI,
            "wrapped angle {wrapped} must lie in (-PI, PI]"
        );
        assert_approx(
            shortest_angle_delta(wrapped, PI),
            0.0,
            1e-5,
            "wrap odd PI multiple",
        );
    }
    assert_eq!(wrap_angle_radians(f32::NAN), 0.0);
    assert_eq!(wrap_angle_radians(f32::INFINITY), 0.0);

    let pos_seam = shortest_angle_delta(3.0, -3.0);
    let neg_seam = shortest_angle_delta(-3.0, 3.0);
    assert!(pos_seam > 0.0 && pos_seam < 0.3);
    assert!(neg_seam < 0.0 && neg_seam > -0.3);

    // Idle holds current facing yaw unchanged.
    assert_approx(
        step_facing_yaw(1.25, [0.0, 0.0], -0.5, false, 14.0, DT),
        1.25,
        1e-6,
        "idle hold",
    );

    // Moving straight forward aligns facing_yaw with camera_yaw across the +PI/-PI seam.
    let target_yaw = -2.9f32;
    let fwd = project_camera_relative_xz(0.0, -1.0, target_yaw).expect("forward dir");
    let mut yaw = 2.9f32;
    let first = step_facing_yaw(yaw, [fwd[0], fwd[2]], target_yaw, false, 14.0, DT);
    assert!(shortest_angle_delta(yaw, first) > 0.0);
    yaw = first;
    for _ in 0..60 {
        yaw = step_facing_yaw(yaw, [fwd[0], fwd[2]], target_yaw, false, 14.0, DT);
    }
    assert_approx(
        shortest_angle_delta(yaw, target_yaw),
        0.0,
        1e-4,
        "seam align",
    );

    // FLAG_STRAFE_LOCK turns facing toward camera_yaw even while strafing sideways.
    let cam_yaw = 0.8f32;
    let mut strafe_yaw = -1.2f32;
    let right = project_camera_relative_xz(1.0, 0.0, cam_yaw).expect("right dir");
    for _ in 0..60 {
        strafe_yaw = step_facing_yaw(strafe_yaw, [right[0], right[2]], cam_yaw, true, 14.0, DT);
    }
    assert_approx(
        shortest_angle_delta(strafe_yaw, cam_yaw),
        0.0,
        1e-4,
        "strafe lock",
    );
}

#[test]
fn speed_modifiers_knockback_and_command_queue_enforce_bounds() {
    assert_eq!(
        SpeedModifiers::try_new(f32::NAN),
        Err(MovementError::InvalidSpeedMultiplier)
    );
    assert_eq!(
        SpeedModifiers::try_new(f32::INFINITY),
        Err(MovementError::InvalidSpeedMultiplier)
    );
    assert_eq!(
        SpeedModifiers::try_new(-2.0).expect("clamp min").multiplier,
        SpeedModifiers::MIN_MULTIPLIER
    );
    assert_eq!(
        SpeedModifiers::try_new(4.0).expect("clamp max").multiplier,
        SpeedModifiers::MAX_MULTIPLIER
    );
    assert_eq!(SpeedModifiers::clamped(f32::NAN).multiplier, 1.0);
    assert_eq!(SpeedModifiers::clamped(9.0).multiplier, 2.5);
    assert_eq!(SpeedModifiers::clamped(-1.0).multiplier, 0.0);
    assert_eq!(
        SpeedModifiers {
            multiplier: f32::NAN,
        }
        .effective_multiplier(),
        1.0
    );
    assert_eq!(
        SpeedModifiers { multiplier: 5.0 }.effective_multiplier(),
        2.5
    );

    let mut vel = VelocityState {
        vx: 1.0,
        vy: 0.0,
        vz: -2.0,
        facing_yaw: 0.5,
        on_floor: true,
    };
    assert_eq!(
        apply_knockback(&mut vel, [f32::NAN, 3.0, 0.0]),
        Err(MovementError::NonFiniteKnockback)
    );
    assert_eq!(vel.vx, 1.0);
    assert!(vel.on_floor);

    apply_knockback(&mut vel, [4.0, 0.0, -1.0]).expect("horizontal kb");
    assert_eq!((vel.vx, vel.vz, vel.on_floor), (5.0, -3.0, true));

    apply_knockback(&mut vel, [0.0, 6.0, 0.0]).expect("upward kb");
    assert_eq!((vel.vy, vel.on_floor), (6.0, false));

    let id_a = NetId::new(10).expect("non-zero");
    let id_b = NetId::new(20).expect("non-zero");
    assert!(
        !KnockbackCmd {
            target: id_a,
            impulse_x: 1.0,
            impulse_y: f32::INFINITY,
            impulse_z: 0.0,
        }
        .is_finite()
    );

    let cmds = [
        MovementCommand::SetSpeedMultiplier(SetSpeedMultiplierCmd {
            target: id_a,
            multiplier: 1.25,
        }),
        MovementCommand::Knockback(KnockbackCmd {
            target: id_b,
            impulse_x: 3.0,
            impulse_y: 4.0,
            impulse_z: -2.0,
        }),
        MovementCommand::SetMovementProfile(SetMovementProfileCmd {
            target: id_a,
            config: MovementConfig::spirit_default(),
        }),
    ];

    let mut world = World::new();
    world.init_resource::<MovementCommandQueue>();
    let mut queue = world.resource_mut::<MovementCommandQueue>();
    assert!(queue.is_empty());
    for cmd in cmds {
        queue.push(cmd);
    }
    assert_eq!(queue.len(), 3);
    assert_eq!(queue.drain_all().collect::<Vec<_>>(), cmds);
    assert!(queue.is_empty());
}

#[test]
fn prediction_ring_handles_capacity_eviction_discard_replay_and_u32_wrap() {
    let sample = |tick: u32| PredictionSample {
        tick,
        intent: make_intent(tick, 0.0, -1.0, 0.0, 0),
        pos: WorldPos::new(0.0, 0.0, -(tick as f32)),
        vel: VelocityState::ZERO,
        jump: JumpState::default(),
    };

    let mut ring = PredictionRing::default();
    assert!(ring.is_empty());
    for tick in 1..=150 {
        ring.push(sample(tick));
    }
    assert_eq!(ring.len(), PredictionRing::DEFAULT_CAPACITY);
    assert!(ring.get(22).is_none());
    assert_eq!(ring.get(23).expect("oldest retained").tick, 23);
    assert_eq!(ring.get(150).expect("newest retained").tick, 150);
    assert_eq!(
        ring.iter_after(147).map(|s| s.tick).collect::<Vec<_>>(),
        vec![148, 149, 150]
    );
    assert_eq!(ring.discard_up_to(147), 125);
    assert_eq!(ring.len(), 3);
    ring.clear();
    assert!(ring.is_empty());

    let mut wrap_ring = PredictionRing::with_capacity(8);
    for tick in [u32::MAX - 2, u32::MAX - 1, u32::MAX, 0, 1, 2] {
        wrap_ring.push(sample(tick));
    }
    assert_eq!(wrap_ring.get(u32::MAX).expect("max tick").tick, u32::MAX);
    assert_eq!(
        wrap_ring
            .iter_after(u32::MAX)
            .map(|s| s.tick)
            .collect::<Vec<_>>(),
        vec![0, 1, 2]
    );
    wrap_ring.discard_up_to(u32::MAX);
    assert_eq!(
        wrap_ring
            .iter_after(u32::MAX)
            .map(|s| s.tick)
            .collect::<Vec<_>>(),
        vec![0, 1, 2]
    );

    let mut zero_ring = PredictionRing::with_capacity(0);
    zero_ring.push(sample(1));
    assert!(zero_ring.is_empty());
}

#[test]
fn multi_tick_240_step_parity_is_bit_exact_including_prediction_ring_replay() {
    type TickDigest = (u32, [u32; 3], [u32; 4], bool, [u32; 2], bool, bool);

    let digest_of = |tick: u32, out: &MovementStepOutput| -> TickDigest {
        (
            tick,
            [
                out.next_pos.x.to_bits(),
                out.next_pos.y.to_bits(),
                out.next_pos.z.to_bits(),
            ],
            [
                out.next_vel.vx.to_bits(),
                out.next_vel.vy.to_bits(),
                out.next_vel.vz.to_bits(),
                out.next_vel.facing_yaw.to_bits(),
            ],
            out.next_vel.on_floor,
            [
                out.next_jump.coyote_timer.to_bits(),
                out.next_jump.jump_buffer_timer.to_bits(),
            ],
            out.next_jump.jump_consumed,
            out.jumped,
        )
    };

    let build_intent = |tick: u32| -> MoveIntent {
        let yaw = wrap_angle_radians((tick as f32) * 0.045 - 2.4);
        match tick {
            1..=40 => make_intent(tick, 0.0, -1.0, yaw, 0),
            41..=80 => make_intent(
                tick,
                1.0,
                -1.0,
                yaw,
                MoveIntent::FLAG_SPRINT
                    | if tick == 45 {
                        MoveIntent::FLAG_JUMP_PRESSED
                    } else {
                        0
                    },
            ),
            81..=140 => make_intent(
                tick,
                -1.0,
                0.0,
                yaw,
                MoveIntent::FLAG_SPRINT
                    | MoveIntent::FLAG_STRAFE_LOCK
                    | if tick == 100 {
                        MoveIntent::FLAG_JUMP_PRESSED
                    } else {
                        0
                    },
            ),
            141..=200 => make_intent(
                tick,
                0.5,
                0.5,
                yaw,
                if tick == 165 {
                    MoveIntent::FLAG_JUMP_PRESSED
                } else {
                    0
                },
            ),
            _ => make_intent(tick, 0.0, 0.0, yaw, 0),
        }
    };

    let step_with_floor = |pos: &mut WorldPos,
                           vel: &mut VelocityState,
                           jump: &mut JumpState,
                           intent: MoveIntent,
                           cfg: &MovementConfig,
                           mods: SpeedModifiers|
     -> MovementStepOutput {
        let mut out = step_kinematic_movement(*pos, *vel, *jump, intent, cfg, mods, DT)
            .expect("deterministic tick");
        if out.next_pos.y <= 0.0 && out.next_vel.vy <= 0.0 {
            out.next_pos.y = 0.0;
            out.next_vel.vy = 0.0;
            out.next_vel.on_floor = true;
        }
        *pos = out.next_pos;
        *vel = out.next_vel;
        *jump = out.next_jump;
        out
    };

    let run_sim = || -> (Vec<TickDigest>, PredictionRing) {
        let cfg = MovementConfig::spirit_default();
        let mut pos = WorldPos::new(1.5, 0.0, -2.0);
        let mut vel = VelocityState {
            on_floor: true,
            ..VelocityState::ZERO
        };
        let mut jump = JumpState::default();
        let mut mods = SpeedModifiers::default();
        let mut ring = PredictionRing::with_capacity(256);
        let mut trace = Vec::with_capacity(240);

        for tick in 1..=240u32 {
            if tick == 90 {
                mods = SpeedModifiers::try_new(1.35).expect("valid buff");
            }
            if tick == 150 {
                apply_knockback(&mut vel, [5.0, 4.5, -3.0]).expect("valid knockback");
            }
            let intent = build_intent(tick);
            let out = step_with_floor(&mut pos, &mut vel, &mut jump, intent, &cfg, mods);
            ring.push(PredictionSample {
                tick,
                intent,
                pos,
                vel,
                jump,
            });
            trace.push(digest_of(tick, &out));
        }
        (trace, ring)
    };

    let (client_trace, mut client_ring) = run_sim();
    let (server_trace, _) = run_sim();
    assert_eq!(client_trace.len(), 240);
    assert_eq!(client_trace, server_trace);

    // Replay ticks 121..=240 from ack_tick = 120 via PredictionRing::iter_after().
    let cfg = MovementConfig::spirit_default();
    let ack = *client_ring.get(120).expect("ack tick 120 must exist");
    let (mut pos, mut vel, mut jump) = (ack.pos, ack.vel, ack.jump);
    let mods = SpeedModifiers::try_new(1.35).expect("active buff at tick 120");
    let mut replay_trace = Vec::with_capacity(120);

    for sample in client_ring.iter_after(120) {
        if sample.tick == 150 {
            apply_knockback(&mut vel, [5.0, 4.5, -3.0]).expect("valid knockback");
        }
        let out = step_with_floor(&mut pos, &mut vel, &mut jump, sample.intent, &cfg, mods);
        replay_trace.push(digest_of(sample.tick, &out));
    }

    assert_eq!(replay_trace, server_trace[120..]);
    assert_eq!(client_ring.discard_up_to(120), 120);
    assert_eq!(client_ring.len(), 120);
}
