//! What a value can be. Two types are the same when they are the same pointer.
const std = @import("std");
const program = @import("program.zig");
const Number = @import("number.zig").Number;
const TypeName = @import("type_name.zig").TypeName;

pub const Type = struct {
    is: Is,
    /// As a programmer would write it.
    name: []const u8,

    pub const Is = union(enum) {
        /// What a function gives that gives nothing.
        nothing,
        /// It never gets that far: `return`, `fail`, `crash()`.
        never,
        /// `null`, before it is known what is missing.
        null,
        boolean,
        letter,
        text,
        number: Number,
        range: *const Type,
        list: *const Type,
        array: Array,
        map: struct { from: *const Type, to: *const Type },
        tuple: []const Part,
        maybe: *const Type,
        fails: Fails,
        structure: *program.Struct,
        enumeration: *program.Enum,
        /// Any value whose type follows it.
        interface: *program.Interface,
        /// One that was made with the word of a kind.
        thing: *program.Thing,
        /// Any thing of this kind.
        kind: *program.Kind,
        function: struct { receives: []const *const Type, gives: *const Type },
    };

    pub const Array = struct {
        of: *const Type,
        size: u64,
        /// The enum in `[Key?; Deed]`, which has one place for each of its cases.
        cases: ?*const Type = null,
    };

    pub const Part = struct { name: ?[]const u8, type: *const Type };

    /// Without a mistake of its own, it may fail with any.
    pub const Fails = struct { value: *const Type, mistake: ?*const Type };

    pub fn number(self: *const Type) ?Number {
        return if (self.is == .number) self.is.number else null;
    }

    /// What is there when it is not missing.
    pub fn present(self: *const Type) *const Type {
        return if (self.is == .maybe) self.is.maybe else self;
    }

    /// `[Key?; Deed]`, with a place for each case.
    pub fn isForCases(self: *const Type) bool {
        return self.is == .array and self.is.array.cases != null;
    }

    pub fn isThing(self: *const Type) bool {
        return self.is == .thing or self.is == .kind;
    }

    /// Whoever owns such a value gives its memory back.
    /// Whether one of them can be smaller than another. Tuples are compared part by part, and `false` comes before `true`.
    pub fn hasOrder(self: *const Type) bool {
        return switch (self.is) {
            .letter, .text, .boolean => true,
            .number => |of| of.wide == 1,
            .tuple => |parts| for (parts) |part| {
                if (!part.type.hasOrder()) break false;
            } else true,
            else => false,
        };
    }

    /// `[void]`, `(int, void)`. Something that may be missing is fine: `user?.greet()` gives that.
    pub fn holdsNothing(self: *const Type) bool {
        return switch (self.is) {
            .list => |of| of.is == .nothing,
            .array => |array| array.of.is == .nothing,
            .map => |map| map.from.is == .nothing or map.to.is == .nothing,
            .tuple => |parts| for (parts) |part| {
                if (part.type.is == .nothing) break true;
            } else false,
            else => false,
        };
    }

    pub fn holdsMemory(self: *const Type) bool {
        return switch (self.is) {
            .text, .list, .map, .function, .interface => true,
            .array => |array| array.of.holdsMemory(),
            .maybe => |inside| inside.holdsMemory(),
            // A mistake may always have words.
            .fails => true,
            .tuple => |parts| anyHoldsMemory(parts),
            // What is written in Zig knows by itself.
            .structure => |structure| structure.declared.native or anyHoldsMemory(structure.fields),
            .enumeration => |enumeration| for (enumeration.cases) |case| {
                const holds_more = case.inside != null and anyHoldsMemory(case.inside.?.fields);
                if (holds_more or anyHoldsMemory(case.carries)) break true;
            } else false,
            .nothing, .never, .null, .boolean, .letter, .number, .range, .thing, .kind => false,
        };
    }

    fn anyHoldsMemory(parts: anytype) bool {
        for (parts) |part| {
            const is_deep = @hasField(@TypeOf(part), "deep") and part.deep;
            if (is_deep or part.type.holdsMemory()) return true;
        }
        return false;
    }

    pub fn format(self: *const Type, out: *std.Io.Writer) std.Io.Writer.Error!void {
        try out.writeAll(self.name);
    }
};

/// Every type that was met, each of them once.
pub const Types = struct {
    arena: std.mem.Allocator,
    known: std.StringHashMapUnmanaged(*const Type) = .empty,

    pub const Error = error{OutOfMemory};

    pub fn of(self: *Types, is: Type.Is) Error!*const Type {
        const exact = try std.fmt.allocPrint(self.arena, "{f}", .{TypeName{ .is = is, .exact = true }});
        const entry = try self.known.getOrPut(self.arena, exact);
        if (entry.found_existing) return entry.value_ptr.*;

        const new = try self.arena.create(Type);
        new.* = .{ .is = is, .name = try std.fmt.allocPrint(self.arena, "{f}", .{TypeName{ .is = is, .exact = false }}) };
        entry.value_ptr.* = new;
        return new;
    }

    pub fn number(self: *Types, is: Number) Error!*const Type {
        return self.of(.{ .number = is });
    }

    pub fn list(self: *Types, item: *const Type) Error!*const Type {
        return self.of(.{ .list = item });
    }

    /// Something that may be missing twice is only missing.
    pub fn maybe(self: *Types, inside: *const Type) Error!*const Type {
        return if (inside.is == .maybe) inside else self.of(.{ .maybe = inside });
    }
};
