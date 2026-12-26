//! The scanned materials of a game and of its map.
const std = @import("std");
const bridge = @import("bridge");
const Shared = bridge.Shared;
const Scan = bridge.Scan;
const cutting = @import("map_cutting");
const scene = @import("scene");
const shaders = @import("shaders");
const Shelf = @import("scans").Shelf;
const Options = @import("options.zig").Options;

/// Nothing when no folder was given.
pub fn shelfOf(gpa: std.mem.Allocator, io: std.Io, options: Options) ?Shelf {
    if (options.materials.len == 0) return null;
    return .{ .gpa = gpa, .io = io, .pictures = options.materials, .made = options.@"packed" };
}

/// Those of each shape, then those of each character, and at the end those of the map, which are others in every level.
pub fn scansOfFiles(arena: std.mem.Allocator, options: Options) ![]const Scan {
    var all: std.ArrayList(Scan) = .empty;
    for (options.content.shapes) |shape| try all.appendSlice(arena, shape.list(.scans));
    for (options.content.models) |model| for (model.parts.scans) |scan| try all.append(arena, try scanOf(scan.name, scan.wide));
    if (options.content.world) |map| try all.appendSlice(arena, map.list(.scans));
    return all.items;
}

pub fn scansBeforePeople(options: Options) usize {
    var count: usize = 0;
    for (options.content.shapes) |shape| count += shape.list(.scans).len;
    return count;
}

pub fn scansBeforeMap(options: Options) usize {
    var count = scansBeforePeople(options);
    for (options.content.models) |model| count += model.parts.scans.len;
    return count;
}

/// Cuts a map into what the GPU draws. The result lives in `arena`.
pub fn cutMap(arena: std.mem.Allocator, gpa: std.mem.Allocator, io: std.Io, options: Options, map: scene.Map) !cutting.Cut {
    const materials = map.list(.material);
    const ways = try gpa.alloc(cutting.Way, materials.len);
    defer gpa.free(ways);
    for (materials, ways) |material, *way| way.* = wayOf(material, map.list(.scans), shelfOf(gpa, io, options));
    return cutting.cut(arena, map, ways, try .read(arena, gpa, io, map));
}

fn wayOf(material: shaders.Material, scans: []const Scan, shelf: ?Shelf) cutting.Way {
    if (material.kind == .glass) return .clear;
    const kind = @backingInt(material.kind);
    if (kind < shaders.first_scan) return .whole;
    const known = shelf orelse return .whole;
    return if (known.hasHoles(scans[kind - shaders.first_scan].text())) .with_holes else .whole;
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
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(gpa);
    for ([_][]const Scan{ shared.namedScans(), options.content.scans }) |named| for (named) |*scan| {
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
