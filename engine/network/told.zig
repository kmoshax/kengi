const std = @import("std");
const hot = @import("hot");
const rows = @import("rows");
const History = @import("history.zig").History;
const Line = @import("difference.zig").Line;
const Receipt = @import("receipt.zig").Receipt;

/// What one player has been told of the world.
///
/// Nothing is ever sent a second time. When a message is lost, the player still lacks what was in it, so they are told of the same rows
/// again, but as they are by then.
pub const Told = struct {
    /// The last tick at which the player certainly knows how each row was, or 0. As long as a row stays as it is, that is now.
    known: [rows.max_rows]u32,
    /// Of which tick the last message about each row was, if it is not lost.
    sent: [rows.max_rows]u32,
    /// How many rows there were when the player began to know nothing, and whether they have so many now.
    rows_to_know: ?u32,
    knows_all: bool,
    messages: [most_on_their_way]Message,
    last_message: u32,
    /// How much room a row takes, on average.
    row_size: f32,
    /// How many rows were in all messages, and in those that never arrived.
    row_count: u64,
    lost_count: u64,

    const most_on_their_way = 128;
    pub const most_in_message = 1024;

    /// A message is lost when another one that was sent so many ticks later has arrived.
    const patience = 2 * rows.every;

    const Message = struct {
        number: u32,
        tick: u32,
        state: enum { empty, on_its_way, arrived, lost },
        count: u32,
        rows: [most_in_message]u16,

        fn holds(self: *const Message) []const u16 {
            return self.rows[0..self.count];
        }
    };

    pub fn begin(self: *Told) void {
        self.last_message, self.row_count, self.lost_count = .{ 0, 0, 0 };
        self.row_size = 64;
    }

    /// The player knows nothing any more. Messages that are on their way do not count.
    pub fn forget(self: *Told) void {
        @memset(&self.known, 0);
        @memset(&self.sent, 0);
        self.rows_to_know, self.knows_all = .{ null, false };
        for (&self.messages) |*message| message.state = .empty;
    }

    /// The rows that the player plays. They are in every world that is sent, changed or not.
    pub fn chooseOwn(self: *Told, lines: *[rows.max_sorts]Line, history: *const History, me: u32) []const Line {
        var count: usize = 0;
        for (history.sorts.all()) |*sort| if (sort.is_played and me < sort.count) {
            const row = sort.first_row + me;
            lines[count] = self.lineOf(row, history.tick);
            self.sent[row] = history.tick;
            count += 1;
        };
        return lines[0..count];
    }

    fn lineOf(self: *const Told, row: u32, now: u32) Line {
        const known = self.known[row];
        return .{ .row = row, .since = if (known + rows.Knowledge.reach >= now) known else 0 };
    }

    /// For as many other rows as probably fit into so many bytes.
    pub fn roomIn(self: *const Told, lines: []Line, size: usize) []Line {
        const fitting: usize = @intFromFloat(@as(f32, @floatFromInt(size)) / self.row_size);
        return lines[0..std.math.clamp(fitting, 1, lines.len)];
    }

    /// Writes down what was in the next message, and gives its number.
    pub fn send(self: *Told, tick: u32, own: []const Line, others: []const Line, size: usize) u32 {
        self.last_message += 1;
        const message = &self.messages[self.last_message % most_on_their_way];
        if (message.state == .on_its_way) self.lose(message);

        message.number, message.tick, message.state, message.count = .{ self.last_message, tick, .on_its_way, 0 };
        for ([_][]const Line{ own, others }) |lines| for (lines) |line| {
            message.rows[message.count] = @intCast(line.row);
            message.count += 1;
            self.sent[line.row] = tick;
        };
        self.row_count += message.count;

        const row_size = @as(f32, @floatFromInt(size)) / @as(f32, @floatFromInt(@max(1, message.count)));
        self.row_size += (row_size - self.row_size) * 0.1;
        return self.last_message;
    }

    /// The player has said what has arrived.
    pub fn hear(self: *Told, receipt: Receipt) void {
        var newest: u32 = 0;
        for (&self.messages) |*message| {
            if (message.state == .empty or !receipt.has(message.number)) continue;
            newest = @max(newest, message.tick);
            if (message.state != .arrived) self.arrive(message);
        }
        for (&self.messages) |*message| {
            if (message.state == .on_its_way and message.tick + patience <= newest) self.lose(message);
        }
    }

    /// How much of what the player was told never arrived, in percent.
    pub fn shareLost(self: *const Told) f32 {
        return @as(f32, @floatFromInt(self.lost_count)) * 100 / @as(f32, @floatFromInt(@max(1, self.row_count)));
    }

    fn arrive(self: *Told, message: *Message) void {
        if (message.state == .lost) self.lost_count -= message.count;
        message.state = .arrived;
        for (message.holds()) |row| self.known[row] = @max(self.known[row], message.tick);
    }

    fn lose(self: *Told, message: *Message) void {
        message.state = .lost;
        self.lost_count += message.count;
        for (message.holds()) |row| {
            const was_last = self.sent[row] == message.tick;
            if (was_last) self.sent[row] = self.known[row];
        }
    }
};

/// Finds the other rows that a player has to be told of, sorted. When there are more than fit into `lines`, those come first that have
/// waited longest, so nothing waits forever.
pub const choose = hot.function("told.choose", chooseNow);

fn chooseNow(lines: []Line, told: *Told, history: *const History) []const Line {
    var room: [rows.max_rows]u16 = undefined;
    const changed = findUnknown(&room, told, history);
    const patient = if (changed.len > lines.len) longestWaiting(changed, told, history.tick, lines.len) else Patient{};

    var left = patient.count;
    var count: usize = 0;
    for (changed) |row| {
        const waited = waitedFor(told, history.tick, row);
        if (waited < patient.waited) continue;
        if (waited == patient.waited) {
            if (left == 0) continue;
            left -= 1;
        }
        lines[count] = told.lineOf(row, history.tick);
        count += 1;
    }
    return lines[0..count];
}

/// The rows that have changed since the player was told of them. Of all others that they know, they know how those are now.
fn findUnknown(room: *[rows.max_rows]u16, told: *Told, history: *const History) []const u16 {
    var count: usize = 0;
    var known_count: u32 = 0;
    for (history.changed[0..history.sorts.rowCount()], 0..) |changed, row| {
        const is_known = told.known[row] != 0;
        known_count += @intFromBool(is_known);

        const is_up_to_date = is_known and told.known[row] >= changed;
        if (is_up_to_date) told.known[row] = history.tick;
        if (is_up_to_date or changed <= told.sent[row]) continue;
        room[count] = @intCast(row);
        count += 1;
    }

    if (told.rows_to_know == null) told.rows_to_know = history.row_count;
    if (known_count >= told.rows_to_know.?) told.knows_all = true;
    return room[0..count];
}

const longest = 255;

fn waitedFor(told: *const Told, now: u32, row: u16) u32 {
    return @min((now - told.sent[row]) / rows.every, longest);
}

/// Whoever has waited longer than this comes first, and then so many of those that have waited just as long.
const Patient = struct { waited: u32 = 0, count: usize = std.math.maxInt(usize) };

fn longestWaiting(changed: []const u16, told: *const Told, now: u32, most: usize) Patient {
    var counts: [longest + 1]usize = @splat(0);
    for (changed) |row| counts[waitedFor(told, now, row)] += 1;

    var left = most;
    var waited: u32 = longest;
    while (counts[waited] < left) : (waited -= 1) left -= counts[waited];
    return .{ .waited = waited, .count = left };
}
