//! What a material says about itself in `about.json`, beside its pictures.
const std = @import("std");
const Name = @import("packed.zig").Name;
const Order = @import("packed.zig").Order;
const nameOf = @import("packed.zig").nameOf;

pub const file_name = "about.json";

pub const About = struct {
    /// How many metres its pictures show from left to right.
    wide: f32 = 0,
    order: Order = .none,
    /// Light comes through it, as through a leaf. It has a cover.
    is_leaf: bool = false,
    /// Nothing for a scan. A painted picture says what is where, and the scan of this name everything small.
    painted: ?Painted = null,
};

pub const Painted = struct {
    over: Name,
    /// Nothing smaller than this many metres is taken from the picture.
    soft: f32,
    /// So many metres deep is what is narrow and dark in the picture.
    seams: f32,
    /// How many times as bright as in the picture its glass is, because there is light behind it.
    shining: f32,
    second: ?Second,

    /// Whether anything in it is higher than the rest.
    pub fn hasHeights(self: Painted) bool {
        return self.seams != 0 or (self.second != null and self.second.?.raised != 0);
    }
};

/// Another scan lies under a part of the picture.
pub const Second = struct {
    over: Name,
    where: union(enum) {
        /// Wherever the picture has about this colour, as a screen shows it.
        like: [3]u8,
        /// In so much of its height, from the bottom.
        below: f32,
    },
    /// So many metres it stands out.
    raised: f32,
};

/// As it is written down.
const Written = struct {
    wide: f32 = 0,
    rows: bool = false,
    grain: bool = false,
    leaf: bool = false,
    over: []const u8 = "",
    soft: f32 = 0,
    seams: f32 = 0,
    shining: f32 = 0,
    second: ?struct {
        over: []const u8,
        like: []const u8 = "",
        below: f32 = 0,
        raised: f32 = 0,
    } = null,
};

/// A mistake is told with its file. Without a file nothing is known.
pub fn read(gpa: std.mem.Allocator, io: std.Io, folder: []const u8) !About {
    const path = try std.fs.path.join(gpa, &.{ folder, file_name });
    defer gpa.free(path);
    const text = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch |reason| switch (reason) {
        error.FileNotFound => return .{},
        else => return reason,
    };
    defer gpa.free(text);
    return understand(gpa, text) catch |reason| {
        std.log.err("cannot use {s}: {t}", .{ path, reason });
        return reason;
    };
}

fn understand(gpa: std.mem.Allocator, text: []const u8) !About {
    const parsed = try std.json.parseFromSlice(Written, gpa, text, .{});
    defer parsed.deinit();
    const written = parsed.value;
    if (!(written.wide >= 0)) return error.WideIsNoLength;
    if (written.rows and written.grain) return error.EitherRowsOrGrain;

    var about: About = .{ .wide = written.wide, .order = if (written.rows) .rows else if (written.grain) .grain else .none, .is_leaf = written.leaf };
    if (written.over.len == 0) {
        if (written.second != null or written.soft != 0 or written.seams != 0 or written.shining != 0) return error.OnlyWithOver;
        return about;
    }
    if (written.wide == 0) return error.WideIsMissing;
    about.painted = .{ .over = try nameOf(written.over), .soft = written.soft, .seams = written.seams, .shining = written.shining, .second = null };

    const second = written.second orelse return about;
    if ((second.like.len > 0) == (second.below > 0)) return error.SecondNeedsLikeOrBelow;
    about.painted.?.second = .{
        .over = try nameOf(second.over),
        .where = if (second.like.len > 0) .{ .like = try colorOf(second.like) } else .{ .below = @min(second.below, 1) },
        .raised = second.raised,
    };
    return about;
}

/// "#4a3430"
fn colorOf(text: []const u8) ![3]u8 {
    var color: [3]u8 = undefined;
    if (text.len != 7 or text[0] != '#') return error.NotAColorLike4a3430;
    _ = std.fmt.hexToBytes(&color, text[1..]) catch return error.NotAColorLike4a3430;
    return color;
}
