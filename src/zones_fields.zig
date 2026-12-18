//! Optional composition of Zones influence with Fields samples.

const fields = @import("fields");
const zones = @import("zones");

/// Blends `global` toward `local` using `zone.sampleWeight(position)`.
pub fn blendScalar(
    global: fields.ScalarSampler,
    local: fields.ScalarSampler,
    zone: zones.Zone,
    position: zones.Vec3,
    tick: u64,
) f32 {
    const weight = zone.sampleWeight(position);
    return fields.combineScalar(global.sample(position, tick), local.sample(position, tick), .lerp, weight);
}

/// Blends two vector fields with zone influence.
pub fn blendVector(
    global: fields.VectorSampler,
    local: fields.VectorSampler,
    zone: zones.Zone,
    position: zones.Vec3,
    tick: u64,
) fields.Vec3 {
    const weight = zone.sampleWeight(position);
    return fields.combineVector(global.sample(position, tick), local.sample(position, tick), .lerp, weight);
}
