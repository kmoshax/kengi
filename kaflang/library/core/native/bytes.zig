//! Numbers as they stand in a file: one after another, each with its smallest byte first.
const std = @import("std");
const process = @import("process.zig");
const List = @import("list.zig").List;
const crash = @import("crash.zig").crash;

/// What can be done with one number.
pub fn Numeral(comptime Number: type) type {
    return struct {
        pub fn bytes(number: Number) List(u8) {
            return .of(&toBytes(number));
        }
    };
}

/// Copies nothing when they stand like that in memory already.
pub fn of(comptime Number: type, numbers: []const Number) List(u8) {
    if (comptime isAsInMemory(Number)) return .part(@ptrCast(numbers));

    const size = @sizeOf(Bytes(Number));
    const all = process.space(u8, numbers.len * size);
    for (numbers, 0..) |number, i| all[i * size ..][0..size].* = toBytes(number);
    return .{ .items = all, .capacity = all.len };
}

pub fn one(comptime Number: type, bytes: []const u8, at: i64) Number {
    return fromBytes(Number, some(Number, bytes, at, 1)[0..@sizeOf(Bytes(Number))].*);
}

pub fn several(comptime Number: type, bytes: []const u8, at: i64, count: i64) List(Number) {
    const from = some(Number, bytes, at, count);
    const numbers = process.space(Number, @intCast(count));
    if (comptime isAsInMemory(Number)) {
        @memcpy(@as([]u8, @ptrCast(numbers)), from);
    } else {
        const size = @sizeOf(Bytes(Number));
        for (numbers, 0..) |*number, i| number.* = fromBytes(Number, from[i * size ..][0..size].*);
    }
    return .{ .items = numbers, .capacity = numbers.len };
}

fn some(comptime Number: type, bytes: []const u8, at: i64, count: i64) []const u8 {
    if (count < 0) crash("less than no numbers were asked for");
    const size = std.math.mul(usize, @intCast(count), @sizeOf(Bytes(Number))) catch std.math.maxInt(usize);
    const is_inside = at >= 0 and at <= bytes.len and size <= bytes.len - @as(usize, @intCast(at));
    if (!is_inside) crash("the bytes end before the number that was asked for");
    return bytes[@intCast(at)..][0..size];
}

/// Three numbers side by side stand in memory like four.
fn isAsInMemory(comptime Number: type) bool {
    return @sizeOf(Number) == @sizeOf(Bytes(Number)) and @import("builtin").cpu.arch.endian() == .little;
}

fn Bytes(comptime Number: type) type {
    return [@divExact(@bitSizeOf(Number), 8)]u8;
}

fn toBytes(number: anytype) Bytes(@TypeOf(number)) {
    const parts = partsOf(@TypeOf(number));
    var all: Bytes(@TypeOf(number)) = undefined;
    const size = @divExact(all.len, parts.count);
    inline for (0..parts.count) |i| {
        const part: parts.Part = if (parts.is_vector) number[i] else number;
        std.mem.writeInt(parts.Whole, all[i * size ..][0..size], @bitCast(part), .little);
    }
    return all;
}

fn fromBytes(comptime Number: type, bytes: Bytes(Number)) Number {
    const parts = partsOf(Number);
    const size = @divExact(bytes.len, parts.count);
    var number: Number = undefined;
    inline for (0..parts.count) |i| {
        const part: parts.Part = @bitCast(std.mem.readInt(parts.Whole, bytes[i * size ..][0..size], .little));
        if (parts.is_vector) number[i] = part else number = part;
    }
    return number;
}

fn partsOf(comptime Number: type) type {
    const info = @typeInfo(Number);
    return struct {
        const is_vector = info == .vector;
        const count = if (is_vector) info.vector.len else 1;
        const Part = if (is_vector) info.vector.child else Number;
        const Whole = @Int(.unsigned, @bitSizeOf(Part));
    };
}
