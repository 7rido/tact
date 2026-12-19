//! Platform layer. Real code on macOS; stubs elsewhere so the protocol can be
//! developed and unit-tested on any machine.

#[cfg(target_os = "macos")]
mod ax;
#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
pub use macos::*;

#[cfg(not(target_os = "macos"))]
mod other;
#[cfg(not(target_os = "macos"))]
pub use other::*;

use crate::protocol::Element;

/// What `act` needs from the last `observe` to resolve targets.
pub struct FrameCache {
    pub frame_id: u64,
    pub elements: Vec<Element>,
    /// Image pixel -> screen point factor.
    pub to_screen: f64,
}
