//! What it takes to find the things of the last picture again in this one.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const drawing = @import("drawing");
const V3 = math.V3;

/// Whoever goes further than this between two pictures, in metres, is somewhere else and sees nothing of the last one.
const longest_step = 3;
/// After so many pictures the offsets begin again.
const offsets = 16;

pub const Movement = struct {
    gpa: std.mem.Allocator,
    last: shaders.Before = .{},
    eye: V3 = @splat(0),
    boxes: std.ArrayList(shaders.Box) = .empty,
    /// Where the boxes of each painter begin.
    painted: std.AutoHashMapUnmanaged(u32, u32) = .empty,

    pub fn free(self: *Movement) void {
        self.boxes.deinit(self.gpa);
        self.painted.deinit(self.gpa);
    }

    /// The next picture has nothing to do with the last one.
    pub fn forget(self: *Movement) void {
        self.last.is_known = 0;
    }

    /// How far a picture is moved aside on the screen: always another part of a pixel, evenly spread (John Halton, 1960).
    pub fn offsetOf(count: u64, drawn: [2]u32) [2]f32 {
        const number: u32 = @intCast(count % offsets + 1);
        var offset: [2]f32 = undefined;
        for (&offset, [_]u32{ 2, 3 }, drawn) |*one, base, size| one.* = (halton(number, base) * 2 - 1) / @as(f32, @floatFromInt(size));
        return offset;
    }

    /// A number from 0 to 1 that is far from those of the last pictures (the golden ratio).
    pub fn turnOf(count: u64) f32 {
        return @mod(@as(f32, @floatFromInt(count % 1024)) * 0.618034, 1);
    }

    fn halton(number: u32, base: u32) f32 {
        var left = number;
        var part: f32 = 1;
        var sum: f32 = 0;
        while (left > 0) : (left /= base) {
            part /= @floatFromInt(base);
            sum += part * @as(f32, @floatFromInt(left % base));
        }
        return sum;
    }

    pub fn describe(self: *Movement, frame: *shaders.Frame, room: *drawing.Room, boxes: []const shaders.Box) !void {
        const is_elsewhere = math.length(@as(V3, frame.eye) - self.eye) > longest_step;
        if (is_elsewhere) self.forget();
        frame.before = self.last;
        frame.boxes_before = try self.boxesBefore(room, boxes);

        self.last = .{ .view = frame.view, .offset = frame.offset, .time = frame.time, .is_known = 1 };
        self.eye = frame.eye;
    }

    fn boxesBefore(self: *Movement, room: *drawing.Room, boxes: []const shaders.Box) !shaders.At(shaders.BoxBefore) {
        const places = room.take(shaders.BoxBefore, boxes.len) orelse return error.NoRoom;
        var begin: usize = 0;
        for (boxes, places.items, 0..) |box, *place, number| {
            if (box.painter != boxes[begin].painter) begin = number;
            const was = self.find(box, number - begin) orelse box;
            place.* = .{ .center = was.center, .yaw = was.yaw, .pitch = was.pitch, .roll = was.roll };
        }

        self.boxes.clearRetainingCapacity();
        try self.boxes.appendSlice(self.gpa, boxes);
        self.painted.clearRetainingCapacity();
        for (boxes, 0..) |box, number| {
            const known = try self.painted.getOrPut(self.gpa, box.painter);
            if (!known.found_existing) known.value_ptr.* = @intCast(number);
        }
        return places.address;
    }

    /// Whoever paints something paints it in the same order every time.
    fn find(self: *const Movement, box: shaders.Box, number: usize) ?shaders.Box {
        const place = (self.painted.get(box.painter) orelse return null) + number;
        if (place >= self.boxes.items.len) return null;
        const was = self.boxes.items[place];
        const is_same = was.painter == box.painter and was.color == box.color and std.meta.eql(was.size, box.size);
        return if (is_same) was else null;
    }
};
