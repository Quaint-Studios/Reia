use bevy_ecs::entity::Entity;
use bevy_ecs::query::Has;
use bevy_ecs::resource::Resource;
use bevy_ecs::schedule::{IntoScheduleConfigs, ScheduleBuildError, ScheduleBuildWarning};
use bevy_ecs::system::{Query, Res, ResMut};

use reia_backend::ecs::core::{
    Dead, DirtySync, NetId, SimKernel, SimMode, SimPhase, SimRng, SimTime, Stunned, WorldPos,
    ZoneCameraPolicy, collect_sorted_by_net_id,
};

#[derive(Resource, Default)]
struct PhaseTrace(Vec<SimPhase>);

#[derive(Resource, Default)]
struct SharedCounter(u32);

#[derive(Resource, Default)]
struct StepDigest(Vec<(u64, u64, u32, u32, u32, u32)>);

fn record_net_in(mut trace: ResMut<PhaseTrace>) {
    trace.0.push(SimPhase::NetIn);
}

fn record_validate(mut trace: ResMut<PhaseTrace>) {
    trace.0.push(SimPhase::Validate);
}

fn record_execute(mut trace: ResMut<PhaseTrace>) {
    trace.0.push(SimPhase::Execute);
}

fn record_physics(mut trace: ResMut<PhaseTrace>) {
    trace.0.push(SimPhase::Physics);
}

fn record_net_out(mut trace: ResMut<PhaseTrace>) {
    trace.0.push(SimPhase::NetOut);
}

fn bump_counter_a(mut counter: ResMut<SharedCounter>) {
    counter.0 += 1;
}

fn bump_counter_b(mut counter: ResMut<SharedCounter>) {
    counter.0 += 2;
}

type MotionRow = (
    Entity,
    &'static NetId,
    &'static mut WorldPos,
    &'static mut DirtySync,
    Has<Dead>,
    Has<Stunned>,
);

fn deterministic_motion_step(
    time: Res<SimTime>,
    mut rng: ResMut<SimRng>,
    mut query: Query<MotionRow>,
) {
    let dt = time.fixed_dt();
    let ordered = collect_sorted_by_net_id(
        query
            .iter()
            .map(|(entity, net_id, _, _, _, _)| (*net_id, entity)),
    );

    for (_net_id, entity) in ordered {
        if let Ok((_, _, mut pos, mut dirty, is_dead, is_stunned)) = query.get_mut(entity) {
            if is_dead || is_stunned {
                continue;
            }
            let vx = rng.next_range_f32(-4.0, 4.0);
            let vz = rng.next_range_f32(-4.0, 4.0);
            pos.x += vx * dt;
            pos.z += vz * dt;
            dirty.mark(DirtySync::TRANSFORM | DirtySync::VELOCITY);
        }
    }
}

fn record_net_out_digest(
    time: Res<SimTime>,
    mut digest: ResMut<StepDigest>,
    mut query: Query<(&NetId, &WorldPos, &mut DirtySync)>,
) {
    let ordered = collect_sorted_by_net_id(query.iter_mut().map(|(net_id, pos, mut dirty)| {
        let flags = dirty.bits();
        dirty.clear(DirtySync::VELOCITY);
        (*net_id, (*pos, flags))
    }));

    for (net_id, (pos, flags)) in ordered {
        digest.0.push((
            time.tick(),
            net_id.raw(),
            pos.x.to_bits(),
            pos.y.to_bits(),
            pos.z.to_bits(),
            flags,
        ));
    }
}

#[test]
fn sim_phases_execute_in_strict_order() {
    let mut kernel = SimKernel::new(SimMode::Standalone, 7);
    kernel.world_mut().init_resource::<PhaseTrace>();

    // Register out of order to prove phase chaining enforces execution order.
    kernel.schedule_mut().add_systems((
        record_net_out.in_set(SimPhase::NetOut),
        record_physics.in_set(SimPhase::Physics),
        record_execute.in_set(SimPhase::Execute),
        record_validate.in_set(SimPhase::Validate),
        record_net_in.in_set(SimPhase::NetIn),
    ));

    let tick1 = kernel.step().expect("first tick should initialize and run");
    assert_eq!(tick1, 1);
    let tick2 = kernel.step().expect("second tick should run cleanly");
    assert_eq!(tick2, 2);
    assert_eq!(kernel.tick(), 2);

    let expected_cycle = [
        SimPhase::NetIn,
        SimPhase::Validate,
        SimPhase::Execute,
        SimPhase::Physics,
        SimPhase::NetOut,
    ];
    let expected: Vec<SimPhase> = expected_cycle.into_iter().chain(expected_cycle).collect();
    assert_eq!(kernel.world().resource::<PhaseTrace>().0, expected);
}

#[test]
fn unordered_conflicting_systems_in_same_phase_fail_ambiguity_check() {
    let mut kernel = SimKernel::new(SimMode::DedicatedServer, 99);
    kernel.world_mut().init_resource::<SharedCounter>();
    kernel.schedule_mut().add_systems((
        bump_counter_a.in_set(SimPhase::Execute),
        bump_counter_b.in_set(SimPhase::Execute),
    ));

    let init_err = kernel
        .initialize()
        .expect_err("conflicting mutable resource access must fail ambiguity detection");
    assert!(matches!(
        init_err,
        ScheduleBuildError::Elevated(ScheduleBuildWarning::Ambiguity(_))
    ));

    let step_err = kernel
        .step()
        .expect_err("step must surface ambiguity error without panicking");
    assert!(matches!(
        step_err,
        ScheduleBuildError::Elevated(ScheduleBuildWarning::Ambiguity(_))
    ));
    assert_eq!(kernel.tick(), 0);
    assert_eq!(kernel.world().resource::<SharedCounter>().0, 0);

    let mut ordered_kernel = SimKernel::new(SimMode::DedicatedServer, 99);
    ordered_kernel.world_mut().init_resource::<SharedCounter>();
    ordered_kernel.schedule_mut().add_systems(
        (bump_counter_a, bump_counter_b)
            .chain()
            .in_set(SimPhase::Execute),
    );
    assert_eq!(
        ordered_kernel.step().expect("ordered systems must succeed"),
        1
    );
    assert_eq!(ordered_kernel.world().resource::<SharedCounter>().0, 3);
    assert!(!ordered_kernel.schedule().is_changed());

    fn bump_counter_c(mut counter: ResMut<SharedCounter>) {
        counter.0 += 4;
    }

    ordered_kernel
        .schedule_mut()
        .add_systems(bump_counter_c.in_set(SimPhase::Execute));
    assert!(ordered_kernel.schedule().is_changed());

    let dirty_step_err = ordered_kernel
        .step()
        .expect_err("unordered conflicting system added after stepping must fail validation");
    assert!(matches!(
        dirty_step_err,
        ScheduleBuildError::Elevated(ScheduleBuildWarning::Ambiguity(_))
    ));
    assert_eq!(ordered_kernel.tick(), 1);
    assert_eq!(ordered_kernel.world().resource::<SharedCounter>().0, 3);
}

#[test]
fn deterministic_simulation_is_independent_of_spawn_and_archetype_order() {
    const SEED: u64 = 0x5EED_CAFE_1234_5678;
    const TICKS: u64 = 120;

    let make_kernel = || {
        let mut kernel = SimKernel::new(SimMode::Standalone, SEED);
        kernel.world_mut().init_resource::<StepDigest>();
        kernel.schedule_mut().add_systems((
            deterministic_motion_step.in_set(SimPhase::Execute),
            record_net_out_digest.in_set(SimPhase::NetOut),
        ));
        kernel
    };

    let mut world_a = make_kernel();
    let mut world_b = make_kernel();

    let id = |raw: u64| NetId::new(raw).expect("test NetId must be non-zero");

    // World A: ascending spawn order with direct bundles.
    world_a
        .world_mut()
        .spawn((id(1), WorldPos::new(1.0, 0.0, 2.0), DirtySync::empty()));
    world_a.world_mut().spawn((
        id(2),
        WorldPos::new(-3.0, 0.5, 4.0),
        DirtySync::empty(),
        Stunned,
    ));
    world_a
        .world_mut()
        .spawn((id(3), WorldPos::new(5.0, 0.0, -1.0), DirtySync::empty()));
    world_a.world_mut().spawn((
        id(4),
        WorldPos::new(0.0, 1.0, 0.0),
        DirtySync::empty(),
        Dead,
    ));
    world_a
        .world_mut()
        .spawn((id(5), WorldPos::new(2.5, 0.0, -2.5), DirtySync::empty()));

    // World B: reversed spawn order plus temporary spawn/despawn churn to alter archetype storage.
    let temp_a = world_b
        .world_mut()
        .spawn((id(999), WorldPos::ZERO, DirtySync::empty()))
        .id();
    world_b
        .world_mut()
        .spawn((id(5), WorldPos::new(2.5, 0.0, -2.5), DirtySync::empty()));
    let temp_b = world_b
        .world_mut()
        .spawn((id(998), WorldPos::ZERO, DirtySync::empty(), Dead))
        .id();
    world_b.world_mut().spawn((
        id(4),
        WorldPos::new(0.0, 1.0, 0.0),
        DirtySync::empty(),
        Dead,
    ));
    world_b
        .world_mut()
        .spawn((id(3), WorldPos::new(5.0, 0.0, -1.0), DirtySync::empty()));
    world_b.world_mut().spawn((
        id(2),
        WorldPos::new(-3.0, 0.5, 4.0),
        DirtySync::empty(),
        Stunned,
    ));
    world_b
        .world_mut()
        .spawn((id(1), WorldPos::new(1.0, 0.0, 2.0), DirtySync::empty()));
    world_b.world_mut().despawn(temp_a);
    world_b.world_mut().despawn(temp_b);

    let snapshot = |kernel: &mut SimKernel| {
        let mut q = kernel
            .world_mut()
            .query::<(&NetId, &WorldPos, &DirtySync)>();
        collect_sorted_by_net_id(q.iter(kernel.world()).map(|(id, pos, dirty)| {
            (
                *id,
                (
                    pos.x.to_bits(),
                    pos.y.to_bits(),
                    pos.z.to_bits(),
                    dirty.bits(),
                ),
            )
        }))
    };

    let mut mid_run_checkpoint = None;
    for expected_tick in 1..=TICKS {
        assert_eq!(world_a.step().expect("world A step failed"), expected_tick);
        assert_eq!(world_b.step().expect("world B step failed"), expected_tick);
        if expected_tick == 60 {
            let mut q = world_a
                .world_mut()
                .query::<(&NetId, &WorldPos, &DirtySync)>();
            let state: Vec<_> = collect_sorted_by_net_id(
                q.iter(world_a.world())
                    .map(|(net_id, pos, dirty)| (*net_id, (*pos, *dirty))),
            )
            .into_iter()
            .map(|(net_id, (pos, dirty))| (net_id, pos, dirty))
            .collect();
            mid_run_checkpoint = Some((world_a.world().resource::<SimRng>().clone(), state));
        }
    }

    assert_eq!(world_a.tick(), TICKS);
    assert_eq!(world_b.tick(), TICKS);
    assert_eq!(
        world_a.world().resource::<StepDigest>().0,
        world_b.world().resource::<StepDigest>().0
    );
    assert_eq!(
        world_a.world().resource::<SimRng>(),
        world_b.world().resource::<SimRng>()
    );

    let snap_a = snapshot(&mut world_a);
    let snap_b = snapshot(&mut world_b);
    assert_eq!(snap_a, snap_b);

    // Dead and Stunned entities stayed stationary and untouched.
    assert_eq!(
        snap_a[1],
        (
            id(2),
            ((-3.0f32).to_bits(), 0.5f32.to_bits(), 4.0f32.to_bits(), 0)
        )
    );
    assert_eq!(
        snap_a[3],
        (
            id(4),
            (0.0f32.to_bits(), 1.0f32.to_bits(), 0.0f32.to_bits(), 0)
        )
    );

    // Replaying ticks 61..=120 from the tick-60 SimRng clone reproduces world A bit-for-bit.
    let (mid_rng, mid_entities) =
        mid_run_checkpoint.expect("mid-run checkpoint must be captured at tick 60");
    let mut replay = make_kernel();
    replay.world_mut().insert_resource(mid_rng);
    for (net_id, pos, dirty) in mid_entities {
        if net_id == id(2) {
            replay.world_mut().spawn((net_id, pos, dirty, Stunned));
        } else if net_id == id(4) {
            replay.world_mut().spawn((net_id, pos, dirty, Dead));
        } else {
            replay.world_mut().spawn((net_id, pos, dirty));
        }
    }
    for _ in 61..=TICKS {
        replay.step().expect("replay step failed");
    }
    assert_eq!(snapshot(&mut replay), snap_a);
    assert_eq!(
        replay.world().resource::<SimRng>(),
        world_a.world().resource::<SimRng>()
    );
}

#[test]
fn component_and_resource_boundary_invariants() {
    // NetId boundaries and FFI bit-cast roundtrip.
    assert_eq!(NetId::new(0), None);
    assert_eq!(NetId::from_ffi(0), None);

    let max_id = NetId::new(u64::MAX).expect("u64::MAX is non-zero");
    assert_eq!(max_id.raw(), u64::MAX);
    assert_eq!(max_id.to_ffi(), -1);
    assert_eq!(NetId::from_ffi(-1), Some(max_id));

    let high_bit_id = NetId::from_ffi(i64::MIN).expect("i64::MIN bit-casts to non-zero u64");
    assert_eq!(high_bit_id.raw(), 1u64 << 63);
    assert_eq!(high_bit_id.to_ffi(), i64::MIN);

    let low_id = NetId::new(1).expect("1 is non-zero");
    assert!(low_id < high_bit_id);
    assert!(high_bit_id < max_id);

    // WorldPos finite checks and distance calculations.
    assert_eq!(WorldPos::ZERO, WorldPos::default());
    assert!(WorldPos::new(1.0, -2.0, 3.5).is_finite());
    assert!(!WorldPos::new(f32::NAN, 0.0, 0.0).is_finite());
    assert!(!WorldPos::new(0.0, f32::INFINITY, 0.0).is_finite());
    assert!(!WorldPos::new(0.0, 0.0, f32::NEG_INFINITY).is_finite());
    assert_eq!(
        WorldPos::new(0.0, 0.0, 0.0).distance_squared(WorldPos::new(3.0, 4.0, 0.0)),
        25.0
    );
    assert_eq!(
        WorldPos::new(0.0, 0.0, 0.0).distance(WorldPos::new(3.0, 4.0, 0.0)),
        5.0
    );

    // DirtySync bitflag operations.
    let mut dirty = DirtySync::empty();
    assert!(!dirty.is_dirty());
    assert_eq!(dirty.bits(), DirtySync::NONE);
    dirty.mark(DirtySync::TRANSFORM | DirtySync::STATUS);
    assert!(dirty.is_dirty());
    assert!(dirty.contains(DirtySync::TRANSFORM));
    assert!(dirty.contains(DirtySync::TRANSFORM | DirtySync::STATUS));
    assert!(!dirty.contains(DirtySync::VELOCITY));
    dirty.clear(DirtySync::TRANSFORM);
    assert!(!dirty.contains(DirtySync::TRANSFORM));
    assert!(dirty.contains(DirtySync::STATUS));
    dirty.clear_all();
    assert!(!dirty.is_dirty());
    let from_raw = DirtySync::from_bits(DirtySync::CAMERA_POLICY);
    assert!(from_raw.contains(DirtySync::CAMERA_POLICY));

    // ZoneCameraPolicy validation and view gating.
    let default_policy = ZoneCameraPolicy::default();
    assert!(default_policy.is_valid());
    assert!(default_policy.is_view_allowed(ZoneCameraPolicy::VIEW_THIRD_PERSON));
    assert!(!default_policy.is_view_allowed(ZoneCameraPolicy::VIEW_TACTICAL));
    assert!(!default_policy.is_view_allowed(0));

    let island_policy = ZoneCameraPolicy {
        allowed_view_mask: ZoneCameraPolicy::VIEW_THIRD_PERSON | ZoneCameraPolicy::VIEW_TACTICAL,
        default_view_id: ZoneCameraPolicy::VIEW_THIRD_PERSON,
        bounds_min_xz: [-64.0, -64.0],
        bounds_max_xz: [64.0, 64.0],
    };
    assert!(island_policy.is_valid());
    assert!(island_policy.is_view_allowed(ZoneCameraPolicy::VIEW_TACTICAL));

    let inverted_bounds = ZoneCameraPolicy {
        bounds_min_xz: [10.0, 0.0],
        bounds_max_xz: [5.0, 0.0],
        ..island_policy
    };
    assert!(!inverted_bounds.is_valid());

    let nan_bounds = ZoneCameraPolicy {
        bounds_max_xz: [64.0, f32::NAN],
        ..island_policy
    };
    assert!(!nan_bounds.is_valid());

    let disallowed_default = ZoneCameraPolicy {
        allowed_view_mask: ZoneCameraPolicy::VIEW_THIRD_PERSON,
        default_view_id: ZoneCameraPolicy::VIEW_TACTICAL,
        ..island_policy
    };
    assert!(!disallowed_default.is_valid());

    let zero_default = ZoneCameraPolicy {
        default_view_id: 0,
        ..island_policy
    };
    assert!(!zero_default.is_valid());

    let multi_bit_default = ZoneCameraPolicy {
        default_view_id: ZoneCameraPolicy::VIEW_THIRD_PERSON | ZoneCameraPolicy::VIEW_TACTICAL,
        ..island_policy
    };
    assert!(!multi_bit_default.is_valid());

    // SimTime validation and elapsed time.
    assert_eq!(SimTime::try_new(0.0), None);
    assert_eq!(SimTime::try_new(-0.016), None);
    assert_eq!(SimTime::try_new(f32::NAN), None);
    assert_eq!(SimTime::try_new(f32::INFINITY), None);
    assert_eq!(SimTime::try_new(f32::NEG_INFINITY), None);
    assert!(SimKernel::try_with_fixed_dt(SimMode::Standalone, 1, 0.0).is_none());

    let mut sim_time = SimTime::try_new(0.25).expect("positive finite dt is valid");
    assert_eq!(sim_time.tick(), 0);
    assert_eq!(sim_time.fixed_dt(), 0.25);
    assert_eq!(sim_time.elapsed_seconds(), 0.0);
    sim_time.advance();
    sim_time.advance();
    assert_eq!(sim_time.tick(), 2);
    assert_eq!(sim_time.elapsed_seconds(), 0.5);

    // SimMode topology helpers.
    assert_eq!(SimMode::default(), SimMode::Standalone);
    assert!(SimMode::Standalone.is_authoritative());
    assert!(SimMode::Standalone.runs_client_prediction());
    assert!(!SimMode::OnlineClient.is_authoritative());
    assert!(SimMode::OnlineClient.runs_client_prediction());
    assert!(SimMode::DedicatedServer.is_authoritative());
    assert!(!SimMode::DedicatedServer.runs_client_prediction());
    assert!(SimMode::ListenHost.is_authoritative());
    assert!(SimMode::ListenHost.runs_client_prediction());

    // SimRng bounds, seed divergence, and degenerate range safety.
    let mut rng_seed_a = SimRng::from_seed(1);
    let mut rng_seed_b = SimRng::from_seed(2);
    assert_ne!(rng_seed_a.next_u64(), rng_seed_b.next_u64());

    let mut rng = SimRng::from_seed(0);
    assert_eq!(rng.next_range_u32(0), 0);
    assert_eq!(rng.next_range_u32(1), 0);
    assert_eq!(rng.next_range_f32(5.0, 2.0), 5.0);
    assert_eq!(rng.next_range_f32(3.0, 3.0), 3.0);
    assert_eq!(rng.next_range_f32(f32::NAN, 1.0), 0.0);
    assert_eq!(rng.next_range_f32(4.0, f32::INFINITY), 4.0);
    for _ in 0..256 {
        let unit = rng.next_f32();
        assert!((0.0..1.0).contains(&unit));
        let bounded = rng.next_range_u32(7);
        assert!(bounded < 7);
        let ranged = rng.next_range_f32(-3.5, 6.5);
        assert!((-3.5..=6.5).contains(&ranged));
    }
}
