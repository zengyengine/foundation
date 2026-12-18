//! Spatial regions with signed distance, blend weights, and overlap queries.
//!
//! Queries are mathematical and do not require a physics provider. Custom shapes
//! plug in through `Shape.custom`.

const std = @import("std");
const math = @import("math");

/// Two-component vector.
pub const Vec2 = math.Vec2;
/// Three-component vector.
pub const Vec3 = math.Vec3;

/// Built-in and custom region shapes. Distances are in world units.
pub const Shape = union(enum) {
    sphere: Sphere,
    aabb: Aabb,
    box: Aabb,
    capsule: Capsule,
    obb: Obb,
    polygon2: Polygon2,
    custom: Custom,

    /// Sphere centered in world space.
    pub const Sphere = struct { center: Vec3, radius: f32 };
    /// Axis-aligned box. `min` must be component-wise `<= max`.
    pub const Aabb = struct { min: Vec3, max: Vec3 };
    /// Capsule along the segment from `start` to `end`.
    pub const Capsule = struct { start: Vec3, end: Vec3, radius: f32 };
    /// Oriented box. `axes` must be orthonormal.
    pub const Obb = struct { center: Vec3, axes: [3]Vec3, half_extents: Vec3 };
    /// Polygon on the XZ plane. `points` are borrowed for the query duration.
    pub const Polygon2 = struct { points: []const Vec2, y_min: f32 = -std.math.inf(f32), y_max: f32 = std.math.inf(f32) };
    /// Caller-defined signed distance. Negative values are inside.
    pub const Custom = struct {
        context: *const anyopaque,
        signedDistanceFn: *const fn (*const anyopaque, Vec3) f32,
    };
};

/// Region with blend, priority, and enable flags.
pub const Zone = struct {
    shape: Shape,
    /// Distance outside the shape over which weight falls from 1 to 0.
    blend_distance: f32 = 0,
    /// Higher priority wins when several zones overlap.
    priority: i32 = 0,
    enabled: bool = true,

    /// Signed distance: negative inside, zero on the boundary, positive outside.
    pub fn signedDistance(self: Zone, point: Vec3) f32 {
        return shapeSignedDistance(self.shape, point);
    }

    /// True when `point` is inside or on the shape.
    pub fn contains(self: Zone, point: Vec3) bool {
        return self.enabled and self.signedDistance(point) <= 0;
    }

    /// Unsigned distance to the shape. Zero when inside.
    pub fn distance(self: Zone, point: Vec3) f32 {
        return @max(0, self.signedDistance(point));
    }

    /// Influence in `[0, 1]`. Inside is 1, then linear falloff across `blend_distance`.
    pub fn sampleWeight(self: Zone, point: Vec3) f32 {
        if (!self.enabled or !math.isFinite3(point)) return 0;
        const dist = self.signedDistance(point);
        if (!std.math.isFinite(dist)) return 0;
        if (dist <= 0) return 1;
        if (!(self.blend_distance > 0) or !std.math.isFinite(self.blend_distance)) return 0;
        return math.clamp01(1 - dist / self.blend_distance);
    }
};

/// Stable handle into a `ZoneIndex`.
pub const Handle = struct {
    index: u32,
    generation: u32,
};

const Slot = struct {
    generation: u32 = 1,
    occupied: bool = false,
    zone: Zone = .{ .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 0 } } },
};

/// Owned collection of zones with generational handles.
pub const ZoneIndex = struct {
    allocator: std.mem.Allocator,
    slots: std.ArrayList(Slot) = .empty,
    free_list: std.ArrayList(u32) = .empty,

    /// Creates an empty index.
    pub fn init(allocator: std.mem.Allocator) ZoneIndex {
        return .{ .allocator = allocator };
    }

    /// Releases zone storage.
    pub fn deinit(self: *ZoneIndex) void {
        self.slots.deinit(self.allocator);
        self.free_list.deinit(self.allocator);
        self.* = undefined;
    }

    /// Inserts `zone` and returns a handle.
    pub fn add(self: *ZoneIndex, zone: Zone) !Handle {
        if (self.free_list.pop()) |index| {
            var entry = &self.slots.items[index];
            entry.occupied = true;
            entry.zone = zone;
            return .{ .index = index, .generation = entry.generation };
        }
        const index: u32 = @intCast(self.slots.items.len);
        try self.slots.append(self.allocator, .{ .occupied = true, .zone = zone });
        return .{ .index = index, .generation = 1 };
    }

    /// Returns a live zone or null when the handle is stale.
    pub fn get(self: *const ZoneIndex, handle: Handle) ?*const Zone {
        const entry = self.findSlot(handle) orelse return null;
        return &entry.zone;
    }

    /// Replaces a live zone.
    pub fn set(self: *ZoneIndex, handle: Handle, zone: Zone) bool {
        const entry = self.findSlotMut(handle) orelse return false;
        entry.zone = zone;
        return true;
    }

    /// Removes a live zone and invalidates its handle.
    pub fn remove(self: *ZoneIndex, handle: Handle) bool {
        const entry = self.findSlotMut(handle) orelse return false;
        entry.occupied = false;
        entry.generation +%= 1;
        if (entry.generation == 0) entry.generation = 1;
        self.free_list.append(self.allocator, handle.index) catch {
            entry.generation -%= 1;
            entry.occupied = true;
            return false;
        };
        return true;
    }

    /// Result of `sampleBest`.
    pub const BestSample = struct { handle: Handle, weight: f32, priority: i32 };

    /// Highest-priority enabled zone with positive weight, or null.
    pub fn sampleBest(self: *const ZoneIndex, point: Vec3) ?BestSample {
        var best: ?BestSample = null;
        for (self.slots.items, 0..) |entry, i| {
            if (!entry.occupied) continue;
            const weight = entry.zone.sampleWeight(point);
            if (!(weight > 0)) continue;
            const candidate = BestSample{
                .handle = Handle{ .index = @intCast(i), .generation = entry.generation },
                .weight = weight,
                .priority = entry.zone.priority,
            };
            if (best) |current| {
                if (candidate.priority > current.priority or
                    (candidate.priority == current.priority and candidate.weight > current.weight))
                {
                    best = candidate;
                }
            } else best = candidate;
        }
        return best;
    }

    /// Writes every overlapping handle into `out`. Returns the number written.
    pub fn queryPoint(self: *const ZoneIndex, point: Vec3, out: []Handle) usize {
        var written: usize = 0;
        for (self.slots.items, 0..) |entry, i| {
            if (!entry.occupied or !(entry.zone.sampleWeight(point) > 0)) continue;
            if (written >= out.len) break;
            out[written] = .{ .index = @intCast(i), .generation = entry.generation };
            written += 1;
        }
        return written;
    }

    /// Samples weights for many points. `out.len` must equal `points.len`.
    pub fn sampleWeights(self: *const ZoneIndex, handle: Handle, points: []const Vec3, out: []f32) bool {
        if (points.len != out.len) return false;
        const zone = self.get(handle) orelse return false;
        for (points, 0..) |point, i| out[i] = zone.sampleWeight(point);
        return true;
    }

    fn findSlot(self: *const ZoneIndex, handle: Handle) ?*const Slot {
        if (handle.index >= self.slots.items.len) return null;
        const slot_ref = &self.slots.items[handle.index];
        if (!slot_ref.occupied or slot_ref.generation != handle.generation) return null;
        return slot_ref;
    }

    fn findSlotMut(self: *ZoneIndex, handle: Handle) ?*Slot {
        if (handle.index >= self.slots.items.len) return null;
        const slot_ref = &self.slots.items[handle.index];
        if (!slot_ref.occupied or slot_ref.generation != handle.generation) return null;
        return slot_ref;
    }
};

/// Tracks enter/exit against a zone index for one subject.
pub const Occupancy = struct {
    allocator: std.mem.Allocator,
    inside: std.AutoHashMap(u64, void),

    /// Event emitted by `update`.
    pub const Event = struct {
        handle: Handle,
        kind: enum { enter, exit },
    };

    /// Creates an empty occupancy tracker.
    pub fn init(allocator: std.mem.Allocator) Occupancy {
        return .{ .allocator = allocator, .inside = std.AutoHashMap(u64, void).init(allocator) };
    }

    /// Releases tracker storage.
    pub fn deinit(self: *Occupancy) void {
        self.inside.deinit();
        self.* = undefined;
    }

    /// Updates occupancy for `point` and appends enter/exit events to `events`.
    /// `allocator` must be the allocator that owns `events`.
    pub fn update(self: *Occupancy, index: *const ZoneIndex, point: Vec3, events: *std.ArrayList(Event), allocator: std.mem.Allocator) !void {
        var seen = std.AutoHashMap(u64, void).init(self.allocator);
        defer seen.deinit();

        for (index.slots.items, 0..) |entry, i| {
            if (!entry.occupied) continue;
            const handle = Handle{ .index = @intCast(i), .generation = entry.generation };
            const key = pack(handle);
            if (!(entry.zone.sampleWeight(point) > 0)) continue;
            try seen.put(key, {});
            if (!self.inside.contains(key)) {
                try events.append(allocator, .{ .handle = handle, .kind = .enter });
                try self.inside.put(key, {});
            }
        }

        var iterator = self.inside.keyIterator();
        var leaving: std.ArrayList(u64) = .empty;
        defer leaving.deinit(self.allocator);
        while (iterator.next()) |key| {
            if (!seen.contains(key.*)) try leaving.append(self.allocator, key.*);
        }
        for (leaving.items) |key| {
            _ = self.inside.remove(key);
            try events.append(allocator, .{ .handle = unpack(key), .kind = .exit });
        }
    }
};

fn pack(handle: Handle) u64 {
    return (@as(u64, handle.generation) << 32) | handle.index;
}

fn unpack(key: u64) Handle {
    return .{ .index = @truncate(key), .generation = @truncate(key >> 32) };
}

/// Signed distance of `shape` at `point`.
pub fn shapeSignedDistance(shape: Shape, point: Vec3) f32 {
    if (!math.isFinite3(point)) return std.math.inf(f32);
    return switch (shape) {
        .sphere => |s| math.length3(math.sub3(point, s.center)) - s.radius,
        .aabb, .box => |b| aabbDistance(point, b.min, b.max),
        .capsule => |c| capsuleDistance(point, c.start, c.end, c.radius),
        .obb => |o| obbDistance(point, o),
        .polygon2 => |p| polygonDistance(point, p),
        .custom => |c| c.signedDistanceFn(c.context, point),
    };
}

fn aabbDistance(point: Vec3, min: Vec3, max: Vec3) f32 {
    const outside = Vec3{
        axisOutside(point[0], min[0], max[0]),
        axisOutside(point[1], min[1], max[1]),
        axisOutside(point[2], min[2], max[2]),
    };
    const outside_len = math.length3(outside);
    if (outside_len > 0) return outside_len;
    const dx = @min(point[0] - min[0], max[0] - point[0]);
    const dy = @min(point[1] - min[1], max[1] - point[1]);
    const dz = @min(point[2] - min[2], max[2] - point[2]);
    return -@min(dx, @min(dy, dz));
}

fn axisOutside(x: f32, lo: f32, hi: f32) f32 {
    if (x < lo) return x - lo;
    if (x > hi) return x - hi;
    return 0;
}

fn capsuleDistance(point: Vec3, start: Vec3, end: Vec3, radius: f32) f32 {
    const ab = math.sub3(end, start);
    const ap = math.sub3(point, start);
    const denom = math.dot3(ab, ab);
    const t = if (denom > 0) math.clamp01(math.dot3(ap, ab) / denom) else 0;
    const closest = math.add3(start, math.scale3(ab, t));
    return math.length3(math.sub3(point, closest)) - radius;
}

fn obbDistance(point: Vec3, obb: Shape.Obb) f32 {
    const local_world = math.sub3(point, obb.center);
    const local = Vec3{
        math.dot3(local_world, obb.axes[0]),
        math.dot3(local_world, obb.axes[1]),
        math.dot3(local_world, obb.axes[2]),
    };
    return aabbDistance(local, math.scale3(obb.half_extents, -1), obb.half_extents);
}

fn polygonDistance(point: Vec3, polygon: Shape.Polygon2) f32 {
    if (polygon.points.len < 3) return std.math.inf(f32);
    const inside_y = point[1] >= polygon.y_min and point[1] <= polygon.y_max;
    const inside_poly = pointInPolygon(.{ point[0], point[2] }, polygon.points);
    const edge = distanceToPolygonEdges(.{ point[0], point[2] }, polygon.points);
    const planar: f32 = if (inside_poly) -edge else edge;
    if (!inside_y) {
        const dy = if (point[1] < polygon.y_min) polygon.y_min - point[1] else point[1] - polygon.y_max;
        if (planar <= 0) return dy;
        return @sqrt(planar * planar + dy * dy);
    }
    return planar;
}

fn pointInPolygon(point: Vec2, points: []const Vec2) bool {
    var inside = false;
    var j = points.len - 1;
    for (points, 0..) |pi, i| {
        const pj = points[j];
        const intersect = ((pi[1] > point[1]) != (pj[1] > point[1])) and
            (point[0] < (pj[0] - pi[0]) * (point[1] - pi[1]) / ((pj[1] - pi[1]) + 1e-20) + pi[0]);
        if (intersect) inside = !inside;
        j = i;
    }
    return inside;
}

fn distanceToPolygonEdges(point: Vec2, points: []const Vec2) f32 {
    var best = std.math.inf(f32);
    var j = points.len - 1;
    for (points, 0..) |pi, i| {
        best = @min(best, distanceToSegment2(point, points[j], pi));
        j = i;
    }
    return best;
}

fn distanceToSegment2(point: Vec2, a: Vec2, b: Vec2) f32 {
    const ab = math.sub2(b, a);
    const ap = math.sub2(point, a);
    const denom = math.dot2(ab, ab);
    const t = if (denom > 0) math.clamp01(math.dot2(ap, ab) / denom) else 0;
    return math.length2(math.sub2(point, math.add2(a, math.scale2(ab, t))));
}

test "sphere weight is 1 inside and fades across blend distance" {
    const zone = Zone{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 10 } },
        .blend_distance = 5,
    };
    try std.testing.expectEqual(@as(f32, 1), zone.sampleWeight(.{ 0, 0, 0 }));
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), zone.sampleWeight(.{ 12.5, 0, 0 }), 1e-5);
    try std.testing.expectEqual(@as(f32, 0), zone.sampleWeight(.{ 16, 0, 0 }));
}

test "capsule, aabb, and polygon queries" {
    const capsule = Zone{ .shape = .{ .capsule = .{ .start = .{ 0, 0, 0 }, .end = .{ 0, 4, 0 }, .radius = 1 } } };
    try std.testing.expect(capsule.contains(.{ 0, 2, 0 }));
    try std.testing.expect(!capsule.contains(.{ 2, 2, 0 }));

    const box = Zone{ .shape = .{ .aabb = .{ .min = .{ -1, -1, -1 }, .max = .{ 1, 1, 1 } } } };
    try std.testing.expect(box.contains(.{ 0, 0, 0 }));
    try std.testing.expect(box.distance(.{ 3, 0, 0 }) > 1.9);

    const square = [_]Vec2{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
    const poly = Zone{ .shape = .{ .polygon2 = .{ .points = &square } } };
    try std.testing.expect(poly.contains(.{ 0, 0, 0 }));
    try std.testing.expect(!poly.contains(.{ 2, 0, 0 }));
}

test "index priority, stale handles, and occupancy events" {
    const allocator = std.testing.allocator;
    var index = ZoneIndex.init(allocator);
    defer index.deinit();

    const low = try index.add(.{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 5 } },
        .priority = 1,
    });
    const high = try index.add(.{
        .shape = .{ .sphere = .{ .center = .{ 0, 0, 0 }, .radius = 5 } },
        .priority = 4,
    });
    const best = index.sampleBest(.{ 0, 0, 0 }).?;
    try std.testing.expectEqual(high.index, best.handle.index);

    try std.testing.expect(index.remove(low));
    try std.testing.expect(index.get(low) == null);

    var occupancy = Occupancy.init(allocator);
    defer occupancy.deinit();
    var events: std.ArrayList(Occupancy.Event) = .empty;
    defer events.deinit(allocator);
    try occupancy.update(&index, .{ 0, 0, 0 }, &events, allocator);
    try std.testing.expectEqual(@as(usize, 1), events.items.len);
    try std.testing.expect(events.items[0].kind == .enter);
    events.clearRetainingCapacity();
    try occupancy.update(&index, .{ 20, 0, 0 }, &events, allocator);
    try std.testing.expectEqual(@as(usize, 1), events.items.len);
    try std.testing.expect(events.items[0].kind == .exit);
}
