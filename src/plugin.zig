//! Optional Zengy plugins for Foundation resources.
//!
//! Importing `tags`, `zones`, or `reservations` does not require this module or an `App`.

const std = @import("std");
const engine = @import("engine");
const tags = @import("tags");
const zones = @import("zones");
const reservations = @import("reservations");

/// Registers a process-local tag registry resource.
pub const TagsPlugin = struct {
    pub const id = "zengy.foundation.tags";

    pub fn build(app: *engine.App) !void {
        if (app.resources.get(tags.Registry) == null) {
            try app.resources.insert(tags.Registry, tags.Registry.init(app.allocator));
        }
    }
};

/// Registers an empty reservation table resource.
pub const ReservationsPlugin = struct {
    pub const id = "zengy.foundation.reservations";

    pub fn build(app: *engine.App) !void {
        if (app.resources.get(reservations.Table) == null) {
            try app.resources.insert(reservations.Table, reservations.Table.init(app.allocator));
        }
    }
};

/// Registers an empty zone index resource.
pub const ZonesPlugin = struct {
    pub const id = "zengy.foundation.zones";

    pub fn build(app: *engine.App) !void {
        if (app.resources.get(zones.ZoneIndex) == null) {
            try app.resources.insert(zones.ZoneIndex, zones.ZoneIndex.init(app.allocator));
        }
    }
};

test "foundation plugins insert resources into a headless app" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.addPlugin(TagsPlugin);
    try app.addPlugin(ZonesPlugin);
    try app.addPlugin(ReservationsPlugin);
    try app.initialize();
    try std.testing.expect(app.resources.get(tags.Registry) != null);
    try std.testing.expect(app.resources.get(zones.ZoneIndex) != null);
    try std.testing.expect(app.resources.get(reservations.Table) != null);
}
