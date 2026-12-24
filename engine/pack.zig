//! Reads .kengi files, written by tools/pack.ts. The bytes are used where they are: nothing is converted here.
const std = @import("std");
const kit = @import("kit");

/// Must match `putVertex` in tools/pack.ts and `Vertex` in shaders/frame.slang.
pub const Vertex = extern struct {
    position: [3]f32,
    color: u32,
    normal: [3]f32,
    joints: [4]u8,
    uv: [2]f32,
    weights: [4]u8,
    unused: u32,
};
/// Triangles that share a material.
pub const Part = extern struct { first: u32, count: u32, material: u32, unused: u32 };
/// Must match `Material` in shaders/frame.slang.
pub const Material = extern struct { tint: [3]f32, kind: u32 };
pub const Lamp = extern struct { position: [3]f32, reach: f32 };

pub const Pack = struct {
    bytes: []align(16) const u8,

    pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Pack {
        const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .unlimited, .@"16", null);
        errdefer gpa.free(bytes);
        const p: Pack = .{ .bytes = bytes };
        try p.check();
        return p;
    }
    pub fn free(p: Pack, gpa: std.mem.Allocator) void {
        gpa.free(p.bytes);
    }

    const Entry = extern struct { name: [8]u8, at: u32, size: u32 };
    fn entries(p: Pack) []const Entry {
        const n = std.mem.readInt(u32, p.bytes[8..12], .little);
        return @as([*]const Entry, @ptrCast(p.bytes[16..].ptr))[0..n];
    }
    /// After this, no section reaches outside the file and no number points outside its section.
    fn check(p: Pack) !void {
        if (p.bytes.len < 16 or !std.mem.eql(u8, p.bytes[0..8], "KENGI001")) return error.NotAKengiFile;
        const n = std.mem.readInt(u32, p.bytes[8..12], .little);
        if (n > 64 or 16 + @as(usize, n) * @sizeOf(Entry) > p.bytes.len) return error.BrokenFile;
        for (p.entries()) |e| if (e.at % 16 != 0 or @as(u64, e.at) + e.size > p.bytes.len) return error.BrokenFile;
        const points = p.list(Vertex, "vertices").len;
        const order = p.list(u32, "indices");
        for (order) |i| if (i >= points) return error.BrokenFile;
        // Characters have parts of another shape. engine/body.zig checks those.
        if (p.list(u8, "model").len > 0) return;
        const materials = p.list(Material, "material").len;
        for (p.list(Part, "parts")) |x| if (@as(u64, x.first) + x.count > order.len or x.material >= materials) return error.BrokenFile;
        const faces = p.list(kit.Face, "faces").len;
        for (p.list(kit.Solid, "solids")) |x| if (@as(u64, x.first) + (x.faces & 0x7fff_ffff) > faces) return error.BrokenFile;
    }

    /// Empty when the file has no such section.
    pub fn list(p: Pack, comptime T: type, name: []const u8) []const T {
        for (p.entries()) |*e| {
            if (!std.mem.eql(u8, std.mem.sliceTo(&e.name, 0), name)) continue;
            const bytes = p.bytes[e.at..][0..e.size];
            return @as([*]const T, @ptrCast(@alignCast(bytes.ptr)))[0 .. bytes.len / @sizeOf(T)];
        }
        return &.{};
    }
};
