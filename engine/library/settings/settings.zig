//! The things of the kind `settings`, and what they are in a file: one line for each value, such as `Choices.mouse = 1.5`.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const Key = @import("input").Key;
const lines = @import("native/lines.zig");

const mine = kinds: {
    const kinds = @import("root").kinds;
    break :kinds if (@hasDecl(kinds, "settings")) kinds.settings.things else .{};
};

/// They need no place: there is only one of each.
pub const At = struct {
    pub fn isThere(_: At) bool {
        return true;
    }

    /// It arrives at once, because nobody else can be at work on them.
    pub fn send(self: At, handler: anytype, given: anytype) void {
        const known = if (@typeInfo(@TypeOf(handler)) == .optional) handler orelse return else handler;
        _ = @call(.auto, known, .{self} ++ given);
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
        var written: Data = undefined;
        var is_read = false;

        pub fn held(_: Self) *Data {
            if (!engine.current.is_drawing) @panic("only what is seen and heard may ask for " ++ Made.name ++ ", because the server does not know what somebody has chosen");
            read();
            return &data;
        }

        fn read() void {
            if (is_read) return;
            if (!@hasDecl(Made, "begin")) @compileError("somebody may play for the first time, so every field of " ++ Made.name ++ " needs a value");
            data = Made.begin();
            lines.read(Data, &data, Made.name, engine.shared.*.settings.whole());
            written = data;
            is_read = true;
        }

        fn hasChanged() bool {
            return is_read and !std.meta.eql(data, written);
        }

        fn write(out: *std.Io.Writer) !void {
            read();
            try lines.write(Data, &data, Made.name, out);
            written = data;
        }

        pub fn all() core.List(Self) {
            var one: core.List(Self) = .{};
            one.append(.{ .at = .{} });
            return one;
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

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn begin(_: bool) void {}

    /// The engine keeps what has changed.
    pub fn show() void {
        var has_changed = false;
        inline for (mine) |Known| has_changed = has_changed or Known.hasChanged();
        if (!has_changed) return;

        const settings = &engine.shared.*.settings;
        var out: std.Io.Writer = .fixed(&settings.text);
        inline for (mine) |Known| Known.write(&out) catch @panic("the settings of a game have to fit into a file of 16 kB");
        settings.length = @intCast(out.end);
        settings.edition +%= 1;
    }
};

pub fn mouseSpeed(speed: f64) void {
    const to = engine.canvas() orelse return;
    to.shared.wishes.mouse_speed = @floatCast(speed);
}

pub fn volume(share: f64) void {
    const to = engine.canvas() orelse return;
    to.shared.wishes.volume = @floatCast(std.math.clamp(share, 0, 1));
}

pub fn press(key: anytype, usual: anytype) void {
    const to = engine.canvas() orelse return;
    to.shared.wishes.swaps.add(.{ .key = engine.keyOf(key), .in_place_of = engine.keyOf(usual) });
}

pub fn leave() void {
    const to = engine.canvas() orelse return;
    to.shared.wishes.leaves = true;
}
