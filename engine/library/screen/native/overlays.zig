//! The things of the kind `overlay`. Each is there once, on this computer only.
const std = @import("std");
const engine = @import("engine");
const Keys = @import("engine").Keys;

/// They need no place: there is only one of each.
pub const At = struct {
    pub fn isThere(_: At) bool {
        return true;
    }
};

pub fn Thing(comptime Made: type) type {
    return struct {
        at: At,

        const Self = @This();
        pub const is_thing = true;
        pub const Data = Made.Data;
        pub const table = &Made.table;

        var data: Data = undefined;
        var is_begun = false;

        pub fn held(_: Self) *Data {
            if (!is_begun) {
                if (!@hasDecl(Made, "begin")) @compileError("an overlay is there from the beginning, so every field of " ++ Made.name ++ " needs a value");
                data = Made.begin();
                is_begun = true;
            }
            return &data;
        }

        pub fn name(_: Self) []const u8 {
            return Made.name;
        }

        pub fn number(_: Self) u32 {
            return 0;
        }
    };
}

pub fn Any(comptime Kind: type) type {
    return struct {
        at: At,
        table: *const Table,

        pub const is_thing = true;
        pub const Table = Kind.Table;
        pub const things = Kind.things;
    };
}

pub fn hands() engine.Input {
    return engine.given(engine.shared.*.hands);
}

/// What was down in the picture before.
var held: Keys = .{};

pub fn wentDown(key: anytype) bool {
    const is_down = engine.isDown(key, engine.shared.*.hands.keys);
    return is_down and !held.has(engine.keyOf(key));
}

pub fn takeHands() void {
    engine.shared.*.wishes.takes_hands = true;
}

pub fn turnHands(look: anytype) void {
    const wishes = &engine.shared.*.wishes;
    wishes.turns_hands = true;
    wishes.look = .{ @floatCast(look.yaw), @floatCast(look.pitch) };
}

pub fn takeKey(key: anytype) void {
    engine.shared.*.wishes.takes_keys.add(engine.keyOf(key));
}

pub fn say(what: anytype) void {
    engine.shared.*.sayings.add(engine.worded(what));
}

/// In the order in which the game has written them down, so a later one lies over an earlier one.
pub fn show() void {
    const kinds = @import("root").kinds;
    if (!@hasDecl(kinds, "overlay")) return;
    engine.current.clock = engine.shared.*.clock_ahead;
    inline for (kinds.overlay.things) |Known| {
        if (Known.table.on_view) |view| view(.{}, engine.shared.*.picture_dt);
    }
    held = engine.shared.*.hands.keys;
}
