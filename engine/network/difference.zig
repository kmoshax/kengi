//! What the server says about the world, as what has changed in each row. Every message can be read alone: what is learnt about the numbers
//! in one of them is forgotten before the next.
const std = @import("std");
const hot = @import("hot");
const rows = @import("rows");
const coder = @import("coder.zig");
const Chance = coder.Chance;
const Tree = coder.Tree;
const Knowledge = rows.Knowledge;
const Sort = rows.Sort;

pub const History = @import("history.zig").History;
pub const Told = @import("told.zig").Told;
pub const Receipt = @import("receipt.zig").Receipt;
pub const choose = @import("told.zig").choose;

/// A row to tell somebody about, and the tick since which they do not know what has changed. 0 when they know nothing of it.
pub const Line = struct { row: u32, since: u32 };

/// Most numbers stay as they are, so it is first asked about so many of them at once.
const together = 8;

/// What both sides expect of a message while it is written or read.
pub const Book = struct {
    goes_on: Chance,
    gaps: Tree(16),
    ages: Tree(Knowledge.depth),
    /// By column, or by the first of those that are asked about at once.
    some_change: [rows.max_columns]Chance,
    changes: [rows.max_columns]Chance,
    /// How many bits a change has. Few columns change, so each of them is cleared by the first message that needs it.
    sizes: [rows.max_columns]Tree(64),
    cleared_by: [rows.max_columns]u32,
    message: u32,

    pub fn init(gpa: std.mem.Allocator) !*Book {
        const book = try gpa.create(Book);
        book.message = 0;
        @memset(&book.cleared_by, 0);
        return book;
    }

    fn begin(self: *Book) void {
        self.message += 1;
        self.goes_on, self.gaps, self.ages = .{ .{ .yes = 63 << 10, .seen = 4 }, .{}, .{} };
        @memset(&self.some_change, .{ .yes = 1 << 13, .seen = 1 });
        @memset(&self.changes, .{ .yes = 1 << 13, .seen = 1 });
    }

    fn sizesOf(self: *Book, column: usize) *Tree(64) {
        const sizes = &self.sizes[column];
        if (self.cleared_by[column] != self.message) sizes.* = .{};
        self.cleared_by[column] = self.message;
        return sizes;
    }
};

/// Marks the rows that are not as they were in the world before, and counts those in which somebody is or was.
pub const findChanged = hot.function("difference.findChanged", findChangedNow);

fn findChangedNow(changed: []u32, sorts: *const rows.Sorts, tick: u32, world: []const i64, before: ?[]const i64) u32 {
    var count: u32 = 0;
    for (sorts.all()) |*sort| {
        for (sort.first_row..sort.first_row + sort.count) |row| {
            const start = sort.start(@intCast(row));
            const now = world[start..][0..sort.width];
            const nobody_ever_was_there = now[0] == 0;
            if (nobody_ever_was_there) continue;

            count += 1;
            const is_same = if (before) |old| std.mem.eql(i64, now, old[start..][0..sort.width]) else false;
            if (!is_same) changed[row] = tick;
        }
    }
    return count;
}

pub const Written = struct { size: usize, lines: usize };

/// Writes as many of the `others` as fit, which have to be sorted. The first message about a tick begins with the player's own rows. `out`
/// needs room for the largest row there can be, because a message that is not full yet takes one more, however long that is.
pub const write = hot.function("difference.write", writeNow);

fn writeNow(out: []u8, full: usize, own: ?[]const Line, others: []const Line, history: *const History, book: *Book) Written {
    book.begin();
    var writer: coder.Writer = .{ .out = out };
    writer.bits(@intFromBool(own != null), 1);
    if (own) |lines| for (lines) |line| writeLine(&writer, line, history, book);

    var last: u32 = 0;
    const count = for (others, 0..) |line, number| {
        if (writer.len > full) break number;
        writer.answer(&book.goes_on, true);
        writer.number(&book.gaps, line.row + 1 - last);
        writeLine(&writer, line, history, book);
        last = line.row + 1;
    } else others.len;
    writer.answer(&book.goes_on, false);
    return .{ .size = writer.done().len, .lines = count };
}

fn writeLine(writer: *coder.Writer, line: Line, history: *const History, book: *Book) void {
    const sort = history.sorts.of(line.row).?;
    const start = sort.start(line.row);
    const now = history.at(history.tick).?[start..][0..sort.width];
    const before = if (history.at(line.since)) |world| world[start..][0..sort.width] else null;
    writer.choice(&book.ages, if (before == null) 0 else (history.tick - line.since) / rows.every);

    var first: usize = 0;
    while (first < now.len) : (first += together) {
        const end = @min(first + together, now.len);
        const changes = for (first..end) |place| {
            if (changeOf(now, before, place) != 0) break true;
        } else false;
        writer.answer(&book.some_change[sort.first_column + first], changes);
        if (changes) for (first..end) |place| writeChange(writer, changeOf(now, before, place), sort.first_column + place, book);
    }
}

fn changeOf(now: []const i64, before: ?[]const i64, place: usize) i64 {
    return now[place] -% if (before) |old| old[place] else 0;
}

fn writeChange(writer: *coder.Writer, change: i64, column: usize, book: *Book) void {
    writer.answer(&book.changes[column], change != 0);
    if (change == 0) return;

    writer.bits(@intFromBool(change < 0), 1);
    writer.number(book.sizesOf(column), @abs(change));
}

/// The tick that a message is about, who gets it, and the tick at which they see the world meanwhile.
pub const Arrival = struct { tick: u32, me: u32, showing: u32 };

/// Takes a message into what is known. Gives whether it was the first about its tick, with our own rows.
pub const read = hot.function("difference.read", readNow);

fn readNow(data: []const u8, arrival: Arrival, sorts: *const rows.Sorts, knowledge: *Knowledge, book: *Book) error{BadPacket}!bool {
    book.begin();
    var reader: coder.Reader = .of(data);
    const is_first = reader.bits(1) == 1;
    if (is_first) for (sorts.all()) |*sort| {
        const is_ours = sort.is_played and arrival.me < sort.count;
        if (is_ours) try readLine(&reader, sort, sort.first_row + arrival.me, arrival, knowledge, book);
    };

    var next: u64 = 0;
    while (reader.answer(&book.goes_on)) {
        next += reader.number(&book.gaps);
        const row = std.math.cast(u32, next - 1) orelse return error.BadPacket;
        const sort = sorts.of(row) orelse return error.BadPacket;
        try readLine(&reader, sort, row, arrival, knowledge, book);
    }
    return is_first;
}

fn readLine(reader: *coder.Reader, sort: *const Sort, row: u32, arrival: Arrival, knowledge: *Knowledge, book: *Book) error{BadPacket}!void {
    const age = reader.choice(&book.ages) * rows.every;
    if (age >= arrival.tick) return error.BadPacket;
    knowledge.goOn(sort, row, arrival.showing, arrival.tick);
    const before = if (age == 0) null else knowledge.stood(sort, row, arrival.tick - age) orelse return error.BadPacket;

    const now = knowledge.at(sort, row, arrival.tick);
    var first: usize = 0;
    while (first < now.len) : (first += together) {
        const changes = reader.answer(&book.some_change[sort.first_column + first]);
        for (first..@min(first + together, now.len)) |place| {
            const change = if (changes) readChange(reader, sort.first_column + place, book) else 0;
            now[place] = change +% if (before) |known| known[place] else 0;
        }
    }
    if (reader.isOver()) return error.BadPacket;
    knowledge.learn(row, arrival.tick);
}

fn readChange(reader: *coder.Reader, column: usize, book: *Book) i64 {
    if (!reader.answer(&book.changes[column])) return 0;

    const is_less = reader.bits(1) == 1;
    const change: i64 = @bitCast(reader.number(book.sizesOf(column)));
    return if (is_less) -%change else change;
}
