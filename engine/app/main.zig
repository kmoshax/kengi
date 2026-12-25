//! The engine program: reads the options, then plays, serves or checks.
const std = @import("std");
const Model = @import("people").Model;
const scene = @import("scene");
const vrm = @import("vrm");
const check = @import("check.zig");
const help = @import("options.zig").help;
const Match = @import("match.zig").Match;
const Options = @import("options.zig").Options;
const play = @import("window.zig").play;
const scansOfFiles = @import("scans.zig").scansOfFiles;

const mistake = 2;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    var options = Options.read(try init.minimal.args.toSlice(arena)) catch {
        std.debug.print("{s}", .{help});
        return mistake;
    };
    if (options.map.len > 0) options.world = try scene.readMap(arena, init.io, options.map);
    options.lettering = try .read(arena, init.io, options.fonts);
    options.album = try .read(arena, init.io, options.pictures);
    if (options.mode != .serve) {
        options.models = readCharacters(arena, init.gpa, init.io, options) catch return mistake;
        options.shape_files = readShapes(arena, init.io, options) catch return mistake;
        options.scans = try scansOfFiles(arena, options);
    }

    switch (options.mode) {
        .join => try play(init.gpa, init.io, options),
        .play => {
            var match: Match = undefined;
            try match.start(init.gpa, .{ .io = init.io }, options);
            defer match.end();
            try match.goOn();
            try play(init.gpa, init.io, options);
        },
        .serve => {
            var match: Match = undefined;
            try match.start(init.gpa, .{ .io = init.io }, options);
            defer match.end();
            std.log.info("waiting for players on port {d}", .{options.port});
            match.run();
        },
        .check => return check.run(init.gpa, init.io, options),
    }
    return 0;
}

/// Reads all of them at the same time.
fn readCharacters(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, options: Options) ![]const Model {
    const models = try arena.alloc(Model, Options.countOf(options.characters));
    const results = try gpa.alloc(anyerror!void, models.len);
    defer gpa.free(results);

    var group: std.Io.Group = .init;
    defer group.cancel(io);
    var files = Options.filesOf(options.characters);
    for (models, results) |*model, *result| group.async(io, readInto, .{ arena, gpa, io, files.next().?, model, result });
    try group.await(io);

    for (results) |result| try result;
    return models;
}

fn readInto(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, path: []const u8, model: *Model, result: *anyerror!void) void {
    result.* = if (readCharacter(arena, gpa, io, path)) |known| {
        model.* = known;
    } else |reason| reason;
    result.* catch |reason| std.log.err("cannot use the character {s}: {t}", .{ path, reason });
}

fn readShapes(arena: std.mem.Allocator, io: std.Io, options: Options) ![]const scene.Map {
    const shapes = try arena.alloc(scene.Map, Options.countOf(options.shapes));
    var files = Options.filesOf(options.shapes);
    for (shapes) |*shape| {
        const path = files.next().?;
        shape.* = scene.readMap(arena, io, path) catch |reason| {
            std.log.err("cannot use the shape {s}: {t}", .{ path, reason });
            return reason;
        };
    }
    return shapes;
}

fn readCharacter(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Model {
    const file = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited);
    defer gpa.free(file);
    return .init(arena, gpa, try vrm.read(arena, gpa, io, file));
}
