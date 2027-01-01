//! Dirty-only batched movement snapshot packing and area-of-interest filtering.

use bevy_ecs::entity::Entity;
use bevy_ecs::query::Has;
use bevy_ecs::resource::Resource;
use bevy_ecs::system::{Query, Res, ResMut};

use crate::ecs::core::{
    Dead, DirtySync, NetId, SimTime, Stunned, WorldPos, collect_sorted_by_net_id,
};
use crate::ecs::features::movement::client::prediction::ReconciliationOffset;
use crate::ecs::features::movement::server::ServerTickCursor;
use crate::ecs::features::movement::shared::{MoveIntent, VelocityState};

const MOVEMENT_DIRTY_MASK: u32 = DirtySync::TRANSFORM | DirtySync::VELOCITY | DirtySync::STATUS;

/// Flat parallel array batch of dirty movement entities prepared for FFI or network emission.
#[derive(Resource, Debug, Clone, PartialEq, Default)]
pub struct MovementSnapshotBatch {
    pub tick: u64,
    pub net_ids: Vec<i64>,
    pub positions: Vec<[f32; 3]>,
    pub velocities: Vec<[f32; 3]>,
    pub facing_yaws: Vec<f32>,
    pub state_flags: Vec<u8>,
    pub ack_ticks: Vec<u32>,
}

impl MovementSnapshotBatch {
    pub const STATE_ON_FLOOR: u8 = 1 << 0;
    pub const STATE_HARD_SNAP: u8 = 1 << 1;
    pub const STATE_DEAD: u8 = 1 << 2;
    pub const STATE_STUNNED: u8 = 1 << 3;

    /// Clears all parallel rows while preserving allocated buffer capacities.
    pub fn clear(&mut self) {
        self.tick = 0;
        self.net_ids.clear();
        self.positions.clear();
        self.velocities.clear();
        self.facing_yaws.clear();
        self.state_flags.clear();
        self.ack_ticks.clear();
    }

    /// Returns the number of packed entity rows in this batch.
    #[must_use]
    pub fn len(&self) -> usize {
        self.net_ids.len()
    }

    /// Returns `true` when no entity rows are packed in this batch.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.net_ids.is_empty()
    }

    /// Returns a new snapshot batch containing only rows within `radius` meters of `center`.
    #[must_use]
    pub fn filter_aoi(&self, center: WorldPos, radius: f32) -> Self {
        let mut filtered = Self {
            tick: self.tick,
            ..Self::default()
        };
        if !center.is_finite() || !radius.is_finite() || radius < 0.0 {
            return filtered;
        }

        let radius_sq = f64::from(radius) * f64::from(radius);
        let count = self
            .net_ids
            .len()
            .min(self.positions.len())
            .min(self.velocities.len())
            .min(self.facing_yaws.len())
            .min(self.state_flags.len())
            .min(self.ack_ticks.len());

        for idx in 0..count {
            let (Some(&net_id), Some(&pos), Some(&vel), Some(&yaw), Some(&flags), Some(&ack_tick)) = (
                self.net_ids.get(idx),
                self.positions.get(idx),
                self.velocities.get(idx),
                self.facing_yaws.get(idx),
                self.state_flags.get(idx),
                self.ack_ticks.get(idx),
            ) else {
                break;
            };

            let dx = f64::from(pos[0]) - f64::from(center.x);
            let dy = f64::from(pos[1]) - f64::from(center.y);
            let dz = f64::from(pos[2]) - f64::from(center.z);
            if dx * dx + dy * dy + dz * dz <= radius_sq {
                filtered.net_ids.push(net_id);
                filtered.positions.push(pos);
                filtered.velocities.push(vel);
                filtered.facing_yaws.push(yaw);
                filtered.state_flags.push(flags);
                filtered.ack_ticks.push(ack_tick);
            }
        }

        filtered
    }
}

type SnapshotRow = (
    Entity,
    &'static NetId,
    &'static WorldPos,
    &'static VelocityState,
    &'static mut DirtySync,
    Option<&'static ServerTickCursor>,
    Option<&'static MoveIntent>,
    Option<&'static mut ReconciliationOffset>,
    Has<Dead>,
    Has<Stunned>,
);

/// Packs dirty movement entities sorted strictly by `NetId` and clears only movement dirty flags.
pub fn build_movement_snapshot_system(
    time: Res<SimTime>,
    mut batch: ResMut<MovementSnapshotBatch>,
    mut query: Query<SnapshotRow>,
) {
    batch.clear();
    batch.tick = time.tick();

    let dirty_entities = collect_sorted_by_net_id(query.iter().filter_map(
        |(entity, net_id, _, _, dirty, ..)| {
            ((dirty.bits() & MOVEMENT_DIRTY_MASK) != 0).then_some((*net_id, entity))
        },
    ));

    for (net_id, entity) in dirty_entities {
        let Ok((_, _, pos, vel, mut dirty, cursor, intent, offset, is_dead, is_stunned)) =
            query.get_mut(entity)
        else {
            continue;
        };

        let (vis_pos, hard_snapped) = match offset {
            Some(mut off) => {
                let [ox, oy, oz] = off.finite_offset();
                let snapped = off.hard_snapped;
                off.hard_snapped = false;
                ([pos.x + ox, pos.y + oy, pos.z + oz], snapped)
            }
            None => ([pos.x, pos.y, pos.z], false),
        };

        let mut flags = 0u8;
        if vel.on_floor {
            flags |= MovementSnapshotBatch::STATE_ON_FLOOR;
        }
        if hard_snapped {
            flags |= MovementSnapshotBatch::STATE_HARD_SNAP;
        }
        if is_dead {
            flags |= MovementSnapshotBatch::STATE_DEAD;
        }
        if is_stunned {
            flags |= MovementSnapshotBatch::STATE_STUNNED;
        }

        let ack_tick = cursor
            .and_then(|c| c.last_processed_tick)
            .or_else(|| intent.map(|i| i.input_tick))
            .unwrap_or(0);

        batch.net_ids.push(net_id.to_ffi());
        batch.positions.push(vis_pos);
        batch.velocities.push([vel.vx, vel.vy, vel.vz]);
        batch.facing_yaws.push(vel.facing_yaw);
        batch.state_flags.push(flags);
        batch.ack_ticks.push(ack_tick);

        dirty.clear(MOVEMENT_DIRTY_MASK);
    }
}
