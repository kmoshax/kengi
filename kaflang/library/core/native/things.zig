//! Things that there is only one of. Others know where a thing is, and notice when it is gone.
const std = @import("std");
const owning = @import("owning.zig");
const process = @import("process.zig");
const show = @import("show.zig");
const List = @import("list.zig").List;

/// What every thing has, whatever else is in it.
const Header = struct {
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

/// Where a thing is, and how it is reached there.
pub const At = struct {
    header: *Header,
    life: u32,

    pub fn isThere(self: At) bool {
        return self.header.life == self.life and !self.header.is_leaving;
    }

    /// It arrives when whoever is at work has finished. Nothing happens where nobody handles it.
    /// What is given belongs to the message, and then to the handler.
    pub fn send(self: At, handler: anytype, given: anytype) void {
        const Sent = Message(@TypeOf(handler), @TypeOf(given));
        const sent = keep(Sent{ .handler = handler, .to = self, .given = given });
        addTo(&messages, .{ .sent = sent, .arrive = Sent.arrive });
        if (!is_working) finish();
    }

    /// Stays for the answer. What is sent meanwhile arrives later.
    pub fn wait(self: At, handler: anytype, given: anytype) Answer(@TypeOf(handler)) {
        if (self.header.life != self.life) @panic("nobody is there to answer");
        if (self.header.is_busy) @panic("two that wait for each other would wait forever");

        const is_first = !is_working;
        is_working = true;
        defer if (is_first) finish();
        return self.answer(handler, given);
    }

    /// Once this is done, nobody who knew the thing is in the middle of anything.
    pub fn remove(self: At) void {
        if (!self.isThere()) return;
        self.header.is_leaving = true;
        addTo(&leaving, self.header);
        if (!is_working) finish();
    }

    fn answer(self: At, handler: anytype, given: anytype) Answer(@TypeOf(handler)) {
        const known = if (@typeInfo(@TypeOf(handler)) == .optional) handler orelse return owning.discard(given) else handler;
        self.header.is_busy = true;
        defer self.header.is_busy = false;
        return @call(.auto, known, .{self} ++ given);
    }
};

/// A library that keeps things itself does not know that what is sent has an owner.
/// So it only hears of messages that somebody receives.
pub fn send(at: anytype, handler: anytype, given: anytype) void {
    const is_handled = @typeInfo(@TypeOf(handler)) != .optional or handler != null;
    if (is_handled and at.isThere()) at.send(handler, given) else owning.discard(given);
}

fn Answer(comptime Handler: type) type {
    const Known = if (@typeInfo(Handler) == .optional) std.meta.Child(Handler) else Handler;
    return @typeInfo(std.meta.Child(Known)).@"fn".return_type.?;
}

/// `Made` says what one holds, what it is called, and how it answers.
pub fn Thing(comptime Made: type) type {
    return struct {
        at: At,

        const Self = @This();
        pub const is_thing = true;
        pub const table = &Made.table;

        const Place = struct { header: Header, data: Made.Data };

        var living: std.ArrayList(Self) = .empty;
        var empty: std.ArrayList(*Place) = .empty;
        var made_count: u32 = 0;

        pub fn make(data: Made.Data) Self {
            const place = empty.pop() orelse keep(Place{ .header = .{ .leave = leave }, .data = undefined });
            if (process.is_watching_memory and made_count == 0) addTo(&endings, giveBack);
            made_count += 1;
            place.header.number = made_count;
            place.data = data;

            const self: Self = .{ .at = .{ .header = &place.header, .life = place.header.life } };
            addTo(&living, self);
            return self;
        }

        pub fn name(_: Self) []const u8 {
            return Made.name;
        }

        pub fn number(self: Self) u32 {
            return self.at.header.number;
        }

        /// In the order in which they were made.
        pub fn all() List(Self) {
            var found: List(Self) = .{};
            for (living.items) |each| if (each.at.isThere()) found.append(each);
            return found;
        }

        pub fn held(self: Self) *Made.Data {
            if (self.at.header.life != self.at.life) @panic("this " ++ Made.name ++ " is gone");
            const place: *Place = @alignCast(@fieldParentPtr("header", self.at.header));
            return &place.data;
        }

        fn leave(header: *Header) void {
            const index = for (living.items, 0..) |each, i| {
                if (each.at.header == header) break i;
            } else unreachable;
            _ = living.orderedRemove(index);

            // Others may still ask whether it is there, so only what it holds is given back.
            const place: *Place = @alignCast(@fieldParentPtr("header", header));
            owning.drop(&place.data);
            header.life += 1;
            header.is_leaving = false;
            addTo(&empty, place);
        }

        fn giveBack() void {
            for (living.items) |each| {
                owning.drop(each.held());
                process.lasting.destroy(@as(*Place, @alignCast(@fieldParentPtr("header", each.at.header))));
            }
            for (empty.items) |place| process.lasting.destroy(place);
            living.deinit(process.lasting);
            empty.deinit(process.lasting);
        }
    };
}

/// Any thing of one kind. The table says how it answers.
pub fn Any(comptime Kind: type) type {
    return struct {
        at: At,
        table: *const Table,

        const Self = @This();
        pub const is_thing = true;
        pub const Table = Kind.Table;

        pub fn name(self: Self) []const u8 {
            return self.table.name;
        }

        pub fn number(self: Self) u32 {
            return self.at.header.number;
        }

        /// First all of the first thing, in the order in which they were made.
        pub fn all() List(Self) {
            var found: List(Self) = .{};
            inline for (Kind.things) |Known| {
                var known_things = Known.all();
                defer known_things.drop();
                for (known_things.items) |thing| found.append(.{ .at = thing.at, .table = Known.table });
            }
            return found;
        }

        /// `entity as? Player`
        pub fn known(self: Self, comptime Known: type) ?Known {
            return if (self.table == Known.table) .{ .at = self.at } else null;
        }
    };
}

/// What is gone counts as missing.
pub fn there(value: anytype) @TypeOf(value) {
    const inside = value orelse return null;
    const Value = @TypeOf(inside);
    const may_be_gone = comptime @typeInfo(Value) == .@"struct" and @hasDecl(Value, "is_thing");
    if (may_be_gone and !inside.at.isThere()) return null;
    return inside;
}

/// What a state holds, while the thing is in it.
pub fn inState(state: anytype, comptime name: []const u8) ?@FieldType(@TypeOf(state), name) {
    return if (state == @field(std.meta.Tag(@TypeOf(state)), name)) @field(state, name) else null;
}

fn Message(comptime Handler: type, comptime Given: type) type {
    return struct {
        handler: Handler,
        to: At,
        given: Given,

        fn arrive(message: *anyopaque) void {
            const self: *@This() = @ptrCast(@alignCast(message));
            defer process.lasting.destroy(self);
            if (!self.to.isThere()) return owning.discard(self.given);
            var given_back = self.to.answer(self.handler, self.given);
            defer owning.drop(&given_back);
            if (comptime mayFail(@TypeOf(given_back))) switch (given_back) {
                .good => {},
                .bad => |why| {
                    var words = show.join(.{why});
                    defer words.drop();
                    process.complain(words);
                },
            };
        }
    };
}

fn mayFail(comptime Given: type) bool {
    return @typeInfo(Given) == .@"union" and @hasField(Given, "bad");
}

const Waiting = struct { sent: *anyopaque, arrive: *const fn (*anyopaque) void };

var messages: std.ArrayList(Waiting) = .empty;
var arrived_count: usize = 0;
var leaving: std.ArrayList(*Header) = .empty;
/// Messages wait until whoever is at work has finished.
var is_working = false;

/// What is still there when the program ends is only given back when somebody watches.
var endings: std.ArrayList(*const fn () void) = .empty;

pub fn end() void {
    for (endings.items) |giveBack| giveBack();
    endings.deinit(process.lasting);
    messages.deinit(process.lasting);
    leaving.deinit(process.lasting);
}

fn keep(value: anytype) *@TypeOf(value) {
    const place = process.lasting.create(@TypeOf(value)) catch @panic("there is no memory left");
    place.* = value;
    return place;
}

fn addTo(list: anytype, item: @typeInfo(@FieldType(@typeInfo(@TypeOf(list)).pointer.child, "items")).pointer.child) void {
    list.append(process.lasting, item) catch @panic("there is no memory left");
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
