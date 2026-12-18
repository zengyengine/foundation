//! zengy-foundation public facade.
//!
//! Each module is also exposed as its own Zig module (`tags`, `zones`, ...).
//! Algorithms depend only on `std` and can run without a Zengy `App`.

/// Shared vector helpers.
pub const math = @import("math");
/// Hierarchical semantic tags.
pub const tags = @import("tags");
/// Spatial regions and influence weights.
pub const zones = @import("zones");
/// Scalar and vector field sampling.
pub const fields = @import("fields");
/// Optional Zones + Fields composition.
pub const zones_fields = @import("zones_fields");
/// Deterministic value modifiers.
pub const modifiers = @import("modifiers");
/// Reusable condition evaluation.
pub const conditions = @import("conditions");
/// Exclusive and shared resource reservations.
pub const reservations = @import("reservations");

test {
    _ = math;
    _ = tags;
    _ = zones;
    _ = fields;
    _ = zones_fields;
    _ = modifiers;
    _ = conditions;
    _ = reservations;
}
