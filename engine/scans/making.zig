//! Makes of the pictures of a scan, or of a painted picture, what the GPU wants, with all smaller sizes.
const std = @import("std");
const images = @import("images");
const hot = @import("hot");
const about_file = @import("about.zig");
const About = about_file.About;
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
const Size = images.Size;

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
    /// How much of it is bare metal, whose colour is that of what it mirrors. Nobody knows any more how high such a scan is.
    metal,
    /// Which light comes through.
    through,
    /// Where a painted picture has panes of glass.
    glass,
};
pub const Pictures = std.EnumArray(Kind, ?Picture);

/// In metres. What is dark and wider than this is no gap.
const widest_seam = 0.06;

const endings = [_][]const u8{ "jpg", "png" };

/// How much of a scan is made.
pub const Care = enum {
    /// Whatever is large lacks its largest levels. They take a second, and all others hardly any time.
    rough,
    whole,
};

/// So many levels are missing in an eighth of a picture.
const missing_in_eighth = 3;
/// Pixels along the shorter side of what is large.
const large = 1024;

/// A whole file, with its head. The caller frees it.
pub fn make(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, stamp: u64, care: Care) ![]const u8 {
    const about = try about_file.read(gpa, io, folder);
    const size = try sizeOf(gpa, io, folder);
    const is_quick = about.painted != null or @min(size.width, size.height) < large;
    const is_whole = care == .whole or is_quick;

    const pictures = try readAll(gpa, io, folder, is_whole);
    defer for (pictures.values) |picture| if (picture) |known| known.free(gpa);

    const color = pictures.get(.color) orelse return complain(folder, .color, error.FileNotFound);
    for (std.enums.values(Kind)) |kind| {
        const other = pictures.get(kind) orelse continue;
        if (other.width != color.width or other.height != color.height) return complain(folder, kind, error.NotAsLargeAsTheColor);
    }

    var head = headOf(&pictures, size, about, stamp);
    if (!is_whole) head.missing = missing_in_eighth;
    return pack(gpa, &pictures, about, head) catch |reason| return complain(folder, .color, reason);
}

fn sizeOf(gpa: std.mem.Allocator, io: std.Io, folder: []const u8) !Size {
    const file = fileOf(gpa, io, folder, .color) catch |reason| return complain(folder, .color, reason);
    const known = file orelse return complain(folder, .color, error.FileNotFound);
    defer gpa.free(known);
    return images.sizeOf(known) catch |reason| return complain(folder, .color, reason);
}

/// Looks at every pixel many times. All pictures have the same size, and one of them is the colour. The caller frees the result.
pub const pack = hot.function("scans.pack", packNow);

const Mistake = error{ OutOfMemory, OnlyOneOfCoverGlassAndSecond };

fn packNow(gpa: std.mem.Allocator, pictures: *const Pictures, about: About, known: files.Head) Mistake![]const u8 {
    var head = known;
    const all = try gpa.alloc(u8, @sizeOf(files.Head) + head.madeSize());
    errdefer gpa.free(all);
    const parts = all[@sizeOf(files.Head)..];
    const size = parts.len / head.part_count;
    head.average = if (about.painted) |painted| try packPainted(gpa, pictures, painted, about.wide, parts, size) else try packScan(gpa, pictures, parts, size);
    all[0..@sizeOf(files.Head)].* = std.mem.toBytes(head);
    return all;
}

/// All but the average, which is known at the end.
fn headOf(pictures: *const Pictures, size: Size, about: About, stamp: u64) files.Head {
    var head: files.Head = .{
        .width = size.width,
        .height = size.height,
        .levels = levelsOf(size),
        .stamp = stamp,
        .average = undefined,
        .fourth = if (pictures.get(.cover) != null) (if (about.is_leaf) .leaf else .cover) else if (pictures.get(.metal) != null) .metal else .height,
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
    return head;
}

fn packScan(gpa: std.mem.Allocator, pictures: *const Pictures, parts: []u8, size: usize) Mistake![3]f32 {
    const fourth: Fourth = if (pictures.get(.cover)) |cover| .{ .cover = cover } else if (pictures.get(.metal)) |metal| .{ .metal = metal } else if (pictures.get(.height)) |height| .{ .height = height } else .nothing;
    try Bumps.pack(gpa, pictures, parts[size..]);
    return Colors.pack(gpa, pictures.get(.color).?, fourth, parts[0..size]);
}

/// Its scans are made by themselves.
fn packPainted(gpa: std.mem.Allocator, pictures: *const Pictures, painted: Painted, wide: f32, parts: []u8, size: usize) Mistake![3]f32 {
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

/// Down to the size of one packed square.
fn levelsOf(size: Size) u32 {
    const longest = @max(size.width, size.height);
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

/// Whether a scan has such a picture.
pub fn has(io: std.Io, folder: []const u8, kind: Kind) bool {
    for (endings) |ending| {
        var name: [512]u8 = undefined;
        const path = std.fmt.bufPrint(&name, "{s}/{t}.{s}", .{ folder, kind, ending }) catch continue;
        if (std.Io.Dir.cwd().statFile(io, path, .{})) |_| return true else |_| {}
    }
    return false;
}

fn readAll(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, is_whole: bool) !Pictures {
    var results: std.EnumArray(Kind, anyerror!?Picture) = .initFill(null);
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    for (std.enums.values(Kind)) |kind| group.async(io, readInto, .{ gpa, io, folder, kind, is_whole, results.getPtr(kind) });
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

fn readInto(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, kind: Kind, is_whole: bool, result: *anyerror!?Picture) void {
    result.* = readOne(gpa, io, folder, kind, is_whole);
}

/// Nothing when there is no such picture.
fn readOne(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, kind: Kind, is_whole: bool) !?Picture {
    const file = try fileOf(gpa, io, folder, kind) orelse return null;
    defer gpa.free(file);
    return try if (is_whole) images.read(gpa, file) else images.readEighth(gpa, file);
}

/// The caller frees it.
fn fileOf(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, kind: Kind) !?[]const u8 {
    for (endings) |ending| {
        var name: [512]u8 = undefined;
        const path = try std.fmt.bufPrint(&name, "{s}/{t}.{s}", .{ folder, kind, ending });
        return std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |reason| switch (reason) {
            error.FileNotFound => continue,
            else => return reason,
        };
    }
    return null;
}

fn complain(folder: []const u8, kind: Kind, reason: anyerror) anyerror {
    std.log.err("cannot use the {t} in {s}: {t}", .{ kind, folder, reason });
    return reason;
}
