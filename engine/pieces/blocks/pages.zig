const std = @import("std");
const Face = @import("blocks").layout.Face;
const vk = @import("vulkan");
const c = vk.c;

const max_pages = 8192;
/// Pictures until the GPU has surely stopped reading something.
const rest = 3;

/// Some of the faces, in one piece.
pub const Page = struct {
    index: u32,
    count: u32 = 0,

    pub const size = 256;
};

/// Room for faces on the GPU. It is handed out in pages, so that a part of the world can grow without moving the others.
pub const Pages = struct {
    faces: vk.Buffer(Face),
    unused: std.ArrayList(u32),
    /// The GPU may still be reading these.
    resting: std.ArrayList(struct { page: u32, until: u64 }) = .empty,

    pub fn init(gpa: std.mem.Allocator, gpu: *vk.Gpu) !Pages {
        var unused: std.ArrayList(u32) = try .initCapacity(gpa, max_pages);
        for (0..max_pages) |i| unused.appendAssumeCapacity(@intCast(max_pages - 1 - i));
        return .{ .faces = try .init(gpu, max_pages * Page.size, .gpu), .unused = unused };
    }

    pub fn free(self: *Pages, gpa: std.mem.Allocator, gpu: *vk.Gpu) void {
        self.faces.free(gpu);
        self.unused.deinit(gpa);
        self.resting.deinit(gpa);
    }

    /// Nothing when all are in use.
    pub fn take(self: *Pages) ?Page {
        return .{ .index = self.unused.pop() orelse return null };
    }

    /// `count` is the number of the picture that is being made.
    pub fn giveBack(self: *Pages, gpa: std.mem.Allocator, page: Page, count: u64) !void {
        try self.resting.append(gpa, .{ .page = page.index, .until = count + rest });
    }

    pub fn collect(self: *Pages, count: u64) void {
        var i: usize = 0;
        while (i < self.resting.items.len) {
            const is_done = self.resting.items[i].until < count;
            if (is_done) self.unused.appendAssumeCapacity(self.resting.swapRemove(i).page) else i += 1;
        }
    }

    pub fn write(self: *Pages, page: *Page, face: Face) void {
        self.faces.items[@as(usize, page.index) * Page.size + page.count] = face;
        page.count += 1;
    }

    /// The shader makes six corners for each face.
    pub fn draw(commands: c.VkCommandBuffer, page: Page) void {
        vk.device.CmdDraw(commands, page.count * 6, 1, page.index * Page.size * 6, 0);
    }
};
