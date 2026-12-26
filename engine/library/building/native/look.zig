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
};
