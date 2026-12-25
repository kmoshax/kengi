//! The scanned materials of a game and of its map.
const std = @import("std");
const bridge = @import("bridge");
const Shared = bridge.Shared;
const Scan = bridge.Scan;
const Shelf = @import("scans").Shelf;
const Options = @import("options.zig").Options;

/// Nothing when no folder was given.
pub fn shelfOf(gpa: std.mem.Allocator, io: std.Io, options: Options) ?Shelf {
    if (options.materials.len == 0) return null;
    return .{ .gpa = gpa, .io = io, .pictures = options.materials, .made = options.@"packed" };
}

/// Those that the map names.
pub fn scansOfMap(options: Options) []const Scan {
    return if (options.world) |map| map.list(.scans) else &.{};
}

/// Those of the map, then those of each shape, and at the end those of each character.
pub fn scansOfFiles(arena: std.mem.Allocator, options: Options) ![]const Scan {
    var all: std.ArrayList(Scan) = .empty;
    try all.appendSlice(arena, scansOfMap(options));
    for (options.shape_files) |shape| try all.appendSlice(arena, shape.list(.scans));
    for (options.models) |model| for (model.parts.scans) |scan| try all.append(arena, try scanOf(scan.name, scan.wide));
    return all.items;
}

/// How many stand in the list before those of the characters.
pub fn scansBeforePeople(options: Options) usize {
    var count = scansOfMap(options).len;
    for (options.shape_files) |shape| count += shape.list(.scans).len;
    return count;
}

/// Whoever is dressed says a colour for the whole cloth, whatever colour the scanned one had.
fn scanOf(name: []const u8, wide: f32) !Scan {
    var scan: Scan = .{ .wide = wide, .colors = .matched };
    if (name.len >= scan.name.len) return error.BrokenFile;
    @memcpy(scan.name[0..name.len], name);
    return if (scan.isFine()) scan else error.BrokenFile;
}

/// Makes what the game and its files have named ready before anybody plays, because the first time takes a while. A wrong name ends here.
pub fn prepareScans(gpa: std.mem.Allocator, io: std.Io, options: Options, shared: *const Shared) !void {
    if (options.blind) return;

    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(gpa);
    for ([_][]const Scan{ shared.namedScans(), options.scans }) |named| for (named) |*scan| {
        if (!isAmong(names.items, scan.text())) try names.append(gpa, scan.text());
    };
    if (names.items.len == 0) return;

    const shelf = shelfOf(gpa, io, options) orelse {
        std.log.err("the scanned material {s} is named, but the game has no folder of materials", .{names.items[0]});
        return error.NoFolderOfMaterials;
    };
    try shelf.prepare(names.items);
}

fn isAmong(names: []const []const u8, wanted: []const u8) bool {
    for (names) |name| if (std.mem.eql(u8, name, wanted)) return true;
    return false;
}
