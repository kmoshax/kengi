const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const layout = @import("people").layout;
const vk = @import("vulkan");
const Model = @import("people").Model;
const Level = @import("people").Level;
const Texture = @import("images").Texture;
const Bindings = @import("drawing").Bindings;
const Picture = @import("drawing").Picture;
const V3 = math.V3;
const At = shaders.At;
const Vertex = shaders.Vertex;

/// Everything that is drawn with the same pipeline, in the order in which that happens.
pub const Way = enum {
    solid,
    cloth,
    skin,
    gums,
    teeth,
    eye,
    line,
    // What lets something shine through, from the inside out, because each one lies over the one before it.
    wet,
    clear,
    lids,
    tears,
    hair,

    /// Everything solid does, but not a line around it.
    pub fn throwsShadow(self: Way) bool {
        return !self.isClear() and self != .line;
    }

    pub fn isClear(self: Way) bool {
        return switch (self) {
            .solid, .cloth, .skin, .gums, .teeth, .eye, .line => false,
            .wet, .clear, .lids, .tears, .hair => true,
        };
    }
};

/// Which sides of its triangles are drawn. What is clear is drawn in the order of its file, so its shaders find that out.
pub const Sides = enum { front, both };

/// Triangles that are drawn together.
pub const Portion = struct {
    /// Among the corners of all dolls.
    first: u32,
    count: u32,
    /// Its number among the parts of the doll: those of all levels, and then of its arms.
    part: u32,
    /// From one end to the other, in metres.
    size: f32,
};

/// A character model on the GPU. Its pictures start at `picture` in the list of all pictures.
pub const Doll = struct {
    model: *const Model,
    vertices: vk.Buffer(shaders.Vertex),
    toons: vk.Buffer(layout.Toon),
    parts: vk.Buffer(layout.Part),
    wet: vk.Buffer(layout.Wet),
    /// For each of the people who can wear this body, the points from `first_own` on.
    people: []const vk.Buffer(Vertex),
    picture: u32,
    /// Where its scans begin in the list of all scans.
    first_scan: u32,
    /// What there is to draw of each level.
    levels: []const Portions,
    /// What there is to draw where only the arms are.
    arms: Portions,

    pub const Portions = std.EnumArray(Way, std.EnumArray(Sides, []const Portion));

    /// Adds its corners to those of all dolls. Its portions live in `arena`.
    pub fn init(arena: std.mem.Allocator, gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, model: *const Model, first_scan: u32, corners: *std.ArrayList(u32)) !Doll {
        const first_picture = bindings.pictures.items.len;
        for (model.parts.textures) |texture| try bindings.addPicture(gpa, gpu, pictureOf(texture));
        const levels = try std.mem.concat(arena, Level, &.{ model.levels, &.{model.arms} });
        const portions = try portionsOf(arena, gpa, model, levels, corners);
        return .{
            .model = model,
            .vertices = try .with(gpu, model.parts.vertices),
            .toons = try .with(gpu, model.parts.materials),
            .parts = try .with(gpu, try partsOf(arena, levels)),
            .wet = try .with(gpu, model.wet),
            .people = try peopleOf(arena, gpa, gpu, model),
            .picture = @intCast(first_picture),
            .first_scan = first_scan,
            .levels = portions[0..model.levels.len],
            .arms = portions[model.levels.len],
        };
    }

    pub fn free(self: Doll, gpu: *vk.Gpu) void {
        inline for (.{ self.vertices, self.toons, self.parts, self.wet }) |buffer| buffer.free(gpu);
        for (self.people) |points| points.free(gpu);
    }

    /// Where the points from `first_own` on are for somebody. Without anybody they are as in the file.
    pub fn pointsOf(self: *const Doll, somebody: ?usize) At(Vertex) {
        const number = somebody orelse return self.vertices.address.plus(self.model.first_own);
        return self.people[number].address;
    }
};

fn peopleOf(arena: std.mem.Allocator, gpa: std.mem.Allocator, gpu: *vk.Gpu, model: *const Model) ![]const vk.Buffer(Vertex) {
    const people = try arena.alloc(vk.Buffer(Vertex), model.parts.people.len);
    const points = try gpa.alloc(Vertex, model.parts.vertices.len - model.first_own);
    defer gpa.free(points);

    for (model.parts.people, people) |somebody, *out| {
        @memcpy(points, model.parts.vertices[model.first_own..]);
        for (somebody.moves) |move| {
            const point = &points[move.vertex - model.first_own];
            point.position = @as(V3, point.position) + @as(V3, move.position);
            point.normal = math.normalize(@as(V3, point.normal) + @as(V3, move.normal));
        }
        out.* = try .with(gpu, points);
    }
    return people;
}

fn partsOf(arena: std.mem.Allocator, levels: []const Level) ![]const layout.Part {
    var out: std.ArrayList(layout.Part) = .empty;
    for (levels) |level| for (level.pieces) |piece| {
        try out.append(arena, .{ .first_joint = piece.first_joint, .toon = piece.material });
    };
    return out.items;
}

fn portionsOf(arena: std.mem.Allocator, gpa: std.mem.Allocator, model: *const Model, levels: []const Level, corners: *std.ArrayList(u32)) ![]const Doll.Portions {
    var sorting: Sorting = .{ .arena = arena, .model = model, .first = @intCast(corners.items.len), .first_wet = undefined };
    try corners.appendSlice(gpa, model.parts.indices);
    // What is wet has its corners in a list of its own, and they are only counted here.
    sorting.first_wet = @intCast(corners.items.len);
    for (0..model.wet.len) |corner| try corners.append(gpa, @intCast(corner));

    const all = try arena.alloc(Doll.Portions, levels.len);
    for (levels, all) |level, *portions| portions.* = try sorting.sort(level);
    return all;
}

/// Puts the pieces of each level where they are drawn.
const Sorting = struct {
    arena: std.mem.Allocator,
    model: *const Model,
    /// Where its corners begin among those of all dolls.
    first: u32,
    first_wet: u32,
    /// Pieces of the levels before.
    parts_before: u32 = 0,

    fn sort(self: *Sorting, level: Level) !Doll.Portions {
        var lists: std.EnumArray(Way, std.EnumArray(Sides, std.ArrayList(Portion))) = .initFill(.initFill(.empty));
        for (level.pieces, self.parts_before..) |piece, part| {
            if (piece.count == 0) continue;

            const portion: Portion = .{ .first = self.first + piece.first, .count = piece.count, .part = @intCast(part), .size = sizeOf(self.model, piece) };
            const toon = self.model.parts.materials[piece.material];
            const way = wayOf(toon);
            const sides: Sides = if (toon.mode.both_sides or way.isClear()) .both else .front;
            try lists.getPtr(way).getPtr(sides).append(self.arena, portion);
            if (toon.outlined() and way == .solid) try lists.getPtr(.line).getPtr(.front).append(self.arena, portion);
        }
        self.parts_before += @intCast(level.pieces.len);
        if (level.wet.count > 0) try lists.getPtr(.wet).getPtr(.both).append(self.arena, self.wetPortion(level.wet));

        var out: Doll.Portions = undefined;
        for (std.enums.values(Way)) |way| for (std.enums.values(Sides)) |sides| out.getPtr(way).set(sides, lists.getPtr(way).getPtr(sides).items);
        return out;
    }

    fn wetPortion(self: *const Sorting, wet: Level.Span) Portion {
        return .{ .first = self.first_wet + wet.first, .count = wet.count, .part = 0, .size = std.math.inf(f32) };
    }
};

fn wayOf(toon: layout.Toon) Way {
    return switch (toon.mode.tissue) {
        .none => if (toon.clear()) .clear else .solid,
        inline else => |tissue| @field(Way, @tagName(tissue)),
    };
}

fn sizeOf(model: *const Model, piece: @import("people").parts.Piece) f32 {
    var low: V3 = @splat(std.math.inf(f32));
    var high: V3 = @splat(-std.math.inf(f32));
    for (model.parts.indices[piece.first..][0..piece.count]) |index| {
        const at: V3 = model.parts.vertices[index].position;
        low = @min(low, at);
        high = @max(high, at);
    }
    return math.length(high - low) * model.scale;
}

fn pictureOf(texture: Texture) Picture {
    return .{
        .width = texture.width,
        .height = texture.height,
        .levels = texture.levels,
        .format = switch (texture.holds) {
            .colors => .packed_colors,
            .numbers => .packed_numbers,
        },
        .bytes = texture.bytes,
    };
}
