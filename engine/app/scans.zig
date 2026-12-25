//! The scanned materials of a game and of its map.
const std = @import("std");
const bridge = @import("bridge");
const scene = @import("scene");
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
pub fn scansOfWorld(options: Options) []const Scan {
    return if (options.world) |map| map.list(.scans) else &.{};
}

/// Makes what the game and its map have named ready before anybody plays, because the first time takes a while. A wrong name ends here.
pub fn prepareScans(gpa: std.mem.Allocator, io: std.Io, options: Options, shared: *const Shared) !void {
    var names: [bridge.max_scans + scene.max_scans][]const u8 = undefined;
    var count: usize = 0;
    for ([_][]const Scan{ shared.namedScans(), scansOfWorld(options) }) |named| for (named) |*scan| {
        if (isAmong(names[0..count], scan.text())) continue;
        names[count] = scan.text();
        count += 1;
    };
    if (count == 0) return;

    const shelf = shelfOf(gpa, io, options) orelse {
        std.log.err("the scanned material {s} is named, but the game has no folder of materials", .{names[0]});
        return error.NoFolderOfMaterials;
    };
    try shelf.prepare(names[0..count]);
}

fn isAmong(names: []const []const u8, wanted: []const u8) bool {
    for (names) |name| if (std.mem.eql(u8, name, wanted)) return true;
    return false;
}
