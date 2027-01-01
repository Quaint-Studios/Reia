//! Shared simulation resources for runtime topology, fixed-step time, and seeded PRNG.

use bevy_ecs::resource::Resource;

/// Execution topology governing whether authoritative and client-prediction systems run.
#[derive(Resource, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum SimMode {
    #[default]
    Standalone,
    OnlineClient,
    DedicatedServer,
    ListenHost,
}

impl SimMode {
    /// Returns `true` when this instance executes authoritative simulation systems.
    #[must_use]
    pub const fn is_authoritative(self) -> bool {
        matches!(
            self,
            Self::Standalone | Self::DedicatedServer | Self::ListenHost
        )
    }

    /// Returns `true` when this instance executes local client prediction systems.
    #[must_use]
    pub const fn runs_client_prediction(self) -> bool {
        matches!(
            self,
            Self::Standalone | Self::OnlineClient | Self::ListenHost
        )
    }
}

/// Fixed-timestep simulation clock tracking completed ticks and step duration.
#[derive(Resource, Debug, Clone, Copy, PartialEq)]
pub struct SimTime {
    tick: u64,
    fixed_dt: f32,
}

impl SimTime {
    pub const DEFAULT_FIXED_DT: f32 = 1.0 / 60.0;

    /// Constructs a `SimTime` starting at tick `0`, rejecting non-finite or non-positive `fixed_dt`.
    #[must_use]
    pub fn try_new(fixed_dt: f32) -> Option<Self> {
        if fixed_dt.is_finite() && fixed_dt > 0.0 {
            Some(Self { tick: 0, fixed_dt })
        } else {
            None
        }
    }

    /// Returns the current simulation tick counter.
    #[must_use]
    pub const fn tick(self) -> u64 {
        self.tick
    }

    /// Returns the fixed simulation timestep in seconds.
    #[must_use]
    pub const fn fixed_dt(self) -> f32 {
        self.fixed_dt
    }

    /// Returns elapsed simulation time in seconds based on `tick * fixed_dt`.
    #[must_use]
    pub fn elapsed_seconds(self) -> f64 {
        (self.tick as f64) * f64::from(self.fixed_dt)
    }

    /// Advances the tick counter by one fixed step.
    pub fn advance(&mut self) {
        self.tick = self.tick.saturating_add(1);
    }
}

impl Default for SimTime {
    fn default() -> Self {
        Self {
            tick: 0,
            fixed_dt: Self::DEFAULT_FIXED_DT,
        }
    }
}

/// Deterministic zero-dependency `Xoshiro256++` PRNG seeded via `SplitMix64`.
#[derive(Resource, Debug, Clone, PartialEq, Eq)]
pub struct SimRng {
    state: [u64; 4],
}

impl SimRng {
    /// Seeds a deterministic `Xoshiro256++` generator from a 64-bit seed via `SplitMix64`.
    #[must_use]
    pub fn from_seed(seed: u64) -> Self {
        let mut sm = seed;
        let state = [
            splitmix64(&mut sm),
            splitmix64(&mut sm),
            splitmix64(&mut sm),
            splitmix64(&mut sm),
        ];
        Self { state }
    }

    /// Generates the next uniformly distributed 64-bit unsigned integer.
    pub fn next_u64(&mut self) -> u64 {
        let result = self.state[0]
            .wrapping_add(self.state[3])
            .rotate_left(23)
            .wrapping_add(self.state[0]);

        let t = self.state[1] << 17;

        self.state[2] ^= self.state[0];
        self.state[3] ^= self.state[1];
        self.state[1] ^= self.state[2];
        self.state[0] ^= self.state[3];

        self.state[2] ^= t;
        self.state[3] = self.state[3].rotate_left(45);

        result
    }

    /// Generates a uniformly distributed `f32` in the half-open interval `[0.0, 1.0)`.
    pub fn next_f32(&mut self) -> f32 {
        const SCALE: f32 = 1.0 / ((1u32 << 24) as f32);
        ((self.next_u64() >> 40) as u32) as f32 * SCALE
    }

    /// Generates an unbiased `u32` in `[0, upper_exclusive)`, returning `0` when `upper_exclusive <= 1`.
    pub fn next_range_u32(&mut self, upper_exclusive: u32) -> u32 {
        if upper_exclusive <= 1 {
            return 0;
        }
        let bound = u64::from(upper_exclusive);
        let threshold = (1u64 << 32) % bound;
        loop {
            let raw = (self.next_u64() >> 32) as u32;
            let product = u64::from(raw) * bound;
            let low = product as u32;
            if u64::from(low) >= threshold {
                return (product >> 32) as u32;
            }
        }
    }

    /// Generates a deterministic `f32` within `[min, max]`, clamping safely on degenerate inputs.
    pub fn next_range_f32(&mut self, min: f32, max: f32) -> f32 {
        if !min.is_finite() || !max.is_finite() {
            return if min.is_finite() { min } else { 0.0 };
        }
        if min >= max {
            return min;
        }
        let t = f64::from(self.next_f32());
        let span = f64::from(max) - f64::from(min);
        ((f64::from(min) + span * t) as f32).clamp(min, max)
    }
}

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}
