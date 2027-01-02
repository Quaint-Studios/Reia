use std::f32::consts::{FRAC_PI_2, FRAC_PI_4};

use reia_backend::ecs::core::{SimTime, WorldPos};
use reia_backend::ecs::features::movement::shared::{
    KinematicCollider, SlideConfig, SlideOutput, SweepHit, solve_kinematic_slide,
};

const DT: f32 = SimTime::DEFAULT_FIXED_DT;

fn dot3(a: [f32; 3], b: [f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn len3(v: [f32; 3]) -> f32 {
    dot3(v, v).sqrt()
}

fn pos3(p: WorldPos) -> [f32; 3] {
    [p.x, p.y, p.z]
}

fn near(actual: f32, expected: f32, eps: f32) {
    assert!(
        (actual - expected).abs() <= eps,
        "expected {expected} +/- {eps}, got {actual}"
    );
}

fn near3(actual: [f32; 3], expected: [f32; 3], eps: f32) {
    for axis in 0..3 {
        near(actual[axis], expected[axis], eps);
    }
}

fn hit(travel: [f32; 3], remainder: [f32; 3], normal: [f32; 3]) -> SweepHit {
    SweepHit {
        collided: true,
        travel,
        remainder,
        normal,
    }
}

#[derive(Clone, Copy)]
struct Plane {
    point: [f32; 3],
    normal: [f32; 3],
}

impl Plane {
    fn new(point: [f32; 3], normal: [f32; 3]) -> Self {
        let inv = 1.0 / len3(normal);
        Self {
            point,
            normal: [normal[0] * inv, normal[1] * inv, normal[2] * inv],
        }
    }

    fn floor(y: f32) -> Self {
        Self::new([0.0, y, 0.0], [0.0, 1.0, 0.0])
    }

    fn ceiling(y: f32) -> Self {
        Self::new([0.0, y, 0.0], [0.0, -1.0, 0.0])
    }

    fn slope_x(deg: f32) -> Self {
        let rad = deg.to_radians();
        Self::new([0.0; 3], [-rad.sin(), rad.cos(), 0.0])
    }
}

struct PlaneCollider {
    planes: Vec<Plane>,
    sweeps: usize,
    last_margin: Option<f32>,
}

impl PlaneCollider {
    fn new(planes: &[Plane]) -> Self {
        Self {
            planes: planes.to_vec(),
            sweeps: 0,
            last_margin: None,
        }
    }
}

impl KinematicCollider for PlaneCollider {
    fn sweep(&mut self, origin: [f32; 3], motion: [f32; 3], margin: f32) -> SweepHit {
        self.sweeps += 1;
        self.last_margin = Some(margin);
        let mut best: Option<(f32, [f32; 3])> = None;
        for plane in &self.planes {
            let denom = dot3(motion, plane.normal);
            if denom >= -1e-6 {
                continue;
            }
            let rel = [
                origin[0] - plane.point[0],
                origin[1] - plane.point[1],
                origin[2] - plane.point[2],
            ];
            let dist = dot3(rel, plane.normal);
            if dist < -1e-4 {
                continue;
            }
            let t = if dist <= 1e-6 { 0.0 } else { dist / (-denom) };
            if t <= 1.0 && best.is_none_or(|(prev, _)| t < prev) {
                best = Some((t, plane.normal));
            }
        }
        match best {
            Some((t, n)) => {
                let s = 1.0 - t;
                hit(
                    [motion[0] * t, motion[1] * t, motion[2] * t],
                    [motion[0] * s, motion[1] * s, motion[2] * s],
                    n,
                )
            }
            None => SweepHit::clear(motion),
        }
    }
}

struct ScriptedCollider {
    hits: Vec<SweepHit>,
    calls: usize,
}

impl KinematicCollider for ScriptedCollider {
    fn sweep(&mut self, _origin: [f32; 3], motion: [f32; 3], _margin: f32) -> SweepHit {
        let idx = self.calls;
        self.calls += 1;
        self.hits
            .get(idx)
            .copied()
            .unwrap_or_else(|| SweepHit::clear(motion))
    }
}

fn run(planes: &[Plane], pos: [f32; 3], vel: [f32; 3], grounded: bool) -> SlideOutput {
    run_cfg(planes, pos, vel, grounded, &SlideConfig::default()).0
}

fn run_cfg(
    planes: &[Plane],
    pos: [f32; 3],
    vel: [f32; 3],
    grounded: bool,
    cfg: &SlideConfig,
) -> (SlideOutput, PlaneCollider) {
    let mut col = PlaneCollider::new(planes);
    let origin = WorldPos::new(pos[0], pos[1], pos[2]);
    let out = solve_kinematic_slide(origin, vel, grounded, DT, cfg, &mut col);
    (out, col)
}

fn run_scripted(
    hits: Vec<SweepHit>,
    pos: [f32; 3],
    vel: [f32; 3],
    grounded: bool,
) -> (SlideOutput, usize) {
    let mut col = ScriptedCollider { hits, calls: 0 };
    let origin = WorldPos::new(pos[0], pos[1], pos[2]);
    let cfg = SlideConfig::default();
    let out = solve_kinematic_slide(origin, vel, grounded, DT, &cfg, &mut col);
    (out, col.calls)
}

#[test]
fn open_space_motion_and_default_config_invariants() {
    let cfg = SlideConfig::default();
    assert_eq!((cfg.max_slides, SlideConfig::MAX_SLIDES_CAP), (4, 6));
    near(cfg.floor_max_angle_rad, FRAC_PI_4, 1e-6);
    assert!(cfg.floor_constant_speed);
    near(cfg.floor_snap_length, 0.15, 1e-6);
    near(cfg.safe_margin, 0.001, 1e-6);

    let clear = SweepHit::clear([1.0, -2.0, 3.0]);
    assert!(!clear.collided && clear.travel == [1.0, -2.0, 3.0] && clear.remainder == [0.0; 3]);

    let origin = [1.5, 2.0, -3.5];
    let vel = [4.0, -1.5, -2.5];
    let (out, col) = run_cfg(&[], origin, vel, false, &cfg);
    near3(
        pos3(out.pos),
        [
            origin[0] + vel[0] * DT,
            origin[1] + vel[1] * DT,
            origin[2] + vel[2] * DT,
        ],
        1e-6,
    );
    assert_eq!(out.velocity, vel);
    assert!(!out.on_floor && !out.on_wall && !out.on_ceiling && out.floor_normal.is_none());
    assert_eq!((out.slides_used, col.sweeps), (0, 1));
}

#[test]
fn flat_floor_landing_zeroes_gravity_and_preserves_horizontal_motion() {
    let out = run(
        &[Plane::floor(0.0)],
        [0.0, 0.04, 0.0],
        [5.5, -9.8, -2.2],
        false,
    );
    near3(pos3(out.pos), [5.5 * DT, 0.0, -2.2 * DT], 1e-5);
    near3(out.velocity, [5.5, 0.0, -2.2], 1e-5);
    assert!(out.on_floor && !out.on_wall && !out.on_ceiling);
    assert_eq!(
        (out.floor_normal, out.slides_used),
        (Some([0.0, 1.0, 0.0]), 1)
    );
}

#[test]
fn walkable_30_deg_ramp_constant_speed_toggle_and_idle_hold() {
    let ramp = [Plane::slope_x(30.0)];
    let speed = 6.0f32;
    let rad = 30.0f32.to_radians();

    let out_const = run(&ramp, [0.0; 3], [speed, -1.5, 0.0], true);
    assert!(out_const.on_floor && !out_const.on_wall && !out_const.on_ceiling);
    near3(
        out_const.floor_normal.expect("normal"),
        ramp[0].normal,
        1e-5,
    );
    near(dot3(pos3(out_const.pos), ramp[0].normal), 0.0, 1e-5);
    near(len3(pos3(out_const.pos)), speed * DT, 1e-5);
    near3(
        pos3(out_const.pos),
        [speed * rad.cos() * DT, speed * rad.sin() * DT, 0.0],
        1e-5,
    );
    near3(out_const.velocity, [speed, 0.0, 0.0], 1e-5);

    let cfg_proj = SlideConfig {
        floor_constant_speed: false,
        ..SlideConfig::default()
    };
    let (out_proj, _) = run_cfg(&ramp, [0.0; 3], [speed, 0.0, 0.0], true, &cfg_proj);
    assert!(out_proj.on_floor && !out_proj.on_wall);
    near(dot3(pos3(out_proj.pos), ramp[0].normal), 0.0, 1e-5);
    let dist_proj = len3(pos3(out_proj.pos));
    near(dist_proj, speed * rad.cos() * DT, 1e-5);
    assert!(len3(pos3(out_const.pos)) > dist_proj + 1e-3);

    let idle = run(&ramp, [0.0; 3], [0.0, -9.8, 0.0], true);
    assert!(idle.on_floor);
    near3(pos3(idle.pos), [0.0; 3], 1e-6);
    near3(idle.velocity, [0.0; 3], 1e-6);
}

#[test]
fn partial_travel_ramp_entry_downhill_ramp_jump_and_grazing_rehit() {
    let ramp = Plane::slope_x(30.0);
    let speed = 6.0f32;

    // Flat entry before ramp preserves total 3D distance across both segments.
    let entry = run(
        &[Plane::floor(0.0), ramp],
        [-0.04, 0.0, 0.0],
        [speed, 0.0, 0.0],
        true,
    );
    assert!(entry.on_floor && !entry.on_wall);
    near(dot3(pos3(entry.pos), ramp.normal), 0.0, 1e-5);
    near(0.04 + len3(pos3(entry.pos)), speed * DT, 1e-5);
    near3(entry.velocity, [speed, 0.0, 0.0], 1e-5);

    // Grazing second hit on the same ramp must not double-shrink ramp speed.
    let rem_slope = [0.06 * 30.0f32.to_radians().cos(), 0.03, 0.0];
    let graze_hits = vec![
        hit([0.04, 0.0, 0.0], [0.06, 0.0, 0.0], ramp.normal),
        hit([0.0; 3], rem_slope, ramp.normal),
    ];
    let (out_graze, _) = run_scripted(graze_hits, [-0.04, 0.0, 0.0], [speed, 0.0, 0.0], true);
    near(0.04 + len3(pos3(out_graze.pos)), speed * DT, 1e-5);
    near3(out_graze.velocity, [speed, 0.0, 0.0], 1e-5);

    // Downhill ramp with downward velocity keeps constant speed; vy == 0 snaps down.
    let down = run(&[ramp], [0.0; 3], [-speed, -5.0, 0.0], true);
    assert!(down.on_floor);
    near(dot3(pos3(down.pos), ramp.normal), 0.0, 1e-5);
    near(len3(pos3(down.pos)), speed * DT, 1e-5);
    near3(down.velocity, [-speed, 0.0, 0.0], 1e-5);

    let down_snap = run(&[ramp], [0.0; 3], [-speed, 0.0, 0.0], true);
    assert!(down_snap.on_floor);
    near(dot3(pos3(down_snap.pos), ramp.normal), 0.0, 1e-5);
    near(down_snap.pos.x, -speed * DT, 1e-5);

    // Jumping upward into a ramp disables constant-speed projection and preserves vy.
    let jump = run(&[ramp], [0.0; 3], [4.0, 5.0, 0.0], true);
    assert!(!jump.on_floor);
    near(jump.velocity[1], 5.0, 1e-6);
    near(jump.pos.y, 5.0 * DT, 1e-5);
}

#[test]
fn steep_60_deg_and_90_deg_walls_slide_with_zero_normal_velocity_buildup() {
    let cfg = SlideConfig::default();
    let wall_90 = Plane::new([0.0; 3], [-1.0, 0.0, 0.0]);
    let mut col_90 = PlaneCollider::new(&[wall_90]);
    let mut pos = WorldPos::new(-0.02, 0.0, 0.0);
    let mut vel = [5.0, 0.0, -3.0];

    for _ in 0..20 {
        vel[0] = 5.0;
        let out = solve_kinematic_slide(pos, vel, false, DT, &cfg, &mut col_90);
        assert!(out.on_wall && !out.on_floor && !out.on_ceiling && out.floor_normal.is_none());
        near(dot3(out.velocity, wall_90.normal), 0.0, 1e-5);
        near(out.velocity[2], -3.0, 1e-5);
        assert!(out.pos.x <= 1e-5);
        pos = out.pos;
        vel = out.velocity;
    }
    near(pos.z, -3.0 * DT * 20.0, 1e-4);

    let wall_60 = Plane::slope_x(60.0);
    let out_60 = run(&[wall_60], [0.0; 3], [5.0, -2.0, -3.0], false);
    assert!(out_60.on_wall && !out_60.on_floor && !out_60.on_ceiling);
    near(dot3(out_60.velocity, wall_60.normal), 0.0, 1e-5);
    near(dot3(pos3(out_60.pos), wall_60.normal), 0.0, 1e-5);
    near(out_60.velocity[2], -3.0, 1e-5);
}

#[test]
fn two_wall_corner_creases_and_max_slides_caps() {
    let walls_90 = [
        Plane::new([0.0; 3], [-1.0, 0.0, 0.0]),
        Plane::new([0.0; 3], [0.0, 0.0, -1.0]),
    ];

    let horiz = run(&walls_90, [-0.01, 0.0, -0.01], [5.0, 0.0, 5.0], false);
    assert!(horiz.on_wall && !horiz.on_floor && horiz.slides_used == 2);
    near3(pos3(horiz.pos), [0.0; 3], 1e-5);
    near3(horiz.velocity, [0.0; 3], 1e-5);

    let up = run(&walls_90, [-0.01, 0.0, -0.01], [5.0, 3.0, 5.0], false);
    assert!(up.on_wall && up.slides_used == 2);
    near3(pos3(up.pos), [0.0, 3.0 * DT, 0.0], 1e-5);
    near3(up.velocity, [0.0, 3.0, 0.0], 1e-5);

    let half = 30.0f32.to_radians();
    let acute = [
        Plane::new([0.0; 3], [-half.sin(), 0.0, -half.cos()]),
        Plane::new([0.0; 3], [-half.sin(), 0.0, half.cos()]),
    ];
    let out_acute = run(&acute, [0.0; 3], [6.0, 0.0, 0.0], false);
    assert!(out_acute.on_wall && out_acute.slides_used == 2);
    near3(out_acute.velocity, [0.0; 3], 1e-5);

    struct PerpetualWall(usize);
    impl KinematicCollider for PerpetualWall {
        fn sweep(&mut self, _origin: [f32; 3], motion: [f32; 3], _margin: f32) -> SweepHit {
            let angle = (self.0 as f32) * 0.2;
            self.0 += 1;
            hit([0.0; 3], motion, [-angle.cos(), 0.0, angle.sin()])
        }
    }

    let cfg = SlideConfig::default();
    let mut def_col = PerpetualWall(0);
    let out_def = solve_kinematic_slide(
        WorldPos::ZERO,
        [4.0, 1.0, 0.0],
        false,
        DT,
        &cfg,
        &mut def_col,
    );
    assert_eq!((out_def.slides_used, def_col.0), (4, 4));

    let cfg_over = SlideConfig {
        max_slides: 20,
        ..cfg
    };
    let mut hard_col = PerpetualWall(0);
    let out_hard = solve_kinematic_slide(
        WorldPos::ZERO,
        [4.0, 1.0, 0.0],
        false,
        DT,
        &cfg_over,
        &mut hard_col,
    );
    let cap = SlideConfig::MAX_SLIDES_CAP;
    assert_eq!((out_hard.slides_used, hard_col.0), (cap, usize::from(cap)));
}

#[test]
fn three_plane_corners_terminate_without_ping_pong_or_into_plane_velocity() {
    let overhangs = [
        Plane::floor(0.0),
        Plane::new([0.0; 3], [-0.5, -0.5, -0.70710677]),
        Plane::new([0.0; 3], [-0.5, -0.5, 0.70710677]),
    ];

    for floor_constant_speed in [true, false] {
        let cfg = SlideConfig {
            floor_constant_speed,
            ..SlideConfig::default()
        };
        let (out, _) = run_cfg(&overhangs, [0.0; 3], [6.0, -1.0, 0.0], true, &cfg);
        assert!(out.slides_used <= 3, "ping-ponged: {}", out.slides_used);
        near3(out.velocity, [0.0; 3], 1e-4);
        for plane in &overhangs {
            assert!(dot3(out.velocity, plane.normal) >= -1e-4);
        }
    }

    // Acute walls with floor hit in wall1, floor, wall2 order must remember wall1.
    let half = 30.0f32.to_radians();
    let wall1 = Plane::new([0.0; 3], [-half.sin(), 0.0, -half.cos()]);
    let wall2 = Plane::new([0.0; 3], [-half.sin(), 0.0, half.cos()]);
    let hits = vec![
        hit([0.0; 3], [6.0 * DT, -DT, 0.0], wall1.normal),
        hit([0.0; 3], [4.5 * DT, -DT, -2.598 * DT], [0.0, 1.0, 0.0]),
        hit([0.0; 3], [4.5 * DT, 0.0, -2.598 * DT], wall2.normal),
    ];
    let (out, _) = run_scripted(hits, [0.0; 3], [6.0, -1.0, 0.0], true);
    assert_eq!(out.slides_used, 3);
    near3(out.velocity, [0.0; 3], 1e-4);
}

#[test]
fn anti_parallel_oblique_walls_preserve_corridor_parallel_velocity() {
    let yaw = 1.0f32.to_radians();
    let normal_a = [yaw.cos(), 0.0, yaw.sin()];
    let normal_b = [-yaw.cos(), 0.0, -yaw.sin()];
    let vel = [-3.0, 1.7, -3.0];
    let dot_a = dot3(vel, normal_a);
    let expected = [
        vel[0] - normal_a[0] * dot_a,
        vel[1],
        vel[2] - normal_a[2] * dot_a,
    ];

    let hits = vec![
        hit([0.0; 3], [vel[0] * DT, vel[1] * DT, vel[2] * DT], normal_a),
        hit(
            [0.0; 3],
            [expected[0] * DT, expected[1] * DT, expected[2] * DT],
            normal_b,
        ),
    ];
    let (out, _) = run_scripted(hits, [0.0; 3], vel, false);
    assert!(out.on_wall);
    near3(out.velocity, expected, 1e-4);
    assert!(len3(out.velocity) > 3.0);
}

#[test]
fn ramp_with_guardrail_and_dead_end_walls_avoid_upward_vy_and_bobbing() {
    let cfg = SlideConfig::default();
    let ramp = Plane::slope_x(30.0);
    let guardrail = Plane::new([0.0; 3], [0.0, 0.0, -1.0]);

    for planes in [[ramp, guardrail], [guardrail, ramp]] {
        let mut col = PlaneCollider::new(&planes);
        let mut pos = WorldPos::ZERO;
        let mut vel = [5.0, -1.0, 5.0];
        for _ in 0..20 {
            vel[0] = 5.0;
            vel[2] = 5.0;
            let out = solve_kinematic_slide(pos, vel, true, DT, &cfg, &mut col);
            assert!(out.on_floor && out.on_wall && out.pos.z <= 1e-5);
            near3(out.velocity, [5.0, 0.0, 0.0], 1e-4);
            near(dot3(pos3(out.pos), ramp.normal), 0.0, 1e-4);
            pos = out.pos;
            vel = out.velocity;
        }
        assert!(pos.x > 1.0 && pos.y > 0.5);
    }

    let dead_end = Plane::new([0.05, 0.0, 0.0], [-1.0, 0.0, 0.0]);
    let max_y = 0.05 * 30.0f32.to_radians().tan();
    for planes in [[ramp, dead_end], [dead_end, ramp]] {
        let mut col = PlaneCollider::new(&planes);
        let mut pos = WorldPos::ZERO;
        let mut vel = [6.0, -1.0, 0.0];
        for _ in 0..10 {
            vel[0] = 6.0;
            let out = solve_kinematic_slide(pos, vel, true, DT, &cfg, &mut col);
            assert!(out.on_floor && out.on_wall);
            near3(out.velocity, [0.0; 3], 1e-5);
            near3(pos3(out.pos), [0.05, max_y, 0.0], 1e-5);
            pos = out.pos;
            vel = out.velocity;
        }
    }
}

#[test]
fn ceiling_bonk_cancels_upward_velocity_without_sticking_on_subsequent_fall() {
    let ceil = [Plane::ceiling(2.0)];
    let bonk = run(&ceil, [0.0, 1.95, 0.0], [3.0, 6.0, 0.0], false);
    assert!(bonk.on_ceiling && !bonk.on_floor && !bonk.on_wall);
    near3(pos3(bonk.pos), [3.0 * DT, 2.0, 0.0], 1e-5);
    near3(bonk.velocity, [3.0, 0.0, 0.0], 1e-5);

    let fall = run(&ceil, pos3(bonk.pos), [bonk.velocity[0], -0.3, 0.0], false);
    assert!(!fall.on_ceiling && !fall.on_floor && fall.slides_used == 0 && fall.pos.y < 2.0);
    near(fall.velocity[1], -0.3, 1e-6);
}

#[test]
fn downhill_floor_snap_bounds_upward_rejection_and_jump_exemption() {
    let floor = [Plane::floor(0.0)];

    let snapped = run(&floor, [0.0, 0.10, 0.0], [5.0, 0.0, 0.0], true);
    assert!(snapped.on_floor && snapped.floor_normal == Some([0.0, 1.0, 0.0]));
    near3(pos3(snapped.pos), [5.0 * DT, 0.0, 0.0], 1e-5);

    let far = run(&floor, [0.0, 0.20, 0.0], [5.0, 0.0, 0.0], true);
    assert!(!far.on_floor && far.floor_normal.is_none());
    near(far.pos.y, 0.20, 1e-5);

    let steep = [Plane::new([0.0, -0.05, 0.0], Plane::slope_x(60.0).normal)];
    let out_steep = run(&steep, [0.0, 0.05, 0.0], [0.0; 3], true);
    assert!(!out_steep.on_floor);
    near(out_steep.pos.y, 0.05, 1e-5);

    let out_air = run(&floor, [0.0, 0.10, 0.0], [5.0, 0.0, 0.0], false);
    assert!(!out_air.on_floor);
    near(out_air.pos.y, 0.10, 1e-5);

    let cfg_no_snap = SlideConfig {
        floor_snap_length: 0.0,
        ..SlideConfig::default()
    };
    let (out_zero, _) = run_cfg(
        &floor,
        [0.0, 0.10, 0.0],
        [5.0, 0.0, 0.0],
        true,
        &cfg_no_snap,
    );
    assert!(!out_zero.on_floor);
    near(out_zero.pos.y, 0.10, 1e-5);

    let jump = run(&floor, [0.0; 3], [4.0, 6.5, 0.0], true);
    assert!(!jump.on_floor && jump.floor_normal.is_none());
    near(jump.pos.y, 6.5 * DT, 1e-5);
    near3(jump.velocity, [4.0, 6.5, 0.0], 1e-6);

    let low_ceil = run(
        &[floor[0], Plane::ceiling(0.08)],
        [0.0, 0.02, 0.0],
        [0.0, 6.0, 0.0],
        true,
    );
    assert!(low_ceil.on_ceiling && !low_ceil.on_floor);
    near(low_ceil.pos.y, 0.08, 1e-5);

    // Malformed upward depenetrating snap travel must be rejected.
    let up_hits = vec![
        SweepHit::clear([5.0 * DT, 0.0, 0.0]),
        hit([0.0, 0.5, 0.0], [0.0; 3], [0.0, 1.0, 0.0]),
    ];
    let (out_up, _) = run_scripted(up_hits, [0.0, 0.10, 0.0], [5.0, 0.0, 0.0], true);
    assert!(!out_up.on_floor && out_up.floor_normal.is_none());
    near(out_up.pos.y, 0.10, 1e-5);
}

#[test]
fn malformed_config_bounds_clamp_safely_without_misclassifying_surfaces() {
    let base = SlideConfig::default();

    for low_angle in [0.0, -1.0] {
        let cfg = SlideConfig {
            floor_max_angle_rad: low_angle,
            ..base
        };
        let floor = [Plane::new([0.0; 3], [0.0, 0.99999994, 0.0003])];
        let (out, _) = run_cfg(&floor, [0.0; 3], [2.0, -1.0, 0.0], false, &cfg);
        assert!(out.on_floor && !out.on_wall);
    }

    for high_angle in [FRAC_PI_2, 2.0] {
        let cfg = SlideConfig {
            floor_max_angle_rad: high_angle,
            ..base
        };
        let wall = [Plane::new([0.0; 3], [-1.0, 0.0, 0.0])];
        let (out, _) = run_cfg(&wall, [0.0; 3], [5.0, 0.0, -2.0], false, &cfg);
        assert!(out.on_wall && !out.on_floor && out.floor_normal.is_none());
        near(out.velocity[1], 0.0, 1e-6);
    }

    let cfg_zero = SlideConfig {
        max_slides: 0,
        ..base
    };
    let (moved, col) = run_cfg(&[], [0.0; 3], [4.0, 0.0, 0.0], false, &cfg_zero);
    near(moved.pos.x, 4.0 * DT, 1e-6);
    assert_eq!(col.sweeps, 1);

    let cfg_neg = SlideConfig {
        safe_margin: -0.5,
        floor_snap_length: -0.2,
        ..base
    };
    let (out_neg, col_neg) = run_cfg(
        &[Plane::floor(0.0)],
        [0.0, 0.05, 0.0],
        [3.0, 0.0, 0.0],
        true,
        &cfg_neg,
    );
    assert_eq!(col_neg.last_margin, Some(0.0));
    assert!(!out_neg.on_floor);
    near(out_neg.pos.y, 0.05, 1e-5);
}

#[test]
fn non_finite_inputs_and_zero_dt_fail_safely() {
    let cfg = SlideConfig::default();
    let origin = WorldPos::new(1.0, 2.0, 3.0);
    let vel = [4.0, -1.0, 2.0];

    for bad_dt in [0.0, -DT, f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
        let mut col = PlaneCollider::new(&[]);
        let out = solve_kinematic_slide(origin, vel, true, bad_dt, &cfg, &mut col);
        assert_eq!(
            (out.pos, out.velocity, out.slides_used, col.sweeps),
            (origin, vel, 0, 0)
        );
    }

    for bad_cfg in [
        SlideConfig {
            floor_max_angle_rad: f32::NAN,
            ..cfg
        },
        SlideConfig {
            floor_snap_length: f32::INFINITY,
            ..cfg
        },
        SlideConfig {
            safe_margin: f32::NEG_INFINITY,
            ..cfg
        },
    ] {
        let (out, col) = run_cfg(&[], [1.0, 2.0, 3.0], vel, true, &bad_cfg);
        assert_eq!((out.pos, out.velocity, col.sweeps), (origin, vel, 0));
    }

    let (nan_pos, c1) = run_cfg(&[], [f32::NAN, 1.0, 0.0], vel, true, &cfg);
    assert!(nan_pos.pos.is_finite() && nan_pos.velocity == vel && c1.sweeps == 0);

    let (inf_vel, c2) = run_cfg(&[], [1.0, 2.0, 3.0], [f32::INFINITY, 0.0, 0.0], true, &cfg);
    assert_eq!(
        (inf_vel.pos, inf_vel.velocity, c2.sweeps),
        (origin, [0.0; 3], 0)
    );
}

#[test]
fn degenerate_and_non_finite_collider_hits_fail_safely() {
    let origin = [1.0, 2.0, 3.0];
    let vel = [4.0, -1.0, 2.0];

    for bad_n in [
        [0.0; 3],
        [1e-8, 0.0, 0.0],
        [f32::NAN, 1.0, 0.0],
        [f32::INFINITY, 0.0, 0.0],
        [1e25, 1.0, 0.0],
    ] {
        let (out, calls) = run_scripted(
            vec![hit([0.01, 0.0, 0.0], [0.05, 0.0, 0.0], bad_n)],
            origin,
            vel,
            false,
        );
        assert!(out.pos.is_finite() && out.velocity.iter().all(|v| v.is_finite()));
        assert_eq!((out.slides_used, calls), (1, 1));
    }

    let bad_t = vec![hit([f32::NAN, 0.0, 0.0], [0.05, 0.0, 0.0], [0.0, 1.0, 0.0])];
    let (out_t, calls_t) = run_scripted(bad_t, origin, vel, false);
    assert_eq!(
        (pos3(out_t.pos), out_t.slides_used, calls_t),
        (origin, 0, 1)
    );

    for bad_rem in [[f32::NAN, 0.0, 0.0], [f32::INFINITY, 0.0, 0.0]] {
        let (out, calls) = run_scripted(
            vec![hit([0.02, 0.0, 0.0], bad_rem, [0.0, 1.0, 0.0])],
            origin,
            vel,
            false,
        );
        near3(pos3(out.pos), [1.02, 2.0, 3.0], 1e-6);
        assert!(out.velocity.iter().all(|v| v.is_finite()));
        assert_eq!((out.slides_used, calls), (1, 1));
    }

    let (out_norm, _) = run_scripted(
        vec![hit([0.0; 3], [0.05, -0.02, 0.0], [0.0, 5.0, 0.0])],
        [0.0; 3],
        [3.0, -1.2, 0.0],
        false,
    );
    assert!(out_norm.on_floor && out_norm.floor_normal == Some([0.0, 1.0, 0.0]));
}

#[test]
fn multi_tick_composite_arena_trajectory_is_bit_exact_deterministic() {
    type Digest = ([u32; 3], [u32; 3], bool, bool, bool, Option<[u32; 3]>, u8);
    let digest = |out: SlideOutput| -> Digest {
        (
            pos3(out.pos).map(f32::to_bits),
            out.velocity.map(f32::to_bits),
            out.on_floor,
            out.on_wall,
            out.on_ceiling,
            out.floor_normal.map(|n| n.map(f32::to_bits)),
            out.slides_used,
        )
    };

    let run_arena = || -> Vec<Digest> {
        let cfg = SlideConfig::default();
        let mut col = PlaneCollider::new(&[
            Plane::floor(0.0),
            Plane::new([2.0, 0.0, 0.0], Plane::slope_x(30.0).normal),
            Plane::new([4.0, 0.0, 0.0], [-1.0, 0.0, 0.0]),
            Plane::new([0.0, 0.0, -2.0], [0.0, 0.0, 1.0]),
            Plane::ceiling(2.5),
        ]);
        let mut pos = WorldPos::new(0.0, 0.25, 0.0);
        let mut vel = [0.0f32; 3];
        let mut on_floor = false;
        let mut trace = Vec::with_capacity(180);

        for tick in 0..180u32 {
            match tick {
                0..=59 => (vel[0], vel[2]) = (5.5, -1.5),
                60 => (vel[1], on_floor) = (6.5, false),
                61..=119 => (vel[0], vel[2]) = (4.0, -3.0),
                _ => (vel[0], vel[2]) = (-4.5, 2.0),
            }
            if !on_floor {
                vel[1] -= 22.0 * DT;
            }
            let out = solve_kinematic_slide(pos, vel, on_floor, DT, &cfg, &mut col);
            (pos, vel, on_floor) = (out.pos, out.velocity, out.on_floor);
            trace.push(digest(out));
        }
        trace
    };

    let run_a = run_arena();
    let run_b = run_arena();
    assert_eq!(run_a, run_b);
    assert!(run_a.iter().any(|d| d.2) && run_a.iter().any(|d| d.3));
}
