//! The glTF file that a .vrm file is: a description in JSON, and the numbers and pictures it speaks of.
const std = @import("std");
const vrm0 = @import("vrm0.zig");
const vrm1 = @import("vrm1.zig");
const Features = @import("people").layout.Features;
const Scan = @import("people").parts.Scan;
const Surface = @import("shaders").Surface;
const Tissue = @import("people").layout.Toon.Tissue;

pub const Description = struct {
    asset: ?struct { version: []const u8, generator: []const u8 = "" } = null,
    scenes: []const struct { nodes: []const u32 = &.{} } = &.{},
    buffers: []const struct { byteLength: usize } = &.{},
    extensionsUsed: []const []const u8 = &.{},
    extensionsRequired: []const []const u8 = &.{},
    nodes: []const Node = &.{},
    meshes: []const Mesh = &.{},
    skins: []const Skin = &.{},
    materials: []const Material = &.{},
    textures: []const struct { source: ?u32 = null } = &.{},
    images: []const Image = &.{},
    accessors: []const Accessor = &.{},
    bufferViews: []const BufferView = &.{},
    extensions: struct {
        VRM: ?vrm0.Person = null,
        VRMC_vrm: ?vrm1.Person = null,
        VRMC_springBone: vrm1.Springs = .{},
        KENGI_people: struct { people: []const Somebody = &.{} } = .{},
    } = .{},
};

pub const Node = struct {
    name: []const u8 = "",
    children: []const u32 = &.{},
    translation: [3]f32 = .{ 0, 0, 0 },
    rotation: [4]f32 = .{ 0, 0, 0, 1 },
    scale: [3]f32 = .{ 1, 1, 1 },
    matrix: ?[16]f32 = null,
    mesh: ?u32 = null,
    skin: ?u32 = null,
    extensions: struct { VRMC_node_constraint: ?vrm1.NodeConstraint = null } = .{},
};

pub const Mesh = struct { primitives: []const Primitive };
pub const Primitive = struct {
    attributes: Attributes,
    indices: ?u32 = null,
    material: ?u32 = null,
    mode: u32 = triangles,
    targets: []const Target = &.{},

    pub const triangles = 4;
};
pub const Attributes = struct {
    POSITION: u32,
    NORMAL: ?u32 = null,
    TEXCOORD_0: ?u32 = null,
    JOINTS_0: ?u32 = null,
    WEIGHTS_0: ?u32 = null,
    /// What skin is like there, and how open the place is. people/layout.zig says what each number means.
    _LOOK: ?u32 = null,
    _OPEN: ?u32 = null,
};
/// Whoever else can wear this body: the target that moves its face to theirs.
pub const Somebody = struct { node: u32, index: u32, features: Features };
pub const Target = struct { POSITION: ?u32 = null, NORMAL: ?u32 = null };
pub const Skin = struct { joints: []const u32, inverseBindMatrices: ?u32 = null };

pub const Material = struct {
    name: []const u8 = "",
    pbrMetallicRoughness: struct {
        baseColorFactor: [4]f32 = .{ 1, 1, 1, 1 },
        baseColorTexture: ?TextureUse = null,
    } = .{},
    normalTexture: ?struct { index: u32, scale: f32 = 1 } = null,
    emissiveTexture: ?TextureUse = null,
    emissiveFactor: [3]f32 = .{ 0, 0, 0 },
    alphaMode: enum { OPAQUE, MASK, BLEND } = .OPAQUE,
    alphaCutoff: f32 = 0.5,
    doubleSided: bool = false,
    extensions: struct {
        VRMC_materials_mtoon: ?vrm1.Toon = null,
        KHR_materials_unlit: ?struct {} = null,
        KENGI_tissue: ?MadeOf = null,
        KHR_materials_emissive_strength: struct { emissiveStrength: f32 = 1 } = .{},
    } = .{},
};
/// What something on a body really is. Cloth is a scanned material or a surface of the engine, in a colour as it looks on a screen.
pub const MadeOf = struct {
    tissue: Tissue,
    scan: ?Scan = null,
    surface: Surface = .plaster,
    color: [3]f32 = .{ 1, 1, 1 },
    /// Where a beard grows (red), and where age folds the skin (green).
    map: ?TextureUse = null,
    /// Where nails are (red), how deep lines fold the skin of a hand (green), and how far tendons and veins raise it (blue). It shows a left
    /// hand, and the right one lies on it mirrored, to the left of 0.
    hands: ?TextureUse = null,
};
pub const TextureUse = struct {
    index: u32,
    extensions: struct { KHR_texture_transform: TextureArea = .{} } = .{},
};
pub const TextureArea = struct { offset: [2]f32 = .{ 0, 0 }, scale: [2]f32 = .{ 1, 1 } };
pub const Image = struct { bufferView: ?u32 = null, mimeType: []const u8 = "" };

pub const BufferView = struct { buffer: u32, byteOffset: usize = 0, byteLength: usize, byteStride: ?usize = null };
pub const Accessor = struct {
    bufferView: ?u32 = null,
    byteOffset: usize = 0,
    componentType: Component,
    normalized: bool = false,
    count: usize,
    type: Kind,
    sparse: ?struct {
        count: usize,
        indices: struct { bufferView: u32, byteOffset: usize = 0, componentType: Component },
        values: struct { bufferView: u32, byteOffset: usize = 0 },
    } = null,

    pub const Kind = enum {
        SCALAR,
        VEC2,
        VEC3,
        VEC4,
        MAT2,
        MAT3,
        MAT4,

        fn width(self: Kind) usize {
            return switch (self) {
                .SCALAR => 1,
                .VEC2 => 2,
                .VEC3 => 3,
                .VEC4, .MAT2 => 4,
                .MAT3 => 9,
                .MAT4 => 16,
            };
        }

        pub fn of(comptime Item: type) Kind {
            if (@typeInfo(Item) != .array) return .SCALAR;
            return switch (@typeInfo(Item).array.len) {
                2 => .VEC2,
                3 => .VEC3,
                4 => .VEC4,
                16 => .MAT4,
                else => @compileError("glTF has no name for " ++ @typeName(Item)),
            };
        }
    };
};
pub const Component = enum(u32) {
    i8 = 5120,
    u8 = 5121,
    i16 = 5122,
    u16 = 5123,
    u32 = 5125,
    f32 = 5126,

    pub fn of(comptime Number: type) Component {
        return @field(Component, @typeName(Number));
    }
};

pub const Version = union(enum) { zero: vrm0.Person, one: vrm1.Person };

pub const header_size = 12;
pub const chunk_header_size = 8;

pub const Document = struct {
    description: Description,
    binary: []const u8,

    /// The strings in it point into `file`.
    pub fn read(arena: std.mem.Allocator, file: []const u8) !Document {
        if (file.len < header_size or !std.mem.startsWith(u8, file, "glTF")) return error.NotAVrmFile;

        var rest = file[header_size..];
        const json = try takeChunk(&rest, "JSON");
        const binary = try takeChunk(&rest, "BIN\x00");
        return .{
            .description = try std.json.parseFromSliceLeaky(Description, arena, json, .{
                .ignore_unknown_fields = true,
                .duplicate_field_behavior = .use_last,
            }),
            .binary = binary,
        };
    }

    fn takeChunk(rest: *[]const u8, name: *const [4]u8) ![]const u8 {
        if (rest.len < chunk_header_size) return error.BrokenFile;
        const size = std.mem.readInt(u32, rest.*[0..4], .little);
        if (!std.mem.eql(u8, rest.*[4..8], name) or size > rest.len - chunk_header_size) return error.BrokenFile;

        defer rest.* = rest.*[chunk_header_size + size ..];
        return rest.*[chunk_header_size..][0..size];
    }

    pub fn version(self: Document) !Version {
        const extensions = self.description.extensions;
        if (extensions.VRMC_vrm) |person| return .{ .one = person };
        if (extensions.VRM) |person| return .{ .zero = person };
        return error.NotAVrmFile;
    }

    pub fn viewBytes(self: Document, index: u32) ![]const u8 {
        const view = try at(self.description.bufferViews, index);
        if (view.buffer != 0 or view.byteOffset > self.binary.len) return error.BrokenFile;
        if (view.byteLength > self.binary.len - view.byteOffset) return error.BrokenFile;
        return self.binary[view.byteOffset..][0..view.byteLength];
    }

    /// A list of numbers, `width` of them together.
    pub fn numbers(self: Document, comptime Number: type, comptime width: usize, arena: std.mem.Allocator, index: u32) ![][width]Number {
        const accessor = try at(self.description.accessors, index);
        if (accessor.type.width() != width) return error.BrokenFile;
        // Whatever the file claims, it cannot hold more items than bytes, unless they are all zero.
        if (accessor.count > @max(self.binary.len, 1 << 20)) return error.BrokenFile;

        const out = try arena.alloc([width]Number, accessor.count);
        if (accessor.bufferView) |view| {
            const stride = (try at(self.description.bufferViews, view)).byteStride;
            const source: Source = .{
                .bytes = try self.viewBytes(view),
                .offset = accessor.byteOffset,
                .stride = stride,
                .component = accessor.componentType,
                .normalized = accessor.normalized,
            };
            try source.copy(Number, width, out);
        } else @memset(out, @splat(0));

        const sparse = accessor.sparse orelse return out;
        if (sparse.count > accessor.count) return error.BrokenFile;
        const places = try arena.alloc([1]u32, sparse.count);
        const values = try arena.alloc([width]Number, sparse.count);
        const place_source: Source = .{
            .bytes = try self.viewBytes(sparse.indices.bufferView),
            .offset = sparse.indices.byteOffset,
            .component = sparse.indices.componentType,
        };
        const value_source: Source = .{
            .bytes = try self.viewBytes(sparse.values.bufferView),
            .offset = sparse.values.byteOffset,
            .component = accessor.componentType,
            .normalized = accessor.normalized,
        };
        try place_source.copy(u32, 1, places);
        try value_source.copy(Number, width, values);

        for (places, values) |place, value| {
            if (place[0] >= out.len) return error.BrokenFile;
            out[place[0]] = value;
        }
        return out;
    }
};

const Source = struct {
    bytes: []const u8,
    offset: usize,
    stride: ?usize = null,
    component: Component,
    normalized: bool = false,

    fn copy(self: Source, comptime Number: type, comptime width: usize, out: [][width]Number) !void {
        switch (self.component) {
            inline else => |component| {
                const Stored = @field(stored, @tagName(component));
                const item_size = width * @sizeOf(Stored);
                const stride = self.stride orelse item_size;
                if (out.len == 0) return;

                const before_last = try std.math.mul(usize, stride, out.len - 1);
                const end = try std.math.add(usize, before_last, try std.math.add(usize, self.offset, item_size));
                if (end > self.bytes.len) return error.BrokenFile;

                for (out, 0..) |*item, i| {
                    const from = self.bytes[self.offset + i * stride ..][0..item_size];
                    for (item, 0..) |*number, k| {
                        const value = std.mem.bytesToValue(Stored, from[k * @sizeOf(Stored) ..][0..@sizeOf(Stored)]);
                        number.* = try convert(Number, value, self.normalized);
                    }
                }
            },
        }
    }

    const stored = struct {
        const @"i8" = i8;
        const @"u8" = u8;
        const @"i16" = i16;
        const @"u16" = u16;
        const @"u32" = u32;
        const @"f32" = f32;
    };

    /// Normalized numbers use the whole range of their type for 0 to 1.
    fn convert(comptime Number: type, value: anytype, normalized: bool) !Number {
        const Stored = @TypeOf(value);
        if (Number == f32) {
            if (Stored == f32) return value;
            const number: f32 = @floatFromInt(value);
            return if (normalized) number / @as(f32, @floatFromInt(std.math.maxInt(Stored))) else number;
        }
        if (Stored == f32) return error.BrokenFile;
        return std.math.cast(Number, value) orelse error.BrokenFile;
    }
};

/// Files may come from anywhere, so no index is trusted.
pub fn at(list: anytype, index: usize) !std.meta.Elem(@TypeOf(list)) {
    return if (index < list.len) list[index] else error.BrokenFile;
}
