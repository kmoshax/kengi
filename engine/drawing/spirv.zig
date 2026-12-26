//! A file of shaders holds every way in which a thing is drawn, and the driver reads all that it is given for each single pipeline. So it is
//! given only what that one runs.
const std = @import("std");

/// A code of SPIR-V begins with these numbers.
const Header = extern struct {
    magic: u32,
    version: u32,
    maker: u32,
    id_count: u32,
    reserved: u32,

    const right_magic = 0x07230203;
};
const header_size = @sizeOf(Header) / @sizeOf(u32);

fn wordsOf(file: []align(4) const u8) error{NoShaders}![]const u32 {
    if (file.len < @sizeOf(Header) or file.len % @sizeOf(u32) != 0) return error.NoShaders;
    const code: []const u32 = @ptrCast(file);
    return if (code[0] == Header.right_magic) code else error.NoShaders;
}

/// Only what matters here.
const Operation = enum(u16) {
    name = 5,
    member_name = 6,
    entry = 15,
    execution_mode = 16,
    first_type = 19,
    last_type = 39,
    function = 54,
    function_end = 56,
    call = 57,
    decorate = 71,
    member_decorate = 72,
    label = 248,
    execution_mode_id = 331,
    decorate_id = 332,
    decorate_string = 5632,
    member_decorate_string = 5633,
    _,

    fn isType(self: Operation) bool {
        const number = @backingInt(self);
        return number >= @backingInt(Operation.first_type) and number <= @backingInt(Operation.last_type);
    }
};

const Instruction = struct {
    operation: Operation,
    /// The first one says what it is and how long.
    words: []const u32,
};

const Reader = struct {
    rest: []const u32,

    fn next(self: *Reader) error{NoShaders}!?Instruction {
        if (self.rest.len == 0) return null;
        const size = self.rest[0] >> 16;
        if (size == 0 or size > self.rest.len) return error.NoShaders;
        defer self.rest = self.rest[size..];
        return .{ .operation = @fromBackingInt(@as(u16, @truncate(self.rest[0]))), .words = self.rest[0..size] };
    }
};

const Function = struct { words: []const u32, is_wanted: bool = false };

/// How many constants can be set while a pipeline is made.
pub const most_constants = 32;

/// Which of these constants any shader in the file may read, by their numbers. A number that only looks like one of them counts too.
pub fn constantsIn(file: []align(4) const u8) error{NoShaders}!std.StaticBitSet(most_constants) {
    const code = try wordsOf(file);
    const number_of_constant = 1;
    var ids: [most_constants]?u32 = @splat(null);
    var found: std.StaticBitSet(most_constants) = .empty;
    var is_within = false;
    var reader: Reader = .{ .rest = code[header_size..] };
    while (try reader.next()) |instruction| {
        const words = instruction.words;
        if (instruction.operation == .function) is_within = true;
        if (is_within) {
            for (ids, 0..) |id, number| if (id != null and std.mem.findScalar(u32, words[1..], id.?) != null) found.set(number);
        } else if (instruction.operation == .decorate and words[2] == number_of_constant) {
            if (words[3] < most_constants) ids[words[3]] = words[1];
        }
    }
    return found;
}

/// What these entries call, and what lies outside of all functions. The caller frees it.
pub fn only(gpa: std.mem.Allocator, file: []align(4) const u8, entries: []const []const u8) error{ OutOfMemory, NoShaders }![]const u32 {
    const code = try wordsOf(file);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const header: *const Header = @ptrCast(code[0..header_size]);
    var cutter: Cutter = .{
        .arena = arena.allocator(),
        .is_type = try .initEmpty(arena.allocator(), header.id_count),
        .is_gone = try .initEmpty(arena.allocator(), header.id_count),
    };
    try cutter.sort(code[header_size..], entries);
    try cutter.dropUnwanted();

    var left: std.ArrayList(u32) = try .initCapacity(gpa, code.len);
    errdefer left.deinit(gpa);
    left.appendSliceAssumeCapacity(code[0..header_size]);
    for (cutter.outside.items) |instruction| if (!cutter.isAboutNothing(instruction)) left.appendSliceAssumeCapacity(instruction.words);
    for (cutter.functions.values()) |function| if (function.is_wanted) left.appendSliceAssumeCapacity(function.words);
    return left.toOwnedSlice(gpa);
}

const Cutter = struct {
    arena: std.mem.Allocator,
    /// By their ids, in the order of the file.
    functions: std.AutoArrayHashMapUnmanaged(u32, Function) = .empty,
    outside: std.ArrayList(Instruction) = .empty,
    is_type: std.DynamicBitSetUnmanaged,
    is_gone: std.DynamicBitSetUnmanaged,

    fn sort(self: *Cutter, code: []const u32, entries: []const []const u8) !void {
        var reader: Reader = .{ .rest = code };
        while (true) {
            const before = reader.rest;
            const instruction = try reader.next() orelse break;
            if (instruction.operation != .function) {
                if (instruction.operation.isType()) self.is_type.set(instruction.words[1]);
                try self.outside.append(self.arena, instruction);
                continue;
            }
            while ((try reader.next() orelse return error.NoShaders).operation != .function_end) {}
            try self.functions.put(self.arena, instruction.words[2], .{ .words = before[0 .. before.len - reader.rest.len] });
        }

        for (self.outside.items) |instruction| {
            if (instruction.operation != .entry) continue;
            const name = std.mem.sliceTo(std.mem.sliceAsBytes(instruction.words[3..]), 0);
            for (entries) |entry| if (std.mem.eql(u8, name, entry)) try self.want(instruction.words[2]);
        }
    }

    fn want(self: *Cutter, id: u32) error{NoShaders}!void {
        const function = self.functions.getPtr(id) orelse return error.NoShaders;
        if (function.is_wanted) return;
        function.is_wanted = true;
        var reader: Reader = .{ .rest = function.words };
        while (try reader.next()) |instruction| if (instruction.operation == .call) try self.want(instruction.words[3]);
    }

    fn dropUnwanted(self: *Cutter) !void {
        for (self.functions.values()) |function| {
            if (function.is_wanted) continue;
            var reader: Reader = .{ .rest = function.words };
            while (try reader.next()) |instruction| if (self.resultOf(instruction)) |id| self.is_gone.set(id);
        }
    }

    /// Within a function, whatever has a result names its type first. Nothing else begins with a type, and only a label has no type.
    fn resultOf(self: *const Cutter, instruction: Instruction) ?u32 {
        const words = instruction.words;
        if (instruction.operation == .label) return words[1];
        return if (words.len > 2 and words[1] < self.is_type.bit_length and self.is_type.isSet(words[1])) words[2] else null;
    }

    /// Whether it only tells something about what is gone.
    fn isAboutNothing(self: *const Cutter, instruction: Instruction) bool {
        const place: usize = switch (instruction.operation) {
            .entry => 2,
            .name, .member_name, .execution_mode, .execution_mode_id => 1,
            .decorate, .member_decorate, .decorate_id, .decorate_string, .member_decorate_string => 1,
            else => return false,
        };
        return self.is_gone.isSet(instruction.words[place]);
    }
};
