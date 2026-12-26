//! Makes the files that `File` reads.
const std = @import("std");
const markOf = @import("scene.zig").markOf;

/// What will be in a file of this format. Items are added in any order, and each section keeps its own.
pub fn Making(comptime Format: type) type {
    return struct {
        gpa: std.mem.Allocator,
        sections: std.EnumArray(Section, std.ArrayList(u8)) = .initFill(.empty),

        const Self = @This();
        const Section = Format.Section;
        const Item = Format.Item;
        const all = std.enums.values(Section);
        const ends = 16;

        pub fn deinit(self: *Self) void {
            for (&self.sections.values) |*bytes| bytes.deinit(self.gpa);
        }

        /// Gives its number in the section.
        pub fn add(self: *Self, comptime section: Section, item: Item(section)) !u32 {
            const number = self.count(section);
            try self.sections.getPtr(section).appendSlice(self.gpa, std.mem.asBytes(&item));
            return number;
        }

        pub fn addAll(self: *Self, comptime section: Section, items: []const Item(section)) !void {
            try self.sections.getPtr(section).appendSlice(self.gpa, std.mem.sliceAsBytes(items));
        }

        pub fn count(self: *const Self, comptime section: Section) u32 {
            return @intCast(self.sections.getPtrConst(section).items.len / @sizeOf(Item(section)));
        }

        pub fn write(self: *const Self, writer: *std.Io.Writer) !void {
            try writer.writeStruct(Format.Header{ .sections = all.len }, .little);

            var at: usize = @sizeOf(Format.Header) + all.len * @sizeOf(Format.Entry);
            inline for (all) |section| {
                const bytes = self.sections.getPtrConst(section).items;
                at = std.mem.alignForward(usize, at, ends);
                try writer.writeStruct(Format.Entry{
                    .name = nameOf(section),
                    .at = @intCast(at),
                    .size = @intCast(bytes.len),
                    .mark = comptime markOf(Item(section)),
                }, .little);
                at += bytes.len;
            }

            for (all) |section| {
                const bytes = self.sections.getPtrConst(section).items;
                try writer.writeAll(bytes);
                try writer.splatByteAll(0, std.mem.alignForward(usize, bytes.len, ends) - bytes.len);
            }
        }

        fn nameOf(comptime section: Section) [8]u8 {
            var name: [8]u8 = @splat(0);
            const text = @tagName(section);
            @memcpy(name[0..text.len], text);
            return name;
        }
    };
}
