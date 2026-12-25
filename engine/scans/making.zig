//! Makes of the pictures of a scan, or of a painted picture, what the GPU wants, with all smaller sizes.
const std = @import("std");
const images = @import("images");
const about_file = @import("about.zig");
const Painted = about_file.Painted;
const Colors = @import("colors.zig").Colors;
const Fourth = @import("colors.zig").Fourth;
const Field = @import("field.zig").Field;
const sharesOf = @import("second.zig").sharesOf;
const seamsOf = @import("seams.zig").seamsOf;
const softened = @import("soft.zig").softened;
const Bumps = @import("bumps.zig").Bumps;
const files = @import("packed.zig");
const Picture = images.Picture;

/// The pictures that a scan can have. Each is a file of that name.
pub const Kind = enum {
    color,
    /// Green points up.
    normal,
    rough,
    /// How open to the sky it is.
    shade,
    height,
    /// Where there is something at all. Only what has holes has it, such as leaves and wire.
    cover,
    /// Which light comes through.
    through,
    /// Where a painted picture has panes of glass.
    glass,
};
pub const Pictures = std.EnumArray(Kind, ?Picture);

/// In metres. What is dark and wider than this is no gap.
const widest_seam = 0.06;

const endings = [_][]const u8{ "jpg", "png" };

/// Whole files, with their heads. The caller frees them.
pub fn make(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, stamp: u64) ![]const u8 {
    const pictures = try readAll(gpa, io, folder);
    defer for (pictures.values) |picture| if (picture) |known| known.free(gpa);

    const color = pictures.get(.color) orelse return complain(folder, .color, error.FileNotFound);
    for (std.enums.values(Kind)) |kind| {
        const other = pictures.get(kind) orelse continue;
        if (other.width != color.width or other.height != color.height) return complain(folder, kind, error.NotAsLargeAsTheColor);
    }

    const about = try about_file.read(gpa, io, folder);
    var head: files.Head = .{
        .width = color.width,
        .height = color.height,
        .levels = levelsOf(color),
        .stamp = stamp,
        .average = undefined,
        .has_holes = @intFromBool(pictures.get(.cover) != null),
        .order = about.order,
        .wide = about.wide,
        .part_count = std.enums.values(files.Part).len,
    };
    if (about.painted) |painted| {
        head.part_count = if (painted.hasHeights()) 2 else 1;
        head.over = painted.over;
        if (painted.second) |second| head.second = second.over;
        head.has_glass = @intFromBool(pictures.get(.glass) != null);
        head.shining = painted.shining;
    }

    const all = try gpa.alloc(u8, @sizeOf(files.Head) + head.size());
    errdefer gpa.free(all);
    const parts = all[@sizeOf(files.Head)..];
    head.average = if (about.painted) |painted|
        makePainted(gpa, &pictures, painted, about.wide, parts, parts.len / head.part_count) catch |reason| return complain(folder, .color, reason)
    else
        try makeScan(gpa, io, &pictures, parts);
    all[0..@sizeOf(files.Head)].* = std.mem.toBytes(head);
    return all;
}

fn makeScan(gpa: std.mem.Allocator, io: std.Io, pictures: *const Pictures, parts: []u8) ![3]f32 {
    const fourth: Fourth = if (pictures.get(.cover)) |cover| .{ .cover = cover } else if (pictures.get(.height)) |height| .{ .height = height } else .nothing;
    const size = parts.len / std.enums.values(files.Part).len;

    var average: anyerror![3]f32 = undefined;
    var bumps: anyerror!void = undefined;
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    group.async(io, runColors, .{ gpa, pictures.get(.color).?, fourth, parts[0..size], &average });
    group.async(io, runBumps, .{ gpa, pictures, parts[size..], &bumps });
    try group.await(io);
    try bumps;
    return average;
}

/// Its scans are made by themselves.
fn makePainted(gpa: std.mem.Allocator, pictures: *const Pictures, painted: Painted, wide: f32, parts: []u8, size: usize) ![3]f32 {
    const color = pictures.get(.color).?;
    const uses_of_fourth = [_]bool{ pictures.get(.cover) != null, pictures.get(.glass) != null, painted.second != null };
    if (std.mem.countScalar(bool, &uses_of_fourth, true) > 1) return error.OnlyOneOfCoverGlassAndSecond;
    const pixels_per_metre = @as(f32, @floatFromInt(color.width)) / wide;

    const shares: ?Field = if (painted.second) |second| try sharesOf(gpa, color, second) else if (pictures.get(.glass)) |glass| try Field.ofPicture(gpa, glass) else null;
    defer if (shares) |known| known.free(gpa);
    const seams: ?Field = if (painted.seams != 0) try seamsOf(gpa, color, widest_seam * pixels_per_metre) else null;
    defer if (seams) |known| known.free(gpa);
    const soft: ?Picture = if (painted.soft > 0) try softened(gpa, color, shares, seams, painted.soft * pixels_per_metre) else null;
    defer if (soft) |known| known.free(gpa);

    const fourth: Fourth = if (shares) |known| .{ .second = known } else if (pictures.get(.cover)) |cover| .{ .cover = cover } else .nothing;
    const average = try Colors.pack(gpa, soft orelse color, fourth, parts[0..size]);
    if (parts.len == size) return average;

    const heights: Field = try .init(gpa, color.width, color.height);
    defer heights.free(gpa);
    for (heights.values, 0..) |*height, i| {
        const raised = if (painted.second) |second| shares.?.values[i] * second.raised else 0;
        const deep = if (seams) |known| known.values[i] * painted.seams else 0;
        height.* = (raised - deep) * pixels_per_metre;
    }
    try Bumps.packHeights(gpa, heights, parts[size..]);
    return average;
}

fn runColors(gpa: std.mem.Allocator, color: Picture, fourth: Fourth, out: []u8, result: *anyerror![3]f32) void {
    result.* = Colors.pack(gpa, color, fourth, out);
}

fn runBumps(gpa: std.mem.Allocator, pictures: *const Pictures, out: []u8, result: *anyerror!void) void {
    result.* = Bumps.pack(gpa, pictures, out);
}

/// Down to the size of one packed square.
fn levelsOf(picture: Picture) u32 {
    const longest = @max(picture.width, picture.height);
    return @max(1, std.math.log2_int(u32, longest) -| 1);
}

/// Tells which numbers change when any of the pictures does. Nothing when there is no such scan.
pub fn stampOf(io: std.Io, folder: []const u8) ?u64 {
    var hasher: std.hash.Wyhash = .init(0);
    var has_color = false;
    for (std.enums.values(Kind)) |kind| for (endings) |ending| {
        var name: [512]u8 = undefined;
        const path = std.fmt.bufPrint(&name, "{s}/{t}.{s}", .{ folder, kind, ending }) catch continue;
        const about = std.Io.Dir.cwd().statFile(io, path, .{}) catch continue;
        hasher.update(std.mem.asBytes(&kind));
        hasher.update(std.mem.asBytes(&about.mtime.nanoseconds));
        hasher.update(std.mem.asBytes(&about.size));
        if (kind == .color) has_color = true;
    };
    var name: [512]u8 = undefined;
    const path = std.fmt.bufPrint(&name, "{s}/{s}", .{ folder, about_file.file_name }) catch return null;
    if (std.Io.Dir.cwd().statFile(io, path, .{})) |about| hasher.update(std.mem.asBytes(&about.mtime.nanoseconds)) else |_| {}
    return if (has_color) hasher.final() else null;
}

fn readAll(gpa: std.mem.Allocator, io: std.Io, folder: []const u8) !Pictures {
    var results: std.EnumArray(Kind, anyerror!?Picture) = .initFill(null);
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    for (std.enums.values(Kind)) |kind| group.async(io, readInto, .{ gpa, io, folder, kind, results.getPtr(kind) });
    try group.await(io);

    var pictures: Pictures = .initFill(null);
    var problem: ?anyerror = null;
    for (std.enums.values(Kind)) |kind| {
        if (results.get(kind)) |picture| pictures.set(kind, picture) else |reason| problem = complain(folder, kind, reason);
    }
    const reason = problem orelse return pictures;
    for (pictures.values) |picture| if (picture) |known| known.free(gpa);
    return reason;
}

fn readInto(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, kind: Kind, result: *anyerror!?Picture) void {
    result.* = readOne(gpa, io, folder, kind);
}

/// Nothing when there is no such file.
fn readOne(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, kind: Kind) !?Picture {
    for (endings) |ending| {
        const path = try std.fmt.allocPrint(gpa, "{s}/{t}.{s}", .{ folder, kind, ending });
        defer gpa.free(path);
        const file = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |reason| switch (reason) {
            error.FileNotFound => continue,
            else => return reason,
        };
        defer gpa.free(file);
        return try images.read(gpa, file);
    }
    return null;
}

fn complain(folder: []const u8, kind: Kind, reason: anyerror) anyerror {
    std.log.err("cannot use the {t} in {s}: {t}", .{ kind, folder, reason });
    return reason;
}
