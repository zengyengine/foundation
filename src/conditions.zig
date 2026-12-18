//! Side-effect-free condition trees with optional failure diagnostics.

const std = @import("std");
const tags = @import("tags");

/// Comparison used by numeric predicates.
pub const Compare = enum { eq, ne, lt, le, gt, ge };

/// Read-only evaluation context supplied by the consumer.
pub const Context = struct {
    tags: ?*const tags.Set = null,
    registry: ?*const tags.Registry = null,
    properties: ?*const std.StringHashMap(f32) = null,
    user: ?*const anyopaque = null,
};

/// Custom predicate. Must not mutate observable state.
pub const Predicate = *const fn (*const Context) bool;

/// Condition node. Child slices and pointers are borrowed.
pub const Condition = union(enum) {
    constant: bool,
    all: []const Condition,
    any: []const Condition,
    not: *const Condition,
    has_tag: tags.TagId,
    missing_tag: tags.TagId,
    compare: struct { name: []const u8, op: Compare, value: f32 },
    custom: Predicate,
};

/// Result of `evaluate`.
pub const Result = struct {
    passed: bool,
    /// First failing leaf, when diagnostics were requested and evaluation failed.
    failed: ?Condition = null,
};

/// Builds an AND node borrowing `items`.
pub fn all(items: []const Condition) Condition {
    return .{ .all = items };
}

/// Builds an OR node borrowing `items`.
pub fn any(items: []const Condition) Condition {
    return .{ .any = items };
}

/// Builds a NOT node borrowing `item`.
pub fn not(item: *const Condition) Condition {
    return .{ .not = item };
}

/// Tag membership using a previously resolved id.
pub fn hasTag(id: tags.TagId) Condition {
    return .{ .has_tag = id };
}

/// Tag absence using a previously resolved id.
pub fn missingTag(id: tags.TagId) Condition {
    return .{ .missing_tag = id };
}

/// Numeric property comparison. Missing properties fail the condition.
pub fn compare(name: []const u8, op: Compare, value: f32) Condition {
    return .{ .compare = .{ .name = name, .op = op, .value = value } };
}

/// Evaluates `condition` without recording diagnostics.
pub fn evaluate(condition: Condition, context: *const Context) bool {
    return evaluateResult(condition, context, false).passed;
}

/// Evaluates `condition` and records the first failing leaf when it fails.
pub fn evaluateDiagnose(condition: Condition, context: *const Context) Result {
    return evaluateResult(condition, context, true);
}

fn evaluateResult(condition: Condition, context: *const Context, diagnose: bool) Result {
    return switch (condition) {
        .constant => |value| .{ .passed = value, .failed = if (!value and diagnose) condition else null },
        .all => |items| {
            for (items) |item| {
                const result = evaluateResult(item, context, diagnose);
                if (!result.passed) return result;
            }
            return .{ .passed = true };
        },
        .any => |items| {
            var first_fail: ?Condition = null;
            for (items) |item| {
                const result = evaluateResult(item, context, diagnose);
                if (result.passed) return .{ .passed = true };
                if (first_fail == null) first_fail = result.failed;
            }
            return .{ .passed = items.len == 0, .failed = if (diagnose) first_fail else null };
        },
        .not => |item| {
            const inner = evaluateResult(item.*, context, false);
            if (inner.passed) return .{ .passed = false, .failed = if (diagnose) condition else null };
            return .{ .passed = true };
        },
        .has_tag => |id| blk: {
            const passed = if (context.tags) |set| set.contains(id) else false;
            break :blk .{ .passed = passed, .failed = if (!passed and diagnose) condition else null };
        },
        .missing_tag => |id| blk: {
            const present = if (context.tags) |set| set.contains(id) else false;
            break :blk .{ .passed = !present, .failed = if (present and diagnose) condition else null };
        },
        .compare => |cmp| blk: {
            const passed = compareProperty(context, cmp.name, cmp.op, cmp.value);
            break :blk .{ .passed = passed, .failed = if (!passed and diagnose) condition else null };
        },
        .custom => |predicate| blk: {
            const passed = predicate(context);
            break :blk .{ .passed = passed, .failed = if (!passed and diagnose) condition else null };
        },
    };
}

fn compareProperty(context: *const Context, name: []const u8, op: Compare, value: f32) bool {
    const properties = context.properties orelse return false;
    const current = properties.get(name) orelse return false;
    return switch (op) {
        .eq => current == value,
        .ne => current != value,
        .lt => current < value,
        .le => current <= value,
        .gt => current > value,
        .ge => current >= value,
    };
}

test "all/any/not and tag checks" {
    const allocator = std.testing.allocator;
    var registry = tags.Registry.init(allocator);
    defer registry.deinit();
    var set = try tags.createSet(allocator, &registry, &.{ "entity.interactive", "surface.wood" });
    defer set.deinit();

    const interactive = try registry.resolve("entity.interactive");
    const disabled = try registry.intern("state.disabled");
    const children = [_]Condition{ hasTag(interactive), missingTag(disabled) };
    const condition = all(&children);
    const context = Context{ .tags = &set, .registry = &registry };
    try std.testing.expect(evaluate(condition, &context));
}

test "numeric compare and diagnostics" {
    var properties = std.StringHashMap(f32).init(std.testing.allocator);
    defer properties.deinit();
    try properties.put("distance", 2.5);

    const condition = compare("distance", .lt, 3.0);
    const context = Context{ .properties = &properties };
    try std.testing.expect(evaluate(condition, &context));

    const failing = compare("distance", .gt, 10);
    const result = evaluateDiagnose(failing, &context);
    try std.testing.expect(!result.passed);
    try std.testing.expect(result.failed != null);
}
