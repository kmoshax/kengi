//! Things that there is only one of. Others know where a thing is, and notice when it is gone.
const std = @import("std");
const moments = @import("moments.zig");
const owning = @import("owning.zig");
const process = @import("process.zig");
const show = @import("show.zig");
const turns = @import("turns.zig");
const mayFail = @import("result.zig").mayFail;
const List = @import("list.zig").List;
const Turn = turns.Turn;

/// What every thing has, whatever else is in it.
pub const Header = struct {
    /// Another one for whoever is here next.
    life: u32 = 0,
    /// Different for every thing with the same name.
    number: u32 = 0,
    /// It goes as soon as nobody is left who may still know it.
    is_leaving: bool = false,
    leaving: moments.Leaving,
    /// A thing does one job at a time. This one does it, and may be waiting for others.
    at_work: ?*turns.Worker = null,
    /// The first of the line is let in, and comes next.
    is_promised: bool = false,
    /// Those who come after that.
    line: turns.Line = .{},

    fn isBusy(self: *const Header) bool {
        return self.at_work != null or self.is_promised;
    }

    fn letIn(self: *Header) void {
        self.at_work = turns.now;
        self.is_promised = false;
    }

    /// The next one can come.
    fn finish(self: *Header) void {
        self.at_work = null;
        if (!turns.is_slow) return;
        const turn = self.line.next();
        self.is_promised = turn != null;
        if (turn) |next| turns.ready.addFirst(next);
    }

    /// Whoever comes still finds out that nobody is here any more.
    fn sendAway(self: *Header) void {
        while (self.line.next()) |turn| turns.ready.add(turn);
        self.is_promised = false;
    }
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
        const sent = keep(Sent{ .handler = handler, .to = self, .given = given, .knows = Sent.known(given) });
        turns.ready.add(&sent.turn);
        if (!turns.now.is_working) turns.letOthersWork();
    }

    /// Stays for the answer. What is sent meanwhile arrives later.
    pub fn wait(self: At, handler: anytype, given: anytype) Answer(@TypeOf(handler)) {
        const worker = turns.now;
        if (worker.is_working) return self.waitInside(handler, given);

        // This is `main`, and nothing had begun.
        worker.is_working = true;
        worker.knows = moments.begin();
        defer {
            moments.finish(worker.knows.?);
            worker.knows = null;
            worker.is_working = false;
            turns.letOthersWork();
        }
        return self.waitInside(handler, given);
    }

    fn waitInside(self: At, handler: anytype, given: anytype) Answer(@TypeOf(handler)) {
        const known = if (@typeInfo(@TypeOf(handler)) == .optional) handler orelse return owning.discard(given) else handler;
        const header = self.header;
        if (header.life != self.life) @panic("nobody is there to answer");
        if (header.isBusy()) self.standInLine();
        header.letIn();
        defer header.finish();
        return @call(.auto, known, .{self} ++ given);
    }

    fn standInLine(self: At) void {
        const worker = turns.now;
        if (!turns.is_slow or worker.isNeededIn(self.header)) @panic("two that wait for each other would wait forever");
        worker.waits_for = self.header;
        self.header.line.add(&worker.turn);
        turns.stay();
        worker.waits_for = null;
    }

    /// It is gone for everybody at once. What it holds stays until whoever may still know it has finished.
    pub fn remove(self: At) void {
        if (!self.isThere()) return;
        self.header.is_leaving = true;
        moments.remove(&self.header.leaving);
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
            const place = empty.pop() orelse keep(Place{ .header = .{ .leaving = .{ .leave = leave } }, .data = undefined });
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

        fn leave(leaving: *moments.Leaving) void {
            const header: *Header = @alignCast(@fieldParentPtr("leaving", leaving));
            const index = for (living.items, 0..) |each, i| {
                if (each.at.header == header) break i;
            } else unreachable;
            _ = living.orderedRemove(index);

            // Others may still ask whether it is there, so only what it holds is given back.
            const place: *Place = @alignCast(@fieldParentPtr("header", header));
            owning.drop(&place.data);
            header.sendAway();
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
        turn: Turn = .{ .take = arrive },
        handler: Handler,
        to: At,
        given: Given,
        /// Only when it holds things that may be removed before it arrives.
        knows: ?moments.Moment,
        /// It stood in the line, and nobody else may come before it.
        is_let_in: bool = false,

        const Self = @This();

        fn known(given: Given) ?moments.Moment {
            if (comptime !owning.mayHoldThings(Given)) return null;
            const sender = turns.now.knows orelse return moments.begin();
            return if (owning.holdsWhatIsGone(given)) moments.join(sender) else moments.begin();
        }

        fn arrive(turn: *Turn) void {
            const self: *Self = @fieldParentPtr("turn", turn);
            const header = self.to.header;
            const is_there = self.to.isThere();
            if (is_there and header.isBusy() and !self.is_let_in) {
                self.is_let_in = true;
                return header.line.add(turn);
            }

            const worker = turns.now;
            worker.knows = self.knows orelse moments.begin();
            if (is_there) {
                header.letIn();
                self.runHandler();
                header.finish();
            } else {
                owning.discard(self.given);
                if (self.is_let_in and header.life == self.to.life) header.finish();
            }
            process.lasting.destroy(self);
            moments.finish(worker.knows.?);
            worker.knows = null;
        }

        fn runHandler(self: *Self) void {
            const handler = if (@typeInfo(Handler) == .optional) self.handler orelse return owning.discard(self.given) else self.handler;
            var given_back = @call(.auto, handler, .{self.to} ++ self.given);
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

/// What is still there when the program ends is only given back when somebody watches.
var endings: std.ArrayList(*const fn () void) = .empty;

pub fn end() void {
    for (endings.items) |giveBack| giveBack();
    endings.deinit(process.lasting);
}

fn keep(value: anytype) *@TypeOf(value) {
    const place = process.lasting.create(@TypeOf(value)) catch @panic("there is no memory left");
    place.* = value;
    return place;
}

fn addTo(list: anytype, item: @typeInfo(@FieldType(@typeInfo(@TypeOf(list)).pointer.child, "items")).pointer.child) void {
    list.append(process.lasting, item) catch @panic("there is no memory left");
}
