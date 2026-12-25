//! Makes of the pictures of a scan what the GPU wants: three pictures, each with all its smaller sizes.
const std = @import("std");
const images = @import("images");
const Colors = @import("colors.zig").Colors;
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
    /// Where there is something at all. Only leaves and blades have it.
    cover,
    /// Which light comes through.
    through,
};
pub const Pictures = std.EnumArray(Kind, ?Picture);

const endings = [_][]const u8{ "jpg", "png" };

/// What a scan says about itself, besides its pictures. Building a game reads its width from the same file.
const about_name = "about.json";
const About = struct {
    /// It lies in straight rows, such as planks, bricks and tiles, so no part of it may be moved or turned.
    rows: bool = false,
};

/// Whole files, with their heads. The caller frees them.
pub fn make(gpa: std.mem.Allocator, io: std.Io, folder: []const u8, stamp: u64) ![]const u8 {
    const pictures = try readAll(gpa, io, folder);
    defer for (pictures.values) |picture| if (picture) |known| known.free(gpa);

    const color = pictures.get(.color) orelse return complain(folder, .color, error.FileNotFound);
    for (std.enums.values(Kind)) |kind| {
        const other = pictures.get(kind) orelse continue;
        if (other.width != color.width or other.height != color.height) return complain(folder, kind, error.NotAsLargeAsTheColor);
    }

    const about = try readAbout(gpa, io, folder);
    const levels = levelsOf(color);
    const size = files.sizeOf(color.width, color.height, levels);
    const all = try gpa.alloc(u8, @sizeOf(files.Head) + size * files.part_count);
    errdefer gpa.free(all);
    const parts = all[@sizeOf(files.Head)..];

    var average: anyerror![3]f32 = undefined;
    var bumps: anyerror!void = undefined;
    var group: std.Io.Group = .init;
    defer group.cancel(io);
    group.async(io, runColors, .{ gpa, &pictures, parts[0..size], &average });
    group.async(io, runBumps, .{ gpa, &pictures, parts[size..], &bumps });
    try group.await(io);
    try bumps;

    all[0..@sizeOf(files.Head)].* = std.mem.toBytes(files.Head{
        .width = color.width,
        .height = color.height,
        .levels = levels,
        .stamp = stamp,
        .average = try average,
        .is_sheet = @intFromBool(pictures.get(.cover) != null),
        .in_rows = @intFromBool(about.rows),
    });
    return all;
}

fn runColors(gpa: std.mem.Allocator, pictures: *const Pictures, out: []u8, result: *anyerror![3]f32) void {
    result.* = Colors.pack(gpa, pictures, out);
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
    const path = std.fmt.bufPrint(&name, "{s}/{s}", .{ folder, about_name }) catch return null;
    if (std.Io.Dir.cwd().statFile(io, path, .{})) |about| hasher.update(std.mem.asBytes(&about.mtime.nanoseconds)) else |_| {}
    return if (has_color) hasher.final() else null;
}

fn readAbout(gpa: std.mem.Allocator, io: std.Io, folder: []const u8) !About {
    const path = try std.fs.path.join(gpa, &.{ folder, about_name });
    defer gpa.free(path);
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |reason| switch (reason) {
        error.FileNotFound => return .{},
        else => return reason,
    };
    defer gpa.free(text);
    const about = std.json.parseFromSlice(About, gpa, text, .{ .ignore_unknown_fields = true }) catch |reason| {
        std.log.err("cannot read {s}: {t}", .{ path, reason });
        return reason;
    };
    defer about.deinit();
    return about.value;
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
