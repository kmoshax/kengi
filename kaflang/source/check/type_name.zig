const std = @import("std");
const Number = @import("number.zig").Number;
const Type = @import("types.zig").Type;
const Writer = std.Io.Writer;

/// Writes a type the way a programmer would. Two different types can look alike, but not when it is `exact`.
pub const TypeName = struct {
    is: Type.Is,
    exact: bool,

    pub fn format(self: TypeName, out: *Writer) Writer.Error!void {
        switch (self.is) {
            .nothing => try out.writeAll("void"),
            .never => try out.writeAll("never"),
            .null => try out.writeAll("null"),
            .boolean => try out.writeAll("bool"),
            .letter => try out.writeAll("char"),
            .text => try out.writeAll("string"),
            .number => |number| try self.writeNumber(out, number),
            .range => |number| try out.print("Range<{f}>", .{self.with(number)}),
            .list => |item| try out.print("[{f}]", .{self.with(item)}),
            .array => |array| if (array.cases) |cases|
                try out.print("[{f}; {f}]", .{ self.with(array.of), self.with(cases) })
            else
                try out.print("[{f}; {d}]", .{ self.with(array.of), array.size }),
            .map => |map| try out.print("[{f}: {f}]", .{ self.with(map.from), self.with(map.to) }),
            .tuple => |parts| try self.writeTuple(out, parts),
            .maybe => |inside| try out.print("{f}?", .{self.with(inside)}),
            .fails => |fails| {
                try out.print("{f}!", .{self.with(fails.value)});
                if (fails.mistake) |mistake| try self.with(mistake).format(out);
            },
            inline .structure, .enumeration, .interface, .thing, .kind => |declared| {
                try out.writeAll(declared.name);
                if (self.exact) try out.print("@{d}", .{declared.id});
            },
            .function => |function| {
                try out.writeAll("fn(");
                for (function.receives, 0..) |received, i| {
                    if (i > 0) try out.writeAll(", ");
                    try self.with(received).format(out);
                }
                try out.writeByte(')');
                if (function.gives.is != .nothing) try out.print(" -> {f}", .{self.with(function.gives)});
            },
        }
    }

    fn with(self: TypeName, inside: *const Type) TypeName {
        return .{ .is = inside.is, .exact = self.exact };
    }

    fn writeTuple(self: TypeName, out: *Writer, parts: []const Type.Part) Writer.Error!void {
        try out.writeByte('(');
        for (parts, 0..) |part, i| {
            if (i > 0) try out.writeAll(", ");
            if (part.name) |name| try out.print("{s}: ", .{name});
            try self.with(part.type).format(out);
        }
        try out.writeByte(')');
    }

    /// Two libraries may each have a unit of the same name.
    fn writeNumber(self: TypeName, out: *Writer, number: Number) Writer.Error!void {
        try out.print("{f}", .{number});
        if (!self.exact) return;
        if (!number.unit.isNone()) try out.writeAll(if (number.whole) " whole" else " decimal");
        for (number.unit.parts) |part| try out.print("@{x}", .{@intFromPtr(part.base)});
    }
};
