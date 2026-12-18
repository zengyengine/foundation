//! Fields example: sample a constant, a grid, and a combined scalar field.
const std = @import("std");
const fields = @import("fields");

pub fn main() !void {
    const temperature = fields.ConstantScalar{ .value = 18 };
    const sampled = temperature.sampler().sample(.{ 4, 0, 2 }, 0);

    const values = [_]f32{ 0, 10, 20, 30 };
    const grid = fields.ScalarGrid{
        .origin = .{ 0, 0 },
        .cell_size = 1,
        .width = 2,
        .height = 2,
        .values = &values,
    };
    const grid_sample = grid.sampler().sample(.{ 0.5, 0, 0.5 }, 0);
    const blended = fields.combineScalar(sampled, grid_sample, .lerp, 0.5);
    const noise = fields.hashNoise(.{ 1, 0, 1 }, 8, 99);

    if (sampled != 18 or grid_sample < 14 or grid_sample > 16 or noise < 0 or noise >= 1) {
        return error.UnexpectedFields;
    }

    std.debug.print(
        "constant={d:.1} grid={d:.2} blend={d:.2} noise={d:.3}\n",
        .{ sampled, grid_sample, blended, noise },
    );
}
