//! Plants for games. The engine's piece `plants` draws them.
const std = @import("std");
const engine = @import("engine");
const hills = @import("hills");
const math = @import("math");
const piece = @import("plants");
const layout = piece.layout;
const Square = piece.Square;

const Description = struct {
    /// Squares along each side.
    side: u32,
    dense: f32,
    herbs: [layout.most_herbs]layout.Herb,
    swards: [layout.most_swards]layout.Sward,
    kind_count: u32,
    kinds: [piece.most_kinds]piece.Plant,
    stone_count: u32,
    stones: [layout.most_stones]layout.Stone,
};

var description: ?Description = null;
var trunks: piece.Trunks = .{};
var squareAt: *const fn (x: f64, z: f64) Square = undefined;

/// What a map may put somewhere, by the names that it calls them.
var catalogue: []const Entry = &.{};
const Entry = struct { name: []const u8, plant: piece.Plant };
const most_known = 64;

pub fn begin(on: anytype, dense: f64, swards: anytype, kinds: anytype, stones: anytype, sow: anytype) Plants {
    if (description != null) @panic("a game says only once what grows");

    const Sowing = struct {
        var sower: @TypeOf(sow) = undefined;
        var land: @TypeOf(on) = undefined;

        fn ground(x: f32, z: f32) f32 {
            return @floatCast(land.height(.{ x, 0, z }));
        }

        fn square(x: f64, z: f64) Square {
            var chances: std.Random.SplitMix64 = .init(seedOf(x, z));
            var made: Square = .{};
            sower.run(.{.{ .middle = .{ x, z }, .made = &made, .chances = &chances }});
            return made;
        }
    };
    Sowing.sower = sow;
    Sowing.land = on;
    squareAt = Sowing.square;
    trunks.ground = Sowing.ground;
    description = describe(on.size(), dense, swards, kinds, stones);
    return .{};
}

pub fn beginOnMap(kinds: anytype, looks: anytype) Plants {
    if (description != null) @panic("a game says only once what grows");

    const Tree = std.meta.Elem(@TypeOf(kinds.items));
    const Catalogue = struct {
        var list: [std.meta.fieldNames(Tree).len]Entry = undefined;
    };
    if (kinds.items.len > most_known) @panic("a game has up to 64 kinds of plants for its maps");
    for (kinds.items, looks.items, Catalogue.list[0..kinds.items.len]) |kind, plant, *one| one.* = .{ .name = @tagName(kind), .plant = plantOf(plant) };
    catalogue = Catalogue.list[0..kinds.items.len];
    description = nothing();
    return .{};
}

/// The same on every computer.
fn seedOf(x: f64, z: f64) u64 {
    const place = [2]i64{ @intFromFloat(x), @intFromFloat(z) };
    return std.hash.Wyhash.hash(0, std.mem.asBytes(&place));
}

fn describe(size: f64, dense: f64, swards: anytype, kinds: anytype, stones: anytype) Description {
    if (swards.items.len > layout.most_swards) @panic("there are up to eight swards");
    if (stones.items.len > layout.most_stones) @panic("there are up to eight kinds of rocks");
    if (kinds.items.len > piece.most_kinds) @panic("there are up to 16 kinds of plants with stems");
    var made = nothing();
    made.side = @intFromFloat(size / layout.square);
    made.dense = @floatCast(dense);
    made.kind_count = @intCast(kinds.items.len);
    for (kinds.items, made.kinds[0..kinds.items.len]) |plant, *one| one.* = plantOf(plant);
    made.stone_count = @intCast(stones.items.len);
    for (stones.items, made.stones[0..stones.items.len]) |stone, *known| known.* = .{
        .width = @floatCast(stone.width),
        .height = @floatCast(stone.height),
        .worn = @floatCast(stone.worn),
        .material = engine.materialOf(stone.material),
    };

    var count: u32 = 0;
    for (swards.items, made.swards[0..swards.items.len]) |sward, *known| {
        if (sward.items.len > layout.herbs_each) @panic("a sward has up to eight herbs");
        if (count + sward.items.len > layout.most_herbs) @panic("all swards together have up to 32 herbs");
        known.* = .{ .first = count, .count = @intCast(sward.items.len) };
        var all: f64 = 0;
        for (sward.items) |herb| all += herb.parts;
        var until: f64 = 0;
        for (sward.items) |herb| {
            until += herb.parts / all;
            made.herbs[count] = herbOf(herb, @floatCast(until));
            count += 1;
        }
    }
    return made;
}

/// Whoever compares it with an earlier one compares every byte.
fn nothing() Description {
    var made: Description = undefined;
    @memset(std.mem.asBytes(&made), 0);
    return made;
}

fn herbOf(herb: anytype, until: f32) layout.Herb {
    return .{
        .form = sameOf(layout.Form, herb.form),
        .length = @floatCast(herb.length),
        .width = @floatCast(herb.width),
        .lean = @floatCast(herb.lean),
        .bend = @floatCast(herb.bend),
        .head = @floatCast(herb.head),
        .until = until,
        .patchy = @floatCast(herb.patchy),
        .color = engine.brightnessOf(@floatCast(herb.color)),
        .rough = @floatCast(herb.rough),
        .head_color = engine.brightnessOf(@floatCast(herb.headColor)),
        .stalks = if (herb.sheet == null) 0 else @intCast(herb.across),
        .sheet = sheetOf(herb.sheet),
    };
}

/// Whatever was not scanned gets a kind that no shader takes for a scan.
fn sheetOf(sheet: anytype) @FieldType(layout.Herb, "sheet") {
    return if (sheet) |known| engine.sheetOf(known) else .{ .tint = @splat(1), .kind = .plaster };
}

fn plantOf(plant: anytype) piece.Plant {
    const Plant = piece.Plant;
    if (plant.branches.items.len > Plant.most_branches) @panic("branches grow out of each other up to three times");
    var branches: [Plant.most_branches]piece.Branch = undefined;
    @memset(std.mem.asBytes(&branches), 0);
    for (plant.branches.items, branches[0..plant.branches.items.len]) |branch, *known| known.* = .{
        .count = @floatCast(branch.count),
        .from = @floatCast(branch.from),
        .angle = @floatCast(branch.angle),
        .top_angle = @floatCast(branch.topAngle),
        .length = @floatCast(branch.length),
        .droop = @floatCast(branch.droop),
        .wander = @floatCast(branch.wander),
        .in_rows = @intFromBool(branch.inRows),
    };
    return .{
        .height = @floatCast(plant.height),
        .girth = @floatCast(plant.girth),
        .stems = @intCast(plant.stem.count),
        .lean = @floatCast(plant.stem.lean),
        .stem_part = @floatCast(plant.stem.reaches),
        .droop = @floatCast(plant.stem.droop),
        .wander = @floatCast(plant.stem.wander),
        .crown = sameOf(piece.Crown, plant.crown),
        .branch_count = @intCast(plant.branches.items.len),
        .branches = branches,
        .leaf = .{
            .form = sameOf(layout.LeafForm, plant.leaf.form),
            .length = @floatCast(plant.leaf.length),
            .width = @floatCast(plant.leaf.width),
            .on_metre = @floatCast(1 / plant.leaf.apart),
            .together = @intCast(plant.leaf.together),
            .from = @floatCast(plant.leaf.from),
            .angle = @floatCast(plant.leaf.angle),
            .droop = @floatCast(plant.leaf.droop),
            .limp = @floatCast(plant.leaf.limp),
            .in_rows = @intFromBool(plant.leaf.inRows),
            .color = engine.brightnessOf(@floatCast(plant.leaf.color)),
            .rough = @floatCast(plant.leaf.rough),
            .withered = engine.brightnessOf(@floatCast(plant.leaf.withered)),
            .withers = @floatCast(plant.leaf.withers),
            .sheet = sheetOf(plant.leaf.sheet),
            .on_sheet = .{ @intCast(plant.leaf.across), @intCast(plant.leaf.down) },
            .lies_on_sheet = @intFromBool(plant.leaf.liesOnSheet),
        },
        .bark = engine.materialOf(plant.bark),
        .sways = @floatCast(plant.sways),
    };
}

/// The value of another enum with the same names.
fn sameOf(comptime Known: type, value: anytype) Known {
    return switch (value) {
        inline else => |one| @field(Known, @tagName(one)),
    };
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn now() piece.Trunks {
        return trunks;
    }

    pub fn begin(_: bool) void {
        var wanted = description orelse return;
        const share = &engine.shared.*.pieces.plants;
        trunks.share = share;
        const is_placed = placeAll(&wanted, share);
        const is_same = std.mem.eql(u8, std.mem.asBytes(&wanted.herbs), std.mem.asBytes(&share.herbs)) and
            std.mem.eql(u8, std.mem.asBytes(&wanted.kinds), std.mem.asBytes(&share.kinds)) and
            std.mem.eql(u8, std.mem.asBytes(&wanted.stones), std.mem.asBytes(&share.stones)) and
            std.meta.eql(wanted.swards, share.swards) and wanted.dense == share.dense;
        if (is_same and is_placed and wanted.side == share.side and isSown(share)) return;

        share.dense = wanted.dense;
        share.herbs = wanted.herbs;
        share.swards = wanted.swards;
        share.kind_count = wanted.kind_count;
        share.kinds = wanted.kinds;
        share.stone_count = wanted.stone_count;
        share.stones = wanted.stones;
        share.side = wanted.side;
        if (share.side > 0) hills.inRows(share.side, share, sowRow);
        share.version += 1;
    }
};

/// Takes over what the map puts somewhere, and describes only those kinds. False when an earlier program had something else there.
fn placeAll(wanted: *Description, share: *piece.Share) bool {
    if (catalogue.len == 0) return true;

    const plants = engine.shared.*.plants[0..engine.shared.*.plant_count];
    var is_same = share.placed_count == plants.len;
    share.placed_count = @intCast(plants.len);
    var numbers: [most_known]?u32 = @splat(null);
    for (plants, share.placed[0..plants.len]) |plant, *placed| {
        const which = numberOf(std.mem.sliceTo(&plant.kind, 0));
        const kind = numbers[which] orelse wanted.kind_count;
        if (numbers[which] == null) {
            if (kind == piece.most_kinds) @panic("a map has up to 16 kinds of plants");
            numbers[which] = kind;
            wanted.kinds[kind] = catalogue[which].plant;
            wanted.kind_count += 1;
        }

        const one: piece.Placed = .{ .foot = plant.position, .yaw = plant.yaw, .size = plant.size, .kind = kind };
        is_same = is_same and std.meta.eql(one, placed.*);
        placed.* = one;
    }
    return is_same;
}

fn numberOf(name: []const u8) usize {
    for (catalogue, 0..) |one, number| if (std.mem.eql(u8, one.name, name)) return number;
    std.debug.panic("the map has a plant that the game does not know: {s}", .{name});
}

/// Whether an earlier program sowed the same. A few thousand squares tell.
fn isSown(share: *const piece.Share) bool {
    const every = 1021;
    var number: usize = 0;
    while (number < @as(usize, share.side) * share.side) : (number += every) {
        const square = squareAt(placeOf(share.side, number % share.side), placeOf(share.side, number / share.side));
        if (!std.meta.eql(square, share.squares[number])) return false;
    }
    return true;
}

fn sowRow(share: *piece.Share, z: usize) void {
    for (0..share.side) |x| share.squares[z * share.side + x] = squareAt(placeOf(share.side, x), placeOf(share.side, z));
}

fn placeOf(side: u32, number: usize) f64 {
    return (@as(f64, @floatFromInt(number)) - @as(f64, @floatFromInt(side / 2)) + 0.5) * layout.square;
}

pub fn Bed(comptime Field: type, comptime Tree: type, comptime Stones: type) type {
    return struct {
        middle: [2]f64,
        made: *Square,
        chances: *std.Random.SplitMix64,

        const Self = @This();

        pub fn x(self: Self) f64 {
            return self.middle[0];
        }

        pub fn z(self: Self) f64 {
            return self.middle[1];
        }

        pub fn sow(self: Self, field: Field, thick: f64) void {
            self.made.sward = @intCast(@backingInt(field));
            self.made.thick = @intFromFloat(std.math.clamp(thick, 0, 1) * 255);
        }

        pub fn grow(self: Self, tree: Tree, chance: f64, size: f64, varies: f64) void {
            self.put(@as(u8, @backingInt(tree)) + 1, chance, size, varies);
        }

        pub fn drop(self: Self, stone: Stones, chance: f64, size: f64, varies: f64) void {
            self.put(@as(u8, @backingInt(stone)) + piece.first_stone, chance, size, varies);
        }

        fn put(self: Self, what: u8, chance: f64, size: f64, varies: f64) void {
            const is_there = self.draw() < chance;
            const own_size = size * (1 + varies * (2 * self.draw() - 1));
            if (!is_there) return;
            self.made.tree = what;
            self.made.size = @intFromFloat(std.math.clamp(own_size * layout.size_parts, 1, 255));
        }

        /// From 0 to 1.
        fn draw(self: Self) f64 {
            return @as(f64, @floatFromInt(self.chances.next() >> 11)) / (1 << 53);
        }
    };
}

pub const Plants = struct {};
