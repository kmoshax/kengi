//! The scanned materials of a game.
const std = @import("std");
const Shared = @import("bridge").Shared;
const max_scans = @import("bridge").max_scans;
const Shelf = @import("scans").Shelf;
const Options = @import("options.zig").Options;

/// Nothing when no folder was given.
pub fn shelfOf(gpa: std.mem.Allocator, io: std.Io, options: Options) ?Shelf {
    if (options.materials.len == 0) return null;
    return .{ .gpa = gpa, .io = io, .pictures = options.materials, .made = options.@"packed" };
}

/// Makes what the game has named ready before anybody plays, because the first time takes a while. A wrong name ends here.
pub fn prepareScans(gpa: std.mem.Allocator, io: std.Io, options: Options, shared: *const Shared) !void {
    const named = shared.namedScans();
    if (named.len == 0) return;

    var names: [max_scans][]const u8 = undefined;
    for (named, names[0..named.len]) |*scan, *name| name.* = std.mem.sliceTo(&scan.name, 0);
    const shelf = shelfOf(gpa, io, options) orelse {
        std.log.err("the game names the scanned material {s}, but has no folder of materials", .{names[0]});
        return error.NoFolderOfMaterials;
    };
    try shelf.prepare(names[0..named.len]);
}
