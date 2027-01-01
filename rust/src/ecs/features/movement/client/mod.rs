//! Client-side local movement prediction, tiered reconciliation, and dirty snapshot packing.

pub mod prediction;
pub mod snapshot;

pub use prediction::{
    AuthoritativeCorrection, ClientCorrectionInbox, ClientReconciliationStats, DEADBAND_METERS,
    DEFAULT_BLEND_RATE, HARD_SNAP_METERS, LocalPredicted, PredictedEntityState,
    ReconciliationOffset, ReconciliationOutcome, predict_local_movement_system,
    reconcile_client_predictions_system, reconcile_local_prediction,
};
pub use snapshot::{MovementSnapshotBatch, build_movement_snapshot_system};
