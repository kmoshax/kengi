//! Where the writer of Zig is, and how it calls things.
const std = @import("std");
const code = @import("../check/code.zig");
const program = @import("../check/program.zig");
const Expr = code.Expr;
const Line = @import("lines.zig").Line;
const Local = program.Local;
const Source = @import("../source.zig").Source;
const Type = @import("../check/types.zig").Type;

pub const Error = std.Io.Writer.Error || std.mem.Allocator.Error;

pub const Writer = struct {
    arena: std.mem.Allocator,
    out: *std.Io.Writer,
    program: *const program.Program,
    /// Makes the names of helpers different from each other, and from all others.
    helper_count: usize,
    place: Place = .{},
    /// Values that already have a name here, so that they are not worked out twice.
    named: std.AutoHashMapUnmanaged(*const Expr, Named) = .empty,
    /// Places that nobody needs afterwards.
    last_uses: std.AutoHashMapUnmanaged(*const Expr, void) = .empty,
    /// What functions receive to have it. The rest is only lent to them, and so is the item of a loop.
    kept: std.AutoHashMapUnmanaged(*const Local, Owned) = .empty,
    /// What is given back at the end of its block, unless somebody took it.
    owned: std.AutoHashMapUnmanaged(*const Local, Owned) = .empty,
    /// The line of kaflang that is being written.
    line: ?Line = null,
    /// Where the lines of each file begin, except the first.
    line_starts: std.AutoHashMapUnmanaged(*const Source, []const u32) = .empty,

    /// The function that is being written.
    pub const Place = struct {
        function: ?*const program.Function = null,
        gives: ?*const Type = null,
        inner: ?Inner = null,
        /// What `code.Expr.before` stands for.
        changed: ?*const Expr = null,
        /// Nobody looks for their mistakes in there.
        in_core: bool = false,
    };

    pub const Owned = enum {
        surely,
        /// Whoever gave it may have lent it.
        maybe,
    };

    /// `at_7`. What is owned is dropped unless somebody takes it.
    pub const Named = struct { number: usize, owned: ?Owned };

    /// A function inside another one finds what it uses in a struct of this number. When it is lent, only pointers are there.
    pub const Inner = struct { number: usize, uses: []const *Local, is_lent: bool };

    pub fn print(self: *Writer, comptime text: []const u8, args: anytype) Error!void {
        try self.out.print(text, args);
    }

    pub fn helper(self: *Writer) usize {
        self.helper_count += 1;
        return self.helper_count;
    }

    /// The same name never comes twice, whatever it was in kaflang.
    pub fn name(self: *Writer, text: []const u8, id: usize) Error!void {
        const unique = try std.fmt.allocPrint(self.arena, "{s}_{d}", .{ if (text.len > 0) text else "it", id });
        try self.print("{f}", .{std.zig.fmtId(unique)});
    }

    pub fn field(self: *Writer, text: []const u8) Error!void {
        try self.print("{f}", .{std.zig.fmtId(text)});
    }

    /// The Zig file of a library.
    pub fn library(self: *Writer, module: *const @import("../check/modules.zig").Module) Error!void {
        try self.field(module.name);
    }
};
