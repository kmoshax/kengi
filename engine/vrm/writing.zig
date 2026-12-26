//! Writes a .vrm file in one piece, with the same structs with which it is read.
const std = @import("std");
const gltf = @import("gltf.zig");
const Allocator = std.mem.Allocator;
const Accessor = gltf.Accessor;
const Component = gltf.Component;
const Stringify = std.json.Stringify;

/// Collects numbers and pictures. Each gets a number under which the description knows it. All that it makes stays in `arena`.
pub const Writing = struct {
    arena: Allocator,
    binary: std.ArrayList(u8) = .empty,
    views: std.ArrayList(gltf.BufferView) = .empty,
    accessors: std.ArrayList(Accessor) = .empty,

    /// Items that are numbers, or arrays of them.
    pub fn list(self: *Writing, items: anytype) !u32 {
        return self.add(items, false);
    }

    /// The same, but the whole range of their type stands for 0 to 1.
    pub fn shares(self: *Writing, items: anytype) !u32 {
        return self.add(items, true);
    }

    fn add(self: *Writing, items: anytype, are_shares: bool) !u32 {
        const Item = std.meta.Elem(@TypeOf(items));
        return self.describe(.{
            .bufferView = try self.view(std.mem.sliceAsBytes(items)),
            .componentType = .of(NumberIn(Item)),
            .normalized = are_shares,
            .count = items.len,
            .type = .of(Item),
        });
    }

    /// Moves for `count` points, of which most stay where they are. `steps` has one for each of `places`, which ascend. The largest number
    /// of its type is one metre (KHR_mesh_quantization). Nothing when all of them stay.
    pub fn moves(self: *Writing, count: usize, places: []const u32, steps: anytype) !?u32 {
        const Item = std.meta.Elem(@TypeOf(steps));
        if (places.len == 0) return null;
        const indices, const index_type: Component = if (places[places.len - 1] <= std.math.maxInt(u16))
            .{ try self.view(std.mem.sliceAsBytes(try self.narrow(places))), .u16 }
        else
            .{ try self.view(std.mem.sliceAsBytes(places)), .u32 };

        return try self.describe(.{
            .componentType = .of(NumberIn(Item)),
            .normalized = true,
            .count = count,
            .type = .of(Item),
            .sparse = .{
                .count = places.len,
                .indices = .{ .bufferView = indices, .componentType = index_type },
                .values = .{ .bufferView = try self.view(std.mem.sliceAsBytes(steps)) },
            },
        });
    }

    fn narrow(self: *Writing, places: []const u32) ![]const u16 {
        const narrowed = try self.arena.alloc(u16, places.len);
        for (narrowed, places) |*to, place| to.* = @intCast(place);
        return narrowed;
    }

    pub fn picture(self: *Writing, png: []const u8) !gltf.Image {
        return .{ .bufferView = try self.view(png), .mimeType = "image/png" };
    }

    fn describe(self: *Writing, accessor: Accessor) !u32 {
        try self.accessors.append(self.arena, accessor);
        return @intCast(self.accessors.items.len - 1);
    }

    fn view(self: *Writing, bytes: []const u8) !u32 {
        try self.views.append(self.arena, .{ .buffer = 0, .byteOffset = self.binary.items.len, .byteLength = bytes.len });
        try self.binary.appendSlice(self.arena, bytes);
        try pad(self.arena, &self.binary, 0);
        return @intCast(self.views.items.len - 1);
    }

    /// The whole file. What `description` says about lists comes from here.
    pub fn done(self: *Writing, description: gltf.Description) ![]const u8 {
        var all = description;
        all.asset = .{ .version = "2.0", .generator = "kengi" };
        all.buffers = &.{.{ .byteLength = self.binary.items.len }};
        all.bufferViews = self.views.items;
        all.accessors = self.accessors.items;

        var text: std.Io.Writer.Allocating = .init(self.arena);
        var json: Stringify = .{ .writer = &text.writer };
        try write(&json, all);
        var described = text.toArrayList();
        try pad(self.arena, &described, ' ');

        const size = gltf.header_size + 2 * gltf.chunk_header_size + described.items.len + self.binary.items.len;
        var file: std.Io.Writer.Allocating = try .initCapacity(self.arena, size);
        try file.writer.writeAll("glTF");
        try file.writer.writeInt(u32, 2, .little);
        try file.writer.writeInt(u32, @intCast(size), .little);
        for ([_][]const u8{ "JSON", "BIN\x00" }, [_][]const u8{ described.items, self.binary.items }) |name, chunk| {
            try file.writer.writeInt(u32, @intCast(chunk.len), .little);
            try file.writer.writeAll(name);
            try file.writer.writeAll(chunk);
        }
        return file.written();
    }
};

/// Everything in the file begins at a multiple of four bytes.
fn pad(arena: Allocator, bytes: *std.ArrayList(u8), filling: u8) !void {
    try bytes.appendNTimes(arena, filling, std.mem.alignForward(usize, bytes.items.len, 4) - bytes.items.len);
}

fn NumberIn(comptime Item: type) type {
    return if (@typeInfo(Item) == .array) std.meta.Child(Item) else Item;
}

/// Leaves out what is as whoever reads it expects.
fn write(json: *Stringify, value: anytype) Stringify.Error!void {
    const Value = @TypeOf(value);
    if (Value == Component) return json.write(@backingInt(value));
    switch (@typeInfo(Value)) {
        .@"struct" => |known| {
            try json.beginObject();
            if (comptime isMap(Value)) {
                for (value.map.keys(), value.map.values()) |name, item| {
                    try json.objectField(name);
                    try write(json, item);
                }
            } else inline for (known.field_names, known.field_types, known.field_attrs) |name, Field, attributes| {
                const field = @field(value, name);
                if (!isUsual(field, attributes.defaultValue(Field))) {
                    try json.objectField(name);
                    try write(json, field);
                }
            }
            try json.endObject();
        },
        .optional => if (value) |known| try write(json, known) else try json.write(null),
        .pointer => |known| if (known.size == .slice and known.child != u8) {
            try json.beginArray();
            for (value) |item| try write(json, item);
            try json.endArray();
        } else try json.write(value),
        else => try json.write(value),
    }
}

/// A `std.json.ArrayHashMap`, whose names are only known in the file.
fn isMap(comptime Struct: type) bool {
    return @hasDecl(Struct, "jsonStringify") and @hasField(Struct, "map");
}

fn isUsual(value: anytype, usual: ?@TypeOf(value)) bool {
    const known = usual orelse return false;
    switch (@typeInfo(@TypeOf(value))) {
        .@"struct" => |parts| {
            if (comptime isMap(@TypeOf(value))) return value.map.count() == 0;
            inline for (parts.field_names) |name| if (!isUsual(@field(value, name), @field(known, name))) return false;
            return true;
        },
        .optional => {
            if (value == null or known == null) return value == null and known == null;
            return isUsual(value.?, known.?);
        },
        .pointer => |pointer| {
            if (value.len != known.len) return false;
            if (pointer.child == u8) return std.mem.eql(u8, value, known);
            return value.len == 0;
        },
        else => return std.meta.eql(value, known),
    }
}
