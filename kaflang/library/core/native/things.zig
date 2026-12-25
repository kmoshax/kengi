//! Things that there is only one of. Others know where a thing is, and notice when it is gone.
const std = @import("std");
const process = @import("process.zig");
const show = @import("show.zig");
const List = @import("list.zig").List;

/// What every thing has, whatever else is in it.
pub const Header = struct {
    /// Another one for whoever is here next.
    life: u32 = 0,
    /// Different for every thing with the same name.
    number: u32 = 0,
    /// It goes as soon as everything that was sent has arrived.
    is_leaving: bool = false,
    /// It is in the middle of something, and may be waiting for others.
    is_busy: bool = false,
    leave: *const fn (*Header) void,
};

/// Where a thing is.
pub const At = struct {
    header: *Header,
    life: u32,

    pub fn isThere(self: At) bool {
        return self.header.life == self.life and !self.header.is_leaving;
    }
};

pub fn Thing(comptime Data: type) type {
    return struct {
        at: At,

        const Self = @This();
        pub const is_thing = true;

        const Place = struct { header: Header, data: Data };

        var living: std.ArrayList(Self) = .empty;
        var empty: std.ArrayList(*Place) = .empty;
        var made_count: u32 = 0;

        pub fn make(data: Data) Self {
            const place = empty.pop() orelse process.keep(Place{ .header = .{ .leave = leave }, .data = undefined });
            made_count += 1;
            place.header.number = made_count;
            place.data = data;

            const self: Self = .{ .at = .{ .header = &place.header, .life = place.header.life } };
            living.append(process.memory, self) catch @panic("there is no memory left");
            return self;
        }

        pub fn name(_: Self) []const u8 {
            return Data.kaf_name;
        }

        /// In the order in which they were made.
        pub fn all() List(Self) {
            var found: List(Self) = .{};
            for (living.items) |each| if (each.at.isThere()) found.append(each);
            return found;
        }

        pub fn held(self: Self) *Data {
            if (self.at.header.life != self.at.life) @panic("this " ++ Data.kaf_name ++ " is gone");
            const place: *Place = @fieldParentPtr("header", self.at.header);
            return &place.data;
        }

        fn leave(header: *Header) void {
            const index = for (living.items, 0..) |each, i| {
                if (each.at.header == header) break i;
            } else unreachable;
            _ = living.orderedRemove(index);

            header.life += 1;
            header.is_leaving = false;
            empty.append(process.memory, @fieldParentPtr("header", header)) catch @panic("there is no memory left");
        }
    };
}

/// Any thing of one kind. The table says how it answers.
pub fn Any(comptime Answers: type) type {
    return struct {
        at: At,
        table: *const Table,

        pub const is_thing = true;
        pub const Table = Answers;

        pub fn name(self: @This()) []const u8 {
            return self.table.name;
        }
    };
}

/// `Actor.all`: first all of the first thing, in the order in which they were made.
pub fn everyone(comptime Kind: type, comptime things: anytype) List(Kind) {
    var found: List(Kind) = .{};
    inline for (things) |each| {
        const Known, const table = each;
        for (Known.all().items) |thing| found.append(.{ .at = thing.at, .table = table });
    }
    return found;
}

/// What is gone counts as missing.
pub fn there(value: anytype) @TypeOf(value) {
    const inside = value orelse return null;
    const Value = @TypeOf(inside);
    const may_be_gone = comptime @typeInfo(Value) == .@"struct" and @hasDecl(Value, "is_thing");
    if (may_be_gone and !inside.at.isThere()) return null;
    return inside;
}

/// `entity as? Player`
pub fn known(comptime Known: type, of: anytype, table: @TypeOf(of.table)) ?Known {
    return if (of.table == table) .{ .at = of.at } else null;
}

/// What a state holds, while the thing is in it.
pub fn inState(state: anytype, comptime name: []const u8) ?@FieldType(@TypeOf(state), name) {
    return if (state == @field(std.meta.Tag(@TypeOf(state)), name)) @field(state, name) else null;
}

const Message = struct { sent: *anyopaque, arrive: *const fn (*anyopaque) void };

var messages: std.ArrayList(Message) = .empty;
var arrived_count: usize = 0;
var leaving: std.ArrayList(*Header) = .empty;
/// Messages wait until whoever is at work has finished.
var is_working = false;

pub fn send(handler: anytype, to: At, given: anytype) void {
    const Sent = struct {
        handler: @TypeOf(handler),
        to: At,
        given: @TypeOf(given),

        fn arrive(message: *anyopaque) void {
            const self: *@This() = @ptrCast(@alignCast(message));
            defer process.memory.destroy(self);
            if (!self.to.isThere()) return;
            const given_back = answer(self.handler, self.to, self.given);
            if (comptime mayFail(@TypeOf(given_back))) switch (given_back) {
                .good => {},
                .bad => |why| process.complain(show.join(.{why})),
            };
        }
    };
    const sent = process.keep(Sent{ .handler = handler, .to = to, .given = given });
    messages.append(process.memory, .{ .sent = sent, .arrive = Sent.arrive }) catch @panic("there is no memory left");
    if (!is_working) finish();
}

fn mayFail(comptime Given: type) bool {
    return @typeInfo(Given) == .@"union" and @hasField(Given, "bad");
}

/// Stays for the answer. What is sent meanwhile arrives later.
pub fn wait(handler: anytype, to: At, given: anytype) Answer(@TypeOf(handler)) {
    if (to.header.life != to.life) @panic("nobody is there to answer");
    if (to.header.is_busy) @panic("two that wait for each other would wait forever");

    const is_first = !is_working;
    is_working = true;
    defer if (is_first) finish();
    return answer(handler, to, given);
}

fn Answer(comptime Handler: type) type {
    return @typeInfo(@typeInfo(Handler).pointer.child).@"fn".return_type.?;
}

fn answer(handler: anytype, to: At, given: anytype) Answer(@TypeOf(handler)) {
    to.header.is_busy = true;
    defer to.header.is_busy = false;
    return @call(.auto, handler, .{to} ++ given);
}

/// Once this is done, nobody who knew the thing is in the middle of anything.
pub fn remove(at: At) void {
    if (!at.isThere()) return;
    at.header.is_leaving = true;
    leaving.append(process.memory, at.header) catch @panic("there is no memory left");
    if (!is_working) finish();
}

fn finish() void {
    is_working = true;
    defer is_working = false;
    while (arrived_count < messages.items.len) {
        const message = messages.items[arrived_count];
        arrived_count += 1;
        message.arrive(message.sent);
    }
    messages.clearRetainingCapacity();
    arrived_count = 0;

    for (leaving.items) |header| header.leave(header);
    leaving.clearRetainingCapacity();
}
