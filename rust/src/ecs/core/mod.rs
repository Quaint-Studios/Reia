//! Shared headless ECS kernel primitives, resources, and deterministic schedule builder.

pub mod components;
pub mod resources;
pub mod schedule;

pub use components::{Dead, DirtySync, NetId, Stunned, WorldPos, ZoneCameraPolicy};
pub use resources::{SimMode, SimRng, SimTime};
pub use schedule::{
    SimKernel, SimPhase, SimSchedule, build_sim_schedule, collect_sorted_by_net_id,
};
