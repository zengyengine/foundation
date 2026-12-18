//! Consumer fixture: a tool can import Zones without starting a Zengy App.
const std = @import("std");
const zones = @import("zones");

pub fn main() !void {
    const zone = zones.Zone{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 4 } },
        .blend_distance = 2,
    };
    if (!(zone.sampleWeight(.{ 0, 0, 0 }) == 1)) return error.UnexpectedWeight;
    std.debug.print("zones-only consumer ok\n", .{});
}
