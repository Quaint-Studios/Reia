//! Authoritative server movement validation and execution systems.

pub mod execution;
pub mod validators;

pub use execution::{apply_movement_commands_system, execute_authoritative_movement_system};
pub use validators::{
    AuthoritativeIntentInbox, MovementRejection, MovementRejectionLog, ServerTickCursor,
    validate_move_intent, validate_movement_intents_system,
};
