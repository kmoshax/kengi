//! Values that are known while compiling.
const std = @import("std");
const tree = @import("../tree.zig");
const values = @import("values.zig");
const names = @import("names.zig");
const program = @import("program.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Module = @import("modules.zig").Module;
const Scope = program.Scope;
const Type = @import("types.zig").Type;

pub fn constantOf(checker: *Checker, declared: Module.Declared) Error!*program.Constant {
    const entry = try checker.constants_made.getOrPut(checker.arena, declared.item);
    if (entry.found_existing) {
        const known = entry.value_ptr.*;
        return switch (known.progress) {
            .ready => known,
            .started => checker.fail(known.scope, known.declared.name.span, "{s} needs itself", .{known.name}),
            .untouched, .broken => error.Mistake,
        };
    }

    const field = &declared.item.is.constant;
    const constant = try checker.new(program.Constant{
        .name = field.name.text,
        .id = checker.newId(),
        .declared = field,
        .scope = .{ .module = declared.module, .file = declared.file },
        .progress = .started,
    });
    entry.value_ptr.* = constant;
    errdefer constant.progress = .broken;

    const value = field.value orelse return checker.fail(constant.scope, field.name.span, "a const has a value", .{});
    const wanted = if (field.type) |written| try names.typeOf(checker, constant.scope, written) else null;
    constant.value = try inScope(checker, constant.scope, value, wanted);
    constant.progress = .ready;
    try checker.program.constants.append(checker.arena, constant);
    return constant;
}

/// A value outside of any function: a constant, or what a field is by default.
pub fn inScope(checker: *Checker, scope: Scope, value: *const tree.Expr, wanted: ?*const Type) Error!*const Expr {
    var body: Body = .{ .checker = checker, .scope = scope };
    return values.settled(&body, value, wanted);
}

/// A number that a type needs, as in `[u8; 64]`.
pub fn whole(checker: *Checker, scope: Scope, value: *const tree.Expr) Error!i128 {
    const found = try inScope(checker, scope, value, null);
    return worth(found) orelse checker.fail(scope, value.span, "wanted a whole number that is known while compiling", .{});
}

pub fn count(checker: *Checker, scope: Scope, value: *const tree.Expr) Error!u64 {
    const found = try whole(checker, scope, value);
    return std.math.cast(u64, found) orelse checker.fail(scope, value.span, "{d} is no size", .{found});
}

fn worth(value: *const Expr) ?i128 {
    return switch (value.is) {
        .whole => |number| number,
        .constant => |constant| worth(constant.value),
        .minus => |inside| -(worth(inside) orelse return null),
        .two => |two| {
            const left = worth(two.left) orelse return null;
            const right = worth(two.right) orelse return null;
            return switch (two.operator) {
                .@"+" => std.math.add(i128, left, right) catch null,
                .@"-" => std.math.sub(i128, left, right) catch null,
                .@"*" => std.math.mul(i128, left, right) catch null,
                .@"/" => if (right == 0) null else @divFloor(left, right),
                else => null,
            };
        },
        else => null,
    };
}
