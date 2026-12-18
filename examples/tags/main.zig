//! Tags example: intern hierarchical names, query a set, and round-trip ids.
const std = @import("std");
const tags = @import("tags");

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var registry = tags.Registry.init(allocator);
    defer registry.deinit();

    var door = try tags.createSet(allocator, &registry, &.{
        "entity.interactive",
        "surface.wood",
        "state.locked",
    });
    defer door.deinit();

    _ = try registry.intern("state.disabled");
    var query = try tags.Query.init(allocator, &registry, .{
        .all = &.{"entity.interactive"},
        .none = &.{"state.disabled"},
        .hierarchical = true,
    });
    defer query.deinit();

    const locked = try registry.resolve("state.locked");
    const ids = try door.toIds(allocator);
    defer allocator.free(ids);
    var restored = try tags.Set.fromIds(allocator, &registry, ids);
    defer restored.deinit();

    if (!door.contains(locked) or !query.matches(&registry, &door) or restored.len() != door.len()) {
        return error.UnexpectedTags;
    }

    std.debug.print(
        "tags={d} locked={} query_ok={} restored={d}\n",
        .{ door.len(), door.contains(locked), query.matches(&registry, &door), restored.len() },
    );
}
