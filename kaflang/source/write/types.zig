//! Types in Zig. Units are gone: they were only there to be checked.
const std = @import("std");
const program = @import("../check/program.zig");
const Error = @import("writer.zig").Error;
const Number = @import("../check/number.zig").Number;
const Type = @import("../check/types.zig").Type;
const Writer = @import("writer.zig").Writer;

pub fn write(w: *Writer, type_: *const Type) Error!void {
    switch (type_.is) {
        .nothing => try w.print("void", .{}),
        .never => try w.print("noreturn", .{}),
        .null => try w.print("@TypeOf(null)", .{}),
        .boolean => try w.print("bool", .{}),
        .letter => try w.print("u21", .{}),
        .text => try w.print("core.Text", .{}),
        .number => |one| try number(w, one),
        .range => |of| try wrapped(w, "core.Range(", of),
        .list => |of| try wrapped(w, "core.List(", of),
        .maybe => |of| {
            try w.print("?", .{});
            try write(w, of);
        },
        .array => |array| {
            if (array.cases) |cases| {
                try w.print("core.EachCase(", .{});
                try write(w, cases);
                try w.print(", ", .{});
                try write(w, array.of);
                return w.print(")", .{});
            }
            try w.print("[{d}]", .{array.size});
            try write(w, array.of);
        },
        .map => |map| {
            try w.print("core.Map(", .{});
            try write(w, map.from);
            try w.print(", ", .{});
            try write(w, map.to);
            try w.print(")", .{});
        },
        .tuple => |parts| {
            try w.print("struct {{ ", .{});
            for (parts, 0..) |part, i| {
                if (i > 0) try w.print(", ", .{});
                try write(w, part.type);
            }
            try w.print(" }}", .{});
        },
        .fails => |fails| {
            try w.print("core.Result(", .{});
            try write(w, fails.value);
            try w.print(", ", .{});
            try write(w, fails.mistake orelse anyMistake(w));
            try w.print(")", .{});
        },
        .function => |function| {
            try w.print("core.Function(", .{});
            try given(w, function.receives);
            try w.print(", ", .{});
            try write(w, function.gives);
            try w.print(")", .{});
        },
        .structure => |structure| if (structure.declared.native)
            try native(w, structure)
        else
            try w.name(structure.declared.name.text, structure.id),
        .enumeration => |enumeration| try w.name(enumeration.declared.name.text, enumeration.id),
        .interface => |interface| try w.name(interface.declared.name.text, interface.id),
        inline .thing, .kind => |known| try w.name(known.name, known.id),
    }
}

pub fn number(w: *Writer, of: Number) Error!void {
    const kind = if (!of.whole) "f" else if (of.signed) "i" else "u";
    if (of.wide > 1)
        try w.print("@Vector({d}, {s}{d})", .{ of.wide, kind, of.bits })
    else
        try w.print("{s}{d}", .{ kind, of.bits });
}

/// The interface that all mistakes follow.
pub fn anyMistake(w: *const Writer) *const Type {
    return w.program.failure.?.is.structure.follows[0].type;
}

/// What a function is given, as one tuple. Each empty struct would be another type.
pub fn given(w: *Writer, receives: []const *const Type) Error!void {
    if (receives.len == 0) return w.print("@TypeOf(.{{}})", .{});
    try w.print("struct {{ ", .{});
    for (receives, 0..) |type_, i| {
        if (i > 0) try w.print(", ", .{});
        try write(w, type_);
    }
    try w.print(" }}", .{});
}

fn wrapped(w: *Writer, comptime before: []const u8, of: *const Type) Error!void {
    try w.print(before, .{});
    try write(w, of);
    try w.print(")", .{});
}

/// `file.File`, or `box.Box(i64)`
fn native(w: *Writer, structure: *const program.Struct) Error!void {
    try w.library(structure.scope.module);
    try w.print(".", .{});
    try w.field(structure.declared.name.text);
    if (structure.scope.given.len == 0) return;

    try w.print("(", .{});
    for (structure.scope.given, 0..) |each, i| {
        if (i > 0) try w.print(", ", .{});
        switch (each.is) {
            .type => |type_| try write(w, type_),
            .number => |given_number| try w.print("{d}", .{given_number}),
        }
    }
    try w.print(")", .{});
}

/// Where the functions of a type are that are written in Zig.
pub fn home(w: *Writer, type_: *const Type) Error!void {
    switch (type_.is) {
        .letter => try w.print("core.Letter", .{}),
        .number => {
            try w.print("core.Numeral(", .{});
            try write(w, type_);
            try w.print(")", .{});
        },
        else => try write(w, type_),
    }
}
