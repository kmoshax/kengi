//! What can be written down and read again somewhere else: numbers, texts, and everything that is made only of them.
const std = @import("std");
const declarations = @import("declarations.zig");
const interfaces = @import("interfaces.zig");
const program = @import("program.zig");
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Type = @import("types.zig").Type;

/// What keeps a type from being data: `where` leads to it, and is empty when it is the type itself.
pub const Obstacle = struct { where: []const u8, type: *const Type };

/// Nothing when it is data. Whoever writes the program is told which types are read, because their usual values are needed then.
pub fn obstacleIn(checker: *Checker, type_: *const Type) Error!?Obstacle {
    var looking: Looking = .{ .checker = checker };
    return looking.at(type_, "");
}

const Looking = struct {
    checker: *Checker,
    /// A type may hold a list of itself.
    seen: std.ArrayList(*const Type) = .empty,

    fn at(self: *Looking, type_: *const Type, where: []const u8) Error!?Obstacle {
        if (std.mem.indexOfScalar(*const Type, self.seen.items, type_) != null) return null;
        try self.seen.append(self.checker.arena, type_);

        return switch (type_.is) {
            .boolean, .letter, .text, .number => null,
            .maybe, .list => |of| self.at(of, where),
            .array => |array| if (array.cases == null or try self.canBeName(array.cases.?)) self.at(array.of, where) else .{ .where = where, .type = type_ },
            .map => |map| if (try self.canBeName(map.from)) self.at(map.to, where) else .{ .where = where, .type = type_ },
            .tuple => |parts| for (parts) |part| {
                if (try self.at(part.type, where)) |found| break found;
            } else null,
            .structure => |structure| self.inStruct(structure, where),
            .enumeration => |enumeration| self.inEnum(enumeration, where),
            else => .{ .where = where, .type = type_ },
        };
    }

    /// The names in a file are texts, so it has to be something that is one text.
    fn canBeName(self: *Looking, type_: *const Type) Error!bool {
        return switch (type_.is) {
            .text, .letter => true,
            .number => |number| number.whole and number.wide == 1,
            .enumeration => |enumeration| {
                if (try self.inEnum(enumeration, "") != null) return false;
                for (enumeration.cases) |case| if (case.carries.len > 0) return false;
                return true;
            },
            else => false,
        };
    }

    fn inStruct(self: *Looking, structure: *program.Struct, where: []const u8) Error!?Obstacle {
        try declarations.readyStruct(self.checker, structure);
        for (structure.follows) |followed| if (interfaces.ruled(self.checker, followed) == .Data) return null;
        if (structure.declared.native) return .{ .where = where, .type = structure.type };

        structure.is_data = true;
        return self.inFields(structure.fields, where);
    }

    fn inEnum(self: *Looking, enumeration: *program.Enum, where: []const u8) Error!?Obstacle {
        try declarations.readyEnum(self.checker, enumeration);
        enumeration.is_data = true;
        for (enumeration.cases) |case| if (try self.inFields(case.carries, try self.inside(where, case.name))) |found| return found;
        return null;
    }

    fn inFields(self: *Looking, fields: []const program.Field, where: []const u8) Error!?Obstacle {
        for (fields) |field| if (try self.at(field.type, try self.inside(where, field.name))) |found| return found;
        return null;
    }

    /// `gun.sound`
    fn inside(self: *Looking, where: []const u8, name: []const u8) Error![]const u8 {
        if (where.len == 0) return name;
        return std.fmt.allocPrint(self.checker.arena, "{s}.{s}", .{ where, name });
    }
};
