//! Zones example: sample influence, pick the highest-priority overlap, and track enter/exit.
const std = @import("std");
const zones = @import("zones");

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const cave = zones.Zone{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 20 } },
        .blend_distance = 5,
        .priority = 10,
    };
    const inside = cave.sampleWeight(.{ 8, 0, 0 });
    const edge = cave.sampleWeight(.{ 22.5, 0, 0 });

    var index = zones.ZoneIndex.init(allocator);
    defer index.deinit();
    _ = try index.add(.{
        .shape = .{ .aabb = .{ .min = .{ -4, -1, -4 }, .max = .{ 4, 3, 4 } } },
        .priority = 1,
    });
    const safe = try index.add(.{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 6 } },
        .priority = 4,
    });
    const best = index.sampleBest(.{ 0, 1, 0 }) orelse return error.MissingZone;

    var occupancy = zones.Occupancy.init(allocator);
    defer occupancy.deinit();
    var events: std.ArrayList(zones.Occupancy.Event) = .empty;
    defer events.deinit(allocator);
    try occupancy.update(&index, .{ 0, 0, 0 }, &events, allocator);
    const entered = events.items.len;
    events.clearRetainingCapacity();
    try occupancy.update(&index, .{ 30, 0, 0 }, &events, allocator);

    if (!(inside == 1) or !(edge > 0 and edge < 1) or best.handle.index != safe.index or entered == 0) {
        return error.UnexpectedZones;
    }

    std.debug.print(
        "inside={d:.2} edge={d:.2} best_priority={d} enter={d} exit={d}\n",
        .{ inside, edge, best.priority, entered, events.items.len },
    );
}
