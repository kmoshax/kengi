//! What was probably meant by a name that does not exist: `count` when somebody wrote `cuont`.
const std = @import("std");
const habits = @import("../habits.zig");
const tree = @import("../tree.zig");
const members = @import("members.zig");
const program = @import("program.zig");
const Body = @import("body.zig").Body;
const Checker = @import("checker.zig").Checker;
const Module = @import("modules.zig").Module;
const Scope = program.Scope;
const Type = @import("types.zig").Type;

/// Written behind what is said about the wrong name, and empty when nothing comes close.
pub const Close = struct {
    wrong: []const u8,
    best: ?[]const u8 = null,
    best_distance: usize = 0,
    /// What this is for people who know other languages.
    sentence: ?[]const u8 = null,

    pub fn format(self: Close, out: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.best) |name| return out.print(", but there is {s}", .{name});
        if (self.sentence) |said| try out.print(": {s}", .{said});
    }

    pub fn orElsewhere(self: Close) Close {
        var found = self;
        found.sentence = habits.sentenceFor(self.wrong);
        return found;
    }

    fn look(self: *Close, name: []const u8) void {
        if (self.isHabit(name)) return;
        const limit = @min(2, self.wrong.len / 3);
        const letters = distanceOf(self.wrong, name, limit) orelse return;
        // Types begin with a large letter, so for `lists` a `list` comes before a `List`.
        const distance = 2 * letters + @intFromBool(isLarge(self.wrong) != isLarge(name));
        const is_better = self.best == null or distance < self.best_distance or
            (distance == self.best_distance and std.mem.lessThan(u8, name, self.best.?));
        if (!is_better) return;
        self.best = name;
        self.best_distance = distance;
    }

    /// Another language calls it so.
    fn isHabit(self: *Close, name: []const u8) bool {
        for (habits.namesFor(self.wrong)) |ours| if (std.mem.eql(u8, ours, name)) {
            self.best = name;
            self.best_distance = 0;
            return true;
        };
        return false;
    }

    fn isLarge(name: []const u8) bool {
        return name.len > 0 and std.ascii.isUpper(name[0]);
    }

    fn lookAtMembers(self: *Close, list: []const tree.Member) void {
        for (list) |member| switch (member) {
            .function => |function| self.look(function.name.text),
            .field => |field| self.look(field.name.text),
            else => {},
        };
    }

    fn lookAtItems(self: *Close, module: *const Module, only: enum { all, public, types, public_types }) void {
        for (module.files) |file| for (file.tree.items) |item| {
            const is_type = switch (item.is) {
                .structure, .interface, .enumeration, .thing => true,
                else => false,
            };
            const must_be_type = only == .types or only == .public_types;
            const must_be_public = only == .public or only == .public_types;
            if ((is_type or !must_be_type) and (item.public or !must_be_public)) self.look(item.name().text);
        };
    }

    fn lookAtWords(self: *Close, module: *const Module, only: enum { all, public }) void {
        var words = module.words.iterator();
        while (words.next()) |word| if (only == .all or word.value_ptr.item.public) self.look(word.key_ptr.*);
    }
};

/// Of the things in a list that have names.
pub fn among(wrong: []const u8, list: anytype) Close {
    var close: Close = .{ .wrong = wrong };
    for (list) |each| close.look(each.name);
    return close;
}

pub fn inModule(wrong: []const u8, module: *const Module) Close {
    var close: Close = .{ .wrong = wrong };
    close.lookAtItems(module, .public);
    return close;
}

const built_in = [_][]const u8{ "int", "float", "string", "char", "bool", "u8" };

/// Whatever can stand alone inside a function.
pub fn toValue(body: *Body, wrong: []const u8) Close {
    var close: Close = .{ .wrong = wrong };
    for (built_in ++ .{ "null", "true", "false" }) |name| close.look(name);
    for (body.locals.items) |local| close.look(local.name);
    if (body.function) |function| if (function.self) |self| lookInside(body.checker, &close, self.type);
    for (body.used.items) |local| lookInside(body.checker, &close, local.type);

    const scope = body.scope;
    for (scope.given) |given| close.look(given.name);
    close.lookAtItems(scope.module, .all);
    for (scope.file.open.items) |module| close.lookAtItems(module, .public);
    close.lookAtItems(body.checker.core, .public);
    return close;
}

pub fn toMember(checker: *Checker, wrong: []const u8, type_: *const Type) Close {
    var close: Close = .{ .wrong = wrong };
    lookInside(checker, &close, type_);
    return close;
}

pub fn toType(checker: *const Checker, scope: Scope, wrong: []const u8) Close {
    var close: Close = .{ .wrong = wrong };
    for (built_in) |name| close.look(name);
    for (scope.given) |given| close.look(given.name);
    close.lookAtItems(scope.module, .types);
    for (scope.file.open.items) |module| close.lookAtItems(module, .public_types);
    close.lookAtItems(checker.core, .public_types);
    return close;
}

/// The word that a library adds, such as `actor`.
pub fn toKind(scope: Scope, wrong: []const u8) Close {
    var close: Close = .{ .wrong = wrong };
    close.lookAtWords(scope.module, .all);
    for (scope.file.imported.items) |module| close.lookAtWords(module, .public);
    return close;
}

/// `Player.all` and `Player.max`
pub fn toSetting(wrong: []const u8, type_: *const Type) Close {
    var close: Close = .{ .wrong = wrong };
    close.look("all");
    if (type_.is == .thing) for (type_.is.thing.kind.settings) |setting| close.look(setting.name);
    return close;
}

fn lookInside(checker: *Checker, close: *Close, type_: *const Type) void {
    switch (type_.is) {
        .structure => |structure| {
            close.lookAtMembers(structure.declared.members);
            lookInUsed(checker, close, structure.fields);
        },
        .thing => |thing| {
            close.lookAtMembers(thing.declared.members);
            if (thing.states()) |states| for (states.cases) |state| close.look(state.name);
            lookInUsed(checker, close, thing.fields.fields);
            for (thing.kind.offers) |offer| close.look(offer.name);
        },
        .kind => |kind| for (kind.offers) |offer| close.look(offer.name),
        .enumeration => |enumeration| {
            for (enumeration.has) |field| close.look(field.name);
            close.lookAtMembers(enumeration.declared.members);
        },
        .interface => |interface| for (interface.promises) |promise| close.look(promise.name),
        else => {
            const structures = members.coreStructs(checker, type_) catch return;
            for (structures) |structure| close.lookAtMembers(structure.declared.members);
        },
    }
}

fn lookInUsed(checker: *Checker, close: *Close, fields: []const program.Field) void {
    for (fields) |field| if (field.using) lookInside(checker, close, field.type);
}

/// How many letters are wrong, missing, too many, or in the place of their neighbour. Nothing when there are more
/// than `limit`. Large and small letters are the same.
fn distanceOf(one: []const u8, other: []const u8, limit: usize) ?usize {
    const longest = 40;
    if (one.len > longest or other.len > longest or @max(one.len, other.len) - @min(one.len, other.len) > limit) return null;

    // `row[i]` is the distance between the beginning of `one` and the first `i` letters of `other`.
    var rows: [3][longest + 1]usize = undefined;
    for (&rows[1], 0..) |*to, i| to.* = i;
    for (one, 0..) |letter, i| {
        const before = rows[(i + 1) % 3];
        const row = &rows[(i + 2) % 3];
        row[0] = i + 1;
        for (other, 0..) |same, j| {
            const is_wrong = !isSame(letter, same);
            row[j + 1] = @min(before[j] + @intFromBool(is_wrong), before[j + 1] + 1, row[j] + 1);
            const is_swapped = i > 0 and j > 0 and isSame(letter, other[j - 1]) and isSame(one[i - 1], same);
            if (is_swapped) row[j + 1] = @min(row[j + 1], rows[i % 3][j - 1] + 1);
        }
    }
    const distance = rows[(one.len + 1) % 3][other.len];
    return if (distance <= limit) distance else null;
}

fn isSame(one: u8, other: u8) bool {
    return std.ascii.toLower(one) == std.ascii.toLower(other);
}
