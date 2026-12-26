//! Which value goes where in a call.
const std = @import("std");
const tree = @import("../tree.zig");
const changes = @import("changes.zig");
const close = @import("close.zig");
const contents = @import("contents.zig");
const values = @import("values.zig");
const Body = @import("body.zig").Body;
const Error = @import("checker.zig").Error;
const Expr = @import("code.zig").Expr;
const Local = @import("program.zig").Local;
const Span = @import("../source.zig").Span;
const Type = @import("types.zig").Type;
const fit = @import("fit.zig").fit;

/// A place that a call fills.
pub const Place = struct {
    name: []const u8,
    optional: bool = false,
    /// It never has to be named.
    unnamed: bool = false,
};

/// One for each place. They keep their order, and any may be named.
pub fn order(body: *Body, places: []const Place, written: []const tree.Argument, span: Span) Error![]const ?*const tree.Argument {
    const found = try body.checker.arena.alloc(?*const tree.Argument, places.len);
    @memset(found, null);

    var next: usize = 0;
    for (written) |*argument| {
        if (argument.is_contents) {
            if (places.len == 0) try contents.needPlace(body, null, span);
            if (next == places.len) return body.fail(argument.value.span, "{s} is there already", .{places[next - 1].name});
            next = places.len - 1;
        }
        const index = if (argument.name) |name| try placeOf(body, places, next, name) else next;
        if (index == places.len) return body.fail(argument.value.span, "this is one too many: it takes {f}", .{All{ .places = places }});
        found[index] = argument;
        next = index + 1;
    }
    for (places, found) |place, argument| {
        const is_missing = argument == null and !place.optional;
        if (is_missing) return body.fail(span, "{s} is missing", .{place.name});
    }
    return found;
}

fn placeOf(body: *Body, places: []const Place, next: usize, name: tree.Name) Error!usize {
    for (places, 0..) |place, i| {
        if (!std.mem.eql(u8, place.name, name.text)) continue;
        return if (i >= next) i else body.fail(name.span, "{s} comes earlier", .{name.text});
    }
    const meant = close.among(name.text, places);
    if (meant.best != null) return body.fail(name.span, "there is no {s} to give{f}", .{ name.text, meant });
    return body.fail(name.span, "there is no {s} to give: it takes {f}", .{ name.text, All{ .places = places } });
}

/// `only from and to`
const All = struct {
    places: []const Place,

    pub fn format(self: All, out: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.places.len == 0) return out.writeAll("nothing");
        try out.writeAll("only ");
        for (self.places, 0..) |place, i| {
            const before = if (i == 0) "" else if (i + 1 == self.places.len) " and " else ", ";
            try out.print("{s}{s}", .{ before, place.name });
        }
    }
};

pub fn need(body: *Body, places: []const Place, types: []const *const Type, found: []const ?*const tree.Argument) Error!void {
    try needNames(body, places, types, found);
    for (types, found) |type_, argument| {
        const given = argument orelse continue;
        if (given.is_contents) try contents.needPlace(body, type_, given.value.span);
    }
}

/// Two neighbours of the same type could be swapped unnoticed, so the second says what it is.
fn needNames(body: *Body, places: []const Place, types: []const *const Type, found: []const ?*const tree.Argument) Error!void {
    for (places, found, 0..) |place, argument, i| {
        const given = argument orelse continue;
        const can_be_swapped = i > 0 and found[i - 1] != null and types[i] == types[i - 1];
        if (!can_be_swapped or place.unnamed or given.is_contents or given.name != null or isCalled(given.value, place.name)) continue;
        return body.fail(given.value.span, "the one before is {f} as well, so write {s}: before this", .{ types[i], place.name });
    }
}

/// `line` and `token.line` say it themselves.
fn isCalled(written: *const tree.Expr, name: []const u8) bool {
    return switch (written.is) {
        .name => |named| std.mem.eql(u8, named.text, name),
        .member => |member| std.mem.eql(u8, member.name.text, name),
        .lend => |lent| isCalled(lent, name),
        else => false,
    };
}

/// For whoever wants to have it.
pub fn kept(body: *Body, given: *const tree.Argument, type_: *const Type) Error!*const Expr {
    return if (given.is_contents) contents.kept(body, given.value, type_) else values.settled(body, given.value, type_);
}

/// `call` is a number for everything that is lent there.
pub fn value(body: *Body, call: usize, given: *const tree.Argument, to: *const Local) Error!*const Expr {
    const written = given.value;
    const type_ = to.type;
    if (to.is_only_called) return contents.lent(body, given, type_);
    if (!to.lent) return kept(body, given, type_);
    if (written.is != .lend) return body.fail(written.span, "this is changed by the function, so lend it with &", .{});

    const place = try values.settled(body, written.is.lend, null);
    if (place.type != type_) return body.fail(written.span, "wanted {f}, found {f}", .{ type_, place.type });
    const is_part = place.is == .field and place.is.field.of.type.is == .number;
    if (is_part) return body.fail(written.span, "one part of a {f} cannot be lent by itself", .{place.is.field.of.type});
    try changes.need(body, place, call, null, written.span);
    return body.expr(type_, .{ .lend = place });
}
