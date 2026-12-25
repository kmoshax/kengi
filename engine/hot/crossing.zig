//! What may go from one backend to the other, and how a result does.
const std = @import("std");

/// A result in memory. An error goes by its name, because each side counts errors for itself.
pub fn Answer(comptime Result: type) type {
    const Set, const Value = switch (@typeInfo(Result)) {
        .error_union => |known| .{ known.error_set, known.payload },
        else => .{ error{}, Result },
    };

    return struct {
        mistake: ?[*:0]const u8,
        value: Value,

        const Self = @This();

        pub fn of(given: Result) Self {
            if (Result == Value) return .{ .mistake = null, .value = given };
            const value = given catch |mistake| return .{ .mistake = @errorName(mistake), .value = undefined };
            return .{ .mistake = null, .value = value };
        }

        pub fn result(self: *const Self) Result {
            const name = self.mistake orelse return self.value;
            if (Result == Value) unreachable;
            inline for (@typeInfo(Set).error_set.error_names.?) |known| {
                if (std.mem.orderZ(u8, name, known) == .eq) return @field(Set, known);
            }
            unreachable;
        }
    };
}

/// How everything behind these types lies in memory. It is part of the name by which one side asks for the other, so two sides that
/// do not agree do not link. Does not compile when there is something that the two backends understand in different ways.
pub fn layoutOf(comptime who: []const u8, comptime types: []const type) []const u8 {
    @setEvalBranchQuota(100_000);
    var all = types;
    var layout: u64 = 0;
    var next: usize = 0;
    while (next < all.len) : (next += 1) {
        const lies = Lying(all[next]);
        if (lies.foreign) |found| @compileError(who ++ " cannot cross the border of a fast part: " ++ @typeName(all[next]) ++ found);
        layout = mixed(layout, lies.layout);
        all = with(all, lies.behind);
    }
    return std.fmt.comptimePrint("{x}", .{layout});
}

/// How one type lies in memory. The compiler works this out once for each, however many functions it goes to.
fn Lying(comptime Type: type) type {
    return struct {
        /// Where what does not fit is found, and what is wrong with it.
        const foreign: ?[]const u8 = found.foreign;
        const layout: u64 = found.layout;
        /// What its pointers lead to.
        const behind: []const type = found.behind;

        const found = look(Type);
    };
}

const Found = struct { foreign: ?[]const u8 = null, layout: u64 = 0, behind: []const type = &.{} };

fn look(comptime Type: type) Found {
    @setEvalBranchQuota(100_000);
    switch (@typeInfo(Type)) {
        .@"fn" => |known| return .{ .foreign = if (known.attrs.@"callconv" == .auto) " is a function of Zig" else null },
        .@"opaque" => return .{},
        .error_set, .error_union => return .{ .foreign = " holds an error" },
        else => {},
    }

    var found: Found = .{ .layout = mixed(@sizeOf(Type), @alignOf(Type)) };
    switch (@typeInfo(Type)) {
        .vector => |known| {
            const bits = known.len * @bitSizeOf(known.child);
            const is_same_everywhere = known.child == bool or bits > 64 and bits <= 256;
            if (!is_same_everywhere) found.foreign = " is a vector that backends store in different ways. An array would do";
        },
        .pointer => |known| found.behind = &.{known.child},
        .optional => |known| add(&found, "", known.child),
        .array => |known| add(&found, "", known.child),
        inline .@"struct", .@"union" => |known, kind| for (known.field_names, known.field_types) |name, Field| {
            if (kind == .@"struct" and known.layout != .@"packed") found.layout = mixed(found.layout, @offsetOf(Type, name));
            add(&found, "." ++ name, Field);
        },
        else => {},
    }
    return found;
}

fn add(comptime found: *Found, comptime path: []const u8, comptime Part: type) void {
    const part = Lying(Part);
    if (part.foreign) |foreign| found.foreign = path ++ foreign;
    found.layout = mixed(found.layout, part.layout);
    found.behind = with(found.behind, part.behind);
}

fn with(comptime known: []const type, comptime more: []const type) []const type {
    var all = known;
    for (more) |Type| {
        if (std.mem.findScalar(type, all, Type) == null) all = all ++ .{Type};
    }
    return all;
}

fn mixed(comptime layout: u64, comptime number: u64) u64 {
    return std.hash.int(layout ^ number) +% 1;
}
