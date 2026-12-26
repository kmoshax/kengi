//! A value with everything that its slices lead to, as one block of bytes. Reading copies nothing: the slices lead into the block.
const std = @import("std");
const hashOf = @import("key.zig").hashOf;
const Allocator = std.mem.Allocator;

pub const alignment: std.mem.Alignment = .@"16";
const Bytes = []align(alignment.toByteUnits()) u8;

const Head = extern struct {
    size: u64,
    /// Of everything after the head.
    hash: u64,
};

/// The value stands right after the head. Where a slice has its pointer in memory, it has its place in the block here.
pub fn write(comptime Thing: type, gpa: Allocator, thing: *const Thing) !Bytes {
    var writer: Writer = .{ .gpa = gpa };
    errdefer writer.bytes.deinit(gpa);
    try writer.bytes.appendNTimes(gpa, 0, @sizeOf(Head));
    _ = try writer.add(Thing, thing[0..1]);

    const bytes = try writer.bytes.toOwnedSlice(gpa);
    std.mem.bytesAsValue(Head, bytes[0..@sizeOf(Head)]).* = headOf(bytes);
    return bytes;
}

/// Nothing when it is not whole.
pub fn read(comptime Thing: type, bytes: Bytes) ?Thing {
    if (bytes.len < @sizeOf(Head)) return null;
    const head = std.mem.bytesToValue(Head, bytes[0..@sizeOf(Head)]);
    if (!std.meta.eql(head, headOf(bytes))) return null;

    const thing: *Thing = @ptrCast(@alignCast(bytes[@sizeOf(Head)..][0..@sizeOf(Thing)]));
    eachSlice(Thing, thing, Reader{ .bytes = bytes }) catch |mistake| switch (mistake) {};
    return thing.*;
}

fn headOf(bytes: []const u8) Head {
    return .{ .size = bytes.len, .hash = hashOf(0, bytes[@sizeOf(Head)..]) };
}

/// How a slice lies in memory.
const Lying = extern struct { start: usize, len: usize };

const Writer = struct {
    gpa: Allocator,
    bytes: std.array_list.Aligned(u8, alignment) = .empty,

    /// The place of the first one.
    fn add(self: *Writer, comptime Item: type, items: []const Item) Allocator.Error!usize {
        const start = std.mem.alignForward(usize, self.bytes.items.len, @alignOf(Item));
        try self.bytes.appendNTimes(self.gpa, 0, start - self.bytes.items.len);
        try self.bytes.appendSlice(self.gpa, std.mem.sliceAsBytes(items));

        const behind: Behind = .{ .writer = self, .original = @intFromPtr(items.ptr), .copy = start };
        for (items) |*item| try eachSlice(Item, item, behind);
        return start;
    }

    /// Adds what the slices of the original lead to, and tells it to the copy.
    const Behind = struct {
        writer: *Writer,
        original: usize,
        copy: usize,

        const Error = Allocator.Error;

        fn found(self: Behind, comptime Item: type, slice: *const []const Item) Error!void {
            const place = self.copy + @intFromPtr(slice) - self.original;
            const lying: Lying = .{ .start = try self.writer.add(Item, slice.*), .len = slice.len };
            @memcpy(self.writer.bytes.items[place..][0..@sizeOf(Lying)], std.mem.asBytes(&lying));
        }
    };
};

const Reader = struct {
    bytes: Bytes,

    const Error = error{};

    fn found(self: Reader, comptime Item: type, slice: *[]const Item) Error!void {
        const lying: *const Lying = @ptrCast(slice);
        const items: []Item = @alignCast(std.mem.bytesAsSlice(Item, self.bytes[lying.start..][0 .. lying.len * @sizeOf(Item)]));
        slice.* = items;
        for (items) |*item| try eachSlice(Item, item, self);
    }
};

/// Shows `visitor` every slice in a value, but not those behind them.
fn eachSlice(comptime Value: type, value: anytype, visitor: anytype) @TypeOf(visitor).Error!void {
    if (comptime !hasSlices(Value)) return;
    switch (@typeInfo(Value)) {
        .pointer => |known| try visitor.found(known.child, value),
        .optional => |known| if (value.*) |*inside| try eachSlice(known.child, inside, visitor),
        .array => |known| for (value) |*one| try eachSlice(known.child, one, visitor),
        .@"struct" => |known| inline for (known.field_names, known.field_types) |name, Field| {
            try eachSlice(Field, &@field(value, name), visitor);
        },
        .@"union" => switch (value.*) {
            inline else => |*inside| try eachSlice(@TypeOf(inside.*), inside, visitor),
        },
        else => comptime unreachable,
    }
}

fn hasSlices(comptime Value: type) bool {
    return switch (@typeInfo(Value)) {
        .pointer => |known| if (Value == []const known.child) true else @compileError("only a slice of constants can be kept, and not " ++ @typeName(Value)),
        .optional => |known| hasSlices(known.child),
        .array => |known| hasSlices(known.child),
        inline .@"struct", .@"union" => |known| for (known.field_types) |Field| {
            if (hasSlices(Field)) break true;
        } else false,
        else => false,
    };
}
