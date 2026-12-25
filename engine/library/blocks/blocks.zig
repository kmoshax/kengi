//! A world of blocks for games. The engine's piece `blocks` knows what is where, and draws it.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const math = @import("math");
const piece = @import("blocks");
const ground = @import("ground.zig");
const Plan = @import("making.zig").Plan;
const Surface = @import("shaders").Surface;
const V3 = math.V3;

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

var plan: Plan = .{ .height = 0, .kinds = &.{}, .fillColumn = undefined };

pub fn begin(height: i64, materials: anytype, make: anytype) Blocks(KindOf(@TypeOf(make))) {
    if (plan.height > 0) @panic("a game has only one world");
    if (height < 1 or height > piece.highest) @panic("a world is 1 to 256 blocks high");

    const Filling = struct {
        var fill: @TypeOf(make) = undefined;

        fn column(x: f64, z: f64, blocks: []u8) void {
            fill.run(.{.{ .middle = .{ x, z }, .blocks = blocks }});
        }
    };
    Filling.fill = make;
    plan = .{ .height = @intCast(height), .kinds = looksOf(materials.items), .fillColumn = Filling.column };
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
        return ground.cells();
    }

    pub fn begin(is_new: bool) void {
        if (plan.height > 0) ground.begin(plan, is_new);
    }

    pub fn step(_: f32) void {
        ground.tend();
    }

    pub fn show() void {
        ground.tend();
    }
};

pub fn firstBlock(from: Place, along: Place, reach: f64) ?struct { Place, Place, f64 } {
    const cells = ground.cells();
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
            const cells = ground.cells();
            const x, const y, const z = cells.place(@floatCast(place));
            return @fromBackingInt(@intCast(cells.get(x, y, z)));
        }

        pub fn put(_: Self, kind: Kind, place: Place) void {
            if (engine.isGuess()) return;
            const cells = ground.cells();
            const x, const y, const z = cells.place(@floatCast(place));
            const is_the_same = cells.get(x, y, z) == @backingInt(kind);
            if (is_the_same or !cells.holds(x, y, z)) return;
            engine.shared.*.change(@bitCast(piece.Spot{ .x = @intCast(x), .y = @intCast(y), .z = @intCast(z) }), @backingInt(kind));

            const middle = cells.middle(.{ x, y, z });
            engine.changed(middle - math.splat(0.5), middle + math.splat(0.5));
        }
    };
}
