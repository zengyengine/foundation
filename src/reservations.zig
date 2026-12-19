//! Exclusive and shared resource reservations with generational handles.
//!
//! A capacity of 1 is exclusive. A larger capacity is shared. Conflict order is
//! deterministic: lower owner id first, then the original request order.
//! This module has no gameplay concepts such as seats or tools.

const std = @import("std");

/// Opaque resource identifier chosen by the caller.
pub const ResourceId = u64;
/// Opaque owner identifier chosen by the caller.
pub const OwnerId = u64;

/// Handle identifying one live reservation.
pub const Handle = struct {
    index: u32,
    generation: u32,
};

/// Request used by `Table.acquire`.
pub const Spec = struct {
    resource: ResourceId,
    owner: OwnerId,
    /// Remaining lifetime in ticks. `null` means the reservation lasts until release.
    duration_ticks: ?u32 = null,
    /// Units claimed from the resource capacity.
    units: u32 = 1,
};

/// Errors returned by reservation operations.
pub const Error = error{
    UnknownResource,
    Occupied,
    InvalidCapacity,
    InvalidUnits,
    DuplicateOwner,
    OutOfMemory,
};

/// Read-only view of a live reservation.
pub const Claim = struct {
    resource: ResourceId,
    owner: OwnerId,
    units: u32,
    remaining_ticks: ?u32,
};

const Resource = struct {
    id: ResourceId,
    capacity: u32,
    used: u32 = 0,
};

const Slot = struct {
    generation: u32 = 1,
    occupied: bool = false,
    resource: ResourceId = 0,
    owner: OwnerId = 0,
    units: u32 = 0,
    remaining: ?u32 = null,
    sequence: u64 = 0,
};

/// Owned reservation table.
pub const Table = struct {
    allocator: std.mem.Allocator,
    resources: std.ArrayList(Resource) = .empty,
    slots: std.ArrayList(Slot) = .empty,
    free_list: std.ArrayList(u32) = .empty,
    next_sequence: u64 = 1,

    /// Creates an empty table.
    pub fn init(allocator: std.mem.Allocator) Table {
        return .{ .allocator = allocator };
    }

    /// Releases table storage. Live handles become invalid.
    pub fn deinit(self: *Table) void {
        self.resources.deinit(self.allocator);
        self.slots.deinit(self.allocator);
        self.free_list.deinit(self.allocator);
        self.* = undefined;
    }

    /// Declares a resource. Capacity 1 is exclusive. Redefining replaces capacity when unused.
    pub fn define(self: *Table, resource: ResourceId, slot_capacity: u32) Error!void {
        if (slot_capacity == 0) return error.InvalidCapacity;
        if (self.resourceIndex(resource)) |index| {
            if (self.resources.items[index].used != 0) return error.Occupied;
            self.resources.items[index].capacity = slot_capacity;
            return;
        }
        try self.resources.append(self.allocator, .{ .id = resource, .capacity = slot_capacity });
    }

    /// Acquires units for `spec.owner`. Fails when capacity is insufficient.
    pub fn acquire(self: *Table, spec: Spec) Error!Handle {
        if (spec.units == 0) return error.InvalidUnits;
        const resource_index = self.resourceIndex(spec.resource) orelse return error.UnknownResource;
        var resource = &self.resources.items[resource_index];
        if (spec.units > resource.capacity) return error.InvalidUnits;
        if (self.ownerClaim(spec.resource, spec.owner) != null) return error.DuplicateOwner;
        if (resource.used + spec.units > resource.capacity) return error.Occupied;

        const sequence = self.next_sequence;
        self.next_sequence += 1;
        const handle = try self.allocSlot();
        var slot = &self.slots.items[handle.index];
        slot.occupied = true;
        slot.resource = spec.resource;
        slot.owner = spec.owner;
        slot.units = spec.units;
        slot.remaining = spec.duration_ticks;
        slot.sequence = sequence;
        resource.used += spec.units;
        return handle;
    }

    /// Releases a live reservation. Stale handles return false.
    pub fn release(self: *Table, handle: Handle) bool {
        return self.drop(handle);
    }

    /// Cancels a live reservation. Equivalent to `release` and invalidates the handle.
    pub fn cancel(self: *Table, handle: Handle) bool {
        return self.drop(handle);
    }

    /// Cancels every live reservation owned by `owner`. Returns the number released.
    pub fn cancelOwner(self: *Table, owner: OwnerId) usize {
        var released: usize = 0;
        for (self.slots.items, 0..) |slot, i| {
            if (!slot.occupied or slot.owner != owner) continue;
            if (self.drop(.{ .index = @intCast(i), .generation = slot.generation })) released += 1;
        }
        return released;
    }

    /// True when `handle` still refers to a live reservation.
    pub fn isValid(self: *const Table, handle: Handle) bool {
        return self.slotConst(handle) != null;
    }

    /// Returns the live claim for `handle`, or null when the handle is stale.
    pub fn claim(self: *const Table, handle: Handle) ?Claim {
        const slot = self.slotConst(handle) orelse return null;
        return .{
            .resource = slot.resource,
            .owner = slot.owner,
            .units = slot.units,
            .remaining_ticks = slot.remaining,
        };
    }

    /// Remaining unused capacity. Unknown resources return 0.
    pub fn remaining(self: *const Table, resource: ResourceId) u32 {
        const index = self.resourceIndex(resource) orelse return 0;
        const entry = self.resources.items[index];
        return entry.capacity - entry.used;
    }

    /// Capacity declared for `resource`, or 0 when the resource is unknown.
    pub fn capacity(self: *const Table, resource: ResourceId) u32 {
        const index = self.resourceIndex(resource) orelse return 0;
        return self.resources.items[index].capacity;
    }

    /// Drops an unused resource. Live claims return `error.Occupied`.
    pub fn remove(self: *Table, resource: ResourceId) Error!void {
        const index = self.resourceIndex(resource) orelse return error.UnknownResource;
        if (self.resources.items[index].used != 0) return error.Occupied;
        _ = self.resources.orderedRemove(index);
    }

    /// Advances timed reservations and invalidates expired handles.
    pub fn tick(self: *Table, ticks: u32) void {
        if (ticks == 0) return;
        for (self.slots.items, 0..) |*slot, i| {
            if (!slot.occupied) continue;
            const remaining_ticks = slot.remaining orelse continue;
            if (remaining_ticks <= ticks) {
                _ = self.drop(.{ .index = @intCast(i), .generation = slot.generation });
            } else {
                slot.remaining = remaining_ticks - ticks;
            }
        }
    }

    /// Resolves `requests` in deterministic order and writes one result per request.
    ///
    /// Order is lower `owner` first, then the original index. A rejected request
    /// writes `null` and does not consume capacity. `out.len` must equal `requests.len`.
    pub fn acquireBatch(self: *Table, requests: []const Spec, out: []?Handle) Error!void {
        if (out.len != requests.len) return error.InvalidUnits;
        @memset(out, null);
        if (requests.len == 0) return;

        const order = try self.allocator.alloc(usize, requests.len);
        defer self.allocator.free(order);
        for (order, 0..) |*slot, i| slot.* = i;
        std.mem.sort(usize, order, requests, batchLessThan);

        for (order) |index| {
            out[index] = self.acquire(requests[index]) catch |err| switch (err) {
                error.Occupied, error.DuplicateOwner, error.UnknownResource, error.InvalidUnits => null,
                error.InvalidCapacity, error.OutOfMemory => |e| return e,
            };
        }
    }

    fn allocSlot(self: *Table) Error!Handle {
        if (self.free_list.pop()) |index| {
            const slot = &self.slots.items[index];
            return .{ .index = index, .generation = slot.generation };
        }
        const index: u32 = @intCast(self.slots.items.len);
        try self.slots.append(self.allocator, .{});
        return .{ .index = index, .generation = 1 };
    }

    fn drop(self: *Table, handle: Handle) bool {
        const slot = self.slotMut(handle) orelse return false;
        if (self.resourceIndex(slot.resource)) |resource_index| {
            var resource = &self.resources.items[resource_index];
            resource.used -= slot.units;
        }
        slot.occupied = false;
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        self.free_list.append(self.allocator, handle.index) catch {
            slot.occupied = true;
            slot.generation -%= 1;
            if (slot.generation == 0) slot.generation = 1;
            if (self.resourceIndex(slot.resource)) |resource_index| {
                self.resources.items[resource_index].used += slot.units;
            }
            return false;
        };
        return true;
    }

    fn slotConst(self: *const Table, handle: Handle) ?*const Slot {
        if (handle.index >= self.slots.items.len) return null;
        const slot = &self.slots.items[handle.index];
        if (!slot.occupied or slot.generation != handle.generation) return null;
        return slot;
    }

    fn slotMut(self: *Table, handle: Handle) ?*Slot {
        if (handle.index >= self.slots.items.len) return null;
        const slot = &self.slots.items[handle.index];
        if (!slot.occupied or slot.generation != handle.generation) return null;
        return slot;
    }

    fn resourceIndex(self: *const Table, resource: ResourceId) ?usize {
        for (self.resources.items, 0..) |entry, i| {
            if (entry.id == resource) return i;
        }
        return null;
    }

    fn ownerClaim(self: *const Table, resource: ResourceId, owner: OwnerId) ?Handle {
        for (self.slots.items, 0..) |slot, i| {
            if (!slot.occupied or slot.resource != resource or slot.owner != owner) continue;
            return .{ .index = @intCast(i), .generation = slot.generation };
        }
        return null;
    }
};

fn batchLessThan(requests: []const Spec, a: usize, b: usize) bool {
    if (requests[a].owner != requests[b].owner) return requests[a].owner < requests[b].owner;
    return a < b;
}

test "exclusive reservation, release, and stale handles" {
    var table = Table.init(std.testing.allocator);
    defer table.deinit();
    try table.define(1, 1);

    const first = try table.acquire(.{ .resource = 1, .owner = 7, .duration_ticks = 300 });
    try std.testing.expect(table.isValid(first));
    try std.testing.expectEqual(@as(u32, 0), table.remaining(1));
    try std.testing.expectError(error.Occupied, table.acquire(.{ .resource = 1, .owner = 8 }));

    try std.testing.expect(table.release(first));
    try std.testing.expect(!table.isValid(first));
    try std.testing.expect(!table.release(first));
    try std.testing.expectEqual(@as(u32, 1), table.remaining(1));
}

test "shared capacity, expiry, owner cancel, and deterministic conflicts" {
    var table = Table.init(std.testing.allocator);
    defer table.deinit();
    try table.define(4, 2);

    const requests = [_]Spec{
        .{ .resource = 4, .owner = 9 },
        .{ .resource = 4, .owner = 3 },
        .{ .resource = 4, .owner = 5 },
    };
    var out: [3]?Handle = undefined;
    try table.acquireBatch(&requests, &out);
    try std.testing.expect(out[1] != null);
    try std.testing.expect(out[2] != null);
    try std.testing.expect(out[0] == null);
    try std.testing.expectEqual(@as(OwnerId, 3), table.claim(out[1].?).?.owner);

    const timed = out[1].?;
    table.tick(1);
    // Untimed claims stay live. Expire a timed claim separately.
    try std.testing.expect(table.isValid(timed));

    try std.testing.expectEqual(@as(usize, 1), table.cancelOwner(5));
    try std.testing.expectEqual(@as(u32, 1), table.remaining(4));

    const expiring = try table.acquire(.{ .resource = 4, .owner = 11, .duration_ticks = 2 });
    table.tick(2);
    try std.testing.expect(!table.isValid(expiring));
    try std.testing.expectEqual(@as(u32, 1), table.remaining(4));
}

test "unused resources can be removed" {
    var table = Table.init(std.testing.allocator);
    defer table.deinit();
    try table.define(9, 1);
    try table.remove(9);
    try std.testing.expectEqual(@as(u32, 0), table.capacity(9));
    try std.testing.expectError(error.UnknownResource, table.remove(9));

    try table.define(9, 2);
    const held = try table.acquire(.{ .resource = 9, .owner = 1 });
    try std.testing.expectError(error.Occupied, table.remove(9));
    try std.testing.expect(table.release(held));
    try table.remove(9);
    try std.testing.expectEqual(@as(u32, 0), table.capacity(9));
}
