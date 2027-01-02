//! Engine-agnostic iterative kinematic sweep-and-slide solver and collider trait.

use crate::ecs::core::WorldPos;
use std::f32::consts::{FRAC_PI_2, FRAC_PI_4};

type Vec3 = [f32; 3];

/// Result of a single kinematic sweep query along a motion vector.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SweepHit {
    pub collided: bool,
    pub travel: [f32; 3],
    pub remainder: [f32; 3],
    pub normal: [f32; 3],
}

impl SweepHit {
    /// Returns an unobstructed sweep result traveling the full `motion`.
    pub const fn clear(motion: [f32; 3]) -> Self {
        Self {
            collided: false,
            travel: motion,
            remainder: [0.0; 3],
            normal: [0.0; 3],
        }
    }
}

/// Engine-agnostic collision sweep seam implemented by physics adapters or analytic test colliders.
pub trait KinematicCollider {
    /// Sweeps a body from `origin` along `motion` with recovery `margin`.
    fn sweep(&mut self, origin: [f32; 3], motion: [f32; 3], margin: f32) -> SweepHit;
}

/// Tuning parameters for slide iterations (clamped to `1..=MAX_SLIDES_CAP`), slopes, and snapping.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SlideConfig {
    pub max_slides: u8,
    pub floor_max_angle_rad: f32,
    pub floor_constant_speed: bool,
    pub floor_snap_length: f32,
    pub safe_margin: f32,
}

impl SlideConfig {
    /// Hard upper bound on slide iterations per tick.
    pub const MAX_SLIDES_CAP: u8 = 6;
}

impl Default for SlideConfig {
    fn default() -> Self {
        Self {
            max_slides: 4,
            floor_max_angle_rad: FRAC_PI_4,
            floor_constant_speed: true,
            floor_snap_length: 0.15,
            safe_margin: 0.001,
        }
    }
}

/// Resulting position, velocity, surface contact flags, and slide count from a kinematic solve.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct SlideOutput {
    pub pos: WorldPos,
    pub velocity: [f32; 3],
    pub on_floor: bool,
    pub on_wall: bool,
    pub on_ceiling: bool,
    pub floor_normal: Option<[f32; 3]>,
    pub slides_used: u8,
}

/// Advances `origin` along `velocity * dt` via iterative sweep-and-slide and optional floor snap.
pub fn solve_kinematic_slide<C: KinematicCollider>(
    origin: WorldPos,
    velocity: [f32; 3],
    was_on_floor: bool,
    dt: f32,
    config: &SlideConfig,
    collider: &mut C,
) -> SlideOutput {
    let mut out = SlideOutput {
        pos: Some(origin).filter(|p| p.is_finite()).unwrap_or_default(),
        velocity: Some(velocity).filter(|&v| finite3(v)).unwrap_or_default(),
        ..SlideOutput::default()
    };
    let motion = add_scaled([0.0; 3], velocity, dt);
    let snap = config.floor_snap_length;
    let cfg_ok = finite3([config.floor_max_angle_rad, snap, config.safe_margin]);
    if dt > 0.0 && origin.is_finite() && finite3(motion) && cfg_ok {
        let min_y = f32::clamp(config.floor_max_angle_rad, 0.01, FRAC_PI_2 - 0.01).cos();
        let margin = config.safe_margin.max(0.0);
        let mut pos = slide(&mut out, motion, min_y, margin, config, collider);
        let can_snap = was_on_floor && out.floor_normal.is_none() && velocity[1] <= 0.0;
        if can_snap && out.velocity[1] <= 0.0 && snap > 0.0 {
            let hit = collider.sweep(pos, [0.0, -snap, 0.0], margin);
            let snapped = add_scaled(pos, hit.travel, 1.0);
            let snap_ok = hit.collided && hit.travel[1] <= 0.0 && finite3(snapped);
            if snap_ok && let Some(normal) = normalize(hit.normal).filter(|n| n[1] >= min_y) {
                pos = snapped;
                out.floor_normal = Some(normal);
            }
        }
        out.pos = WorldPos::new(pos[0], pos[1], pos[2]);
        out.on_floor = out.floor_normal.is_some();
        out.velocity[1] = out.velocity[1].max(if out.on_floor { 0.0 } else { out.velocity[1] });
    }
    out
}

fn slide<C: KinematicCollider>(
    out: &mut SlideOutput,
    mut motion: Vec3,
    min_y: f32,
    margin: f32,
    config: &SlideConfig,
    collider: &mut C,
) -> Vec3 {
    let mut pos = [out.pos.x, out.pos.y, out.pos.z];
    let max_slides = config.max_slides.clamp(1, SlideConfig::MAX_SLIDES_CAP);
    let slope = config.floor_constant_speed;
    let mut plane_buf = [[0.0; 3]; SlideConfig::MAX_SLIDES_CAP as usize];
    let mut walls = [[0.0; 3]; SlideConfig::MAX_SLIDES_CAP as usize];
    let mut n_walls = 0;
    while out.slides_used < max_slides && dot(motion, motion) > 1e-8 {
        let hit = collider.sweep(pos, motion, margin);
        let next = add_scaled(pos, hit.travel, 1.0);
        let next_ok = finite3(next);
        pos = if next_ok { next } else { pos };
        out.slides_used += u8::from(next_ok && hit.collided);
        let hit_ok = next_ok && hit.collided && finite3(hit.remainder);
        let Some(normal) = hit_ok.then(|| normalize(hit.normal)).flatten() else {
            break;
        };
        plane_buf[usize::from(out.slides_used) - 1] = normal;
        out.on_ceiling |= normal[1] <= -min_y;
        out.floor_normal = (normal[1] >= min_y).then_some(normal).or(out.floor_normal);
        if normal[1].abs() < min_y {
            walls[n_walls] = normalize([normal[0], 0.0, normal[2]]).unwrap_or_default();
            n_walls += 1;
        }
        let planes = &plane_buf[..usize::from(out.slides_used)];
        motion = on_hit(out, hit.remainder, slope, &walls[..n_walls], planes);
    }
    out.on_wall = n_walls > 0;
    pos
}

fn on_hit(out: &mut SlideOutput, rem: Vec3, slope: bool, walls: &[Vec3], planes: &[Vec3]) -> Vec3 {
    let grounded = !out.on_ceiling && out.velocity[1] <= 0.0;
    let floor = out.floor_normal.filter(|_| grounded);
    let keep_horiz = floor.is_some() && (slope || !walls.is_empty());
    out.velocity[1] = if keep_horiz { 0.0 } else { out.velocity[1] };
    out.velocity = clip_to_planes(out.velocity, if keep_horiz { walls } else { planes });
    let clears = |cand| planes.iter().all(|&plane| dot(cand, plane) >= -1e-5);
    let clipped = clip_to_planes(rem, planes);
    if let Some(floor_n @ [_, fy, _]) = floor.filter(|_| slope && !clears(rem)) {
        let horiz = clip_to_planes([rem[0], 0.0, rem[2]], walls);
        let tan = [horiz[0] * fy, -dot(horiz, floor_n), horiz[2] * fy];
        let len = dot(horiz, horiz).sqrt();
        let sloped = normalize(tan).map_or([0.0; 3], |axis| add_scaled([0.0; 3], axis, len));
        return if clears(sloped) { sloped } else { clipped };
    }
    clipped
}

fn clip_to_planes(vec: Vec3, planes: &[Vec3]) -> Vec3 {
    let Some((&newest @ [bx, by, bz], earlier)) = planes.split_last() else {
        return vec;
    };
    let clears = |cand| planes.iter().all(|&plane| dot(cand, plane) >= -1e-5);
    let single = add_scaled(vec, newest, -dot(vec, newest).min(0.0));
    let crease = |[ax, ay, az]: Vec3| {
        let raw = [ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx];
        let axis = normalize(raw).filter(|_| dot([ax, ay, az], newest).abs() <= 0.999)?;
        Some(add_scaled([0.0; 3], axis, dot(vec, axis))).filter(|&cand| clears(cand))
    };
    let init = if clears(single) { single } else { [0.0; 3] };
    let iter = earlier.iter().copied().filter_map(crease);
    iter.fold(init, |a, b| if dot(a, a) >= dot(b, b) { a } else { b })
}

fn add_scaled(a: Vec3, b: Vec3, s: f32) -> Vec3 {
    [a[0] + b[0] * s, a[1] + b[1] * s, a[2] + b[2] * s]
}

fn finite3(vec: Vec3) -> bool {
    vec.iter().all(|v| v.is_finite())
}

fn dot(a: Vec3, b: Vec3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn normalize(vec: Vec3) -> Option<Vec3> {
    let sq = dot(vec, vec);
    let unit = add_scaled([0.0; 3], vec, sq.sqrt().recip());
    (sq.is_finite() && sq > 1e-12 && finite3(unit)).then_some(unit)
}
