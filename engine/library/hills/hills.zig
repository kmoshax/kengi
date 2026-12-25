//! Hills for games. The engine's piece `hills` knows how high the ground is, and draws it.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const math = @import("math");
const piece = @import("hills");
const gpu = @import("shaders");
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

const most_threads = 8;

/// How high the ground is, and how much of each soil lies there.
const Point = struct { height: f32 = 0, cover: [4]u8 = @splat(0) };

var side: u32 = 0;
var soils: [piece.layout.most_soils]gpu.Material = undefined;
var pointAt: *const fn (x: f64, z: f64) Point = undefined;
var ground: piece.Hills = .{};

pub fn begin(size: f64, materials: anytype, make: anytype) Hills(KindOf(@TypeOf(make))) {
    if (side > 0) @panic("a game has only one ground");
    if (size != 1024 and size != 2048 and size != 4096 and size != 8192) @panic("hills are 1024m, 2048m, 4096m or 8192m wide");
    if (materials.items.len > soils.len) @panic("hills have up to five soils");

    const Making = struct {
        var maker: @TypeOf(make) = undefined;

        fn point(x: f64, z: f64) Point {
            var made: Point = .{};
            maker.run(.{.{ .middle = .{ x, z }, .made = &made }});
            return made;
        }
    };
    Making.maker = make;
    pointAt = Making.point;
    side = @intFromFloat(size / piece.apart);
    soils = @splat(.{ .tint = @splat(0), .kind = .grass });
    for (materials.items, soils[0..materials.items.len]) |material, *soil| soil.* = lookOf(material);
    return .{};
}

/// The soils of its spots.
fn KindOf(comptime Make: type) type {
    return @typeInfo(Make.Takes).@"struct".field_types[0].Of;
}

fn lookOf(material: anytype) gpu.Material {
    return .{
        .tint = brightnessOf(@floatCast(material.color)),
        .kind = switch (material.surface) {
            inline else => |surface| @field(gpu.Surface, @tagName(surface)),
        },
    };
}

/// Colours are written as they look on a screen. Light calculates with how bright they are.
pub fn brightnessOf(color: V3) V3 {
    var bright: [3]f32 = color;
    for (&bright) |*part| part.* = std.math.pow(f32, part.*, 2.2);
    return bright;
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn now() piece.Hills {
        return ground;
    }

    pub fn begin(_: bool) void {
        if (side == 0) return;
        const share = &engine.shared.*.pieces.hills;
        share.soils = soils;
        if (!isMade(share)) makeAll(share);
        ground = share.walls(undefined);
    }
};

/// Whether an earlier program made the same hills. A few thousand points tell.
fn isMade(share: *const piece.Share) bool {
    if (share.side != side) return false;
    const every = 1021;
    var number: usize = 0;
    while (number < @as(usize, side) * side) : (number += every) {
        const point = pointAt(placeOf(number % side), placeOf(number / side));
        if (share.heights[number] != point.height or share.covers[number] != @as(u32, @bitCast(point.cover))) return false;
    }
    return true;
}

fn makeAll(share: *piece.Share) void {
    share.side = side;
    inRows(side, share, makeRow);
    share.version += 1;
}

/// Lets several threads work on the rows of something large.
pub fn inRows(count: usize, what: anytype, comptime work: fn (what: @TypeOf(what), row: usize) void) void {
    const Worker = struct {
        fn run(of: @TypeOf(what), first: usize, every: usize, end: usize) void {
            var row = first;
            while (row < end) : (row += every) work(of, row);
        }
    };
    const thread_count = std.math.clamp(std.Thread.getCpuCount() catch 1, 1, most_threads);
    var threads: [most_threads]?std.Thread = @splat(null);
    for (threads[0..thread_count], 0..) |*thread, first| {
        thread.* = std.Thread.spawn(.{}, Worker.run, .{ what, first, thread_count, count }) catch null;
        if (thread.* == null) Worker.run(what, first, thread_count, count);
    }
    for (threads) |thread| if (thread) |running| running.join();
}

fn makeRow(share: *piece.Share, z: usize) void {
    for (0..side) |x| {
        const point = pointAt(placeOf(x), placeOf(z));
        share.heights[z * side + x] = point.height;
        share.covers[z * side + x] = @bitCast(point.cover);
    }
}

fn placeOf(number: usize) f64 {
    return (@as(f64, @floatFromInt(number)) - @as(f64, @floatFromInt(side / 2))) * piece.apart;
}

pub fn Spot(comptime Kind: type) type {
    return struct {
        middle: [2]f64,
        made: *Point,

        const Self = @This();
        pub const Of = Kind;

        pub fn x(self: Self) f64 {
            return self.middle[0];
        }

        pub fn z(self: Self) f64 {
            return self.middle[1];
        }

        pub fn rise(self: Self, to: f64) void {
            self.made.height = @floatCast(to);
        }

        pub fn cover(self: Self, kind: Kind, share: f64) void {
            const number = @backingInt(kind);
            if (number == 0) return;
            self.made.cover[number - 1] = @intFromFloat(std.math.clamp(share, 0, 1) * 255);
        }
    };
}

pub fn Hills(comptime Kind: type) type {
    return struct {
        const Self = @This();
        pub const Of = Kind;

        pub fn size(_: Self) f64 {
            return @floatFromInt(side * piece.apart);
        }

        pub fn height(_: Self, at: Place) f64 {
            return ground.height(@floatCast(at[0]), @floatCast(at[2]));
        }
    };
}
