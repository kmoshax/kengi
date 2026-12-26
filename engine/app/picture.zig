const std = @import("std");
const vulkan = @import("vulkan");
const Renderer = @import("renderer").Renderer;
const Options = @import("options.zig").Options;
const shelfOf = @import("scans.zig").shelfOf;
const scansBeforePeople = @import("scans.zig").scansBeforePeople;
const scansOfMap = @import("scans.zig").scansOfMap;

/// Without a window it only draws to images.
pub fn startRenderer(gpa: std.mem.Allocator, io: std.Io, options: Options, window: ?*vulkan.c.SDL_Window) !Renderer {
    return .init(gpa, io, .{
        .window = window,
        .gpu = options.gpu,
        .width = options.width,
        .height = options.height,
        .vsync = !options.fast,
        .shaders = options.shaders,
        .kept = .{ .gpa = gpa, .io = io, .folder = options.kept, .ending = ".pipelines" },
        .shelf = shelfOf(gpa, io, options),
        .fonts = options.lettering.fonts,
        .pictures = options.album.pictures,
        .scans = options.scans,
        .pieces = .{
            .map = .{ .file = options.world },
            .people = .{ .models = options.models, .scans_before = scansBeforePeople(options) },
            .shapes = .{ .files = options.shape_files, .scans_before = scansOfMap(options).len },
        },
    });
}
