//! Deterministic simulation schedule, phase ordering, and headless world host.

use bevy_ecs::schedule::{
    IntoScheduleConfigs, LogLevel, Schedule, ScheduleBuildError, ScheduleBuildSettings,
    ScheduleLabel, SingleThreadedExecutor, SystemSet,
};
use bevy_ecs::world::World;

use crate::ecs::core::components::NetId;
use crate::ecs::core::resources::{SimMode, SimRng, SimTime};

/// Label identifying the fixed-tick simulation schedule.
#[derive(ScheduleLabel, Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct SimSchedule;

/// Ordered execution phases for every fixed simulation tick.
#[derive(SystemSet, Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SimPhase {
    NetIn,
    Validate,
    Execute,
    Physics,
    NetOut,
}

/// Builds a single-threaded, ambiguity-checked schedule with the five chained simulation phases.
#[must_use]
pub fn build_sim_schedule() -> Schedule {
    let mut schedule = Schedule::new(SimSchedule);
    schedule.set_executor(SingleThreadedExecutor::new());
    schedule.set_build_settings(ScheduleBuildSettings {
        ambiguity_detection: LogLevel::Error,
        ..Default::default()
    });
    schedule.configure_sets(
        (
            SimPhase::NetIn,
            SimPhase::Validate,
            SimPhase::Execute,
            SimPhase::Physics,
            SimPhase::NetOut,
        )
            .chain(),
    );
    schedule
}

/// Headless simulation host owning a `World` and deterministic `Schedule`.
pub struct SimKernel {
    world: World,
    schedule: Schedule,
}

impl SimKernel {
    /// Creates a new simulation kernel using `SimTime::DEFAULT_FIXED_DT`.
    #[must_use]
    pub fn new(mode: SimMode, seed: u64) -> Self {
        Self::from_parts(mode, seed, SimTime::default())
    }

    /// Creates a new simulation kernel with a custom `fixed_dt`, returning `None` if invalid.
    #[must_use]
    pub fn try_with_fixed_dt(mode: SimMode, seed: u64, fixed_dt: f32) -> Option<Self> {
        let time = SimTime::try_new(fixed_dt)?;
        Some(Self::from_parts(mode, seed, time))
    }

    fn from_parts(mode: SimMode, seed: u64, time: SimTime) -> Self {
        let mut world = World::new();
        world.insert_resource(mode);
        world.insert_resource(time);
        world.insert_resource(SimRng::from_seed(seed));
        let schedule = build_sim_schedule();
        Self { world, schedule }
    }

    /// Returns an immutable reference to the underlying ECS `World`.
    #[must_use]
    pub fn world(&self) -> &World {
        &self.world
    }

    /// Returns a mutable reference to the underlying ECS `World`.
    pub fn world_mut(&mut self) -> &mut World {
        &mut self.world
    }

    /// Returns an immutable reference to the simulation `Schedule`.
    #[must_use]
    pub fn schedule(&self) -> &Schedule {
        &self.schedule
    }

    /// Returns a mutable reference to the simulation `Schedule` for system registration.
    pub fn schedule_mut(&mut self) -> &mut Schedule {
        &mut self.schedule
    }

    /// Returns the current simulation tick counter.
    #[must_use]
    pub fn tick(&self) -> u64 {
        self.world
            .get_resource::<SimTime>()
            .map_or(0, |time| time.tick())
    }

    /// Builds and validates the schedule graph, surfacing ambiguity or cycle errors.
    pub fn initialize(&mut self) -> Result<(), ScheduleBuildError> {
        self.schedule.initialize(&mut self.world)?;
        Ok(())
    }

    /// Initializes the schedule if modified, runs one simulation tick, and advances `SimTime`.
    pub fn step(&mut self) -> Result<u64, ScheduleBuildError> {
        self.schedule.initialize(&mut self.world)?;
        self.schedule.run(&mut self.world);
        let completed_tick = if let Some(mut time) = self.world.get_resource_mut::<SimTime>() {
            time.advance();
            time.tick()
        } else {
            0
        };
        Ok(completed_tick)
    }
}

/// Collects `(NetId, T)` items sorted strictly by `NetId` to remove archetype iteration dependence.
#[must_use]
pub fn collect_sorted_by_net_id<T>(iter: impl IntoIterator<Item = (NetId, T)>) -> Vec<(NetId, T)> {
    let mut items: Vec<(NetId, T)> = iter.into_iter().collect();
    items.sort_by_key(|(net_id, _)| *net_id);
    items
}
