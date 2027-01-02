//! Cached typed `RefCounted` movement snapshot class refreshed in-place across FFI ticks.

use crate::ecs::features::movement::client::MovementSnapshotBatch;
use godot::{meta::PackedElement, prelude::*};

/// Cached Godot `RefCounted` snapshot holding typed parallel arrays for dirty movement entities.
#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct MovementSnapshot {
    #[var]
    pub tick: i64,
    #[var]
    pub net_ids: PackedInt64Array,
    #[var]
    pub positions: PackedVector3Array,
    #[var]
    pub velocities: PackedVector3Array,
    #[var]
    pub facing_yaws: PackedFloat32Array,
    #[var]
    pub state_flags: PackedByteArray,
    #[var]
    pub ack_ticks: PackedInt32Array,
}

#[godot_api]
impl MovementSnapshot {
    /// Returns the number of entity rows packed in this snapshot.
    #[func]
    pub fn len(&self) -> i64 {
        self.net_ids.len() as i64
    }
    /// Returns `true` when this snapshot contains zero entity rows.
    #[func]
    pub fn is_empty(&self) -> bool {
        self.net_ids.is_empty()
    }
    /// Refreshes all parallel arrays in-place from `batch` without allocating snapshot objects.
    pub fn refresh_from(&mut self, batch: &MovementSnapshotBatch) {
        let to_v3 = |vec: &[f32; 3]| Vector3::new(vec[0], vec[1], vec[2]);
        self.tick = batch.tick as i64;
        fill(&mut self.net_ids, &batch.net_ids, |&id| id);
        fill(&mut self.facing_yaws, &batch.facing_yaws, |&yaw| yaw);
        fill(&mut self.state_flags, &batch.state_flags, |&flag| flag);
        fill(&mut self.positions, &batch.positions, to_v3);
        fill(&mut self.velocities, &batch.velocities, to_v3);
        fill(&mut self.ack_ticks, &batch.ack_ticks, |&tick| tick as i32);
    }
}

fn fill<S, T: PackedElement>(dst: &mut PackedArray<T>, src: &[S], map: fn(&S) -> T) {
    dst.resize(src.len());
    for (slot, item) in dst.as_mut_slice().iter_mut().zip(src) {
        *slot = map(item);
    }
}
