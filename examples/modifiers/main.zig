//! Modifiers example: compose ordered operations, then expire a timed override.
const std = @import("std");
const modifiers = @import("modifiers");

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();

    var speed = modifiers.Value.init(gpa.allocator(), 10);
    defer speed.deinit();
    _ = try speed.add(.{ .operation = .{ .add = 2 }, .priority = 0 });
    _ = try speed.add(.{ .operation = .{ .multiply = 1.5 }, .priority = 1 });
    const boosted = try speed.evaluate();

    const freeze = try speed.add(.{ .operation = .{ .override = 0 }, .priority = 5, .duration_ticks = 2 });
    const frozen = try speed.evaluate();
    speed.tick(2);
    const restored = try speed.evaluate();

    if (boosted != 18 or frozen != 0 or restored != 18 or speed.remove(freeze)) {
        return error.UnexpectedModifiers;
    }

    std.debug.print("boosted={d:.1} frozen={d:.1} restored={d:.1}\n", .{ boosted, frozen, restored });
}
