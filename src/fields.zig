//! Spatial sampling of scalar, vector, and custom values.
//!
//! Fields answer "what value exists at this position?". They do not require Zones.

const std = @import("std");
const math = @import("math");

/// Two-component vector.
pub const Vec2 = math.Vec2;
/// Three-component vector.
pub const Vec3 = math.Vec3;
/// Linear RGBA color.
pub const Color = [4]f32;

/// Combine operations for two samples of the same type.
pub const Operation = enum { add, multiply, min, max, override, lerp };

/// User-provided scalar sampler. Context lifetime stays with the caller.
pub const ScalarSampler = struct {
    context: *const anyopaque,
    sampleFn: *const fn (*const anyopaque, Vec3, u64) f32,

    /// Samples at a world position and deterministic simulation tick.
    pub fn sample(self: ScalarSampler, position: Vec3, tick: u64) f32 {
        return self.sampleFn(self.context, position, tick);
    }

    /// Samples many positions into `out`. Lengths must match.
    pub fn sampleBatch(self: ScalarSampler, positions: []const Vec3, tick: u64, out: []f32) bool {
        if (positions.len != out.len) return false;
        for (positions, 0..) |position, i| out[i] = self.sample(position, tick);
        return true;
    }
};

/// User-provided 3D vector sampler.
pub const VectorSampler = struct {
    context: *const anyopaque,
    sampleFn: *const fn (*const anyopaque, Vec3, u64) Vec3,

    /// Samples at a world position and deterministic simulation tick.
    pub fn sample(self: VectorSampler, position: Vec3, tick: u64) Vec3 {
        return self.sampleFn(self.context, position, tick);
    }

    /// Samples many positions into `out`. Lengths must match.
    pub fn sampleBatch(self: VectorSampler, positions: []const Vec3, tick: u64, out: []Vec3) bool {
        if (positions.len != out.len) return false;
        for (positions, 0..) |position, i| out[i] = self.sample(position, tick);
        return true;
    }
};

/// Constant scalar source.
pub const ConstantScalar = struct {
    value: f32 = 0,

    /// Returns a sampler borrowing `self`.
    pub fn sampler(self: *const ConstantScalar) ScalarSampler {
        return .{ .context = self, .sampleFn = sampleConstantScalar };
    }
};

/// Constant vector source.
pub const ConstantVector = struct {
    value: Vec3 = .{ 0, 0, 0 },

    /// Returns a sampler borrowing `self`.
    pub fn sampler(self: *const ConstantVector) VectorSampler {
        return .{ .context = self, .sampleFn = sampleConstantVector };
    }
};

/// Dense scalar grid on the XZ plane with bilinear interpolation.
pub const ScalarGrid = struct {
    origin: Vec2,
    cell_size: f32,
    width: u32,
    height: u32,
    values: []const f32,

    /// Returns a sampler borrowing `self`. `values.len` must be `width * height`.
    pub fn sampler(self: *const ScalarGrid) ScalarSampler {
        return .{ .context = self, .sampleFn = sampleScalarGrid };
    }

    /// Bilinear sample. Positions outside the grid clamp to the border.
    pub fn sample(self: ScalarGrid, position: Vec3) f32 {
        if (self.width == 0 or self.height == 0 or self.values.len < self.width * self.height) return 0;
        if (!(self.cell_size > 0) or !math.isFinite3(position)) return 0;
        const fx = (position[0] - self.origin[0]) / self.cell_size;
        const fz = (position[2] - self.origin[1]) / self.cell_size;
        const x0 = clampIndex(fx, self.width);
        const z0 = clampIndex(fz, self.height);
        const x1 = @min(x0 + 1, self.width - 1);
        const z1 = @min(z0 + 1, self.height - 1);
        const tx = math.clamp01(fx - @as(f32, @floatFromInt(x0)));
        const tz = math.clamp01(fz - @as(f32, @floatFromInt(z0)));
        const v00 = self.at(x0, z0);
        const v10 = self.at(x1, z0);
        const v01 = self.at(x0, z1);
        const v11 = self.at(x1, z1);
        const a = v00 + (v10 - v00) * tx;
        const b = v01 + (v11 - v01) * tx;
        return a + (b - a) * tz;
    }

    fn at(self: ScalarGrid, x: u32, z: u32) f32 {
        return self.values[z * self.width + x];
    }
};

/// Combines two scalar samples.
pub fn combineScalar(base: f32, overlay: f32, operation: Operation, weight: f32) f32 {
    const t = math.clamp01(weight);
    return switch (operation) {
        .add => base + overlay * t,
        .multiply => base * (1 + (overlay - 1) * t),
        .min => @min(base, overlay),
        .max => @max(base, overlay),
        .override => overlay,
        .lerp => base + (overlay - base) * t,
    };
}

/// Combines two vector samples.
pub fn combineVector(base: Vec3, overlay: Vec3, operation: Operation, weight: f32) Vec3 {
    const t = math.clamp01(weight);
    return switch (operation) {
        .add => math.add3(base, math.scale3(overlay, t)),
        .multiply => .{
            base[0] * (1 + (overlay[0] - 1) * t),
            base[1] * (1 + (overlay[1] - 1) * t),
            base[2] * (1 + (overlay[2] - 1) * t),
        },
        .min => .{ @min(base[0], overlay[0]), @min(base[1], overlay[1]), @min(base[2], overlay[2]) },
        .max => .{ @max(base[0], overlay[0]), @max(base[1], overlay[1]), @max(base[2], overlay[2]) },
        .override => overlay,
        .lerp => math.lerp3(base, overlay, t),
    };
}

/// Blends two scalar samples with a clamped weight. Kept as a convenience alias of lerp.
pub fn blendScalar(a: f32, b: f32, weight: f32) f32 {
    return combineScalar(a, b, .lerp, weight);
}

/// Deterministic hash noise in `[0, 1)` from position, tick, and seed.
pub fn hashNoise(position: Vec3, tick: u64, seed: u64) f32 {
    var hasher = std.hash.Wyhash.init(seed);
    hasher.update(std.mem.asBytes(&position[0]));
    hasher.update(std.mem.asBytes(&position[1]));
    hasher.update(std.mem.asBytes(&position[2]));
    hasher.update(std.mem.asBytes(&tick));
    const bits = hasher.final();
    return @as(f32, @floatFromInt(bits & 0x00ff_ffff)) / 16777216.0;
}

fn sampleConstantScalar(context: *const anyopaque, _: Vec3, _: u64) f32 {
    const self: *const ConstantScalar = @ptrCast(@alignCast(context));
    return self.value;
}

fn sampleConstantVector(context: *const anyopaque, _: Vec3, _: u64) Vec3 {
    const self: *const ConstantVector = @ptrCast(@alignCast(context));
    return self.value;
}

fn sampleScalarGrid(context: *const anyopaque, position: Vec3, _: u64) f32 {
    const self: *const ScalarGrid = @ptrCast(@alignCast(context));
    return self.sample(position);
}

fn clampIndex(value: f32, size: u32) u32 {
    if (!std.math.isFinite(value) or value <= 0) return 0;
    const last = size - 1;
    const truncated: u32 = @intFromFloat(@min(value, @as(f32, @floatFromInt(last))));
    return truncated;
}

test "constant and grid samplers" {
    const constant = ConstantScalar{ .value = 3.5 };
    try std.testing.expectEqual(@as(f32, 3.5), constant.sampler().sample(.{ 9, 0, 1 }, 0));

    const values = [_]f32{ 0, 10, 20, 30 };
    const grid = ScalarGrid{
        .origin = .{ 0, 0 },
        .cell_size = 1,
        .width = 2,
        .height = 2,
        .values = &values,
    };
    try std.testing.expectApproxEqAbs(@as(f32, 0), grid.sample(.{ 0, 0, 0 }), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 15), grid.sample(.{ 0.5, 0, 0.5 }), 1e-4);
}

test "combine operations and deterministic noise" {
    try std.testing.expectEqual(@as(f32, 7), combineScalar(5, 2, .add, 1));
    try std.testing.expectEqual(@as(f32, 9), combineScalar(2, 9, .lerp, 1));
    const a = hashNoise(.{ 1, 2, 3 }, 8, 99);
    const b = hashNoise(.{ 1, 2, 3 }, 8, 99);
    try std.testing.expectEqual(a, b);
}
