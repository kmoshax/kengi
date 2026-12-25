const std = @import("std");
const shaders = @import("shaders/generate.zig");

const Module = std.Build.Module;
const Mode = std.lang.OptimizeMode;

/// Every package, and the packages that it may use. A package cannot reach anything else.
const packages = .{
    .math = .{ "math/math.zig", .{} },
    .physics = .{ "physics/physics.zig", .{.math} },
    .input = .{ "input/input.zig", .{} },
    .shaders = .{ "shaders/layout.zig", .{} },
    .images = .{ "images/images.zig", .{} },
    .scene = .{ "scene/scene.zig", .{ .math, .shaders, .physics } },
    .blocks = .{ "blocks/blocks.zig", .{ .math, .shaders, .physics } },
    .bridge = .{ "bridge/bridge.zig", .{ .math, .input, .shaders, .physics, .scene, .blocks } },
    .host = .{ "host/host.zig", .{ .bridge, .scene } },
    .network = .{ "network/network.zig", .{ .math, .input, .bridge, .host } },
    .characters = .{ "characters/characters.zig", .{ .math, .images, .shaders, .bridge } },
    .vrm = .{ "vrm/vrm.zig", .{ .images, .shaders, .characters } },
    .vulkan = .{ "vulkan/vulkan.zig", .{ .shaders, .c } },
    .renderer = .{ "renderer/renderer.zig", .{ .math, .images, .shaders, .scene, .blocks, .bridge, .characters, .vulkan } },
    .kit = .{ "runtime/kit.zig", .{ .math, .input, .shaders, .physics, .scene, .blocks, .bridge } },
    .play = .{ "runtime/play.zig", .{ .math, .bridge, .kit } },
    .app = .{ "app/main.zig", .{ .math, .input, .images, .scene, .bridge, .host, .network, .characters, .vrm, .vulkan, .renderer } },
};
const Package = std.meta.FieldEnum(@TypeOf(packages));

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const engine_mode = b.option(Mode, "engine", "How to compile the engine (default: safe)") orelse .safe;
    const game_mode = b.option(Mode, "game", "How to compile the game (default: debug, the quickest to rebuild)") orelse .debug;
    const code = b.option([]const u8, "code", "The game.zig that was made from a game");

    buildEngine(.{ .b = b, .target = target, .mode = engine_mode });
    if (code) |path| buildGame(.{ .b = b, .target = target, .mode = game_mode }, path);
    buildShaders(b);
}

const Maker = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    mode: Mode,
    made: std.EnumArray(Package, ?*Module) = .initFill(null),

    fn module(self: *Maker, comptime package: Package) *Module {
        if (self.made.get(package)) |known| return known;

        const path, const uses = @field(packages, @tagName(package));
        const new = self.b.createModule(.{
            .root_source_file = self.b.path(path),
            .target = self.target,
            .optimize = self.mode,
        });
        self.made.set(package, new);

        inline for (uses) |used| new.addImport(@tagName(used), if (used == .c) self.headers() else self.module(used));
        return new;
    }

    fn withGame(self: *Maker, path: []const u8, code: []const u8) *Module {
        const game = self.b.createModule(.{
            .root_source_file = .{ .cwd_relative = code },
            .target = self.target,
            .optimize = self.mode,
        });
        const program = self.b.createModule(.{
            .root_source_file = self.b.path(path),
            .target = self.target,
            .optimize = self.mode,
        });

        game.addImport("kit", self.module(.kit));
        game.addImport("play", self.module(.play));
        program.addImport("play", self.module(.play));
        program.addImport("bridge", self.module(.bridge));
        program.addImport("game", game);
        return program;
    }

    fn headers(self: *Maker) *Module {
        return self.b.addTranslateC(.{
            .root_source_file = self.b.path("vulkan/c.h"),
            .target = self.target,
            .optimize = self.mode,
        }).createModule();
    }
};

fn buildEngine(settings: Maker) void {
    var maker = settings;
    const b = maker.b;

    const app = maker.module(.app);
    app.link_libc = true;
    app.linkSystemLibrary("SDL3", .{});

    const engine = b.addExecutable(.{ .name = "kengi", .root_module = app });
    b.step("engine", "Compile the engine").dependOn(&b.addInstallArtifact(engine, .{}).step);
}

/// The game is a program of its own, so that it can be replaced while the engine runs.
fn buildGame(settings: Maker, code: []const u8) void {
    var maker = settings;
    const b = maker.b;

    const program = b.addExecutable(.{ .name = "game", .root_module = maker.withGame("runtime/program.zig", code) });
    b.step("game", "Compile the game").dependOn(&b.addInstallArtifact(program, .{}).step);

    const trial = b.addExecutable(.{ .name = "trial", .root_module = maker.withGame("script/testing/harness.zig", code) });
    b.step("trial", "Compile a program that plays ten ticks and prints the world").dependOn(&b.addInstallArtifact(trial, .{}).step);

    const everything = b.addObject(.{ .name = "everything", .root_module = maker.withGame("script/testing/check.zig", code) });
    b.step("inspect", "Look at every function of the game, also those that nothing calls").dependOn(&everything.step);
}

/// Each of them is compiled by itself, so a mistake in one holds up no other, and only what changed is made again.
const shader_files = [_][]const u8{ "probes", "boxes", "map", "blocks", "characters", "background", "finish" };

fn buildShaders(b: *std.Build) void {
    const generated = b.addWriteFiles();
    _ = generated.add("gpu.slang", shaders.text);

    const step = b.step("shaders", "Compile the shaders");
    for (shader_files) |name| {
        const spirv = compileShader(b, b.fmt("shaders/{s}.slang", .{name}), generated.getDirectory());
        step.dependOn(&b.addInstallFile(spirv, b.fmt("shaders/{s}.spv", .{name})).step);
    }
}

/// slangc reports which files it read, so a change in any of them is noticed.
fn compileShader(b: *std.Build, path: []const u8, generated: std.Build.LazyPath) std.Build.LazyPath {
    const compile = b.addSystemCommand(&.{ "slangc", "-Wno-41012", "-target", "spirv", "-profile", "spirv_1_6" });
    compile.addArgs(&.{ "-fvk-use-entrypoint-name", "-matrix-layout-column-major", "-O2" });
    compile.addPrefixedDirectoryArg("-I", generated);
    compile.addFileArg(b.path(path));
    compile.addArg("-depfile");
    _ = compile.addDepFileOutputArg("shader.d");
    compile.addArg("-o");
    return compile.addOutputFileArg("shader.spv");
}
