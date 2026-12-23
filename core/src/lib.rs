//! Game-independent core of the DCS <-> Arma 3 bridge.
//!
//! Nothing in here touches Arma or DCS, so it builds and tests on any OS
//! (Windows, macOS, Linux). The Arma extension crate wraps it.

pub mod cot;
pub mod crew;
pub mod messages;
pub mod srs;
pub mod transform;
pub mod weapon_map;

pub use crew::{Crew, Verdict};
pub use messages::{arma_to_wire, to_sqf, DcsMsg, SeqTracker};
pub use transform::{Transform, TransformError};
pub use weapon_map::{Mapped, WeaponMap};
