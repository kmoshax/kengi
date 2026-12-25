const std = @import("std");
const vulkan = @import("vulkan");
const Renderer = @import("renderer").Renderer;
const World = @import("renderer").World;
const Options = @import("options.zig").Options;
const shelfOf = @import("scans.zig").shelfOf;
const scansOfMap = @import("scans.zig").scansOfMap;

/// Without a window it only draws to images. The world comes later.
pub fn startRenderer(gpa: std.mem.Allocator, io: std.Io, options: Options, window: ?*vulkan.c.SDL_Window) !Renderer {
    return .init(gpa, io, .{
        .window = window,
        .gpu = options.gpu,
        .width = options.width,
        .height = options.height,
        .vsync = !options.fast,
        .shaders = options.shaders,
        .fonts = options.lettering.fonts,
        .pieces = .{
            .map = .{ .is_expected = options.map.len > 0 },
            .people = .{ .is_expected = options.characters.len > 0 },
            .shapes = .{ .is_expected = options.shapes.len > 0 },
        },
    });
}

/// Once its files were read.
pub fn worldOf(gpa: std.mem.Allocator, io: std.Io, options: Options) World {
    return .{
        .shelf = shelfOf(gpa, io, options),
        .scans = options.scans,
        .pieces = .{
            .map = .{ .file = options.world },
            .people = .{ .models = options.models },
            .shapes = .{ .files = options.shape_files, .scans_before = scansOfMap(options).len },
        },
    };
}
