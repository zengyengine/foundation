//! Zones + Fields example: blend a local field into a global field by zone weight.
const std = @import("std");
const fields = @import("fields");
const zones = @import("zones");
const zones_fields = @import("zones_fields");

pub fn main() !void {
    const global = fields.ConstantScalar{ .value = 10 };
    const local = fields.ConstantScalar{ .value = 30 };
    const zone = zones.Zone{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 4 } },
        .blend_distance = 4,
    };

    const inside = zones_fields.blendScalar(global.sampler(), local.sampler(), zone, .{ 0, 0, 0 }, 0);
    const outside = zones_fields.blendScalar(global.sampler(), local.sampler(), zone, .{ 12, 0, 0 }, 0);
    if (inside != 30 or outside != 10) return error.UnexpectedBlend;

    std.debug.print("inside={d:.1} outside={d:.1}\n", .{ inside, outside });
}
