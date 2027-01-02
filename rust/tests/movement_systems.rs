use std::f32::consts::{FRAC_1_SQRT_2, PI};

use bevy_ecs::component::Component;
use bevy_ecs::entity::Entity;

use reia_backend::ecs::core::{
    Dead, DirtySync, NetId, SimKernel, SimMode, SimTime, Stunned, WorldPos,
};
use reia_backend::ecs::features::movement::client::{
    AuthoritativeCorrection, ClientCorrectionInbox, ClientReconciliationStats, DEADBAND_METERS,
    HARD_SNAP_METERS, LocalPredicted, MovementSnapshotBatch, PredictedEntityState,
    ReconciliationOffset, ReconciliationOutcome, reconcile_local_prediction,
};
use reia_backend::ecs::features::movement::lifecycle::{
    build_movement_kernel, enqueue_client_correction, route_move_intent, spawn_movement_actor,
};
use reia_backend::ecs::features::movement::server::{
    AuthoritativeIntentInbox, MovementRejection, MovementRejectionLog, ServerTickCursor,
    validate_move_intent,
};
use reia_backend::ecs::features::movement::shared::{
    JumpState, KinematicCollider, KnockbackCmd, MoveIntent, MovementCommand, MovementCommandQueue,
    MovementConfig, MovementError, PredictionRing, PredictionSample, SetMovementProfileCmd,
    SetSpeedMultiplierCmd, SlideConfig, SlideOutput, SpeedModifiers, SweepHit, VelocityState,
    solve_kinematic_slide, step_kinematic_movement,
};
use reia_backend::ecs::features::movement::{
    SlideBodyInput, WorldSlideAdapter, WorldSlideAdapterSlot, register_movement_systems,
};

const DT: f32 = SimTime::DEFAULT_FIXED_DT;

fn id(raw: u64) -> NetId {
    NetId::new(raw).expect("test NetId must be non-zero")
}

fn intent(tick: u32, raw_x: f32, raw_y: f32, camera_yaw: f32, flags: u8) -> MoveIntent {
    MoveIntent {
        input_tick: tick,
        raw_x,
        raw_y,
        camera_yaw,
        flags,
    }
}

fn floor_vel() -> VelocityState {
    VelocityState {
        on_floor: true,
        ..VelocityState::ZERO
    }
}

fn get<T: Component + Copy>(kernel: &SimKernel, entity: Entity) -> T {
    *kernel.world().get::<T>(entity).expect("component present")
}

fn set_intent(kernel: &mut SimKernel, entity: Entity, next: MoveIntent) {
    *kernel
        .world_mut()
        .get_mut::<MoveIntent>(entity)
        .expect("intent") = next;
}

fn push_intent(kernel: &mut SimKernel, net_id: NetId, next: MoveIntent) {
    kernel
        .world_mut()
        .resource_mut::<AuthoritativeIntentInbox>()
        .push(net_id, next);
}

fn push_correction(kernel: &mut SimKernel, correction: AuthoritativeCorrection) {
    kernel
        .world_mut()
        .resource_mut::<ClientCorrectionInbox>()
        .push(correction);
}

fn pos_bits(p: WorldPos) -> [u32; 3] {
    [p.x.to_bits(), p.y.to_bits(), p.z.to_bits()]
}

fn vel_bits(v: VelocityState) -> ([u32; 4], bool) {
    (
        [
            v.vx.to_bits(),
            v.vy.to_bits(),
            v.vz.to_bits(),
            v.facing_yaw.to_bits(),
        ],
        v.on_floor,
    )
}

fn make_kernel(mode: SimMode, seed: u64) -> SimKernel {
    let mut kernel = SimKernel::new(mode, seed);
    register_movement_systems(&mut kernel);
    kernel
}

fn spawn_server_actor(kernel: &mut SimKernel, net_id: NetId, pos: WorldPos) -> Entity {
    kernel
        .world_mut()
        .spawn((
            net_id,
            pos,
            floor_vel(),
            JumpState::default(),
            MoveIntent::ZERO,
            MovementConfig::human_default(),
            SpeedModifiers::default(),
            ServerTickCursor::default(),
            DirtySync::empty(),
        ))
        .id()
}

fn spawn_local_actor(kernel: &mut SimKernel, net_id: NetId, pos: WorldPos) -> Entity {
    kernel
        .world_mut()
        .spawn((
            net_id,
            pos,
            floor_vel(),
            JumpState::default(),
            MoveIntent::ZERO,
            MovementConfig::human_default(),
            SpeedModifiers::default(),
            PredictionRing::default(),
            ReconciliationOffset::default(),
            DirtySync::empty(),
            LocalPredicted,
        ))
        .id()
}

fn assert_approx(actual: f32, expected: f32, eps: f32, label: &str) {
    assert!(
        (actual - expected).abs() <= eps,
        "{label}: expected {expected} +/- {eps}, got {actual}"
    );
}

#[test]
fn all_four_sim_modes_initialize_without_ambiguities_and_avoid_double_stepping() {
    for mode in [
        SimMode::Standalone,
        SimMode::OnlineClient,
        SimMode::DedicatedServer,
        SimMode::ListenHost,
    ] {
        let mut kernel = make_kernel(mode, 42);
        kernel
            .initialize()
            .unwrap_or_else(|err| panic!("mode {mode:?} failed ambiguity check: {err:?}"));
        assert_eq!(kernel.step().expect("first tick must succeed"), 1);
    }

    let single_intent = intent(1, 0.0, -1.0, 0.0, MoveIntent::FLAG_SPRINT);
    let expected = step_kinematic_movement(
        WorldPos::ZERO,
        floor_vel(),
        JumpState::default(),
        single_intent,
        &MovementConfig::human_default(),
        SpeedModifiers::default(),
        DT,
    )
    .expect("reference step");

    // Standalone and ListenHost must step a LocalPredicted actor exactly once per tick.
    for mode in [SimMode::Standalone, SimMode::ListenHost] {
        let mut kernel = make_kernel(mode, 7);
        let entity = spawn_local_actor(&mut kernel, id(1), WorldPos::ZERO);
        set_intent(&mut kernel, entity, single_intent);
        kernel.step().expect("authoritative local step");
        assert_eq!(
            pos_bits(get::<WorldPos>(&kernel, entity)),
            pos_bits(expected.next_pos)
        );
        assert_eq!(
            vel_bits(get::<VelocityState>(&kernel, entity)),
            vel_bits(expected.next_vel)
        );
    }

    // OnlineClient predicts LocalPredicted entities while leaving remote entities untouched.
    let mut client = make_kernel(SimMode::OnlineClient, 9);
    let local = spawn_local_actor(&mut client, id(1), WorldPos::ZERO);
    let remote = client
        .world_mut()
        .spawn((
            id(2),
            WorldPos::new(5.0, 0.0, 0.0),
            floor_vel(),
            JumpState::default(),
            single_intent,
            MovementConfig::human_default(),
            SpeedModifiers::default(),
            DirtySync::empty(),
        ))
        .id();
    set_intent(&mut client, local, single_intent);
    client.step().expect("client tick");
    assert_eq!(
        pos_bits(get::<WorldPos>(&client, local)),
        pos_bits(expected.next_pos)
    );
    assert_eq!(
        get::<WorldPos>(&client, remote),
        WorldPos::new(5.0, 0.0, 0.0)
    );
}

#[test]
fn server_validation_rejects_bad_inputs_preserves_coalesced_jumps_and_stops_blocked_actors() {
    let cfg = MovementConfig::human_default();

    // Pure validator sanitization: diagonal clamp, yaw wrap, and flag bit masking.
    let clean = validate_move_intent(intent(1, 5.0, -5.0, 3.0 * PI, 0xFF), None, false, &cfg)
        .expect("valid raw intent");
    assert_approx(clean.raw_x, FRAC_1_SQRT_2, 1e-6, "clamped raw_x");
    assert_approx(clean.raw_y, -FRAC_1_SQRT_2, 1e-6, "clamped raw_y");
    assert!(clean.camera_yaw > -PI && clean.camera_yaw <= PI);
    assert_eq!(
        clean.flags,
        MoveIntent::FLAG_SPRINT | MoveIntent::FLAG_JUMP_PRESSED | MoveIntent::FLAG_STRAFE_LOCK
    );

    // RFC 1982 wraparound checks around u32::MAX -> 0 and config validation.
    let zero = intent(0, 0.0, 0.0, 0.0, 0);
    let max_t = intent(u32::MAX, 0.0, 0.0, 0.0, 0);
    assert!(validate_move_intent(zero, Some(u32::MAX), false, &cfg).is_ok());
    assert_eq!(
        validate_move_intent(max_t, Some(u32::MAX), false, &cfg),
        Err(MovementError::StaleInputTick)
    );
    assert_eq!(
        validate_move_intent(max_t, Some(0), false, &cfg),
        Err(MovementError::StaleInputTick)
    );
    assert_eq!(
        validate_move_intent(
            zero,
            None,
            false,
            &MovementConfig {
                base_speed: 0.0,
                ..cfg
            }
        ),
        Err(MovementError::InvalidConfig)
    );

    // DedicatedServer pipeline validation, rejection logging, and safe deceleration.
    let mut server = make_kernel(SimMode::DedicatedServer, 100);
    let alive = spawn_server_actor(&mut server, id(10), WorldPos::ZERO);
    let stunned = spawn_server_actor(&mut server, id(20), WorldPos::new(2.0, 0.0, 0.0));
    let dead = spawn_server_actor(&mut server, id(30), WorldPos::new(4.0, 0.0, 0.0));

    server
        .world_mut()
        .get_mut::<VelocityState>(stunned)
        .expect("vel")
        .vz = -5.5;
    server.world_mut().entity_mut(stunned).insert(Stunned);
    server
        .world_mut()
        .get_mut::<VelocityState>(dead)
        .expect("vel")
        .vz = -5.5;
    server.world_mut().entity_mut(dead).insert(Dead);

    push_intent(
        &mut server,
        id(30),
        intent(1, 0.0, -1.0, 0.0, MoveIntent::FLAG_SPRINT),
    );
    push_intent(
        &mut server,
        id(20),
        intent(1, 0.0, -1.0, 0.0, MoveIntent::FLAG_SPRINT),
    );
    push_intent(&mut server, id(10), intent(u32::MAX, 0.0, -1.0, 0.0, 0));
    push_intent(&mut server, id(10), intent(u32::MAX, 0.0, -1.0, 0.0, 0));
    push_intent(&mut server, id(10), intent(0, 0.0, -1.0, 0.0, 0));
    push_intent(&mut server, id(10), intent(1, f32::NAN, 0.0, 0.0, 0));
    server.step().expect("server tick 1");

    let pairs: Vec<(NetId, MovementError)> = server
        .world()
        .resource::<MovementRejectionLog>()
        .entries()
        .iter()
        .map(|r| (r.net_id, r.error))
        .collect();
    assert_eq!(
        pairs,
        vec![
            (id(10), MovementError::StaleInputTick),
            (id(10), MovementError::NonFiniteInput),
            (id(20), MovementError::ActorBlocked),
            (id(30), MovementError::ActorBlocked),
        ]
    );
    assert_eq!(
        get::<ServerTickCursor>(&server, alive).last_processed_tick,
        Some(0)
    );
    assert_eq!(get::<MoveIntent>(&server, alive), MoveIntent::ZERO);

    let snap = server.world().resource::<MovementSnapshotBatch>();
    assert_eq!(snap.net_ids, vec![id(20).to_ffi(), id(30).to_ffi()]);
    assert_ne!(
        snap.state_flags[0] & MovementSnapshotBatch::STATE_STUNNED,
        0
    );
    assert_ne!(snap.state_flags[1] & MovementSnapshotBatch::STATE_DEAD, 0);
    for blocked in [stunned, dead] {
        let vz = get::<VelocityState>(&server, blocked).vz;
        assert!(
            vz > -5.5 && vz <= 0.0,
            "blocked actor must decelerate, got {vz}"
        );
    }
    for _ in 0..20 {
        server.step().expect("decel step");
    }
    assert_eq!(
        get::<VelocityState>(&server, stunned).horizontal_speed(),
        0.0
    );
    assert_eq!(get::<VelocityState>(&server, dead).horizontal_speed(), 0.0);

    // Coalesced same-tick valid intents [tick 10: jump=1, tick 11: jump=0] preserve jump edge.
    let mut jitter_srv = make_kernel(SimMode::DedicatedServer, 101);
    let jumper = spawn_server_actor(&mut jitter_srv, id(7), WorldPos::ZERO);
    push_intent(
        &mut jitter_srv,
        id(7),
        intent(10, 0.0, -1.0, 0.0, MoveIntent::FLAG_JUMP_PRESSED),
    );
    push_intent(&mut jitter_srv, id(7), intent(11, 0.0, -1.0, 0.0, 0));
    jitter_srv.step().expect("coalesced jump tick");
    let jumper_vel = get::<VelocityState>(&jitter_srv, jumper);
    assert!(!jumper_vel.on_floor);
    assert_approx(jumper_vel.vy, cfg.jump_velocity, 1e-5, "coalesced jump vy");
    assert_eq!(
        get::<ServerTickCursor>(&jitter_srv, jumper).last_processed_tick,
        Some(11)
    );
    assert!(!get::<MoveIntent>(&jitter_srv, jumper).jump_pressed());

    let mut bounded = MovementRejectionLog::with_max_entries(2);
    for tick in 1..=4 {
        bounded.push(MovementRejection {
            net_id: id(1),
            input_tick: tick,
            error: MovementError::StaleInputTick,
        });
    }
    assert_eq!(
        bounded
            .entries()
            .iter()
            .map(|e| e.input_tick)
            .collect::<Vec<_>>(),
        vec![3, 4]
    );
    bounded.clear();
    assert!(bounded.is_empty());
}

#[test]
fn cross_feature_commands_apply_before_step_and_upward_knockback_blocks_coyote_jump() {
    let mut server = make_kernel(SimMode::DedicatedServer, 55);
    let actor = spawn_server_actor(&mut server, id(5), WorldPos::ZERO);

    server.step().expect("prime coyote");
    let primed = get::<JumpState>(&server, actor);
    assert!(primed.coyote_timer > 0.0 && !primed.jump_consumed);

    {
        let mut queue = server.world_mut().resource_mut::<MovementCommandQueue>();
        queue.push(MovementCommand::SetSpeedMultiplier(SetSpeedMultiplierCmd {
            target: id(5),
            multiplier: 1.5,
        }));
        queue.push(MovementCommand::SetSpeedMultiplier(SetSpeedMultiplierCmd {
            target: id(5),
            multiplier: f32::NAN,
        }));
        queue.push(MovementCommand::SetMovementProfile(SetMovementProfileCmd {
            target: id(5),
            config: MovementConfig::spirit_default(),
        }));
        queue.push(MovementCommand::SetMovementProfile(SetMovementProfileCmd {
            target: id(5),
            config: MovementConfig {
                gravity: -1.0,
                ..MovementConfig::human_default()
            },
        }));
        queue.push(MovementCommand::Knockback(KnockbackCmd {
            target: id(5),
            impulse_x: 3.0,
            impulse_y: 4.0,
            impulse_z: 0.0,
        }));
        queue.push(MovementCommand::Knockback(KnockbackCmd {
            target: id(5),
            impulse_x: f32::INFINITY,
            impulse_y: 1.0,
            impulse_z: 0.0,
        }));
    }
    push_intent(
        &mut server,
        id(5),
        intent(1, 0.0, 0.0, 0.0, MoveIntent::FLAG_JUMP_PRESSED),
    );
    server.step().expect("command + step tick");

    let cfg = get::<MovementConfig>(&server, actor);
    let vel = get::<VelocityState>(&server, actor);
    let jump = get::<JumpState>(&server, actor);
    assert_eq!(cfg, MovementConfig::spirit_default());
    assert_approx(
        get::<SpeedModifiers>(&server, actor).multiplier,
        1.5,
        1e-6,
        "speed mult",
    );
    assert!(!vel.on_floor);
    assert_approx(
        vel.vy,
        4.0 - cfg.gravity * DT,
        1e-5,
        "upward knockback without coyote jump",
    );
    assert_approx(vel.vx, 3.0, 1e-5, "knockback vx");
    assert_eq!(jump.coyote_timer, 0.0);
    assert!(jump.jump_consumed);
    assert!(!get::<MoveIntent>(&server, actor).jump_pressed());

    let errs: Vec<MovementError> = server
        .world()
        .resource::<MovementRejectionLog>()
        .entries()
        .iter()
        .map(|entry| entry.error)
        .collect();
    assert_eq!(
        errs,
        vec![
            MovementError::InvalidSpeedMultiplier,
            MovementError::InvalidConfig,
            MovementError::NonFiniteKnockback,
        ]
    );
}

#[test]
fn client_prediction_and_tiered_reconciliation_cover_deadband_drift_hard_snap_and_missing_sample() {
    // Deadband (<= 0.15m) through OnlineClient system discards ring entries and stays clean.
    let mut db_client = make_kernel(SimMode::OnlineClient, 10);
    let db_actor = spawn_local_actor(&mut db_client, id(3), WorldPos::ZERO);
    set_intent(&mut db_client, db_actor, intent(1, 0.0, 0.0, 0.0, 0));
    db_client.step().expect("db prime");
    push_correction(
        &mut db_client,
        AuthoritativeCorrection {
            net_id: id(3),
            ack_tick: 1,
            server_pos: WorldPos::new(DEADBAND_METERS - 0.02, 0.0, 0.0),
            server_vel: floor_vel(),
            server_jump: JumpState::default(),
        },
    );
    db_client.step().expect("db reconcile");
    let db_stats = db_client.world().resource::<ClientReconciliationStats>();
    assert_eq!(db_stats.deadband_count, 1);
    assert_eq!(
        db_stats.last_outcome_for(id(3)),
        Some(ReconciliationOutcome::DeadbandIgnored)
    );
    assert!(
        db_client
            .world()
            .resource::<MovementSnapshotBatch>()
            .is_empty()
    );
    assert_eq!(get::<WorldPos>(&db_client, db_actor), WorldPos::ZERO);

    // Drift (0.15m < err <= 1.50m) blends visual position without hard snap and decays to zero.
    let mut drift_client = make_kernel(SimMode::OnlineClient, 12);
    let drift_actor = spawn_local_actor(&mut drift_client, id(2), WorldPos::ZERO);
    for tick in 1..=5u32 {
        set_intent(
            &mut drift_client,
            drift_actor,
            intent(tick, 0.0, -1.0, 0.0, 0),
        );
        drift_client.step().expect("drift prep");
    }
    let sample_3 = *drift_client
        .world()
        .get::<PredictionRing>(drift_actor)
        .expect("ring")
        .get(3)
        .expect("tick 3");
    let pre_drift_x = get::<WorldPos>(&drift_client, drift_actor).x;

    set_intent(&mut drift_client, drift_actor, intent(6, 0.0, 0.0, 0.0, 0));
    push_correction(
        &mut drift_client,
        AuthoritativeCorrection {
            net_id: id(2),
            ack_tick: 3,
            server_pos: WorldPos::new(sample_3.pos.x + 0.60, sample_3.pos.y, sample_3.pos.z),
            server_vel: sample_3.vel,
            server_jump: sample_3.jump,
        },
    );
    drift_client.step().expect("drift reconcile");
    assert_eq!(
        drift_client
            .world()
            .resource::<ClientReconciliationStats>()
            .drift_count,
        1
    );
    let drift_snap = drift_client.world().resource::<MovementSnapshotBatch>();
    assert_eq!(drift_snap.len(), 1);
    assert_eq!(
        drift_snap.state_flags[0] & MovementSnapshotBatch::STATE_HARD_SNAP,
        0
    );
    assert!(
        drift_snap.positions[0][0] > pre_drift_x + 0.05
            && drift_snap.positions[0][0] < pre_drift_x + 0.55
    );

    for tick in 7..=80u32 {
        set_intent(
            &mut drift_client,
            drift_actor,
            intent(tick, 0.0, 0.0, 0.0, 0),
        );
        drift_client.step().expect("decay step");
    }
    assert!(get::<ReconciliationOffset>(&drift_client, drift_actor).is_zero());
    assert!(
        drift_client
            .world()
            .resource::<MovementSnapshotBatch>()
            .is_empty()
    );

    // Hard snap + replay (> 1.50m) matches authoritative server bit-exact and emits STATE_HARD_SNAP once.
    let mut client = make_kernel(SimMode::OnlineClient, 11);
    let local = spawn_local_actor(&mut client, id(1), WorldPos::ZERO);
    let mut server = make_kernel(SimMode::DedicatedServer, 13);
    let auth = spawn_server_actor(&mut server, id(1), WorldPos::ZERO);

    let script = |tick: u32| {
        let flags = MoveIntent::FLAG_SPRINT
            | if tick == 8 {
                MoveIntent::FLAG_JUMP_PRESSED
            } else {
                0
            };
        intent(tick, 0.35, -1.0, (tick as f32) * 0.05, flags)
    };

    let mut snap_ack_6 = None;
    for tick in 1..=12u32 {
        if tick == 6 {
            server
                .world_mut()
                .resource_mut::<MovementCommandQueue>()
                .push(MovementCommand::Knockback(KnockbackCmd {
                    target: id(1),
                    impulse_x: 120.0,
                    impulse_y: 0.0,
                    impulse_z: 0.0,
                }));
        }
        let cmd = script(tick);
        set_intent(&mut client, local, cmd);
        push_intent(&mut server, id(1), cmd);
        client.step().expect("client step");
        server.step().expect("server step");
        if tick == 6 {
            snap_ack_6 = Some(AuthoritativeCorrection {
                net_id: id(1),
                ack_tick: 6,
                server_pos: get::<WorldPos>(&server, auth),
                server_vel: get::<VelocityState>(&server, auth),
                server_jump: get::<JumpState>(&server, auth),
            });
        }
    }

    let snap_correction = snap_ack_6.expect("tick 6 correction");
    let pred_6 = client
        .world()
        .get::<PredictionRing>(local)
        .expect("ring")
        .get(6)
        .expect("t6")
        .pos;
    assert!(snap_correction.server_pos.distance(pred_6) > HARD_SNAP_METERS);

    let (mut rp, mut rv, mut rj) = (
        get::<WorldPos>(&client, local),
        get::<VelocityState>(&client, local),
        get::<JumpState>(&client, local),
    );
    let mut ring_copy = client
        .world()
        .get::<PredictionRing>(local)
        .expect("ring")
        .clone();
    let mut off_copy = ReconciliationOffset::default();
    let outcome = reconcile_local_prediction(
        &mut PredictedEntityState {
            pos: &mut rp,
            vel: &mut rv,
            jump: &mut rj,
            ring: &mut ring_copy,
            offset: &mut off_copy,
        },
        snap_correction,
        &MovementConfig::human_default(),
        SpeedModifiers::default(),
        DT,
    )
    .expect("hard snap");
    assert_eq!(
        outcome,
        ReconciliationOutcome::HardSnappedAndReplayed { replayed_ticks: 6 }
    );
    assert!(off_copy.is_zero() && off_copy.hard_snapped);
    assert_eq!(pos_bits(rp), pos_bits(get::<WorldPos>(&server, auth)));
    assert_eq!(vel_bits(rv), vel_bits(get::<VelocityState>(&server, auth)));
    assert_eq!(rj, get::<JumpState>(&server, auth));

    set_intent(&mut client, local, script(13));
    push_correction(&mut client, snap_correction);
    client.step().expect("client tick 13");
    push_intent(&mut server, id(1), script(13));
    server.step().expect("server tick 13");

    assert_eq!(
        pos_bits(get::<WorldPos>(&client, local)),
        pos_bits(get::<WorldPos>(&server, auth))
    );
    assert_ne!(
        client
            .world()
            .resource::<MovementSnapshotBatch>()
            .state_flags[0]
            & MovementSnapshotBatch::STATE_HARD_SNAP,
        0
    );
    assert!(!get::<ReconciliationOffset>(&client, local).hard_snapped);

    set_intent(&mut client, local, script(14));
    client.step().expect("client tick 14");
    assert_eq!(
        client
            .world()
            .resource::<MovementSnapshotBatch>()
            .state_flags[0]
            & MovementSnapshotBatch::STATE_HARD_SNAP,
        0
    );

    // Non-finite server correction logs rejection without corrupting local state.
    push_correction(
        &mut client,
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 14,
            server_pos: WorldPos::new(f32::NAN, 0.0, 0.0),
            server_vel: floor_vel(),
            server_jump: JumpState::default(),
        },
    );
    set_intent(&mut client, local, intent(15, 0.0, 0.0, 0.0, 0));
    client.step().expect("bad correction tick");
    let c_rej = client.world().resource::<MovementRejectionLog>().entries();
    assert_eq!(c_rej.len(), 1);
    assert_eq!(c_rej[0].error, MovementError::NonFiniteInput);
    assert!(get::<WorldPos>(&client, local).is_finite());
    assert_eq!(
        client
            .world()
            .resource::<ClientReconciliationStats>()
            .hard_snap_count,
        1
    );

    // Missing sample hard-snaps and replays newer samples in ring.iter_after(ack_tick).
    let newer_intent = intent(1000, 0.0, -1.0, 0.0, 0);
    let mut missing_ring = PredictionRing::default();
    missing_ring.push(PredictionSample {
        tick: 1000,
        intent: newer_intent,
        pos: WorldPos::ZERO,
        vel: floor_vel(),
        jump: JumpState::default(),
    });
    let snap_origin = WorldPos::new(10.0, 2.0, -5.0);
    let expected = step_kinematic_movement(
        snap_origin,
        floor_vel(),
        JumpState::default(),
        newer_intent,
        &MovementConfig::human_default(),
        SpeedModifiers::default(),
        DT,
    )
    .expect("reference replay");
    let (mut mp, mut mv, mut mj) = (WorldPos::ZERO, floor_vel(), JumpState::default());
    let mut m_off = ReconciliationOffset {
        x: 0.4,
        ..Default::default()
    };
    let missing_out = reconcile_local_prediction(
        &mut PredictedEntityState {
            pos: &mut mp,
            vel: &mut mv,
            jump: &mut mj,
            ring: &mut missing_ring,
            offset: &mut m_off,
        },
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 999,
            server_pos: snap_origin,
            server_vel: floor_vel(),
            server_jump: JumpState::default(),
        },
        &MovementConfig::human_default(),
        SpeedModifiers::default(),
        DT,
    )
    .expect("missing sample");
    assert_eq!(
        missing_out,
        ReconciliationOutcome::NoMatchingSampleHardSnapped
    );
    assert_eq!(pos_bits(mp), pos_bits(expected.next_pos));
    assert!(m_off.is_zero() && m_off.hard_snapped);
}

#[test]
fn reconciliation_guards_stale_duplicate_out_of_order_acks_pending_snap_offsets_and_blocked_client()
{
    let mut client = make_kernel(SimMode::OnlineClient, 21);
    let actor = spawn_local_actor(&mut client, id(1), WorldPos::ZERO);
    for tick in 1..=10u32 {
        set_intent(&mut client, actor, intent(tick, 0.0, -1.0, 0.0, 0));
        client.step().expect("predict");
    }

    let sample_8 = *client
        .world()
        .get::<PredictionRing>(actor)
        .expect("ring")
        .get(8)
        .expect("t8");
    let sample_10 = *client
        .world()
        .get::<PredictionRing>(actor)
        .expect("ring")
        .get(10)
        .expect("t10");

    // Same-tick out-of-order [ack=10 (drift), ack=8 (older)] + NaN ack=12 collapses to newest valid ack=10.
    set_intent(&mut client, actor, intent(11, 0.0, 0.0, 0.0, 0));
    push_correction(
        &mut client,
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 12,
            server_pos: WorldPos::new(f32::NAN, 0.0, 0.0),
            server_vel: floor_vel(),
            server_jump: JumpState::default(),
        },
    );
    push_correction(
        &mut client,
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 10,
            server_pos: WorldPos::new(sample_10.pos.x + 0.50, sample_10.pos.y, sample_10.pos.z),
            server_vel: sample_10.vel,
            server_jump: sample_10.jump,
        },
    );
    push_correction(
        &mut client,
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 8,
            server_pos: sample_8.pos,
            server_vel: sample_8.vel,
            server_jump: sample_8.jump,
        },
    );
    client.step().expect("same-tick collapse");

    assert_eq!(client.world().resource::<MovementRejectionLog>().len(), 1);
    assert_eq!(
        client
            .world()
            .resource::<ClientReconciliationStats>()
            .drift_count,
        1
    );
    assert_eq!(
        client
            .world()
            .resource::<ClientReconciliationStats>()
            .hard_snap_count,
        0
    );
    assert_eq!(
        get::<ReconciliationOffset>(&client, actor).last_ack_tick,
        Some(10)
    );
    assert_eq!(
        client
            .world()
            .resource::<MovementSnapshotBatch>()
            .state_flags[0]
            & MovementSnapshotBatch::STATE_HARD_SNAP,
        0
    );

    // Next tick: duplicate ack=10 and older ack=8 are ignored without wiping offset or hard snapping.
    let active_offset = get::<ReconciliationOffset>(&client, actor);
    assert!(!active_offset.is_zero());
    let pre_pos = get::<WorldPos>(&client, actor);
    push_correction(
        &mut client,
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 10,
            server_pos: WorldPos::new(99.0, 0.0, 0.0),
            server_vel: floor_vel(),
            server_jump: JumpState::default(),
        },
    );
    push_correction(
        &mut client,
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 8,
            server_pos: sample_8.pos,
            server_vel: sample_8.vel,
            server_jump: sample_8.jump,
        },
    );
    set_intent(&mut client, actor, intent(12, 0.0, 0.0, 0.0, 0));
    client.step().expect("stale + duplicate tick");
    let stats = client.world().resource::<ClientReconciliationStats>();
    assert_eq!(stats.stale_count, 1);
    assert_eq!(stats.hard_snap_count, 0);
    assert_eq!(
        get::<ReconciliationOffset>(&client, actor).last_ack_tick,
        Some(10)
    );
    assert!((get::<WorldPos>(&client, actor).x - pre_pos.x).abs() < 1e-4);

    // RFC 1982 wraparound: ack=u32::MAX -> ack=0 accepted, then ack=u32::MAX rejected as stale.
    let (mut wp, mut wv, mut wj) = (WorldPos::ZERO, floor_vel(), JumpState::default());
    let mut wring = PredictionRing::default();
    for tick in [u32::MAX, 0u32] {
        wring.push(PredictionSample {
            tick,
            intent: intent(tick, 0.0, 0.0, 0.0, 0),
            pos: WorldPos::ZERO,
            vel: floor_vel(),
            jump: JumpState::default(),
        });
    }
    let mut woff = ReconciliationOffset::default();
    let cfg = MovementConfig::human_default();
    let mods = SpeedModifiers::default();
    for (ack, expected) in [
        (u32::MAX, ReconciliationOutcome::DeadbandIgnored),
        (0, ReconciliationOutcome::DeadbandIgnored),
        (u32::MAX, ReconciliationOutcome::StaleCorrectionIgnored),
    ] {
        let out = reconcile_local_prediction(
            &mut PredictedEntityState {
                pos: &mut wp,
                vel: &mut wv,
                jump: &mut wj,
                ring: &mut wring,
                offset: &mut woff,
            },
            AuthoritativeCorrection {
                net_id: id(1),
                ack_tick: ack,
                server_pos: WorldPos::ZERO,
                server_vel: floor_vel(),
                server_jump: JumpState::default(),
            },
            &cfg,
            mods,
            DT,
        )
        .expect("wrap check");
        assert_eq!(out, expected);
    }

    // DriftBlended preserves pre-existing non-zero ReconciliationOffset AND pending hard_snapped=true.
    let (mut dp, mut dv, mut dj) = (
        WorldPos::new(1.0, 0.0, 0.0),
        floor_vel(),
        JumpState::default(),
    );
    let mut dring = PredictionRing::default();
    dring.push(PredictionSample {
        tick: 5,
        intent: intent(5, 0.0, 0.0, 0.0, 0),
        pos: dp,
        vel: dv,
        jump: dj,
    });
    let mut doff = ReconciliationOffset {
        x: 0.30,
        y: 0.0,
        z: 0.0,
        blend_rate: 12.0,
        hard_snapped: true,
        last_ack_tick: Some(4),
    };
    let visual_before = dp.x + doff.x;
    let drift_out = reconcile_local_prediction(
        &mut PredictedEntityState {
            pos: &mut dp,
            vel: &mut dv,
            jump: &mut dj,
            ring: &mut dring,
            offset: &mut doff,
        },
        AuthoritativeCorrection {
            net_id: id(1),
            ack_tick: 5,
            server_pos: WorldPos::new(1.40, 0.0, 0.0),
            server_vel: floor_vel(),
            server_jump: JumpState::default(),
        },
        &cfg,
        mods,
        DT,
    )
    .expect("drift with prior offset + pending snap");
    assert_eq!(drift_out, ReconciliationOutcome::DriftBlended);
    assert!(
        doff.hard_snapped,
        "DriftBlended must never clear pending hard_snapped"
    );
    assert_approx(
        dp.x + doff.x,
        visual_before,
        1e-5,
        "visual continuity with pre-existing offset",
    );

    // ClientReconciliationStats::remove and clear housekeeping.
    {
        let mut s = client
            .world_mut()
            .resource_mut::<ClientReconciliationStats>();
        assert!(s.remove(id(1)).is_some());
        assert!(s.last_outcome_for(id(1)).is_none());
        s.clear();
        assert_eq!(
            (
                s.stale_count,
                s.deadband_count,
                s.drift_count,
                s.hard_snap_count
            ),
            (0, 0, 0, 0)
        );
        assert!(s.last_outcome.is_none());
    }

    // Dead and Stunned LocalPredicted entities do not walk during OnlineClient prediction.
    let mut blocked_client = make_kernel(SimMode::OnlineClient, 22);
    let stunned_local = spawn_local_actor(&mut blocked_client, id(1), WorldPos::ZERO);
    let dead_local = spawn_local_actor(&mut blocked_client, id(2), WorldPos::new(3.0, 0.0, 0.0));
    blocked_client
        .world_mut()
        .entity_mut(stunned_local)
        .insert(Stunned);
    blocked_client
        .world_mut()
        .entity_mut(dead_local)
        .insert(Dead);
    set_intent(
        &mut blocked_client,
        stunned_local,
        intent(1, 0.0, -1.0, 0.0, MoveIntent::FLAG_SPRINT),
    );
    set_intent(
        &mut blocked_client,
        dead_local,
        intent(1, 0.0, -1.0, 0.0, MoveIntent::FLAG_SPRINT),
    );
    blocked_client.step().expect("blocked local step");
    assert_eq!(
        get::<WorldPos>(&blocked_client, stunned_local),
        WorldPos::ZERO
    );
    assert_eq!(
        get::<WorldPos>(&blocked_client, dead_local),
        WorldPos::new(3.0, 0.0, 0.0)
    );
}

#[test]
fn dirty_only_snapshot_packing_sorts_by_net_id_preserves_camera_policy_and_filters_aoi() {
    let mut server = make_kernel(SimMode::DedicatedServer, 77);

    let idle = spawn_server_actor(&mut server, id(30), WorldPos::ZERO);
    let cam_only = spawn_server_actor(&mut server, id(20), WorldPos::new(2.0, 0.0, 0.0));
    let mover_hi = spawn_server_actor(&mut server, id(40), WorldPos::new(50.0, 0.0, 0.0));
    let mover_lo = spawn_server_actor(&mut server, id(10), WorldPos::new(5.0, 0.0, 0.0));

    server
        .world_mut()
        .get_mut::<DirtySync>(cam_only)
        .expect("dirty")
        .mark(DirtySync::CAMERA_POLICY);
    server.step().expect("idle tick");
    assert!(
        server
            .world()
            .resource::<MovementSnapshotBatch>()
            .is_empty()
    );
    assert!(get::<DirtySync>(&server, cam_only).contains(DirtySync::CAMERA_POLICY));
    assert!(!get::<DirtySync>(&server, idle).is_dirty());

    server
        .world_mut()
        .get_mut::<DirtySync>(mover_lo)
        .expect("dirty")
        .mark(DirtySync::CAMERA_POLICY);
    push_intent(&mut server, id(40), intent(7, 1.0, 0.0, 0.0, 0));
    push_intent(&mut server, id(10), intent(3, 0.0, -1.0, 0.0, 0));
    server.step().expect("active tick");

    let batch = server.world().resource::<MovementSnapshotBatch>().clone();
    assert_eq!(batch.tick, 1);
    assert_eq!(batch.net_ids, vec![id(10).to_ffi(), id(40).to_ffi()]);
    assert_eq!(batch.ack_ticks, vec![3, 7]);
    assert_ne!(
        batch.state_flags[0] & MovementSnapshotBatch::STATE_ON_FLOOR,
        0
    );

    assert_eq!(
        get::<DirtySync>(&server, mover_lo).bits(),
        DirtySync::CAMERA_POLICY
    );
    assert!(!get::<DirtySync>(&server, mover_hi).is_dirty());
    assert_eq!(
        get::<DirtySync>(&server, cam_only).bits(),
        DirtySync::CAMERA_POLICY
    );

    let near = batch.filter_aoi(WorldPos::ZERO, 10.0);
    assert_eq!(near.tick, batch.tick);
    assert_eq!(near.net_ids, vec![id(10).to_ffi()]);
    assert_eq!(
        batch.filter_aoi(WorldPos::ZERO, 60.0).net_ids,
        vec![id(10).to_ffi(), id(40).to_ffi()]
    );
    assert!(batch.filter_aoi(WorldPos::ZERO, -1.0).is_empty());
    assert!(batch.filter_aoi(WorldPos::ZERO, f32::NAN).is_empty());
    assert!(
        batch
            .filter_aoi(WorldPos::new(f32::INFINITY, 0.0, 0.0), 100.0)
            .is_empty()
    );
}

struct FloorAndWallCollider {
    floor_y: f32,
    wall_x: f32,
}

impl KinematicCollider for FloorAndWallCollider {
    fn sweep(&mut self, origin: [f32; 3], motion: [f32; 3], _margin: f32) -> SweepHit {
        let mut best_t = 1.0f32;
        let mut hit_normal: Option<[f32; 3]> = None;
        if motion[1] < -1e-7 && origin[1] >= self.floor_y - 1e-5 {
            let t = ((self.floor_y - origin[1]) / motion[1]).clamp(0.0, 1.0);
            if t < best_t {
                best_t = t;
                hit_normal = Some([0.0, 1.0, 0.0]);
            }
        }
        if motion[0] > 1e-7 && origin[0] <= self.wall_x + 1e-5 {
            let t = ((self.wall_x - origin[0]) / motion[0]).clamp(0.0, 1.0);
            if t < best_t {
                best_t = t;
                hit_normal = Some([-1.0, 0.0, 0.0]);
            }
        }
        match hit_normal {
            Some(normal) => {
                let travel = [motion[0] * best_t, motion[1] * best_t, motion[2] * best_t];
                let remainder = [
                    motion[0] - travel[0],
                    motion[1] - travel[1],
                    motion[2] - travel[2],
                ];
                SweepHit {
                    collided: true,
                    travel,
                    remainder,
                    normal,
                }
            }
            None => SweepHit::clear(motion),
        }
    }
}

struct RecordingSlideAdapter {
    collider: FloorAndWallCollider,
    order: std::rc::Rc<std::cell::RefCell<Vec<(NetId, bool)>>>,
}

impl WorldSlideAdapter for RecordingSlideAdapter {
    fn slide_body(&mut self, input: SlideBodyInput, config: &SlideConfig) -> Option<SlideOutput> {
        self.order
            .borrow_mut()
            .push((input.net_id, input.hard_snapped));
        Some(solve_kinematic_slide(
            input.origin,
            input.velocity,
            input.was_on_floor,
            input.dt,
            config,
            &mut self.collider,
        ))
    }
}

#[test]
fn physics_phase_slide_adapter_updates_pos_vel_floor_prediction_ring_and_snapshot_deterministically()
 {
    let log = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let mut client = make_kernel(SimMode::OnlineClient, 88);
    client
        .world_mut()
        .insert_non_send(WorldSlideAdapterSlot(Box::new(RecordingSlideAdapter {
            collider: FloorAndWallCollider {
                floor_y: 0.0,
                wall_x: 1.0,
            },
            order: std::rc::Rc::clone(&log),
        })));

    // Spawn falling local actor above floor y = 0.0 near wall x = 1.0.
    let local = client
        .world_mut()
        .spawn((
            id(1),
            WorldPos::new(0.85, 0.05, 0.0),
            VelocityState {
                vx: 0.0,
                vy: -6.0,
                vz: 0.0,
                facing_yaw: 0.0,
                on_floor: false,
            },
            JumpState {
                coyote_timer: 0.0,
                jump_buffer_timer: 0.0,
                jump_consumed: true,
            },
            MoveIntent::ZERO,
            MovementConfig::human_default(),
            SpeedModifiers::default(),
            PredictionRing::default(),
            ReconciliationOffset::default(),
            DirtySync::empty(),
            LocalPredicted,
        ))
        .id();

    set_intent(&mut client, local, intent(1, 0.0, 0.0, 0.0, 0));
    client.step().expect("landing tick");

    let landed_pos = get::<WorldPos>(&client, local);
    let landed_vel = get::<VelocityState>(&client, local);
    let landed_jump = get::<JumpState>(&client, local);
    assert_approx(landed_pos.y, 0.0, 1e-5, "landed y on floor");
    assert!(landed_vel.on_floor, "landing must set on_floor");
    assert_approx(landed_vel.vy, 0.0, 1e-5, "landing must zero downward vy");
    assert_approx(
        landed_jump.coyote_timer,
        MovementConfig::human_default().coyote_time,
        1e-6,
        "landing resets coyote timer",
    );
    assert!(!landed_jump.jump_consumed, "landing clears jump_consumed");

    // PredictionRing sample and NetOut snapshot must match post-slide state bit-exact.
    let ring_sample = *client
        .world()
        .get::<PredictionRing>(local)
        .expect("ring")
        .get(1)
        .expect("tick 1 sample");
    assert_eq!(pos_bits(ring_sample.pos), pos_bits(landed_pos));
    assert_eq!(vel_bits(ring_sample.vel), vel_bits(landed_vel));
    assert_eq!(ring_sample.jump, landed_jump);

    let snap = client.world().resource::<MovementSnapshotBatch>();
    assert_eq!(snap.net_ids, vec![id(1).to_ffi()]);
    assert_approx(snap.positions[0][1], 0.0, 1e-5, "snapshot y");
    assert_ne!(
        snap.state_flags[0] & MovementSnapshotBatch::STATE_ON_FLOOR,
        0
    );

    // Walk into wall at x = 1.0 and verify wall clamping + hard_snapped propagation.
    client
        .world_mut()
        .get_mut::<ReconciliationOffset>(local)
        .expect("offset")
        .hard_snapped = true;
    for tick in 2..=12u32 {
        set_intent(&mut client, local, intent(tick, 1.0, 0.0, 0.0, 0));
        client.step().expect("wall slide tick");
    }
    let wall_pos = get::<WorldPos>(&client, local);
    let wall_vel = get::<VelocityState>(&client, local);
    assert!(
        wall_pos.x <= 1.0 + 1e-5,
        "wall clamps x, got {}",
        wall_pos.x
    );
    assert_approx(wall_vel.vx, 0.0, 1e-5, "wall zeroes vx");
    let wall_sample = *client
        .world()
        .get::<PredictionRing>(local)
        .expect("ring")
        .get(12)
        .expect("tick 12 sample");
    assert_eq!(pos_bits(wall_sample.pos), pos_bits(wall_pos));
    assert_eq!(log.borrow()[1], (id(1), true));
    assert_eq!(log.borrow()[2], (id(1), false));

    // Standalone mode iterates pending physics slides strictly sorted by NetId.
    let order_log = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let mut server = make_kernel(SimMode::Standalone, 99);
    server
        .world_mut()
        .insert_non_send(WorldSlideAdapterSlot(Box::new(RecordingSlideAdapter {
            collider: FloorAndWallCollider {
                floor_y: 0.0,
                wall_x: 10.0,
            },
            order: std::rc::Rc::clone(&order_log),
        })));
    spawn_server_actor(&mut server, id(30), WorldPos::ZERO);
    spawn_server_actor(&mut server, id(10), WorldPos::ZERO);
    spawn_server_actor(&mut server, id(20), WorldPos::ZERO);
    server.step().expect("sorted physics slide tick");
    let ids: Vec<NetId> = order_log.borrow().iter().map(|(nid, _)| *nid).collect();
    assert_eq!(ids, vec![id(10), id(20), id(30)]);
}

struct RampAndWallCollider;

impl KinematicCollider for RampAndWallCollider {
    fn sweep(&mut self, origin: [f32; 3], motion: [f32; 3], _margin: f32) -> SweepHit {
        let sin30 = 0.5f32;
        let cos30 = 3.0f32.sqrt() * 0.5;
        let planes = [
            ([0.0, 0.0, 0.0], [0.0, 1.0, 0.0]),
            ([0.5, 0.0, 0.0], [-sin30, cos30, 0.0]),
            ([2.0, 0.0, 0.0], [-1.0, 0.0, 0.0]),
        ];
        let mut best_t = 1.0f32;
        let mut hit_normal: Option<[f32; 3]> = None;
        for (p0, n) in planes {
            let denom = motion[0] * n[0] + motion[1] * n[1] + motion[2] * n[2];
            if denom < -1e-7 {
                let dist = (origin[0] - p0[0]) * n[0]
                    + (origin[1] - p0[1]) * n[1]
                    + (origin[2] - p0[2]) * n[2];
                if dist >= -1e-4 {
                    let t = dist.max(0.0) / -denom;
                    if t < best_t {
                        best_t = t;
                        hit_normal = Some(n);
                    }
                }
            }
        }
        match hit_normal {
            Some(normal) => {
                let travel = [motion[0] * best_t, motion[1] * best_t, motion[2] * best_t];
                let remainder = [
                    motion[0] - travel[0],
                    motion[1] - travel[1],
                    motion[2] - travel[2],
                ];
                SweepHit {
                    collided: true,
                    travel,
                    remainder,
                    normal,
                }
            }
            None => SweepHit::clear(motion),
        }
    }
}

struct RampWallSlideAdapter;

impl WorldSlideAdapter for RampWallSlideAdapter {
    fn slide_body(&mut self, input: SlideBodyInput, config: &SlideConfig) -> Option<SlideOutput> {
        let mut collider = RampAndWallCollider;
        Some(solve_kinematic_slide(
            input.origin,
            input.velocity,
            input.was_on_floor,
            input.dt,
            config,
            &mut collider,
        ))
    }
}

#[test]
fn client_server_slide_parity_on_ramp_and_wall_has_zero_false_snaps_and_guards_remote_corrections()
{
    let mut server = build_movement_kernel(
        SimMode::DedicatedServer,
        77,
        DT,
        SlideConfig::default(),
        Box::new(RampWallSlideAdapter),
    )
    .expect("server kernel");
    let mut client = build_movement_kernel(
        SimMode::OnlineClient,
        77,
        DT,
        SlideConfig::default(),
        Box::new(RampWallSlideAdapter),
    )
    .expect("client kernel");

    // Verify lossless NetId::from_ffi contract (0 rejected, negative i64 bit-casts cleanly).
    assert!(NetId::from_ffi(0).is_none());
    assert_eq!(NetId::from_ffi(-1), NetId::new(u64::MAX));

    let player_id = id(7);
    let remote_id = id(8);
    let cfg = MovementConfig::human_default();
    let srv_ent = spawn_movement_actor(
        server.world_mut(),
        SimMode::DedicatedServer,
        player_id,
        WorldPos::ZERO,
        cfg,
        false,
    );
    let cli_ent = spawn_movement_actor(
        client.world_mut(),
        SimMode::OnlineClient,
        player_id,
        WorldPos::ZERO,
        cfg,
        true,
    );
    let remote_ent = spawn_movement_actor(
        client.world_mut(),
        SimMode::OnlineClient,
        remote_id,
        WorldPos::new(1.0, 0.0, 0.0),
        cfg,
        false,
    );

    // Remote actors in OnlineClient must reject corrections instead of enqueueing orphan data.
    let remote_corr =
        AuthoritativeCorrection::new(remote_id, 1, WorldPos::ZERO, [0.0; 3], 0.0, true);
    assert!(!enqueue_client_correction(
        client.world_mut(),
        remote_ent,
        remote_corr
    ));
    assert!(
        client
            .world()
            .resource::<ClientCorrectionInbox>()
            .is_empty()
    );

    let mut peak_y = 0.0f32;
    let mut wall_z_delta = 0.0f32;
    let mut z_at_wall_start = 0.0f32;
    for tick in 1..=90u32 {
        let (rx, ry) = if tick <= 35 {
            (1.0, 0.0) // Walk right onto and up the 30-deg ramp.
        } else if tick <= 55 {
            (0.7, 0.7) // Push diagonally into x = 2.0 wall while sliding along -Z.
        } else {
            (-1.0, 0.0) // Descend 30-deg ramp back to flat floor via downhill floor snap.
        };
        let cmd = intent(tick, rx, ry, 0.0, 0);
        assert!(route_move_intent(
            server.world_mut(),
            SimMode::DedicatedServer,
            player_id,
            srv_ent,
            cmd,
        ));
        assert!(route_move_intent(
            client.world_mut(),
            SimMode::OnlineClient,
            player_id,
            cli_ent,
            cmd,
        ));
        server.step().expect("server step");
        client.step().expect("client step");

        let srv_pos = get::<WorldPos>(&server, srv_ent);
        let cli_pos = get::<WorldPos>(&client, cli_ent);
        let srv_vel = get::<VelocityState>(&server, srv_ent);
        let cli_vel = get::<VelocityState>(&client, cli_ent);
        assert_eq!(
            pos_bits(cli_pos),
            pos_bits(srv_pos),
            "pos parity tick {tick}"
        );
        assert_eq!(
            vel_bits(cli_vel),
            vel_bits(srv_vel),
            "vel parity tick {tick}"
        );
        assert!(cli_vel.on_floor, "actor stays grounded at tick {tick}");
        assert!(cli_pos.x <= 2.0 + 1e-4, "wall clamps x at tick {tick}");
        peak_y = peak_y.max(cli_pos.y);
        if tick == 36 {
            z_at_wall_start = cli_pos.z;
        }
        if tick == 55 {
            wall_z_delta = (cli_pos.z - z_at_wall_start).abs();
        }

        let corr = AuthoritativeCorrection::new(
            player_id,
            tick,
            srv_pos,
            [srv_vel.vx, srv_vel.vy, srv_vel.vz],
            srv_vel.facing_yaw,
            srv_vel.on_floor,
        );
        assert!(enqueue_client_correction(client.world_mut(), cli_ent, corr));
    }
    // Step one more tick so ack_tick = 90 reconciles in NetIn.
    assert!(route_move_intent(
        client.world_mut(),
        SimMode::OnlineClient,
        player_id,
        cli_ent,
        intent(91, 0.0, 0.0, 0.0, 0),
    ));
    client.step().expect("final ack step");

    assert!(peak_y > 0.75, "climbed 30-deg ramp, got peak_y={peak_y}");
    assert!(wall_z_delta > 0.5, "slid along wall, got dz={wall_z_delta}");
    assert_approx(
        get::<WorldPos>(&client, cli_ent).y,
        0.0,
        1e-4,
        "returned to flat floor",
    );

    let stats = client.world().resource::<ClientReconciliationStats>();
    assert_eq!(stats.deadband_count, 90);
    assert_eq!(stats.drift_count, 0);
    assert_eq!(stats.hard_snap_count, 0);
    assert_eq!(stats.stale_count, 0);
    assert_eq!(
        stats.last_outcome_for(player_id),
        Some(ReconciliationOutcome::DeadbandIgnored)
    );

    // Authoritative Standalone actor carrying a stale PredictionRing must never have it overwritten.
    let mut standalone = build_movement_kernel(
        SimMode::Standalone,
        55,
        DT,
        SlideConfig::default(),
        Box::new(RampWallSlideAdapter),
    )
    .expect("standalone kernel");
    let actor = spawn_movement_actor(
        standalone.world_mut(),
        SimMode::Standalone,
        id(42),
        WorldPos::new(0.0, 0.25, 0.0),
        cfg,
        false,
    );
    let mut stale_ring = PredictionRing::default();
    let sentinel = PredictionSample {
        tick: 99,
        intent: intent(99, 0.0, 0.0, 0.0, 0),
        pos: WorldPos::new(9.0, 9.0, 9.0),
        vel: VelocityState::ZERO,
        jump: JumpState::default(),
    };
    stale_ring.push(sentinel);
    standalone.world_mut().entity_mut(actor).insert(stale_ring);
    standalone.step().expect("standalone physics step");
    let after = *standalone
        .world()
        .get::<PredictionRing>(actor)
        .expect("ring")
        .get(99)
        .expect("sentinel sample");
    assert_eq!(after, sentinel);
}
