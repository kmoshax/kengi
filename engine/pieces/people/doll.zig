const std = @import("std");
const shaders = @import("shaders");
const layout = @import("people").layout;
const vk = @import("vulkan");
const Model = @import("people").Model;
const Texture = @import("images").Texture;
const Bindings = @import("drawing").Bindings;
const Picture = @import("drawing").Picture;

/// A character model on the GPU. Its pictures start at `picture` in the list of all pictures.
pub const Doll = struct {
    model: *const Model,
    vertices: vk.Buffer(shaders.Vertex),
    indices: vk.Buffer(u32),
    toons: vk.Buffer(layout.Toon),
    wet: vk.Buffer(layout.Wet),
    picture: u32,
    /// Where its scans begin in the list of all scans.
    first_scan: u32,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings, model: *const Model, first_scan: u32) !Doll {
        const first_picture = bindings.pictures.items.len;
        for (model.parts.textures) |texture| try bindings.addPicture(gpa, gpu, pictureOf(texture));
        return .{
            .model = model,
            .vertices = try .with(gpu, model.parts.vertices),
            .indices = try .with(gpu, model.parts.indices),
            .toons = try .with(gpu, model.parts.materials),
            .wet = try .with(gpu, model.wet),
            .picture = @intCast(first_picture),
            .first_scan = first_scan,
        };
    }

    pub fn free(self: Doll, gpu: *vk.Gpu) void {
        self.vertices.free(gpu);
        self.indices.free(gpu);
        self.toons.free(gpu);
        self.wet.free(gpu);
    }
};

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
