//! Hills for games. The engine's piece `hills` knows how high the ground is, and draws it.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const piece = @import("hills");
const gpu = @import("shaders");

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

const most_threads = 32;

/// How much of each soil but the first lies somewhere.
const Cover = [4]u8;

/// Metres to each side between which it is measured how steep a place is.
const beside = 3;

var side: u32 = 0;
var soils: [piece.layout.most_soils]gpu.Material = undefined;
var heightAt: *const fn (x: f64, z: f64) f64 = undefined;
var coverAt: *const fn (x: f64, z: f64) Cover = undefined;
var ground: piece.Hills = .{};

pub fn begin(size: f64, materials: anytype, height: anytype, cover: anytype) Hills(KindOf(@TypeOf(cover))) {
    if (side > 0) @panic("a game has only one ground");
    if (size != 1024 and size != 2048 and size != 4096 and size != 8192) @panic("hills are 1024m, 2048m, 4096m or 8192m wide");
    if (materials.items.len > soils.len) @panic("hills have up to five soils");

    const Making = struct {
        var height_of: @TypeOf(height) = undefined;
        var cover_of: @TypeOf(cover) = undefined;

        fn heightThere(x: f64, z: f64) f64 {
            return height_of.run(.{ x, z });
        }

        fn coverThere(x: f64, z: f64) Cover {
            var made: Cover = @splat(0);
            cover_of.run(.{.{ .middle = .{ x, z }, .made = &made }});
            return made;
        }
    };
    Making.height_of = height;
    Making.cover_of = cover;
    heightAt = Making.heightThere;
    coverAt = Making.coverThere;
    side = @intFromFloat(size / piece.apart);
    soils = @splat(.{ .tint = @splat(0), .kind = .grass });
    for (materials.items, soils[0..materials.items.len]) |material, *soil| soil.* = engine.materialOf(material);
    return .{};
}

/// The soils of its spots.
fn KindOf(comptime Make: type) type {
    return @typeInfo(Make.Takes).@"struct".field_types[0].Of;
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
        ground = .{ .side = @intCast(side), .heights = &share.heights };
        if (!isMade(share)) makeAll(share);
    }
};

/// Whether an earlier program made the same hills. A few thousand points tell.
fn isMade(share: *const piece.Share) bool {
    if (share.side != side) return false;
    const every = 1021;
    var number: usize = 0;
    while (number < @as(usize, side) * side) : (number += every) {
        const x = placeOf(number % side);
        const z = placeOf(number / side);
        if (share.heights[number] != @as(f32, @floatCast(heightAt(x, z)))) return false;
        if (share.covers[number] != @as(u32, @bitCast(coverAt(x, z)))) return false;
    }
    return true;
}

fn makeAll(share: *piece.Share) void {
    share.side = side;
    inRows(side, share, raiseRow);
    // Soils may ask how steep it is.
    inRows(side, share, coverRow);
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

fn raiseRow(share: *piece.Share, z: usize) void {
    for (share.heights[z * side ..][0..side], 0..) |*height, x| height.* = @floatCast(heightAt(placeOf(x), placeOf(z)));
}

fn coverRow(share: *piece.Share, z: usize) void {
    for (share.covers[z * side ..][0..side], 0..) |*cover, x| cover.* = @bitCast(coverAt(placeOf(x), placeOf(z)));
}

fn placeOf(number: usize) f64 {
    return (@as(f64, @floatFromInt(number)) - @as(f64, @floatFromInt(side / 2))) * piece.apart;
}

pub fn Spot(comptime Kind: type) type {
    return struct {
        middle: [2]f64,
        made: *Cover,

        const Self = @This();
        pub const Of = Kind;

        pub fn x(self: Self) f64 {
            return self.middle[0];
        }

        pub fn z(self: Self) f64 {
            return self.middle[1];
        }

        pub fn height(self: Self) f64 {
            return heightBeside(self, 0, 0);
        }

        pub fn steepness(self: Self) f64 {
            const across = heightBeside(self, beside, 0) - heightBeside(self, -beside, 0);
            const along = heightBeside(self, 0, beside) - heightBeside(self, 0, -beside);
            return @sqrt(across * across + along * along) / (2 * beside);
        }

        fn heightBeside(self: Self, x_more: f64, z_more: f64) f64 {
            return ground.height(@floatCast(self.middle[0] + x_more), @floatCast(self.middle[1] + z_more));
        }

        pub fn cover(self: Self, kind: Kind, share: f64) void {
            const number = @backingInt(kind);
            if (number == 0) return;
            self.made[number - 1] = @intFromFloat(std.math.clamp(share, 0, 1) * 255);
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
