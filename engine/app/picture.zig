const std = @import("std");
const vulkan = @import("vulkan");
const Renderer = @import("renderer").Renderer;
const Options = @import("options.zig").Options;

/// Compiled shaders, read again whenever the file changes.
pub const Shaders = struct {
    path: []const u8,
    changed: i96 = 0,

    /// Nothing when the file is the same as last time, or not complete yet.
    pub fn read(self: *Shaders, gpa: std.mem.Allocator, io: std.Io) !?[]align(4) const u8 {
        const changed = (try std.Io.Dir.cwd().statFile(io, self.path, .{})).mtime.nanoseconds;
        if (changed == self.changed) return null;

        const code = try std.Io.Dir.cwd().readFileAllocOptions(io, self.path, gpa, .unlimited, .@"4", null);
        if (!isComplete(code)) {
            gpa.free(code);
            return null;
        }
        self.changed = changed;
        return code;
    }

    fn isComplete(code: []const u8) bool {
        const spirv = 0x07230203;
        return code.len >= 20 and code.len % 4 == 0 and std.mem.readInt(u32, code[0..4], .little) == spirv;
    }
};

/// Without a window it only draws to images.
pub fn startRenderer(gpa: std.mem.Allocator, io: std.Io, options: Options, shaders: *Shaders, window: ?*vulkan.c.SDL_Window) !Renderer {
    const code = try shaders.read(gpa, io) orelse return error.NoShaders;
    defer gpa.free(code);
    return .init(gpa, .{
        .window = window,
        .gpu = options.gpu,
        .width = options.width,
        .height = options.height,
        .vsync = !options.fast,
        .models = options.models,
        .map = options.world,
    }, code);
}
