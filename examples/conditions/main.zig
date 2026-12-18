//! Conditions example: combine tag and numeric checks, then diagnose a failure.
const std = @import("std");
const conditions = @import("conditions");
const tags = @import("tags");

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var registry = tags.Registry.init(allocator);
    defer registry.deinit();
    var set = try tags.createSet(allocator, &registry, &.{ "entity.interactive", "surface.wood" });
    defer set.deinit();

    var properties = std.StringHashMap(f32).init(allocator);
    defer properties.deinit();
    try properties.put("distance", 2.5);

    const interactive = try registry.resolve("entity.interactive");
    const disabled = try registry.intern("state.disabled");
    const children = [_]conditions.Condition{
        conditions.hasTag(interactive),
        conditions.missingTag(disabled),
        conditions.compare("distance", .lt, 3),
    };
    const rule = conditions.all(&children);
    const context = conditions.Context{
        .tags = &set,
        .registry = &registry,
        .properties = &properties,
    };

    const passed = conditions.evaluate(rule, &context);
    const failing = conditions.compare("distance", .gt, 10);
    const diagnosis = conditions.evaluateDiagnose(failing, &context);
    if (!passed or diagnosis.passed or diagnosis.failed == null) return error.UnexpectedConditions;

    std.debug.print("passed={} failed_leaf={}\n", .{ passed, diagnosis.failed != null });
}
