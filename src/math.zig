//! Shared 2D/3D vectors for Foundation modules. Layout matches Zengy `[N]f32` math.

const std = @import("std");

/// Two-component vector in world units.
pub const Vec2 = [2]f32;
/// Three-component vector in world units.
pub const Vec3 = [3]f32;

/// Returns true when every component is finite.
pub fn isFinite2(v: Vec2) bool {
    return std.math.isFinite(v[0]) and std.math.isFinite(v[1]);
}

/// Returns true when every component is finite.
pub fn isFinite3(v: Vec3) bool {
    return std.math.isFinite(v[0]) and std.math.isFinite(v[1]) and std.math.isFinite(v[2]);
}

/// Component-wise addition.
pub fn add2(a: Vec2, b: Vec2) Vec2 {
    return .{ a[0] + b[0], a[1] + b[1] };
}

/// Component-wise subtraction.
pub fn sub2(a: Vec2, b: Vec2) Vec2 {
    return .{ a[0] - b[0], a[1] - b[1] };
}

/// Scales a 2D vector.
pub fn scale2(v: Vec2, s: f32) Vec2 {
    return .{ v[0] * s, v[1] * s };
}

/// Dot product of two 2D vectors.
pub fn dot2(a: Vec2, b: Vec2) f32 {
    return a[0] * b[0] + a[1] * b[1];
}

/// Euclidean length of a 2D vector.
pub fn length2(v: Vec2) f32 {
    return @sqrt(dot2(v, v));
}

/// Component-wise addition.
pub fn add3(a: Vec3, b: Vec3) Vec3 {
    return .{ a[0] + b[0], a[1] + b[1], a[2] + b[2] };
}

/// Component-wise subtraction.
pub fn sub3(a: Vec3, b: Vec3) Vec3 {
    return .{ a[0] - b[0], a[1] - b[1], a[2] - b[2] };
}

/// Scales a 3D vector.
pub fn scale3(v: Vec3, s: f32) Vec3 {
    return .{ v[0] * s, v[1] * s, v[2] * s };
}

/// Dot product of two 3D vectors.
pub fn dot3(a: Vec3, b: Vec3) f32 {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
}

/// Cross product of two 3D vectors.
pub fn cross3(a: Vec3, b: Vec3) Vec3 {
    return .{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    };
}

/// Euclidean length of a 3D vector.
pub fn length3(v: Vec3) f32 {
    return @sqrt(dot3(v, v));
}

/// Returns a unit vector, or zero when `v` is degenerate or non-finite.
pub fn normalize3(v: Vec3) Vec3 {
    if (!isFinite3(v)) return .{ 0, 0, 0 };
    const len = length3(v);
    if (!(len > 0)) return .{ 0, 0, 0 };
    return scale3(v, 1.0 / len);
}

/// Linear interpolation without clamping `t`.
pub fn lerp3(a: Vec3, b: Vec3, t: f32) Vec3 {
    return .{
        a[0] + (b[0] - a[0]) * t,
        a[1] + (b[1] - a[1]) * t,
        a[2] + (b[2] - a[2]) * t,
    };
}

/// Clamps `value` into `[lo, hi]`. Non-finite input becomes `lo`.
pub fn clamp(value: f32, lo: f32, hi: f32) f32 {
    if (!std.math.isFinite(value)) return lo;
    return std.math.clamp(value, lo, hi);
}

/// Clamps `value` into `[0, 1]`. Non-finite input becomes 0.
pub fn clamp01(value: f32) f32 {
    return clamp(value, 0, 1);
}

test "normalize3 returns zero for degenerate input" {
    try std.testing.expectEqual(Vec3{ 0, 0, 0 }, normalize3(.{ 0, 0, 0 }));
    const n = normalize3(.{ 0, 3, 0 });
    try std.testing.expectApproxEqAbs(@as(f32, 1), n[1], 1e-6);
}
