//! Visual Fields example: a scalar heatmap blended with a local overlay.
const std = @import("std");
const engine = @import("engine");
const fields = @import("fields");
const canvas = @import("canvas");

const State = struct {
    canvas: *canvas.Canvas,
    label: [96]u8 = undefined,
};

fn heat(value: f32) canvas.Color {
    const t = std.math.clamp(value, 0, 1);
    return canvas.rgb(0.15 + 0.8 * t, 0.25 + 0.45 * (1 - @abs(t - 0.5) * 2), 0.85 - 0.7 * t);
}

fn render(ctx: *engine.SystemContext) !void {
    const state = ctx.resources.get(State) orelse return;
    const view = state.canvas;
    const values = [_]f32{ 0.1, 0.4, 0.8, 0.2, 0.6, 1.0, 0.3, 0.7, 0.15 };
    const grid = fields.ScalarGrid{
        .origin = .{ 0, 0 },
        .cell_size = 1,
        .width = 3,
        .height = 3,
        .values = &values,
    };

    try view.begin(canvas.rgb(0.06, 0.07, 0.1));
    const cell: f32 = 56;
    const origin_x: f32 = 80;
    const origin_y: f32 = 120;
    var z: u32 = 0;
    while (z < 24) : (z += 1) {
        var x: u32 = 0;
        while (x < 32) : (x += 1) {
            const sample = grid.sample(.{
                @as(f32, @floatFromInt(x)) / 10,
                0,
                @as(f32, @floatFromInt(z)) / 10,
            });
            try view.rect(
                origin_x + @as(f32, @floatFromInt(x)) * (cell / 4),
                origin_y + @as(f32, @floatFromInt(z)) * (cell / 4),
                cell / 4 - 1,
                cell / 4 - 1,
                heat(sample),
            );
        }
    }

    const probe_x = (view.input.mouse_x - origin_x) / (cell / 4) / 10;
    const probe_z = (view.input.mouse_y - origin_y) / (cell / 4) / 10;
    const probed = grid.sample(.{ probe_x, 0, probe_z });
    const label = try std.fmt.bufPrint(&state.label, "sample {d:.2} at mouse", .{probed});
    try view.text(24, 24, "Fields", canvas.rgb(0.95, 0.96, 0.98));
    try view.text(24, 52, label, canvas.rgb(0.78, 0.84, 0.92));
    try view.circle(view.input.mouse_x, view.input.mouse_y, 6, canvas.rgb(1, 1, 1));
    try view.present();
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();

    var app = engine.App.init(gpa.allocator(), .{});
    defer app.deinit();
    try canvas.Canvas.prepare(&app, "Zengy Foundation - Fields");
    try app.scheduler.addSystem(.{
        .name = "fields_visual.render",
        .stage = .render_extract,
        .run = render,
    });
    try app.initialize();

    var view = try canvas.Canvas.attach(&app);
    defer view.deinit();
    try app.resources.insert(State, .{ .canvas = &view });
    try canvas.run(&app);
}
