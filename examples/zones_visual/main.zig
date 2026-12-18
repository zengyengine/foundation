//! Visual Zones example: overlapping regions, blend falloff, and a mouse probe.
const std = @import("std");
const engine = @import("engine");
const zones = @import("zones");
const canvas = @import("canvas");

const State = struct {
    canvas: *canvas.Canvas,
    label: [96]u8 = undefined,
};

fn worldFromScreen(screen_x: f32, screen_y: f32) zones.Vec3 {
    return .{ (screen_x - 550) / 8, 0, (screen_y - 360) / 8 };
}

fn screenX(world_x: f32) f32 {
    return 550 + world_x * 8;
}

fn screenY(world_z: f32) f32 {
    return 360 + world_z * 8;
}

fn render(ctx: *engine.SystemContext) !void {
    const state = ctx.resources.get(State) orelse return;
    const view = state.canvas;

    const cave = zones.Zone{
        .shape = .{ .sphere = .{ .center = .{ -8, 0, 0 }, .radius = 16 } },
        .blend_distance = 6,
        .priority = 1,
    };
    const shelter = zones.Zone{
        .shape = .{ .aabb = .{ .min = .{ 2, -1, -10 }, .max = .{ 22, 1, 10 } } },
        .blend_distance = 4,
        .priority = 4,
    };

    const probe = worldFromScreen(view.input.mouse_x, view.input.mouse_y);
    const cave_weight = cave.sampleWeight(probe);
    const shelter_weight = shelter.sampleWeight(probe);

    try view.begin(canvas.rgb(0.07, 0.09, 0.12));
    try view.circle(screenX(-8), screenY(0), (16 + 6) * 8, canvas.rgba(0.25, 0.55, 0.95, 0.18));
    try view.circle(screenX(-8), screenY(0), 16 * 8, canvas.rgba(0.25, 0.55, 0.95, 0.45));
    try view.rect(screenX(2), screenY(-10), 20 * 8, 20 * 8, canvas.rgba(0.95, 0.62, 0.22, 0.35));
    try view.circle(view.input.mouse_x, view.input.mouse_y, 7, canvas.rgb(0.95, 0.95, 0.98));

    const label = try std.fmt.bufPrint(&state.label, "cave {d:.2}  shelter {d:.2}  move the mouse", .{ cave_weight, shelter_weight });
    try view.text(24, 24, "Zones", canvas.rgb(0.95, 0.96, 0.98));
    try view.text(24, 52, label, canvas.rgb(0.78, 0.84, 0.92));
    try view.present();
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();

    var app = engine.App.init(gpa.allocator(), .{});
    defer app.deinit();
    try canvas.Canvas.prepare(&app, "Zengy Foundation - Zones");
    try app.scheduler.addSystem(.{
        .name = "zones_visual.render",
        .stage = .render_extract,
        .run = render,
    });
    try app.initialize();

    var view = try canvas.Canvas.attach(&app);
    defer view.deinit();
    try app.resources.insert(State, .{ .canvas = &view });
    try canvas.run(&app);
}
