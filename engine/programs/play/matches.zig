//! Which match the window shows. It begins with the one from the command line, or with nothing but the menu of the game, and goes on with
//! whatever that asks for. The server of a match of our own is a program beside this one.
const std = @import("std");
const client = @import("client");
const levels = @import("levels");
const net = @import("network");
const words = @import("words");
const File = @import("bridge").File;
const MatchWish = @import("bridge").MatchWish;

/// What the server that the command line describes may have been told about its own match, and not about others.
const only_for_the_first = [_][]const u8{ "save", "port" };

pub const Matches = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    options: *client.Options,
    start: *client.Start,
    hearing: *client.Hearing,
    /// The words that start a server on this computer. None when it is not known which program that is.
    command: []const []const u8,
    neighbour: ?client.Neighbour = null,
    /// The file of the level that was read first.
    first: File = .{},
    /// Of the wish that was heard last.
    edition: u32 = 0,

    /// The match that the command line describes. Only its server knows the level, because a match that was saved may be anywhere.
    pub fn startUsual(self: *Matches) !void {
        self.neighbour = try .start(self.io, self.command);
        self.beginIn(try .of(try self.neighbour.?.level()));
    }

    fn beginIn(self: *Matches, level: File) void {
        self.first = level;
        self.options.map = self.first.whole();
        self.start.has_match = true;
        self.start.knows_match = true;
    }

    /// Waits until the server has saved what it has to.
    pub fn end(self: *Matches) void {
        if (self.neighbour) |*server| server.end();
        self.neighbour = null;
    }

    /// After the game has said what is in the next picture.
    pub fn follow(self: *Matches) !void {
        if (!self.start.knows_match) return self.begin();
        self.goOn() catch |reason| try self.lose(reason);
    }

    /// A game that has nothing to show before a match gets the usual one.
    fn begin(self: *Matches) !void {
        const matches = &self.start.player.host.shared.matches;
        if (!matches.is_asked) return self.startUsual();

        const wish = &matches.wish;
        const is_own = wish.edition > 0 and wish.where == .here;
        self.start.plays = !wish.only_looks;
        if (is_own) {
            self.edition = wish.edition;
            return self.beginIn(try self.startOwn(wish));
        }
        self.options.map = "";
        self.start.knows_match = true;
    }

    fn goOn(self: *Matches) !void {
        const start = self.start;
        const wish = &start.player.host.shared.matches.wish;
        if (wish.edition != self.edition) return if (start.canChange()) self.change(wish);
        if (start.server == null) if (self.neighbour) |*server| {
            start.server = try server.address();
        };
        if (start.player.hasLost()) return error.NoConnection;
        if (start.player.nextLevel()) |level| {
            self.hearing.rest();
            try start.follow(level);
        }
    }

    fn change(self: *Matches, wish: *const MatchWish) !void {
        self.edition = wish.edition;
        self.hearing.rest();
        self.end();
        self.start.plays = !wish.only_looks;
        switch (wish.where) {
            .elsewhere => try self.start.change(try addressIn(wish.name.whole()), null),
            .here => {
                const level = try self.startOwn(wish);
                try self.start.change(null, level.name());
            },
        }
    }

    /// Gives the file of the level.
    fn startOwn(self: *Matches, wish: *const MatchWish) !File {
        if (self.command.len == 0) return error.NoServerProgram;
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const file = try levels.named(self.gpa, self.io, self.options.folders(), wish.name.whole());

        var command: std.ArrayList([]const u8) = .empty;
        try command.append(arena.allocator(), self.command[0]);
        try words.addWithout(arena.allocator(), &command, self.command[1..], &only_for_the_first);
        const bots = try std.fmt.allocPrint(arena.allocator(), "{d}", .{wish.bots});
        try command.appendSlice(arena.allocator(), &.{ "--map", file.whole(), "--bots", bots });
        if (wish.rules.whole().len > 0) try command.appendSlice(arena.allocator(), &.{ "--rules", wish.rules.whole() });
        if (wish.is_open) try command.appendSlice(arena.allocator(), &.{ "--port", std.fmt.comptimePrint("{d}", .{net.default_port}) });
        self.neighbour = try .start(self.io, command.items);
        return file;
    }

    /// Whoever has a menu hears of it there, and can choose another one.
    fn lose(self: *Matches, reason: anyerror) !void {
        if (!self.start.player.host.shared.matches.is_asked) return reason;
        std.log.err("the match is lost: {t}", .{reason});
        if (self.start.has_hearing) self.hearing.rest();
        self.end();
        try self.start.lose();
    }

    /// With a port after a colon, or without one.
    fn addressIn(text: []const u8) !net.Address {
        const host, const port = std.mem.cutScalar(u8, text, ':') orelse .{ text, "" };
        return .parse(host, if (port.len == 0) net.default_port else try std.fmt.parseInt(u16, port, 10));
    }
};
