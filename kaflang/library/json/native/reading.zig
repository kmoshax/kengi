//! JSON as values. The type that is wanted leads through the text, and says what has to stand there.
const std = @import("std");
const core = @import("core");
const Text = core.Text;
const Token = std.json.Token;
const Scanner = std.json.Scanner;

pub fn read(comptime Value: type, text: Text) core.Result(Value, Text) {
    var arena: std.heap.ArenaAllocator = .init(core.lasting);
    defer arena.deinit();
    var reading: Reading = .{ .arena = arena.allocator(), .text = text.slice(), .marks = .initCompleteInput(arena.allocator(), text.slice()) };

    const value = reading.all(Value) catch |why| {
        if (why == error.OutOfMemory) @panic("there is no memory left");
        return .{ .bad = reading.sentence() };
    };
    return .{ .good = value };
}

/// `Unfit` has its words in `why` already.
const Error = error{ Unfit, OutOfMemory };

/// More would not fit into the memory of whoever reads.
const deepest = 100;

/// The way to where we are: `guns[2].weight`
const Step = union(enum) { name: []const u8, index: usize };

const Reading = struct {
    /// Only for the time of reading.
    arena: std.mem.Allocator,
    text: []const u8,
    marks: Scanner,
    way: std.ArrayList(Step) = .empty,
    /// Where the last mark began.
    from: usize = 0,
    why: []const u8 = "",

    fn all(self: *Reading, comptime Value: type) Error!Value {
        var value = try self.one(Value, try self.next());
        errdefer core.drop(&value);
        // Only the end can follow. Everything else is no JSON.
        _ = try self.next();
        return value;
    }

    fn one(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        if (self.marks.stackHeight() > deepest) return self.unfit("it is nested deeper than {d}", .{deepest});
        if (Value == Text) return if (lettersOf(mark)) |letters| Text.of(letters) else self.wanted("a text", mark);
        if (Value == u21) return self.letter(mark);

        switch (@typeInfo(Value)) {
            .bool => return if (mark == .true) true else if (mark == .false) false else self.wanted("true or false", mark),
            .int => return self.whole(Value, mark),
            .float => return self.decimal(Value, mark),
            .optional => |info| return if (mark == .null) null else try self.one(info.child, mark),
            .vector => |vector| {
                const parts = try self.exactly([vector.len]vector.child, mark);
                return parts;
            },
            .array => return self.exactly(Value, mark),
            .@"enum" => return self.nameOfCase(Value, mark),
            .@"union" => return self.case(Value, mark),
            .@"struct" => |info| {
                if (@hasDecl(Value, "is_raw_json")) return self.raw(Value, mark);
                if (@hasDecl(Value, "is_list")) return self.list(Value, mark);
                if (@hasDecl(Value, "is_map")) return self.map(Value, mark);
                if (@hasDecl(Value, "is_each_case")) return self.eachCase(Value, mark);
                return if (info.is_tuple) self.tuple(Value, mark) else self.fields(Value, mark);
            },
            else => comptime unreachable,
        }
    }

    fn letter(self: *Reading, mark: Token) Error!u21 {
        const letters = lettersOf(mark) orelse return self.wanted("one letter", mark);
        const size = if (letters.len > 0) std.unicode.utf8ByteSequenceLength(letters[0]) catch unreachable else 0;
        if (size == 0 or size != letters.len) return self.wanted("one letter", mark);
        return std.unicode.utf8Decode(letters) catch unreachable;
    }

    /// `3.0` and `3e2` are whole too.
    fn whole(self: *Reading, comptime Number: type, mark: Token) Error!Number {
        const digits = digitsOf(mark) orelse return self.wanted("a whole number", mark);
        return std.fmt.parseInt(Number, digits, 10) catch |why| {
            const is_too_large = why == error.Overflow;
            const value = std.fmt.parseFloat(f64, digits) catch unreachable;
            if (!is_too_large and @floor(value) != value) return self.wanted("a whole number", mark);
            const has_exact_place = !is_too_large and @abs(value) < 1 << 53;
            const found: i64 = if (has_exact_place) @intFromFloat(value) else return self.tooLarge(Number, digits);
            return std.math.cast(Number, found) orelse self.tooLarge(Number, digits);
        };
    }

    fn tooLarge(self: *Reading, comptime Number: type, digits: []const u8) Error {
        return self.unfit("{s} does not fit into {s}", .{ digits, nameOf(Number) });
    }

    fn decimal(self: *Reading, comptime Number: type, mark: Token) Error!Number {
        const digits = digitsOf(mark) orelse return self.wanted("a number", mark);
        const value = std.fmt.parseFloat(Number, digits) catch unreachable;
        return if (std.math.isFinite(value)) core.orNothing(value) else self.tooLarge(Number, digits);
    }

    /// Everything until this value ends, as it was written.
    fn raw(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        const from = self.from;
        const depth = self.marks.stackHeight();
        if (mark == .object_begin or mark == .array_begin) {
            while (self.marks.stackHeight() >= depth) _ = try self.next();
        }
        return .{ .json = Text.of(self.text[from..self.marks.cursor]) };
    }

    fn list(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        if (mark != .array_begin) return self.wanted("a list", mark);
        var found: Value = .{};
        errdefer core.drop(&found);
        while (true) {
            const start = try self.next();
            if (start == .array_end) return found;
            try self.goInto(.{ .index = found.items.len });
            found.append(try self.one(Value.Inside, start));
            self.goBack();
        }
    }

    fn map(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        if (mark != .object_begin) return self.wanted("an object", mark);
        const Key, const Held = @typeInfo(Value.Inside).@"struct".field_types[0..2].*;
        var found: Value = .{};
        errdefer core.drop(&found);
        while (try self.name()) |written| {
            const key = try self.keyOf(Key, written);
            try self.goInto(.{ .name = written });
            if (found.get(key) != null) return self.unfit("it is there twice", .{});
            found.set(key, try self.one(Held, try self.next()));
            self.goBack();
        }
        return found;
    }

    /// By the names of the cases, so they may change their order. What is missing has to be something that may be.
    fn eachCase(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        if (mark != .object_begin) return self.wanted("an object", mark);
        const start = self.from;
        const Held = @typeInfo(@FieldType(Value, "values")).array.child;
        var made: Value = nothingYet(Value);
        errdefer core.drop(&made);
        var is_there: [made.values.len]bool = @splat(false);

        while (try self.name()) |written| {
            const known = std.meta.stringToEnum(Value.Case, written) orelse {
                try self.skip();
                continue;
            };
            const place = core.placeOf(known);
            try self.goInto(.{ .name = @tagName(known) });
            if (is_there[place]) return self.unfit("it is there twice", .{});
            made.values[place] = try self.one(Held, try self.next());
            is_there[place] = true;
            self.goBack();
        }

        if (@typeInfo(Held) == .optional) return made;
        for (is_there, Value.cases()) |is_written, known| if (!is_written) {
            self.from = start;
            return self.unfit("there is no {s}", .{@tagName(known)});
        };
        return made;
    }

    /// Whatever it is, in a file it is a text.
    fn keyOf(self: *Reading, comptime Key: type, written: []const u8) Error!Key {
        if (Key == Text) return .part(written);
        const mark: Token = .{ .string = written };
        if (Key == u21 or @typeInfo(Key) == .@"enum") return self.one(Key, mark);
        return std.fmt.parseInt(Key, written, 10) catch |why| if (why == error.Overflow) self.tooLarge(Key, written) else self.wanted("a whole number", mark);
    }

    /// As many as the type says, one after another.
    fn exactly(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        const count = @typeInfo(Value).array.len;
        const what = comptime std.fmt.comptimePrint("a list of {d}", .{count});
        if (mark != .array_begin) return self.wanted(what, mark);

        var made: Value = nothingYet(Value);
        errdefer core.drop(&made);
        for (&made, 0..) |*place, i| try self.item(place, i, what);
        try self.endOfItems(what);
        return made;
    }

    fn tuple(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        const names = @typeInfo(Value).@"struct".field_names;
        const what = comptime std.fmt.comptimePrint("a list of {d}", .{names.len});
        if (mark != .array_begin) return self.wanted(what, mark);

        var made: Value = nothingYet(Value);
        errdefer core.drop(&made);
        inline for (names, 0..) |field, i| try self.item(&@field(made, field), i, what);
        try self.endOfItems(what);
        return made;
    }

    fn item(self: *Reading, place: anytype, index: usize, what: []const u8) Error!void {
        const mark = try self.next();
        if (mark == .array_end) return self.unfit("wanted {s}, found {d}", .{ what, index });
        try self.goInto(.{ .index = index });
        place.* = try self.one(@TypeOf(place.*), mark);
        self.goBack();
    }

    fn endOfItems(self: *Reading, what: []const u8) Error!void {
        if (try self.next() != .array_end) return self.unfit("wanted {s}, found more", .{what});
    }

    fn fields(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        if (mark != .object_begin) return self.wanted("an object", mark);
        const start = self.from;
        const names = @typeInfo(Value).@"struct".field_names;
        var made: Value = nothingYet(Value);
        errdefer core.drop(&made);
        var is_there: [names.len]bool = @splat(false);

        while (try self.name()) |key| {
            inline for (names, 0..) |known, i| {
                if (std.mem.eql(u8, known, key)) {
                    try self.goInto(.{ .name = known });
                    if (is_there[i]) return self.unfit("it is there twice", .{});
                    const place = &@field(made, known);
                    place.* = core.asField(@TypeOf(place.*), try self.one(core.Reached(@TypeOf(place.*)), try self.next()));
                    is_there[i] = true;
                    self.goBack();
                    break;
                }
            } else try self.skip();
        }

        inline for (names, is_there) |known, is_known| if (!is_known) {
            const place = &@field(made, known);
            if (@hasDecl(Value.kaf_usual, known)) {
                place.* = core.asField(@TypeOf(place.*), @field(Value.kaf_usual, known)());
            } else if (@typeInfo(core.Reached(@TypeOf(place.*))) != .optional) {
                self.from = start;
                return self.unfit("there is no {s}", .{known});
            }
        };
        return made;
    }

    fn nameOfCase(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        const written = lettersOf(mark) orelse return self.wanted(comptime choices(Value), mark);
        return std.meta.stringToEnum(Value, written) orelse self.wanted(comptime choices(Value), mark);
    }

    /// `"nothing"`, or `{"round": {"radius": 2}}`
    fn case(self: *Reading, comptime Value: type, mark: Token) Error!Value {
        const what = comptime choices(Value);
        const is_object = mark == .object_begin;
        const written = if (is_object) try self.name() orelse return self.unfit("wanted {s}, found nothing", .{what}) else lettersOf(mark) orelse return self.wanted(what, mark);
        const info = @typeInfo(Value).@"union";
        inline for (info.field_names, info.field_types) |known, Carried| if (std.mem.eql(u8, known, written)) {
            if (Carried == void) {
                if (is_object) return self.unfit("{s} carries nothing, so it is only its name", .{known});
                return @unionInit(Value, known, {});
            }
            if (!is_object) return self.unfit("{s} carries something, so it is an object", .{known});

            try self.goInto(.{ .name = known });
            var carried = try self.fields(Carried, try self.next());
            errdefer core.drop(&carried);
            self.goBack();
            if (try self.name() != null) return self.unfit("only one case can stand here", .{});
            return @unionInit(Value, known, carried);
        };
        return self.unfit("wanted {s}, found {s}", .{ what, written });
    }

    /// The name before the next value of an object, or nothing at its end.
    fn name(self: *Reading) Error!?[]const u8 {
        return lettersOf(try self.next());
    }

    fn next(self: *Reading) Error!Token {
        self.from = self.startOfNext();
        return self.marks.nextAlloc(self.arena, .alloc_if_needed) catch |why| self.broken(why);
    }

    fn skip(self: *Reading) Error!void {
        self.from = self.startOfNext();
        self.marks.skipValue() catch |why| return self.broken(why);
    }

    fn startOfNext(self: *const Reading) usize {
        return std.mem.indexOfNonePos(u8, self.text, self.marks.cursor, " \t\r\n,:") orelse self.text.len;
    }

    fn broken(self: *Reading, why: anyerror) Error {
        if (why == error.OutOfMemory) return error.OutOfMemory;
        self.from = @min(self.marks.cursor, self.text.len);
        return self.unfit("{s}", .{if (why == error.UnexpectedEndOfInput) "it ends too early" else "this is no JSON"});
    }

    fn wanted(self: *Reading, what: []const u8, mark: Token) Error {
        const found = switch (mark) {
            .object_begin => "an object",
            .array_begin => "a list",
            .true => "true",
            .false => "false",
            .null => "null",
            .number, .allocated_number => digitsOf(mark).?,
            .string, .allocated_string => return self.unfit("wanted {s}, found \"{s}\"", .{ what, lettersOf(mark).? }),
            else => "the end",
        };
        return self.unfit("wanted {s}, found {s}", .{ what, found });
    }

    fn unfit(self: *Reading, comptime why: []const u8, parts: anytype) Error {
        self.why = try std.fmt.allocPrint(self.arena, why, parts);
        return error.Unfit;
    }

    fn goInto(self: *Reading, step: Step) Error!void {
        try self.way.append(self.arena, step);
    }

    fn goBack(self: *Reading) void {
        _ = self.way.pop();
    }

    /// `12:7: guns[2].weight: wanted a number, found "heavy"`
    fn sentence(self: *Reading) Text {
        var said: std.Io.Writer.Allocating = .init(self.arena);
        self.say(&said.writer) catch @panic("there is no memory left");
        return Text.of(said.written());
    }

    fn say(self: *Reading, out: *std.Io.Writer) !void {
        const before = self.text[0..self.from];
        const line = std.mem.countScalar(u8, before, '\n') + 1;
        const start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |end| end + 1 else 0;
        try out.print("{d}:{d}: ", .{ line, before.len - start + 1 });
        for (self.way.items, 0..) |step, i| switch (step) {
            .name => |written| try out.print("{s}{s}", .{ if (i > 0) "." else "", written }),
            .index => |index| try out.print("[{d}]", .{index}),
        };
        if (self.way.items.len > 0) try out.writeAll(": ");
        try out.writeAll(self.why);
    }
};

/// Zeros own nothing, so it can be dropped before all of it is there.
fn nothingYet(comptime Value: type) Value {
    var made: Value = undefined;
    @memset(std.mem.asBytes(&made), 0);
    return made;
}

fn lettersOf(mark: Token) ?[]const u8 {
    return switch (mark) {
        inline .string, .allocated_string => |letters| letters,
        else => null,
    };
}

fn digitsOf(mark: Token) ?[]const u8 {
    return switch (mark) {
        inline .number, .allocated_number => |digits| digits,
        else => null,
    };
}

/// `left, right or nothing`
fn choices(comptime Value: type) []const u8 {
    const names = std.meta.fieldNames(Value);
    var said: []const u8 = names[0];
    for (names[1..], 2..) |one, i| said = said ++ (if (i == names.len) " or " else ", ") ++ one;
    return said;
}

/// As it is called in kaflang.
fn nameOf(comptime Number: type) []const u8 {
    return switch (Number) {
        i64 => "int",
        f64 => "float",
        else => @typeName(Number),
    };
}
