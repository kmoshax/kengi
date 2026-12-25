//! Every name that is written somewhere in a piece of the tree. Nothing may hide another name, so a function that mentions
//! a name from around it always means that one.
const std = @import("std");
const tree = @import("../tree.zig");

pub const Mentioned = struct {
    arena: std.mem.Allocator,
    names: std.StringHashMapUnmanaged(void) = .empty,

    /// Goes through whatever the tree is made of.
    pub fn add(self: *Mentioned, piece: anytype) error{OutOfMemory}!void {
        const Piece = @TypeOf(piece);
        if (Piece == tree.Expr and piece.is == .name) try self.names.put(self.arena, piece.is.name.text, {});

        switch (@typeInfo(Piece)) {
            .pointer => |pointer| if (pointer.size == .one) {
                try self.add(piece.*);
            } else if (pointer.child != u8) {
                for (piece) |each| try self.add(each);
            },
            .optional => if (piece) |present| try self.add(present),
            .@"struct" => |info| inline for (info.field_names) |name| try self.add(@field(piece, name)),
            .@"union" => switch (piece) {
                inline else => |inside| try self.add(inside),
            },
            else => {},
        }
    }
};
