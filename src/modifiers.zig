//! Deterministic modifiers for generic `f32` values.
//!
//! Evaluation order is explicit: sort by priority, then insertion sequence.
//! The module has no gameplay concepts such as health or damage.

const std = @import("std");

/// Handle identifying one live modifier.
pub const Handle = struct {
    index: u32,
    generation: u32,
};

/// Supported modifier operations.
pub const Operation = union(enum) {
    add: f32,
    multiply: f32,
    override: f32,
    clamp: struct { min: f32, max: f32 },
    min: f32,
    max: f32,
    /// Adds `value * base` after the current result, using the original base.
    percentage: f32,
};

/// Description used when inserting a modifier.
pub const Spec = struct {
    operation: Operation,
    priority: i32 = 0,
    source: u64 = 0,
    /// Remaining lifetime in ticks. `null` means permanent.
    duration_ticks: ?u32 = null,
};

const Slot = struct {
    generation: u32 = 1,
    occupied: bool = false,
    sequence: u64 = 0,
    spec: Spec = .{ .operation = .{ .add = 0 } },
};

/// Mutable modified value with owned modifier storage.
pub const Value = struct {
    allocator: std.mem.Allocator,
    base: f32,
    slots: std.ArrayList(Slot) = .empty,
    free_list: std.ArrayList(u32) = .empty,
    next_sequence: u64 = 1,
    cached: ?f32 = null,
    scratch: std.ArrayList(usize) = .empty,

    /// Creates a value with no modifiers.
    pub fn init(allocator: std.mem.Allocator, base: f32) Value {
        return .{ .allocator = allocator, .base = base };
    }

    /// Releases modifier storage.
    pub fn deinit(self: *Value) void {
        self.slots.deinit(self.allocator);
        self.free_list.deinit(self.allocator);
        self.scratch.deinit(self.allocator);
        self.* = undefined;
    }

    /// Replaces the unmodified base and invalidates the cache.
    pub fn setBase(self: *Value, base: f32) void {
        self.base = base;
        self.cached = null;
    }

    /// Inserts a modifier and returns its handle.
    pub fn add(self: *Value, spec: Spec) !Handle {
        self.cached = null;
        const sequence = self.next_sequence;
        self.next_sequence += 1;
        if (self.free_list.pop()) |index| {
            var slot = &self.slots.items[index];
            slot.occupied = true;
            slot.sequence = sequence;
            slot.spec = spec;
            return .{ .index = index, .generation = slot.generation };
        }
        const index: u32 = @intCast(self.slots.items.len);
        try self.slots.append(self.allocator, .{
            .occupied = true,
            .sequence = sequence,
            .spec = spec,
        });
        return .{ .index = index, .generation = 1 };
    }

    /// True when `handle` still refers to a live modifier.
    pub fn isValid(self: *const Value, handle: Handle) bool {
        if (handle.index >= self.slots.items.len) return false;
        const slot = self.slots.items[handle.index];
        return slot.occupied and slot.generation == handle.generation;
    }

    /// Removes a live modifier. Stale handles return false.
    pub fn remove(self: *Value, handle: Handle) bool {
        if (handle.index >= self.slots.items.len) return false;
        var slot = &self.slots.items[handle.index];
        if (!slot.occupied or slot.generation != handle.generation) return false;
        slot.occupied = false;
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        self.free_list.append(self.allocator, handle.index) catch {
            slot.occupied = true;
            slot.generation -%= 1;
            return false;
        };
        self.cached = null;
        return true;
    }

    /// Removes every modifier whose `source` matches.
    pub fn removeSource(self: *Value, source: u64) usize {
        var removed: usize = 0;
        for (self.slots.items, 0..) |slot, i| {
            if (!slot.occupied or slot.spec.source != source) continue;
            if (self.remove(.{ .index = @intCast(i), .generation = slot.generation })) removed += 1;
        }
        return removed;
    }

    /// Advances timed modifiers by `ticks` and drops expired ones.
    pub fn tick(self: *Value, ticks: u32) void {
        if (ticks == 0) return;
        for (self.slots.items, 0..) |*slot, i| {
            if (!slot.occupied) continue;
            const remaining = slot.spec.duration_ticks orelse continue;
            if (remaining <= ticks) {
                _ = self.remove(.{ .index = @intCast(i), .generation = slot.generation });
            } else {
                slot.spec.duration_ticks = remaining - ticks;
            }
        }
    }

    /// Evaluates the current value. Repeated calls reuse the cache until a mutation.
    /// Every live modifier participates; evaluation fails only when scratch storage cannot grow.
    pub fn evaluate(self: *Value) error{OutOfMemory}!f32 {
        if (self.cached) |value| return value;
        const value = try evaluateBase(self.allocator, self.base, self.slots.items, &self.scratch);
        self.cached = value;
        return value;
    }
};

/// Applies `modifiers` in caller order. Prefer `Value` when ownership and sorting matter.
pub fn apply(base: f32, modifiers: []const Spec) f32 {
    var value = base;
    for (modifiers) |modifier| value = applyOne(base, value, modifier.operation);
    return value;
}

fn evaluateBase(allocator: std.mem.Allocator, base: f32, slots: []const Slot, scratch: *std.ArrayList(usize)) !f32 {
    scratch.clearRetainingCapacity();
    for (slots, 0..) |slot, i| {
        if (!slot.occupied) continue;
        try scratch.append(allocator, i);
    }
    std.mem.sort(usize, scratch.items, slots, lessThan);

    var value = base;
    for (scratch.items) |i| value = applyOne(base, value, slots[i].spec.operation);
    return value;
}

fn lessThan(slots: []const Slot, a: usize, b: usize) bool {
    if (slots[a].spec.priority != slots[b].spec.priority) return slots[a].spec.priority < slots[b].spec.priority;
    return slots[a].sequence < slots[b].sequence;
}

fn applyOne(base: f32, current: f32, operation: Operation) f32 {
    return switch (operation) {
        .add => |v| current + v,
        .multiply => |v| current * v,
        .override => |v| v,
        .clamp => |range| std.math.clamp(current, range.min, range.max),
        .min => |v| @min(current, v),
        .max => |v| @max(current, v),
        .percentage => |v| current + base * v,
    };
}

test "priority then insertion order, removal, and expiry" {
    const allocator = std.testing.allocator;
    var speed = Value.init(allocator, 10);
    defer speed.deinit();

    _ = try speed.add(.{ .operation = .{ .multiply = 1.5 }, .priority = 1 });
    _ = try speed.add(.{ .operation = .{ .add = 2 }, .priority = 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 18), try speed.evaluate(), 1e-5);

    const timed = try speed.add(.{ .operation = .{ .override = 3 }, .priority = 10, .duration_ticks = 2 });
    try std.testing.expectEqual(@as(f32, 3), try speed.evaluate());
    speed.tick(2);
    try std.testing.expect(!speed.isValid(timed));
    try std.testing.expect(!speed.remove(timed));
    try std.testing.expectApproxEqAbs(@as(f32, 18), try speed.evaluate(), 1e-5);
}

test "source removal drops every matching modifier" {
    const allocator = std.testing.allocator;
    var value = Value.init(allocator, 1);
    defer value.deinit();
    _ = try value.add(.{ .operation = .{ .add = 4 }, .source = 7 });
    _ = try value.add(.{ .operation = .{ .add = 1 }, .source = 8 });
    try std.testing.expectEqual(@as(usize, 1), value.removeSource(7));
    try std.testing.expectEqual(@as(f32, 2), try value.evaluate());
}

test "evaluation includes more than 256 modifiers" {
    const allocator = std.testing.allocator;
    var value = Value.init(allocator, 0);
    defer value.deinit();
    var i: u32 = 0;
    while (i < 300) : (i += 1) _ = try value.add(.{ .operation = .{ .add = 1 } });
    try std.testing.expectEqual(@as(f32, 300), try value.evaluate());
}
