//! What the driver made of all shaders, kept in a file beside them. Only the first start ever waits for its compiler.
const std = @import("std");
const vk = @import("vulkan");
const c = vk.c;
const device = vk.device;

/// Shaders that were changed leave their old form behind. Above this size it begins again with nothing.
const most_bytes = 64 << 20;

pub const Kept = struct {
    /// The folder with compiled shaders, and the file in it.
    folder: []const u8,
    file: []const u8,
    cache: c.VkPipelineCache,
    is_there: bool = true,
    /// Whether something was made that may not be in the file yet, and how many bytes are in it.
    is_new: bool = false,
    saved: usize,

    /// Pipelines can be made without it, but nobody remembers them.
    pub const nothing: Kept = .{ .folder = "", .file = "", .cache = null, .is_there = false, .saved = 0 };

    /// What does not fit the driver any more is left out by the driver itself.
    pub fn read(gpa: std.mem.Allocator, io: std.Io, gpu: *const vk.Gpu, folder: []const u8, file: []const u8) !Kept {
        var name: [512]u8 = undefined;
        const known: []const u8 = std.Io.Dir.cwd().readFileAlloc(io, try pathIn(&name, folder, file), gpa, .limited(most_bytes)) catch &.{};
        defer gpa.free(known);

        var self: Kept = .{ .folder = folder, .file = file, .cache = null, .saved = known.len };
        try vk.check(device.CreatePipelineCache(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO,
            .initialDataSize = known.len,
            .pInitialData = known.ptr,
        }, null, &self.cache));
        return self;
    }

    pub fn free(self: Kept, gpu: *const vk.Gpu) void {
        device.DestroyPipelineCache(gpu.device, self.cache, null);
    }

    fn pathIn(name: *[512]u8, folder: []const u8, file: []const u8) ![]const u8 {
        return std.fmt.bufPrint(name, "{s}/{s}", .{ folder, file });
    }

    pub fn save(self: *Kept, gpa: std.mem.Allocator, io: std.Io, gpu: *const vk.Gpu) !void {
        self.is_new = false;
        var size: usize = 0;
        try vk.check(device.GetPipelineCacheData(gpu.device, self.cache, &size, null));
        if (size == self.saved) return;

        const bytes = try gpa.alloc(u8, size);
        defer gpa.free(bytes);
        try vk.check(device.GetPipelineCacheData(gpu.device, self.cache, &size, bytes.ptr));

        // Whoever starts at the same time finds the old one or the new one, and never a half.
        var name: [512]u8 = undefined;
        const path = try pathIn(&name, self.folder, self.file);
        var other: [512]u8 = undefined;
        const beside = try std.fmt.bufPrint(&other, "{s}.{d}", .{ path, std.Thread.getCurrentId() });
        const here = std.Io.Dir.cwd();
        try here.writeFile(io, .{ .sub_path = beside, .data = bytes[0..size] });
        try here.rename(beside, here, path, io);
        self.saved = size;
    }
};
