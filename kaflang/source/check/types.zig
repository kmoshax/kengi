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
        array: struct { of: *const Type, size: u64 },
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

    pub fn isThing(self: *const Type) bool {
        return self.is == .thing or self.is == .kind;
    }

    /// Two copies would share memory, unless what is inside is copied as well. What an interface holds never
    /// changes, so nobody can notice that it is shared.
    pub fn holdsMemory(self: *const Type) bool {
        return switch (self.is) {
            .list, .map => true,
            .array => |array| array.of.holdsMemory(),
            .maybe => |inside| inside.holdsMemory(),
            .fails => |fails| fails.value.holdsMemory(),
            .tuple => |parts| anyHoldsMemory(parts),
            .structure => |structure| anyHoldsMemory(structure.fields),
            .enumeration => |enumeration| for (enumeration.cases) |case| {
                if (anyHoldsMemory(case.carries)) break true;
            } else false,
            .nothing, .never, .null, .boolean, .letter, .text, .number, .range, .function, .interface, .thing, .kind => false,
        };
    }

    fn anyHoldsMemory(parts: anytype) bool {
        for (parts) |part| if (part.type.holdsMemory()) return true;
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
