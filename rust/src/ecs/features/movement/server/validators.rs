//! Authoritative server-side movement intent validation, tick cursoring, and rejection logging.

use std::collections::HashMap;
use std::vec::Drain;

use bevy_ecs::component::Component;
use bevy_ecs::entity::Entity;
use bevy_ecs::query::Has;
use bevy_ecs::resource::Resource;
use bevy_ecs::system::{Query, ResMut};

use crate::ecs::core::{Dead, NetId, Stunned};
use crate::ecs::features::movement::shared::{
    MoveIntent, MovementConfig, MovementError, clamp_raw_input, wrap_angle_radians,
};
use crate::ecs::features::movement::tick_is_after;

const VALID_INTENT_FLAGS: u8 =
    MoveIntent::FLAG_SPRINT | MoveIntent::FLAG_JUMP_PRESSED | MoveIntent::FLAG_STRAFE_LOCK;

/// Tracks the most recent validated client input tick processed by the authoritative server.
#[derive(Component, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ServerTickCursor {
    pub last_processed_tick: Option<u32>,
}

/// Queue resource buffering incoming `(NetId, MoveIntent)` pairs until the validate phase runs.
#[derive(Resource, Debug, Clone, PartialEq, Default)]
pub struct AuthoritativeIntentInbox {
    intents: Vec<(NetId, MoveIntent)>,
}

impl AuthoritativeIntentInbox {
    /// Enqueues an incoming movement intent for the target entity.
    pub fn push(&mut self, net_id: NetId, intent: MoveIntent) {
        self.intents.push((net_id, intent));
    }

    /// Drains all buffered intents in FIFO arrival order.
    pub fn drain_all(&mut self) -> Drain<'_, (NetId, MoveIntent)> {
        self.intents.drain(..)
    }

    /// Returns the number of queued intents.
    #[must_use]
    pub fn len(&self) -> usize {
        self.intents.len()
    }

    /// Returns `true` when no intents are queued.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.intents.is_empty()
    }
}

/// Structured audit entry emitted when a movement intent, command, or step fails validation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MovementRejection {
    pub net_id: NetId,
    pub input_tick: u32,
    pub error: MovementError,
}

/// Bounded log resource collecting recent movement validation and command rejections.
#[derive(Resource, Debug, Clone, PartialEq, Eq)]
pub struct MovementRejectionLog {
    entries: Vec<MovementRejection>,
    max_entries: usize,
}

impl MovementRejectionLog {
    pub const DEFAULT_MAX_ENTRIES: usize = 256;

    /// Creates a bounded rejection log retaining at most `max_entries` newest records.
    #[must_use]
    pub fn with_max_entries(max_entries: usize) -> Self {
        Self {
            entries: Vec::new(),
            max_entries,
        }
    }

    /// Appends a rejection entry, evicting the oldest entry if the capacity bound is reached.
    pub fn push(&mut self, rejection: MovementRejection) {
        if self.max_entries == 0 {
            return;
        }
        if self.entries.len() >= self.max_entries {
            self.entries.remove(0);
        }
        self.entries.push(rejection);
    }

    /// Returns all currently recorded rejection entries in insertion order.
    #[must_use]
    pub fn entries(&self) -> &[MovementRejection] {
        &self.entries
    }

    /// Clears all recorded rejection entries while retaining allocated capacity.
    pub fn clear(&mut self) {
        self.entries.clear();
    }

    /// Returns the number of currently recorded rejection entries.
    #[must_use]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Returns `true` when no rejections are currently recorded.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

impl Default for MovementRejectionLog {
    fn default() -> Self {
        Self::with_max_entries(Self::DEFAULT_MAX_ENTRIES)
    }
}

/// Validates and sanitizes an incoming client `MoveIntent` against actor status, config, and tick monotonicity.
pub fn validate_move_intent(
    intent: MoveIntent,
    last_tick: Option<u32>,
    blocked: bool,
    config: &MovementConfig,
) -> Result<MoveIntent, MovementError> {
    if blocked {
        return Err(MovementError::ActorBlocked);
    }
    if !config.is_valid() {
        return Err(MovementError::InvalidConfig);
    }
    if !intent.is_finite() {
        return Err(MovementError::NonFiniteInput);
    }
    if let Some(prev) = last_tick
        && !tick_is_after(intent.input_tick, prev)
    {
        return Err(MovementError::StaleInputTick);
    }

    let [raw_x, raw_y] = clamp_raw_input(intent.raw_x, intent.raw_y)?;
    let camera_yaw = wrap_angle_radians(intent.camera_yaw);
    let flags = intent.flags & VALID_INTENT_FLAGS;

    Ok(MoveIntent {
        input_tick: intent.input_tick,
        raw_x,
        raw_y,
        camera_yaw,
        flags,
    })
}

type ValidateIntentRow = (
    Entity,
    &'static NetId,
    &'static mut MoveIntent,
    &'static mut ServerTickCursor,
    &'static MovementConfig,
    Has<Dead>,
    Has<Stunned>,
);

/// Drains `AuthoritativeIntentInbox` deterministically by `NetId` and FIFO order, preserving coalesced jump edges.
pub fn validate_movement_intents_system(
    mut inbox: ResMut<AuthoritativeIntentInbox>,
    mut rejections: ResMut<MovementRejectionLog>,
    mut query: Query<ValidateIntentRow>,
) {
    if inbox.is_empty() {
        return;
    }

    let mut pending: Vec<(NetId, MoveIntent)> = inbox.drain_all().collect();
    pending.sort_by_key(|(net_id, _)| *net_id);

    let entity_by_net_id: HashMap<NetId, Entity> = query
        .iter()
        .map(|(entity, net_id, ..)| (*net_id, entity))
        .collect();

    let mut active_net_id: Option<NetId> = None;
    let mut preserved_jump = false;

    for (net_id, incoming) in pending {
        if active_net_id != Some(net_id) {
            active_net_id = Some(net_id);
            preserved_jump = false;
        }

        let Some(&entity) = entity_by_net_id.get(&net_id) else {
            continue;
        };
        let Ok((_, _, mut intent, mut cursor, config, is_dead, is_stunned)) = query.get_mut(entity)
        else {
            continue;
        };

        match validate_move_intent(
            incoming,
            cursor.last_processed_tick,
            is_dead || is_stunned,
            config,
        ) {
            Ok(mut sanitized) => {
                if preserved_jump {
                    sanitized.flags |= MoveIntent::FLAG_JUMP_PRESSED;
                } else if sanitized.jump_pressed() {
                    preserved_jump = true;
                }
                *intent = sanitized;
                cursor.last_processed_tick = Some(sanitized.input_tick);
            }
            Err(error) => {
                rejections.push(MovementRejection {
                    net_id,
                    input_tick: incoming.input_tick,
                    error,
                });
                if matches!(
                    error,
                    MovementError::ActorBlocked | MovementError::NonFiniteInput
                ) {
                    *intent = MoveIntent::ZERO;
                    preserved_jump = false;
                }
            }
        }
    }
}
