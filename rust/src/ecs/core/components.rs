//! Cross-cutting shared ECS components used across simulation features.

use std::num::NonZeroU64;

use bevy_ecs::component::Component;

/// Stable non-zero network identifier shared between server, client, and FFI snapshots.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct NetId(NonZeroU64);

impl NetId {
    /// Creates a `NetId` from a raw unsigned integer, rejecting `0`.
    #[must_use]
    pub const fn new(raw: u64) -> Option<Self> {
        match NonZeroU64::new(raw) {
            Some(id) => Some(Self(id)),
            None => None,
        }
    }

    /// Returns the underlying non-zero `u64` value.
    #[must_use]
    pub const fn raw(self) -> u64 {
        self.0.get()
    }

    /// Converts a bit-cast `i64` from FFI storage into a `NetId`, rejecting `0`.
    #[must_use]
    pub const fn from_ffi(raw: i64) -> Option<Self> {
        Self::new(raw as u64)
    }

    /// Bit-casts the underlying `u64` into an `i64` for FFI packed arrays.
    #[must_use]
    pub const fn to_ffi(self) -> i64 {
        self.0.get() as i64
    }
}

/// Authoritative 3D world-space position in meters.
#[derive(Component, Debug, Clone, Copy, PartialEq, Default)]
pub struct WorldPos {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

impl WorldPos {
    pub const ZERO: Self = Self {
        x: 0.0,
        y: 0.0,
        z: 0.0,
    };

    /// Constructs a world-space position from `(x, y, z)` coordinates.
    #[must_use]
    pub const fn new(x: f32, y: f32, z: f32) -> Self {
        Self { x, y, z }
    }

    /// Returns `true` when all three coordinates are finite.
    #[must_use]
    pub fn is_finite(self) -> bool {
        self.x.is_finite() && self.y.is_finite() && self.z.is_finite()
    }

    /// Computes squared Euclidean distance to `other`.
    #[must_use]
    pub fn distance_squared(self, other: Self) -> f32 {
        let dx = self.x - other.x;
        let dy = self.y - other.y;
        let dz = self.z - other.z;
        dx * dx + dy * dy + dz * dz
    }

    /// Computes Euclidean distance to `other`.
    #[must_use]
    pub fn distance(self, other: Self) -> f32 {
        self.distance_squared(other).sqrt()
    }
}

/// Marker component indicating an entity is dead and cannot execute active intents.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Dead;

/// Marker component indicating an entity is stunned and blocked from movement or actions.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Stunned;

/// Bitflag component tracking which replicated state domains changed since the last snapshot.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct DirtySync(u32);

impl DirtySync {
    pub const NONE: u32 = 0;
    pub const TRANSFORM: u32 = 1 << 0;
    pub const VELOCITY: u32 = 1 << 1;
    pub const STATUS: u32 = 1 << 2;
    pub const CAMERA_POLICY: u32 = 1 << 3;

    /// Creates an empty `DirtySync` mask with no dirty flags set.
    #[must_use]
    pub const fn empty() -> Self {
        Self(Self::NONE)
    }

    /// Wraps raw flag bits into a `DirtySync` component.
    #[must_use]
    pub const fn from_bits(bits: u32) -> Self {
        Self(bits)
    }

    /// Returns the raw dirty bitmask.
    #[must_use]
    pub const fn bits(self) -> u32 {
        self.0
    }

    /// Sets all bits present in `flags`.
    pub fn mark(&mut self, flags: u32) {
        self.0 |= flags;
    }

    /// Clears all bits present in `flags`.
    pub fn clear(&mut self, flags: u32) {
        self.0 &= !flags;
    }

    /// Clears every dirty flag.
    pub fn clear_all(&mut self) {
        self.0 = Self::NONE;
    }

    /// Returns `true` when every bit in `flags` is currently set.
    #[must_use]
    pub const fn contains(self, flags: u32) -> bool {
        (self.0 & flags) == flags
    }

    /// Returns `true` when any dirty flag is set.
    #[must_use]
    pub const fn is_dirty(self) -> bool {
        self.0 != Self::NONE
    }
}

/// Authoritative zone or parcel camera-view permission mask and XZ pan bounds.
#[derive(Component, Debug, Clone, Copy, PartialEq)]
pub struct ZoneCameraPolicy {
    pub allowed_view_mask: u32,
    pub default_view_id: u32,
    pub bounds_min_xz: [f32; 2],
    pub bounds_max_xz: [f32; 2],
}

impl ZoneCameraPolicy {
    pub const VIEW_THIRD_PERSON: u32 = 1 << 0;
    pub const VIEW_TACTICAL: u32 = 1 << 1;

    /// Returns `true` when `view_bit` is a single view flag enabled in `allowed_view_mask`.
    #[must_use]
    pub const fn is_view_allowed(self, view_bit: u32) -> bool {
        view_bit.is_power_of_two() && (self.allowed_view_mask & view_bit) != 0
    }

    /// Validates that XZ bounds are finite and ordered and that `default_view_id` is allowed.
    #[must_use]
    pub fn is_valid(self) -> bool {
        let bounds_finite = self.bounds_min_xz[0].is_finite()
            && self.bounds_min_xz[1].is_finite()
            && self.bounds_max_xz[0].is_finite()
            && self.bounds_max_xz[1].is_finite();
        let bounds_ordered = self.bounds_min_xz[0] <= self.bounds_max_xz[0]
            && self.bounds_min_xz[1] <= self.bounds_max_xz[1];
        bounds_finite && bounds_ordered && self.is_view_allowed(self.default_view_id)
    }
}

impl Default for ZoneCameraPolicy {
    fn default() -> Self {
        Self {
            allowed_view_mask: Self::VIEW_THIRD_PERSON,
            default_view_id: Self::VIEW_THIRD_PERSON,
            bounds_min_xz: [0.0, 0.0],
            bounds_max_xz: [0.0, 0.0],
        }
    }
}
