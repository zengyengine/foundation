//! Hierarchical semantic tags with registry-local identifiers.
//!
//! Names are interned once. Hot queries use `TagId` values, not strings.
//! This module is independent of Zengy and of the existing `gameplay-tags` package:
//! it is a generic classification primitive for tools, environment, and gameplay.

const std = @import("std");

/// Integer identifier assigned by a `Registry`. Stable for the registry lifetime.
pub const TagId = enum(u32) { _ };

/// Maximum accepted tag name length in bytes.
pub const max_name_len: usize = 128;
/// Maximum accepted dotted segment length in bytes.
pub const max_segment_len: usize = 32;

/// Errors produced while validating or interning tag names.
pub const Error = error{
    EmptyTag,
    InvalidTag,
    NameTooLong,
    TooManyTags,
    UnknownTag,
    OutOfMemory,
};

/// Registry that owns interned names and ancestor relationships.
pub const Registry = struct {
    allocator: std.mem.Allocator,
    names: std.ArrayList([]u8) = .empty,
    ids: std.StringHashMap(TagId),
    parents: std.ArrayList(?TagId) = .empty,

    /// Initializes an empty registry. The caller owns the returned value.
    pub fn init(allocator: std.mem.Allocator) Registry {
        return .{
            .allocator = allocator,
            .ids = std.StringHashMap(TagId).init(allocator),
        };
    }

    /// Releases every interned name and lookup table.
    pub fn deinit(self: *Registry) void {
        for (self.names.items) |name| self.allocator.free(name);
        self.names.deinit(self.allocator);
        self.ids.deinit();
        self.parents.deinit(self.allocator);
        self.* = undefined;
    }

    /// Returns the number of interned tags, including implicit ancestors.
    pub fn count(self: *const Registry) usize {
        return self.names.items.len;
    }

    /// Interns `name` and every missing ancestor. Re-interning is idempotent.
    pub fn intern(self: *Registry, name: []const u8) Error!TagId {
        try validateName(name);
        if (self.ids.get(name)) |id| return id;
        if (parentName(name)) |parent| _ = try self.intern(parent);
        return self.internExact(name);
    }

    /// Looks up an already interned name. Does not create ancestors.
    pub fn resolve(self: *const Registry, name: []const u8) Error!TagId {
        try validateName(name);
        return self.ids.get(name) orelse error.UnknownTag;
    }

    /// Returns the interned name for `id`, or null when the id is unknown.
    pub fn nameOf(self: *const Registry, id: TagId) ?[]const u8 {
        const index: usize = @intFromEnum(id);
        if (index >= self.names.items.len) return null;
        return self.names.items[index];
    }

    /// Returns the parent id of `id`, or null for a root tag.
    pub fn parentOf(self: *const Registry, id: TagId) ?TagId {
        const index: usize = @intFromEnum(id);
        if (index >= self.parents.items.len) return null;
        return self.parents.items[index];
    }

    /// True when `id` is `ancestor` or a descendant of `ancestor`.
    pub fn isA(self: *const Registry, id: TagId, ancestor: TagId) bool {
        var current: ?TagId = id;
        while (current) |tag| {
            if (tag == ancestor) return true;
            current = self.parentOf(tag);
        }
        return false;
    }

    fn internExact(self: *Registry, name: []const u8) Error!TagId {
        if (self.names.items.len >= std.math.maxInt(u32)) return error.TooManyTags;
        const owned = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned);
        const id: TagId = @enumFromInt(self.names.items.len);
        try self.names.append(self.allocator, owned);
        errdefer _ = self.names.pop();
        const parent = if (parentName(name)) |p| self.ids.get(p) else null;
        try self.parents.append(self.allocator, parent);
        errdefer _ = self.parents.pop();
        try self.ids.put(owned, id);
        return id;
    }
};

/// Dynamically sized set of registry-local tag identifiers.
pub const Set = struct {
    allocator: std.mem.Allocator,
    bits: std.DynamicBitSet,

    /// Creates an empty set.
    pub fn init(allocator: std.mem.Allocator) !Set {
        return .{
            .allocator = allocator,
            .bits = try std.DynamicBitSet.initEmpty(allocator, 0),
        };
    }

    /// Releases bit storage.
    pub fn deinit(self: *Set) void {
        self.bits.deinit();
        self.* = undefined;
    }

    /// Adds `id`. Grows the bitset when needed.
    pub fn add(self: *Set, id: TagId) !void {
        const index: usize = @intFromEnum(id);
        if (index >= self.bits.capacity()) try self.bits.resize(index + 1, false);
        self.bits.set(index);
    }

    /// Removes `id` when present.
    pub fn remove(self: *Set, id: TagId) void {
        const index: usize = @intFromEnum(id);
        if (index < self.bits.capacity()) self.bits.unset(index);
    }

    /// Exact membership test.
    pub fn contains(self: *const Set, id: TagId) bool {
        const index: usize = @intFromEnum(id);
        return index < self.bits.capacity() and self.bits.isSet(index);
    }

    /// True when the set contains `id` or any descendant of `id`.
    pub fn containsHierarchical(self: *const Set, registry: *const Registry, id: TagId) bool {
        var index: usize = 0;
        while (index < registry.count()) : (index += 1) {
            const candidate: TagId = @enumFromInt(index);
            if (self.contains(candidate) and registry.isA(candidate, id)) return true;
        }
        return false;
    }

    /// Number of tags currently stored.
    pub fn len(self: *const Set) usize {
        return self.bits.count();
    }

    /// Writes interned ids in ascending order. Caller owns the returned slice.
    pub fn toIds(self: *const Set, allocator: std.mem.Allocator) ![]TagId {
        var list: std.ArrayList(TagId) = .empty;
        errdefer list.deinit(allocator);
        var index: usize = 0;
        while (index < self.bits.capacity()) : (index += 1) {
            if (self.bits.isSet(index)) try list.append(allocator, @enumFromInt(index));
        }
        return list.toOwnedSlice(allocator);
    }

    /// Rebuilds a set from previously serialized ids. Unknown ids are rejected.
    pub fn fromIds(allocator: std.mem.Allocator, registry: *const Registry, ids: []const TagId) !Set {
        var set = try Set.init(allocator);
        errdefer set.deinit();
        for (ids) |id| {
            if (registry.nameOf(id) == null) return error.UnknownTag;
            try set.add(id);
        }
        return set;
    }
};

/// Resolved include/exclude query. Build once, then reuse.
pub const Query = struct {
    all: []TagId = &.{},
    any: []TagId = &.{},
    none: []TagId = &.{},
    hierarchical: bool = false,
    allocator: std.mem.Allocator,

    /// Resolves tag names against `registry`. Unknown names fail without mutating the registry.
    pub fn init(
        allocator: std.mem.Allocator,
        registry: *const Registry,
        options: struct {
            all: []const []const u8 = &.{},
            any: []const []const u8 = &.{},
            none: []const []const u8 = &.{},
            hierarchical: bool = false,
        },
    ) !Query {
        const all_ids = try resolveList(allocator, registry, options.all);
        errdefer allocator.free(all_ids);
        const any_ids = try resolveList(allocator, registry, options.any);
        errdefer allocator.free(any_ids);
        const none_ids = try resolveList(allocator, registry, options.none);
        errdefer allocator.free(none_ids);
        return .{
            .allocator = allocator,
            .all = all_ids,
            .any = any_ids,
            .none = none_ids,
            .hierarchical = options.hierarchical,
        };
    }

    /// Releases resolved id lists.
    pub fn deinit(self: *Query) void {
        self.allocator.free(self.all);
        self.allocator.free(self.any);
        self.allocator.free(self.none);
        self.* = undefined;
    }

    /// Evaluates the query against `set`.
    pub fn matches(self: Query, registry: *const Registry, set: *const Set) bool {
        for (self.all) |id| {
            if (!has(registry, set, id, self.hierarchical)) return false;
        }
        if (self.any.len > 0) {
            var matched = false;
            for (self.any) |id| {
                if (has(registry, set, id, self.hierarchical)) {
                    matched = true;
                    break;
                }
            }
            if (!matched) return false;
        }
        for (self.none) |id| {
            if (has(registry, set, id, self.hierarchical)) return false;
        }
        return true;
    }
};

/// Interns every name in `names` into a new set.
pub fn createSet(allocator: std.mem.Allocator, registry: *Registry, names: []const []const u8) !Set {
    var set = try Set.init(allocator);
    errdefer set.deinit();
    for (names) |name| try set.add(try registry.intern(name));
    return set;
}

fn has(registry: *const Registry, set: *const Set, id: TagId, hierarchical: bool) bool {
    return if (hierarchical) set.containsHierarchical(registry, id) else set.contains(id);
}

fn resolveList(allocator: std.mem.Allocator, registry: *const Registry, names: []const []const u8) ![]TagId {
    const ids = try allocator.alloc(TagId, names.len);
    errdefer allocator.free(ids);
    for (names, 0..) |name, i| ids[i] = try registry.resolve(name);
    return ids;
}

fn parentName(name: []const u8) ?[]const u8 {
    const index = std.mem.lastIndexOfScalar(u8, name, '.') orelse return null;
    if (index == 0) return null;
    return name[0..index];
}

/// Rejects empty, overlong, or malformed dotted names.
pub fn validateName(name: []const u8) Error!void {
    if (name.len == 0) return error.EmptyTag;
    if (name.len > max_name_len) return error.NameTooLong;
    if (name[0] == '.' or name[name.len - 1] == '.') return error.InvalidTag;
    var segment_len: usize = 0;
    for (name) |byte| {
        if (byte == '.') {
            if (segment_len == 0) return error.InvalidTag;
            segment_len = 0;
            continue;
        }
        const ok = (byte >= 'a' and byte <= 'z') or
            (byte >= 'A' and byte <= 'Z') or
            (byte >= '0' and byte <= '9') or
            byte == '_';
        if (!ok) return error.InvalidTag;
        segment_len += 1;
        if (segment_len > max_segment_len) return error.InvalidTag;
    }
}

test "intern creates ancestors and queries stay id-based" {
    const allocator = std.testing.allocator;
    var registry = Registry.init(allocator);
    defer registry.deinit();

    const outdoor = try registry.intern("environment.outdoor");
    try std.testing.expect(registry.nameOf(try registry.resolve("environment")) != null);
    try std.testing.expectEqualStrings("environment.outdoor", registry.nameOf(outdoor).?);

    var set = try createSet(allocator, &registry, &.{ "entity.interactive", "surface.wood", "state.locked" });
    defer set.deinit();
    const locked = try registry.resolve("state.locked");
    try std.testing.expect(set.contains(locked));

    _ = try registry.intern("state.disabled");
    var query = try Query.init(allocator, &registry, .{
        .all = &.{"entity.interactive"},
        .none = &.{"state.disabled"},
        .hierarchical = true,
    });
    defer query.deinit();
    try std.testing.expect(query.matches(&registry, &set));
}

test "hierarchical match accepts descendants and serialization round-trips ids" {
    const allocator = std.testing.allocator;
    var registry = Registry.init(allocator);
    defer registry.deinit();
    _ = try registry.intern("environment.outdoor.rain");

    var set = try createSet(allocator, &registry, &.{"environment.outdoor.rain"});
    defer set.deinit();
    const environment = try registry.resolve("environment");
    try std.testing.expect(set.containsHierarchical(&registry, environment));

    const ids = try set.toIds(allocator);
    defer allocator.free(ids);
    var restored = try Set.fromIds(allocator, &registry, ids);
    defer restored.deinit();
    try std.testing.expectEqual(set.len(), restored.len());
}

test "invalid names are rejected" {
    try std.testing.expectError(error.EmptyTag, validateName(""));
    try std.testing.expectError(error.InvalidTag, validateName("state..locked"));
    try std.testing.expectError(error.InvalidTag, validateName(".state"));
}
