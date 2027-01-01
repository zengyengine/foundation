const std = @import("std");

const module_names = [_][]const u8{
    "math",
    "tags",
    "zones",
    "fields",
    "zones_fields",
    "modifiers",
    "conditions",
    "reservations",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const with_zengy = b.option(bool, "with-zengy", "Build optional Zengy plugins and visual examples") orelse false;

    const foundation = b.addModule("zengy_foundation", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    inline for (module_names) |name| {
        _ = b.addModule(name, .{
            .root_source_file = b.path("src/" ++ name ++ ".zig"),
            .target = target,
            .optimize = optimize,
        });
    }
    b.modules.get("zones").?.addImport("math", b.modules.get("math").?);
    b.modules.get("fields").?.addImport("math", b.modules.get("math").?);
    b.modules.get("conditions").?.addImport("tags", b.modules.get("tags").?);
    b.modules.get("zones_fields").?.addImport("fields", b.modules.get("fields").?);
    b.modules.get("zones_fields").?.addImport("zones", b.modules.get("zones").?);
    inline for (module_names) |name| {
        foundation.addImport(name, b.modules.get(name).?);
    }

    const unit_tests = b.addTest(.{ .root_module = foundation });
    const test_step = b.step("test", "Run Foundation unit tests");
    test_step.dependOn(&b.addRunArtifact(unit_tests).step);
    inline for (module_names) |name| {
        const module_tests = b.addTest(.{ .root_module = b.modules.get(name).? });
        test_step.dependOn(&b.addRunArtifact(module_tests).step);
    }

    if (with_zengy) {
        if (b.lazyDependency("zengy", .{ .target = target, .optimize = optimize, .@"sdk-only" = true })) |sdk| {
            const plugin = b.addModule("foundation_plugin", .{
                .root_source_file = b.path("src/plugin.zig"),
                .target = target,
                .optimize = optimize,
            });
            plugin.addImport("engine", sdk.module("engine"));
            plugin.addImport("tags", b.modules.get("tags").?);
            plugin.addImport("zones", b.modules.get("zones").?);
            plugin.addImport("reservations", b.modules.get("reservations").?);
            const plugin_tests = b.addTest(.{ .root_module = plugin });
            const plugin_step = b.step("test-plugin", "Run optional Zengy plugin tests");
            plugin_step.dependOn(&b.addRunArtifact(plugin_tests).step);
            test_step.dependOn(plugin_step);
        }
    }

    const example_mod = b.createModule(.{
        .root_source_file = b.path("examples/headless/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    example_mod.addImport("zengy_foundation", foundation);
    const example = b.addExecutable(.{ .name = "foundation-headless", .root_module = example_mod });
    const run_example = b.step("run-example", "Run the headless Foundation example");
    run_example.dependOn(&b.addRunArtifact(example).step);

    const module_examples = [_]struct { name: []const u8, path: []const u8, imports: []const []const u8 }{
        .{ .name = "tags", .path = "examples/tags/main.zig", .imports = &.{"tags"} },
        .{ .name = "zones", .path = "examples/zones/main.zig", .imports = &.{"zones"} },
        .{ .name = "fields", .path = "examples/fields/main.zig", .imports = &.{"fields"} },
        .{ .name = "zones-fields", .path = "examples/zones_fields/main.zig", .imports = &.{ "zones_fields", "fields", "zones" } },
        .{ .name = "modifiers", .path = "examples/modifiers/main.zig", .imports = &.{"modifiers"} },
        .{ .name = "conditions", .path = "examples/conditions/main.zig", .imports = &.{ "conditions", "tags" } },
        .{ .name = "reservations", .path = "examples/reservations/main.zig", .imports = &.{"reservations"} },
    };
    const run_examples = b.step("run-examples", "Run one usage example per Foundation module");
    inline for (module_examples) |module_example| {
        const module_example_mod = b.createModule(.{
            .root_source_file = b.path(module_example.path),
            .target = target,
            .optimize = optimize,
        });
        inline for (module_example.imports) |import_name| {
            module_example_mod.addImport(import_name, b.modules.get(import_name).?);
        }
        const module_example_exe = b.addExecutable(.{
            .name = "foundation-" ++ module_example.name,
            .root_module = module_example_mod,
        });
        const module_example_run = b.addRunArtifact(module_example_exe);
        run_examples.dependOn(&module_example_run.step);
        test_step.dependOn(&module_example_run.step);
        const module_example_step = b.step("run-example-" ++ module_example.name, "Run the " ++ module_example.name ++ " example");
        module_example_step.dependOn(&module_example_run.step);
    }

    const zones_only = b.createModule(.{
        .root_source_file = b.path("tests/zones_only.zig"),
        .target = target,
        .optimize = optimize,
    });
    zones_only.addImport("zones", b.modules.get("zones").?);
    const zones_consumer = b.addExecutable(.{ .name = "zones-only", .root_module = zones_only });
    const consumer_step = b.step("test-consumer", "Compile and run the Zones-only consumer");
    consumer_step.dependOn(&b.addRunArtifact(zones_consumer).step);
    test_step.dependOn(consumer_step);

    if (with_zengy) {
        addVisualExamples(b, target, optimize, &.{
            .{ .name = "zones", .path = "examples/zones_visual/main.zig", .imports = &.{"zones"} },
            .{ .name = "fields", .path = "examples/fields_visual/main.zig", .imports = &.{"fields"} },
        });
    }
}

const VisualExample = struct {
    name: []const u8,
    path: []const u8,
    imports: []const []const u8,
};

fn addVisualExamples(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    comptime examples: []const VisualExample,
) void {
    const wgpu_root = b.option([]const u8, "wgpu-root", "Absolute path to wgpu-native") orelse
        b.pathJoin(&.{ b.root.root_dir.path orelse ".", "..", "..", "..", ".deps", "wgpu-native" });
    const sdk = b.lazyDependency("zengy", .{
        .target = target,
        .optimize = optimize,
        .@"sdk-only" = true,
        .@"zengy-profile" = "desktop",
        .@"wgpu-root" = wgpu_root,
    }) orelse return;
    const zengy_mod = sdk.module("zengy");
    const draw_2d = zengy_mod.import_table.get("draw_2d") orelse return;
    const canvas = b.createModule(.{
        .root_source_file = b.path("examples/canvas.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    canvas.addImport("engine", sdk.module("engine"));
    canvas.addImport("zengy", zengy_mod);
    canvas.addImport("draw_2d", draw_2d);

    const run_visual = b.step("run-examples-visual", "Open the visual Foundation examples one after another");
    inline for (examples) |example| {
        const module = b.createModule(.{
            .root_source_file = b.path(example.path),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        });
        module.addImport("engine", sdk.module("engine"));
        module.addImport("zengy", zengy_mod);
        module.addImport("draw_2d", draw_2d);
        module.addImport("canvas", canvas);
        for (example.imports) |import_name| {
            module.addImport(import_name, b.modules.get(import_name).?);
        }
        const exe = b.addExecutable(.{
            .name = "foundation-" ++ example.name ++ "-visual",
            .root_module = module,
        });
        exe.root_module.addRPath(.{ .cwd_relative = b.pathJoin(&.{ wgpu_root, "lib" }) });
        const run = b.addRunArtifact(exe);
        run_visual.dependOn(&run.step);
        const step = b.step("run-example-" ++ example.name ++ "-visual", "Open the visual " ++ example.name ++ " example");
        step.dependOn(&run.step);
    }
}

/// Consumer helper: create Foundation modules that share the caller's target/optimize.
pub fn createModules(b: *std.Build, options: struct {
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
}) *std.Build.Module {
    const foundation = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = options.target,
        .optimize = options.optimize,
    });
    inline for (module_names) |name| {
        const module = b.createModule(.{
            .root_source_file = b.path("src/" ++ name ++ ".zig"),
            .target = options.target,
            .optimize = options.optimize,
        });
        foundation.addImport(name, module);
    }
    foundation.import_table.get("zones").?.addImport("math", foundation.import_table.get("math").?);
    foundation.import_table.get("fields").?.addImport("math", foundation.import_table.get("math").?);
    foundation.import_table.get("conditions").?.addImport("tags", foundation.import_table.get("tags").?);
    foundation.import_table.get("zones_fields").?.addImport("fields", foundation.import_table.get("fields").?);
    foundation.import_table.get("zones_fields").?.addImport("zones", foundation.import_table.get("zones").?);
    return foundation;
}
