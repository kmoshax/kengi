//! A world of blocks for games. The engine's piece `blocks` knows what is where, and draws it.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const math = @import("math");
const piece = @import("blocks");
const Surface = @import("shaders").Surface;
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Each side of the world, because the GPU gets a place in 8 bits for each.
const longest = 256;

var size: [3]u32 = undefined;
var kinds: []const piece.Kind = &.{};
var fillColumn: *const fn (x: f64, z: f64, blocks: []u8) void = undefined;
var cells: piece.Cells = .{};

pub fn begin(wanted: @Vector(3, i64), materials: anytype, make: anytype) Blocks(KindOf(@TypeOf(make))) {
    if (kinds.len > 0) @panic("a game has only one world");
    const is_too_large = @reduce(.Or, wanted > @as(@Vector(3, i64), @splat(longest)));
    if (is_too_large or @reduce(.Or, wanted < @as(@Vector(3, i64), @splat(1)))) @panic("each side of a world has 1 to 256 blocks");

    const Filling = struct {
        var fill: @TypeOf(make) = undefined;

        fn column(x: f64, z: f64, blocks: []u8) void {
            fill.run(.{.{ .middle = .{ x, z }, .blocks = blocks }});
        }
    };
    Filling.fill = make;
    fillColumn = Filling.column;
    size = @as(@Vector(3, u32), @intCast(wanted));
    kinds = looksOf(materials.items);
    return .{};
}

/// What its columns are filled with.
fn KindOf(comptime Make: type) type {
    return @typeInfo(Make.Takes).@"struct".field_types[0].Of;
}

fn looksOf(materials: anytype) []const piece.Kind {
    const looks = core.memory.alloc(piece.Kind, materials.len) catch @panic("there is no memory left");
    for (materials, looks, 0..) |material, *look, number| {
        if ((material == null) != (number == 0)) @panic("the first kind of block has no material, and all others have one");
        look.* = if (material) |known| lookOf(known) else .{ .color = @splat(0), .glow = 0, .surface = .plaster };
    }
    return looks;
}

fn lookOf(material: anytype) piece.Kind {
    return .{
        .color = brightnessOf(@floatCast(material.color)),
        .glow = @floatCast(material.glow),
        .surface = switch (material.surface) {
            inline else => |surface| @field(Surface, @tagName(surface)),
        },
    };
}

/// Colours are written as they look on a screen. Light calculates with how bright they are.
fn brightnessOf(color: V3) V3 {
    var bright: [3]f32 = color;
    for (&bright) |*part| part.* = std.math.pow(f32, part.*, 2.2);
    return bright;
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn now() piece.Cells {
        return cells;
    }

    pub fn begin(is_new: bool) void {
        if (kinds.len == 0) return;
        const share = &engine.shared.*.pieces.blocks;
        const had_other_size = !std.mem.eql(u32, &share.size, &size);
        share.size = size;
        @memcpy(share.kinds[0..kinds.len], kinds);
        cells = share.walls(&engine.shared.*.ledger.bytes);
        if (is_new or had_other_size) fillWorld();
    }
};

/// With a few threads.
fn fillWorld() void {
    const ledger = &engine.shared.*.ledger;
    const bytes = ledger.start(cells.total());

    var threads: [4]?std.Thread = @splat(null);
    for (&threads, 0..) |*thread, first| {
        thread.* = std.Thread.spawn(.{}, fillRows, .{ bytes, first, threads.len }) catch null;
        if (thread.* == null) fillRows(bytes, first, threads.len);
    }
    for (threads) |thread| if (thread) |running| running.join();

    ledger.finish();
}

fn fillRows(bytes: []u8, first: usize, every: usize) void {
    const wide, const high, const deep = size;
    var z = first;
    while (z < deep) : (z += every) {
        for (0..wide) |x| fillColumn(fromMiddle(x, wide), fromMiddle(z, deep), bytes[high * (x + wide * z) ..][0..high]);
    }
}

fn fromMiddle(number: usize, count: u32) f64 {
    return @as(f64, @floatFromInt(number)) + 0.5 - @as(f64, @floatFromInt(count)) * 0.5;
}

pub fn firstBlock(from: Place, along: Place, reach: f64) ?struct { Place, Place, f64 } {
    const hit = cells.ray(@floatCast(from), @floatCast(along), @floatCast(reach)) orelse return null;
    return .{ cells.middle(hit.at), cells.middle(hit.before), hit.far };
}

pub fn Column(comptime Kind: type) type {
    return struct {
        middle: [2]f64,
        /// From the floor of the world up.
        blocks: []u8,

        const Self = @This();
        pub const Of = Kind;

        pub fn x(self: Self) f64 {
            return self.middle[0];
        }

        pub fn z(self: Self) f64 {
            return self.middle[1];
        }

        pub fn fill(self: Self, heights: core.Range(i64), kind: Kind) void {
            const top: i64 = @intCast(self.blocks.len);
            const first: usize = @intCast(std.math.clamp(heights.from, 0, top));
            const end: usize = @intCast(std.math.clamp(heights.to +| @intFromBool(heights.reached), 0, top));
            if (first < end) @memset(self.blocks[first..end], @backingInt(kind));
        }
    };
}

pub fn Blocks(comptime Kind: type) type {
    return struct {
        const Self = @This();

        pub fn at(_: Self, place: Place) Kind {
            const x, const y, const z = cells.place(@floatCast(place));
            return @fromBackingInt(@intCast(cells.get(x, y, z)));
        }

        pub fn put(_: Self, kind: Kind, place: Place) void {
            if (engine.isGuess()) return;
            const x, const y, const z = cells.place(@floatCast(place));
            if (!cells.holds(x, y, z)) return;
            engine.shared.*.change(cells.index(x, y, z), @backingInt(kind));

            const middle = cells.middle(.{ x, y, z });
            engine.changed(middle - math.splat(0.5), middle + math.splat(0.5));
        }
    };
}
