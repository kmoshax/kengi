const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const engine_mode = b.option(std.lang.OptimizeMode, "engine", "How to compile the engine (default: safe)") orelse .safe;
    const game_mode = b.option(std.lang.OptimizeMode, "game", "How to compile the game (default: debug, the quickest to rebuild)") orelse .debug;

    const folder = b.option([]const u8, "folder", "Which game (default: game)") orelse "game";

    // The game: engine/program.zig runs what the language compiler wrote into gen/<folder>.
    const kit = b.createModule(.{ .root_source_file = b.path("engine/kit.zig"), .target = target, .optimize = game_mode });
    const play = b.createModule(.{ .root_source_file = b.path("engine/play.zig"), .target = target, .optimize = game_mode });
    play.addImport("kit", kit);
    const code = b.createModule(.{ .root_source_file = b.path(b.fmt("gen/{s}/game.zig", .{folder})), .target = target, .optimize = game_mode });
    code.addImport("kit", kit);
    code.addImport("play", play);
    const program = b.createModule(.{ .root_source_file = b.path("engine/program.zig"), .target = target, .optimize = game_mode });
    program.addImport("kit", kit);
    program.addImport("play", play);
    program.addImport("game", code);
    const game = b.addExecutable(.{ .name = b.fmt("{s}-game", .{folder}), .root_module = program });
    b.step("game", "Compile the game").dependOn(&b.addInstallArtifact(game, .{}).step);

    // Shaders, all in one file for the GPU.
    const slang = b.addSystemCommand(&.{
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
    slang.addFileArg(b.path("shaders/room.slang"));
    // It includes these, so a change in one of them must compile it again too.
    for ([_][]const u8{ "frame", "noise", "sky", "light", "boxes", "map", "blocks", "characters", "finish" }) |name| {
        slang.addFileInput(b.path(b.fmt("shaders/{s}.slang", .{name})));
    }
    slang.addArg("-o");
    const spirv = slang.addOutputFileArg("room.spv");
    b.step("shaders", "Compile the shaders").dependOn(&b.addInstallFile(spirv, "room.spv").step);

    // The engine.
    const engine_kit = b.createModule(.{ .root_source_file = b.path("engine/kit.zig"), .target = target, .optimize = engine_mode });
    const c = b.addTranslateC(.{ .root_source_file = b.path("engine/c.h"), .target = target, .optimize = engine_mode });
    const root = b.createModule(.{ .root_source_file = b.path("engine/main.zig"), .target = target, .optimize = engine_mode, .link_libc = true });
    root.addImport("kit", engine_kit);
    root.addImport("c", c.createModule());
    root.linkSystemLibrary("SDL3", .{});
    const engine = b.addExecutable(.{ .name = "kengi", .root_module = root });
    b.step("engine", "Compile the engine").dependOn(&b.addInstallArtifact(engine, .{}).step);
}
