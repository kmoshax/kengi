//! What the driver made of one file of shaders, kept for the next time. Only the first start on a computer ever waits for its compiler.
const std = @import("std");
const vk = @import("vulkan");
const Kept = @import("kept").Kept;
const c = vk.c;
const device = vk.device;

const Bytes = []const u8;
const Key = @import("kept").KeyOf(Bytes);

pub const Compiled = struct {
    kept: Kept,
    key: Key,
    cache: c.VkPipelineCache = null,
    /// How many bytes of it are in the file.
    known: usize,

    /// `constants` are put into the shaders in `code`.
    pub fn open(kept: Kept, gpu: *const vk.Gpu, code: []const u8, constants: anytype) !Compiled {
        var key: Key = .of(0);
        key.add(@as(Bytes, std.mem.sliceTo(&gpu.name, 0)));
        key.add(code);
        key.add(constants);

        var scratch: std.heap.ArenaAllocator = .init(kept.gpa);
        defer scratch.deinit();
        const known = kept.read(Bytes, scratch.allocator(), key) orelse &.{};

        // What does not fit the driver any more is left out by the driver itself.
        var self: Compiled = .{ .kept = kept, .key = key, .known = known.len };
        try vk.check(device.CreatePipelineCache(gpu.device, &.{
            .sType = c.VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO,
            .initialDataSize = known.len,
            .pInitialData = known.ptr,
        }, null, &self.cache));
        return self;
    }

    pub fn close(self: Compiled, gpu: *const vk.Gpu) void {
        device.DestroyPipelineCache(gpu.device, self.cache, null);
    }

    /// Writes down what is new.
    pub fn save(self: Compiled, gpu: *const vk.Gpu) !void {
        var size: usize = 0;
        try vk.check(device.GetPipelineCacheData(gpu.device, self.cache, &size, null));
        if (size == self.known) return;

        const all = try self.kept.gpa.alloc(u8, size);
        defer self.kept.gpa.free(all);
        try vk.check(device.GetPipelineCacheData(gpu.device, self.cache, &size, all.ptr));
        const bytes: Bytes = all[0..size];
        self.kept.write(Bytes, self.key, &bytes);
    }
};
