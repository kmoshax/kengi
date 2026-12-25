const std = @import("std");
const vulkan = @import("vulkan");
const Renderer = @import("renderer").Renderer;
const Options = @import("options.zig").Options;

/// Without a window it only draws to images.
pub fn startRenderer(gpa: std.mem.Allocator, io: std.Io, options: Options, window: ?*vulkan.c.SDL_Window) !Renderer {
    return .init(gpa, io, .{
        .window = window,
        .gpu = options.gpu,
        .width = options.width,
        .height = options.height,
        .vsync = !options.fast,
        .shaders = options.shaders,
        .pieces = .{ .map = .{ .file = options.world }, .people = .{ .models = options.models } },
    });
}
