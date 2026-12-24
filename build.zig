const std = @import("std");
const slang = @import("engine/draw/slang.zig");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const engine_mode = b.option(std.lang.OptimizeMode, "engine", "How to compile the engine (default: safe)") orelse .safe;
    const game_mode = b.option(std.lang.OptimizeMode, "game", "How to compile the game (default: debug, the quickest to rebuild)") orelse .debug;
    const name = b.option([]const u8, "name", "Which folder in games/ (default: shooter)") orelse "shooter";

    // Each folder in engine/ is a module of its own, and can use only what is given to it here.
    const Make = struct {
        b: *std.Build,
        target: std.Build.ResolvedTarget,
        mode: std.lang.OptimizeMode,

        fn module(m: @This(), root: []const u8, uses: []const std.Build.Module.Import) *std.Build.Module {
            return m.b.createModule(.{ .root_source_file = m.b.path(root), .target = m.target, .optimize = m.mode, .imports = uses });
        }
    };

    // The game program: engine/game/ runs what the language compiler wrote into gen/<name>.
    {
        const make: Make = .{ .b = b, .target = target, .mode = game_mode };
        const shared = make.module("engine/shared/shared.zig", &.{});
        const kit = make.module("engine/game/kit.zig", &.{.{ .name = "shared", .module = shared }});
        const play = make.module("engine/game/play.zig", &.{ .{ .name = "shared", .module = shared }, .{ .name = "kit", .module = kit } });
        const code = make.module(b.fmt("gen/{s}/game.zig", .{name}), &.{ .{ .name = "kit", .module = kit }, .{ .name = "play", .module = play } });
        const program = make.module("engine/game/program.zig", &.{
            .{ .name = "shared", .module = shared },
            .{ .name = "play", .module = play },
            .{ .name = "game", .module = code },
        });
        const game = b.addExecutable(.{ .name = b.fmt("{s}-game", .{name}), .root_module = program });
        b.step("game", "Compile the game").dependOn(&b.addInstallArtifact(game, .{}).step);
    }

    // Shaders, all in one file for the GPU. slangc reports which files it read, so a change in any of them is noticed.
    {
        const run = b.addSystemCommand(&.{
            "slangc",
            "-Wno-41012",
            "-target",
            "spirv",
            "-profile",
            "spirv_1_6",
            "-fvk-use-entrypoint-name",
            "-matrix-layout-column-major",
            "-O2",
        });
        const made = b.addWriteFiles();
        _ = made.add("gpu.slang", slang.text);
        run.addPrefixedDirectoryArg("-I", made.getDirectory());
        run.addFileArg(b.path("engine/draw/shaders/all.slang"));
        run.addArg("-depfile");
        _ = run.addDepFileOutputArg("shaders.d");
        run.addArg("-o");
        const spirv = run.addOutputFileArg("shaders.spv");
        b.step("shaders", "Compile the shaders").dependOn(&b.addInstallFile(spirv, "shaders.spv").step);
    }

    // The engine.
    {
        const make: Make = .{ .b = b, .target = target, .mode = engine_mode };
        const c = b.addTranslateC(.{ .root_source_file = b.path("engine/draw/c.h"), .target = target, .optimize = engine_mode }).createModule();
        const shared = make.module("engine/shared/shared.zig", &.{});
        const net = make.module("engine/net/net.zig", &.{.{ .name = "shared", .module = shared }});
        const draw = make.module("engine/draw/draw.zig", &.{ .{ .name = "shared", .module = shared }, .{ .name = "c", .module = c } });
        const app = make.module("engine/app/main.zig", &.{
            .{ .name = "shared", .module = shared },
            .{ .name = "net", .module = net },
            .{ .name = "draw", .module = draw },
        });
        app.link_libc = true;
        app.linkSystemLibrary("SDL3", .{});
        const engine = b.addExecutable(.{ .name = "kengi", .root_module = app });
        b.step("engine", "Compile the engine").dependOn(&b.addInstallArtifact(engine, .{}).step);
    }

    // The compiler of kaflang.
    {
        const kaf = b.addExecutable(.{ .name = "kaf", .root_module = b.createModule(.{
            .root_source_file = b.path("kaflang/main.zig"),
            .target = target,
            .optimize = engine_mode,
        }) });
        b.step("kaf", "Compile the compiler of kaflang").dependOn(&b.addInstallArtifact(kaf, .{}).step);
    }
}
