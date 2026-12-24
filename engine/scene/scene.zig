//! .kengi files. authoring/ writes them, and takes the structs below as the description of what goes where. The bytes are used where they are: nothing is converted here.
//!
//! A file starts with "KENGI001" and the number of sections. Then comes for each its name, place and size.
const std = @import("std");
const gpu = @import("shaders");

/// A file with these sections. Each field is named like its section, and its type is what the section is a list of.
pub fn File(comptime Sections: type) type {
    return struct {
        bytes: []align(16) const u8,

        const Self = @This();
        const Section = std.meta.FieldEnum(Sections);
        const Entry = extern struct { name: [8]u8, at: u32, size: u32 };

        /// Afterwards no section reaches outside the file. Numbers inside a section are for the caller to check.
        pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Self {
            const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .unlimited, .@"16", null);
            errdefer gpa.free(bytes);
            const f: Self = .{ .bytes = bytes };
            if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..8], "KENGI001")) return error.NotAKengiFile;
            const n = std.mem.readInt(u32, bytes[8..12], .little);
            if (n > 64 or 16 + @as(usize, n) * @sizeOf(Entry) > bytes.len) return error.BrokenFile;
            for (f.entries()) |e| if (e.at % 16 != 0 or @as(u64, e.at) + e.size > bytes.len) return error.BrokenFile;
            inline for (comptime std.enums.values(Section)) |s| {
                if (f.find(s)) |e| if (e.size % @sizeOf(Item(s)) != 0) return error.BrokenFile;
            }
            return f;
        }

        pub fn free(self: Self, gpa: std.mem.Allocator) void {
            gpa.free(self.bytes);
        }

        fn Item(comptime s: Section) type {
            return @FieldType(Sections, @tagName(s));
        }

        fn entries(self: Self) []const Entry {
            const n = std.mem.readInt(u32, self.bytes[8..12], .little);
            return @as([*]const Entry, @ptrCast(self.bytes[16..].ptr))[0..n];
        }

        fn find(self: Self, s: Section) ?Entry {
            for (self.entries()) |*e| if (std.mem.eql(u8, std.mem.sliceTo(&e.name, 0), @tagName(s))) return e.*;
            return null;
        }

        /// Empty when the file has no such section.
        pub fn list(self: Self, comptime s: Section) []const Item(s) {
            const e = self.find(s) orelse return &.{};
            const bytes = self.bytes[e.at..][0..e.size];
            return @as([*]const Item(s), @ptrCast(@alignCast(bytes.ptr)))[0 .. bytes.len / @sizeOf(Item(s))];
        }
    };
}

/// True when `count` items from `first` on are inside a list of `len`.
pub fn within(first: u32, count: u32, len: usize) bool {
    return @as(u64, first) + count <= len;
}

pub const Map = File(struct {
    vertices: gpu.Vertex,
    indices: u32,
    parts: Part,
    material: gpu.Material,
    solids: Solid,
    faces: Plane,
    places: Place,
    lamps: gpu.Lamp,
});
/// Triangles that share a material.
pub const Part = extern struct { first: u32, count: u32, material: u32, unused: u32 };

/// A solid shape without dents: everything behind all of its planes.
pub const Solid = extern struct {
    low: [3]f32,
    first: u32,
    high: [3]f32,
    planes: packed struct(u32) {
        count: u31,
        /// Stops what moves, but not rays.
        lets_rays_through: bool,
    },
};
/// Everything up to `far` along `normal` is behind it.
pub const Plane = extern struct { normal: [3]f32, far: f32 };
/// Somewhere the game wants to find again, and which way to look there.
pub const Place = extern struct { position: [3]f32, yaw: f32 };

/// Files may come from anywhere, so every number that points somewhere is looked at once, here.
pub fn readMap(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Map {
    const m = try Map.read(gpa, io, path);
    errdefer m.free(gpa);
    const points = m.list(.vertices).len;
    const order = m.list(.indices);
    for (order) |i| if (i >= points) return error.BrokenFile;
    for (m.list(.parts)) |x| if (!within(x.first, x.count, order.len) or x.material >= m.list(.material).len) return error.BrokenFile;
    for (m.list(.solids)) |x| if (!within(x.first, x.planes.count, m.list(.faces).len)) return error.BrokenFile;
    return m;
}
