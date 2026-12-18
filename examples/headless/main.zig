const std = @import("std");
const foundation = @import("zengy_foundation");

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var registry = foundation.tags.Registry.init(allocator);
    defer registry.deinit();
    var door = try foundation.tags.createSet(allocator, &registry, &.{
        "entity.interactive",
        "surface.wood",
        "state.locked",
    });
    defer door.deinit();

    const zone = foundation.zones.Zone{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 20 } },
        .blend_distance = 5,
        .priority = 10,
    };
    const influence = zone.sampleWeight(.{ 8, 0, 0 });

    var speed = foundation.modifiers.Value.init(allocator, 10);
    defer speed.deinit();
    _ = try speed.add(.{ .operation = .{ .multiply = 1.5 } });
    _ = try speed.add(.{ .operation = .{ .add = 2 } });

    std.debug.print(
        "door tags={d} zone influence={d:.2} speed={d:.2}\n",
        .{ door.len(), influence, try speed.evaluate() },
    );
}
