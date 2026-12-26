//! What something looks like, before it is known in which file that will be written.
const engine = @import("engine");
const gpu = @import("shaders");
const scene = @import("scene");

pub const Look = struct {
    tint: [3]f32,
    surface: union(enum) { made: gpu.Surface, scanned: scene.Scan },

    pub fn of(material: anytype) Look {
        return .{
            .tint = engine.brightnessOf(@floatCast(material.color)),
            .surface = switch (material.surface) {
                .scanned => |with| .{ .scanned = engine.scanOf(with.scan) },
                inline else => |_, surface| .{ .made = @field(gpu.Surface, @tagName(surface)) },
            },
        };
    }

    /// Its pictures show one whole thing, so they are stretched over a side.
    pub fn isWhole(self: Look) bool {
        return switch (self.surface) {
            .made => |surface| surface == .framed or surface == .boards,
            .scanned => false,
        };
    }
};
