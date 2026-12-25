const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const layout = @import("people").layout;
const vk = @import("vulkan");
const Model = @import("people").Model;
const Parts = @import("people").Parts;
const Texture = @import("images").Texture;
const Bindings = @import("drawing").Bindings;
const Picture = @import("drawing").Picture;
const V3 = math.V3;

/// Everything that is drawn with the same pipeline, in the order in which that happens.
pub const Way = enum {
    solid,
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

    pub fn isClear(self: Way) bool {
        return switch (self) {
            .solid, .skin, .gums, .teeth, .eye, .line => false,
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
    /// Its number among the parts of the doll.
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
    picture: u32,
    portions: Portions,

    pub const Portions = std.EnumArray(Way, std.EnumArray(Sides, []const Portion));

    /// Adds its corners to those of all dolls. Its portions live in `arena`.
    pub fn init(arena: std.mem.Allocator, gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, model: *const Model, corners: *std.ArrayList(u32)) !Doll {
        const first_picture = bindings.pictures.items.len;
        for (model.parts.textures) |texture| try bindings.addPicture(gpa, gpu, pictureOf(texture));
        return .{
            .model = model,
            .vertices = try .with(gpu, model.parts.vertices),
            .toons = try .with(gpu, model.parts.materials),
            .parts = try .with(gpu, try partsOf(arena, model.parts)),
            .wet = try .with(gpu, model.eyes.wet),
            .picture = @intCast(first_picture),
            .portions = try portionsOf(arena, gpa, model, corners),
        };
    }

    pub fn free(self: Doll, gpu: *vk.Gpu) void {
        inline for (.{ self.vertices, self.toons, self.parts, self.wet }) |buffer| buffer.free(gpu);
    }
};

fn partsOf(arena: std.mem.Allocator, from: Parts) ![]const layout.Part {
    const out = try arena.alloc(layout.Part, from.pieces.len);
    for (from.pieces, out) |piece, *part| part.* = .{ .first_joint = piece.first_joint, .toon = piece.material };
    return out;
}

fn portionsOf(arena: std.mem.Allocator, gpa: std.mem.Allocator, model: *const Model, corners: *std.ArrayList(u32)) !Doll.Portions {
    const first: u32 = @intCast(corners.items.len);
    try corners.appendSlice(gpa, model.parts.indices);

    var lists: std.EnumArray(Way, std.EnumArray(Sides, std.ArrayList(Portion))) = .initFill(.initFill(.empty));
    for (model.parts.pieces, 0..) |piece, part| {
        const only_for_own_eyes = piece.seen_by == .self;
        if (only_for_own_eyes) continue;

        const portion: Portion = .{ .first = first + piece.first, .count = piece.count, .part = @intCast(part), .size = sizeOf(model, piece) };
        const toon = model.parts.materials[piece.material];
        const way = wayOf(toon);
        const sides: Sides = if (toon.mode.both_sides or way.isClear()) .both else .front;
        try lists.getPtr(way).getPtr(sides).append(arena, portion);
        if (toon.outlined() and way == .solid) try lists.getPtr(.line).getPtr(.front).append(arena, portion);
    }
    try lists.getPtr(.wet).getPtr(.both).append(arena, try wetPortion(gpa, model, corners));

    var out: Doll.Portions = undefined;
    for (std.enums.values(Way)) |way| for (std.enums.values(Sides)) |sides| out.getPtr(way).set(sides, lists.getPtr(way).getPtr(sides).items);
    return out;
}

fn wayOf(toon: layout.Toon) Way {
    return switch (toon.mode.tissue) {
        .none => if (toon.clear()) .clear else .solid,
        inline else => |tissue| @field(Way, @tagName(tissue)),
    };
}

/// Its corners are in a list of their own, and are only counted here.
fn wetPortion(gpa: std.mem.Allocator, model: *const Model, corners: *std.ArrayList(u32)) !Portion {
    const first = corners.items.len;
    for (0..model.eyes.wet.len) |corner| try corners.append(gpa, @intCast(corner));
    return .{ .first = @intCast(first), .count = @intCast(model.eyes.wet.len), .part = 0, .size = 0 };
}

fn sizeOf(model: *const Model, piece: @import("people").parts.Piece) f32 {
    var low: V3 = @splat(std.math.inf(f32));
    var high: V3 = @splat(-std.math.inf(f32));
    for (model.parts.indices[piece.first..][0..piece.count]) |index| {
        const at: V3 = model.parts.vertices[index].position;
        low = @min(low, at);
        high = @max(high, at);
    }
    return if (piece.count == 0) 0 else math.length(high - low) * model.scale;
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
