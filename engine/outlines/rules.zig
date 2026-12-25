//! What a font wants to be done with letters that stand beside each other: which take another form, which become one, how far they are
//! apart, and where marks sit. These are the tables GSUB, GPOS and GDEF of OpenType. A font that needs a rule we do not know is refused.
const std = @import("std");
const Bytes = @import("bytes.zig").Bytes;

/// How a letter is joined to its neighbours.
pub const Form = enum { alone, end, middle, beginning, none };

pub const Letter = struct {
    letter: u16,
    form: Form = .none,
    kind: Kind = .unknown,
    /// How far it is to the next one, and how far it is moved from where it would stand.
    width: i32 = 0,
    moved: [2]i32 = .{ 0, 0 },
    /// It sits on that one, and `moved` is counted from there.
    sits_on: ?u16 = null,
    /// Letters that became one have a number together, and marks remember on which part of it they were.
    joined: u16 = 0,
    part: u8 = 0,
    part_count: u8 = 1,

    /// As GDEF counts them.
    pub const Kind = enum(u16) { unknown, base, joined, mark, component, _ };
};

/// The letters of one run, in the order in which they are read.
pub const Run = struct {
    room: []Letter,
    count: usize = 0,
    joined_count: u16 = 0,

    pub fn letters(self: *const Run) []Letter {
        return self.room[0..self.count];
    }

    fn remove(self: *Run, at: usize) void {
        std.mem.copyForwards(Letter, self.room[at .. self.count - 1], self.room[at + 1 .. self.count]);
        self.count -= 1;
    }
};

pub const Script = enum { arabic, other };

/// What is done to letters, one after the other. Forms are only given to those that are joined in that way.
const Feature = struct { name: *const [4]u8, form: ?Form = null, step: u8 = 0 };
const every_figure_as_wide: Feature = .{ .name = "tnum", .step = 7 };

/// The order for Arabic is Microsoft's, "Developing OpenType Fonts for Arabic Script". For others the font's own order counts.
const replacing = std.EnumArray(Script, []const Feature).init(.{
    .arabic = &.{
        .{ .name = "ccmp" },                             .{ .name = "locl" },
        .{ .name = "isol", .form = .alone, .step = 1 },  .{ .name = "fina", .form = .end, .step = 2 },
        .{ .name = "medi", .form = .middle, .step = 3 }, .{ .name = "init", .form = .beginning, .step = 4 },
        .{ .name = "rlig", .step = 5 },                  .{ .name = "calt", .step = 6 },
        .{ .name = "liga", .step = 7 },                  .{ .name = "clig", .step = 7 },
        every_figure_as_wide,
    },
    .other = &.{ .{ .name = "ccmp" }, .{ .name = "locl" }, .{ .name = "rlig" }, .{ .name = "calt" }, .{ .name = "liga" }, .{ .name = "clig" }, .{ .name = "tnum" } },
});
const placing: []const Feature = &.{ .{ .name = "kern" }, .{ .name = "mark" }, .{ .name = "mkmk" } };

const Lookup = struct { number: u16, form: ?Form, step: u8 };
const max_lookups = 48;

/// The lookups that a script needs, in the order in which they are done.
const Plan = struct {
    lookups: [max_lookups]Lookup = undefined,
    count: usize = 0,

    fn read(table: Bytes, script: Script, features: []const Feature) !Plan {
        var self: Plan = .{};
        if (table.isEmpty()) return self;
        const wanted = scriptOf(table.follow(4), script) orelse return self;
        const all = table.follow(6);

        for (0..wanted.number(4)) |i| {
            const entry = 2 + @as(usize, wanted.number(6 + i * 2)) * 6;
            const name = all.from(entry).all;
            const feature = for (features) |feature| {
                if (name.len >= 4 and std.mem.eql(u8, name[0..4], feature.name)) break feature;
            } else continue;

            const lookups = all.follow(entry + 4);
            for (0..lookups.number(2)) |n| {
                if (self.count == max_lookups) return error.TooManyRules;
                self.lookups[self.count] = .{ .number = lookups.number(4 + n * 2), .form = feature.form, .step = feature.step };
                self.count += 1;
            }
        }
        std.mem.sort(Lookup, self.lookups[0..self.count], {}, isEarlier);
        return self;
    }

    fn isEarlier(_: void, a: Lookup, b: Lookup) bool {
        return if (a.step != b.step) a.step < b.step else a.number < b.number;
    }
};

/// What the font says for this script, without any language.
fn scriptOf(scripts: Bytes, script: Script) ?Bytes {
    const names: []const *const [4]u8 = switch (script) {
        .arabic => &.{ "arab", "DFLT", "latn" },
        .other => &.{ "latn", "DFLT" },
    };
    for (names) |name| for (0..scripts.number(0)) |i| {
        const entry = scripts.from(2 + i * 6).all;
        if (entry.len < 6 or !std.mem.eql(u8, entry[0..4], name)) continue;
        const found = scripts.follow(2 + i * 6 + 4);
        return if (found.number(0) == 0) null else found.follow(0);
    };
    return null;
}

pub const Rules = struct {
    replaces: Bytes,
    places: Bytes,
    kinds: Bytes,
    /// Some rules look only at marks of one class, or at those in one of these lists.
    mark_classes: Bytes,
    mark_lists: Bytes,
    replacing: std.EnumArray(Script, Plan),
    placing: std.EnumArray(Script, Plan),

    pub fn read(replaces: Bytes, places: Bytes, about: Bytes) !Rules {
        var self: Rules = .{
            .replaces = replaces,
            .places = places,
            .kinds = pointAt(about, 4) orelse .{},
            .mark_classes = pointAt(about, 10) orelse .{},
            .mark_lists = if (about.long(0) < 0x10002) .{} else pointAt(about, 12) orelse .{},
            .replacing = undefined,
            .placing = undefined,
        };
        for (std.enums.values(Script)) |script| {
            self.replacing.set(script, try .read(replaces, script, replacing.get(script)));
            self.placing.set(script, try .read(places, script, placing));
        }
        try self.checkAll();
        return self;
    }

    /// So that nobody finds out in the middle of a game.
    fn checkAll(self: *const Rules) !void {
        for (std.enums.values(Script)) |script| {
            const replacing_plan = self.replacing.getPtrConst(script);
            for (replacing_plan.lookups[0..replacing_plan.count]) |lookup| try checkReplacing(.of(self.replaces, lookup.number));
            const placing_plan = self.placing.getPtrConst(script);
            for (placing_plan.lookups[0..placing_plan.count]) |lookup| try checkPlacing(.of(self.places, lookup.number));
        }
    }

    pub fn kindOf(self: *const Rules, letter: u16) Letter.Kind {
        return @fromBackingInt(classOf(self.kinds, letter));
    }

    /// Whether this letter can be joined to the one before it and to the one after it. Only the font knows its own forms.
    pub fn joins(self: *const Rules, letter: u16) struct { before: bool, after: bool } {
        return .{ .before = self.hasForm(letter, .end), .after = self.hasForm(letter, .beginning) };
    }

    fn hasForm(self: *const Rules, letter: u16, form: Form) bool {
        const plan = self.replacing.getPtrConst(.arabic);
        for (plan.lookups[0..plan.count]) |known| {
            if (known.form != form) continue;
            const lookup: Rule = .of(self.replaces, known.number);
            for (0..lookup.part_count) |i| if (placeIn(lookup.part(i).follow(2), letter) != null) return true;
        }
        return false;
    }

    /// Gives letters their forms, and makes one of those that belong together.
    pub fn replace(self: *const Rules, run: *Run, script: Script) void {
        const plan = self.replacing.getPtrConst(script);
        for (plan.lookups[0..plan.count]) |known| {
            const rule: Rule = .of(self.replaces, known.number);
            var at: usize = 0;
            while (at < run.count) : (at += 1) {
                const is_meant = known.form == null or run.room[at].form == known.form.?;
                if (is_meant and !self.skips(rule, run.room[at])) _ = self.replaceAt(run, rule, at);
            }
        }
    }

    fn replaceAt(self: *const Rules, run: *Run, rule: Rule, at: usize) bool {
        for (0..rule.part_count) |i| {
            const part = rule.part(i);
            const place = placeIn(if (rule.kind == context) part.follow(4) else part.follow(2), run.room[at].letter);
            const is_done = switch (rule.kind) {
                one_for_one => self.putAnother(run, part, at, place orelse continue),
                one_for_many => self.makeOne(run, rule, part.follow(6 + (place orelse continue) * 2), at),
                context => self.replaceAmong(run, rule, part, at),
                else => unreachable,
            };
            if (is_done) return true;
        }
        return false;
    }

    fn putAnother(self: *const Rules, run: *Run, part: Bytes, at: usize, place: usize) bool {
        const letter = &run.room[at];
        letter.letter = if (part.number(0) == 1) letter.letter +% part.number(4) else part.number(6 + place * 2);
        letter.kind = self.kindOf(letter.letter);
        return true;
    }

    /// The first list of letters that stands there becomes one letter. Marks between them stay, and remember where they were.
    fn makeOne(self: *const Rules, run: *Run, rule: Rule, set: Bytes, at: usize) bool {
        for (0..set.number(0)) |i| {
            const wanted = set.follow(2 + i * 2);
            const count = wanted.number(2);
            var places: [max_together]usize = undefined;
            places[0] = at;
            if (count > max_together or count == 0) continue;
            const is_there = for (1..count) |n| {
                places[n] = self.after(run, rule, places[n - 1]) orelse break false;
                if (run.room[places[n]].letter != wanted.number(4 + (n - 1) * 2)) break false;
            } else true;
            if (!is_there) continue;

            self.join(run, places[0..count], wanted.number(0));
            return true;
        }
        return false;
    }

    fn join(self: *const Rules, run: *Run, places: []const usize, letter: u16) void {
        const kind = self.kindOf(letter);
        const last = places[places.len - 1];
        var end = last + 1;
        while (end < run.count and run.room[end].kind == .mark) end += 1;

        // Marks that became one mark still sit where the first of them did.
        const is_for_marks = kind == .mark;
        if (!is_for_marks) {
            run.joined_count += 1;
            var part: u8 = 0;
            var next: usize = 0;
            for (run.room[places[0]..end], places[0]..) |*one, i| {
                if (next < places.len and places[next] == i) {
                    if (next > 0) part += run.room[places[next - 1]].part_count;
                    next += 1;
                } else if (one.kind == .mark) {
                    one.part = part + if (one.joined != 0) one.part else 0;
                    one.joined = run.joined_count;
                }
            }
            var part_count: u8 = 0;
            for (places) |place| part_count += run.room[place].part_count;
            run.room[places[0]].joined = run.joined_count;
            run.room[places[0]].part_count = part_count;
        }
        run.room[places[0]].letter = letter;
        run.room[places[0]].kind = kind;

        var left = places.len;
        while (left > 1) {
            left -= 1;
            run.remove(places[left]);
        }
    }

    /// Other rules are done to some of these letters, if they stand between the right ones.
    fn replaceAmong(self: *const Rules, run: *Run, rule: Rule, part: Bytes, at: usize) bool {
        const before = part.from(2);
        const here = before.from(2 + @as(usize, before.number(0)) * 2);
        const behind = here.from(2 + @as(usize, here.number(0)) * 2);
        const orders = behind.from(2 + @as(usize, behind.number(0)) * 2);

        const count = here.number(0);
        if (count == 0 or count > max_together) return false;
        var places: [max_together]usize = undefined;
        var next: ?usize = at;
        for (places[0..count], 0..) |*place, i| {
            place.* = next orelse return false;
            if (placeIn(part.follow(beginOf(here, part) + 2 + i * 2), run.room[place.*].letter) == null) return false;
            next = self.after(run, rule, place.*);
        }

        for (0..behind.number(0)) |i| {
            const place = next orelse return false;
            if (placeIn(part.follow(beginOf(behind, part) + 2 + i * 2), run.room[place].letter) == null) return false;
            next = self.after(run, rule, place);
        }
        var ahead = self.earlier(run, rule, at);
        for (0..before.number(0)) |i| {
            const place = ahead orelse return false;
            if (placeIn(part.follow(2 + 2 + i * 2), run.room[place].letter) == null) return false;
            ahead = self.earlier(run, rule, place);
        }

        for (0..orders.number(0)) |i| {
            const which = orders.number(2 + i * 4);
            if (which >= count) continue;
            const count_before = run.count;
            _ = self.replaceAt(run, .of(self.replaces, orders.number(4 + i * 4)), places[which]);
            const gone = count_before - run.count;
            for (places[which + 1 .. count]) |*place| place.* -= @min(place.*, gone);
        }
        return true;
    }

    /// Says where letters go: nearer to each other, and marks onto others.
    pub fn arrange(self: *const Rules, run: *Run, script: Script) void {
        const plan = self.placing.getPtrConst(script);
        for (plan.lookups[0..plan.count]) |known| {
            const rule: Rule = .of(self.places, known.number);
            for (0..run.count) |at| {
                if (self.skips(rule, run.room[at])) continue;
                for (0..rule.part_count) |i| {
                    const part = rule.part(i);
                    const is_done = switch (rule.kind) {
                        pairs => self.moveApart(run, rule, part, at),
                        mark_on_letter, mark_on_joined, mark_on_mark => self.putOn(run, rule, part, at),
                        else => unreachable,
                    };
                    if (is_done) break;
                }
            }
        }
    }

    fn moveApart(self: *const Rules, run: *Run, rule: Rule, part: Bytes, at: usize) bool {
        const covered = placeIn(part.follow(2), run.room[at].letter) orelse return false;
        const next = self.after(run, rule, at) orelse return false;
        const second = run.room[next].letter;
        const first_format = part.number(4);
        const second_format = part.number(6);
        const first_size = @as(usize, @popCount(first_format)) * 2;
        const size = first_size + @as(usize, @popCount(second_format)) * 2;

        if (part.number(0) == 1) {
            const set = part.follow(10 + covered * 2);
            const stride = 2 + size;
            var low: usize = 0;
            var high: usize = set.number(0);
            while (low < high) {
                const middle = (low + high) / 2;
                const entry = set.from(2 + middle * stride);
                const letter = entry.number(0);
                if (letter == second) {
                    move(&run.room[at], entry.from(2), first_format);
                    move(&run.room[next], entry.from(2 + first_size), second_format);
                    return true;
                }
                if (letter < second) low = middle + 1 else high = middle;
            }
            return false;
        }

        const row = classOf(part.follow(8), run.room[at].letter);
        const column = classOf(part.follow(10), second);
        const columns = part.number(14);
        if (row >= part.number(12) or column >= columns) return false;
        const entry = part.from(16 + (@as(usize, row) * columns + column) * size);
        move(&run.room[at], entry, first_format);
        move(&run.room[next], entry.from(first_size), second_format);
        return true;
    }

    /// The mark has a point, and what it sits on has one for each class of marks. Both come to the same place.
    fn putOn(self: *const Rules, run: *Run, rule: Rule, part: Bytes, at: usize) bool {
        const mark = &run.room[at];
        const mark_place = placeIn(part.follow(2), mark.letter) orelse return false;
        const under = self.underOf(run, rule, at) orelse return false;
        const below = run.room[under];
        const place_below = placeIn(part.follow(4), below.letter) orelse return false;

        const class_count = part.number(6);
        const marks = part.follow(8);
        const class = marks.number(2 + mark_place * 4);
        const point = marks.follow(2 + mark_place * 4 + 2);

        const others = part.follow(10);
        const their_point = if (rule.kind == mark_on_joined) found: {
            const joined = others.follow(2 + place_below * 2);
            const count = joined.number(0);
            if (count == 0) return false;
            const belongs = below.joined != 0 and mark.joined == below.joined;
            const which = if (belongs) @min(mark.part, count - 1) else count - 1;
            break :found pointAt(joined, 2 + (@as(usize, which) * class_count + class) * 2) orelse return false;
        } else pointAt(others, 2 + (place_below * class_count + class) * 2) orelse return false;

        mark.sits_on = @intCast(under);
        mark.moved = .{ @as(i32, their_point.signed(2)) - point.signed(2), @as(i32, their_point.signed(4)) - point.signed(4) };
        return true;
    }

    fn underOf(self: *const Rules, run: *const Run, rule: Rule, at: usize) ?usize {
        if (rule.kind == mark_on_mark) {
            const under = self.earlier(run, rule, at) orelse return null;
            const mark = run.room[at];
            const other = run.room[under];
            const is_on_same = mark.joined == other.joined and mark.part == other.part;
            return if (other.kind == .mark and is_on_same) under else null;
        }
        var under = at;
        while (under > 0) {
            under -= 1;
            if (run.room[under].kind != .mark) return under;
        }
        return null;
    }

    fn skips(self: *const Rules, rule: Rule, letter: Letter) bool {
        return switch (letter.kind) {
            .base => rule.flags.skips_bases,
            .joined => rule.flags.skips_joined,
            .mark => rule.flags.skips_marks or self.skipsMark(rule, letter.letter),
            else => false,
        };
    }

    fn skipsMark(self: *const Rules, rule: Rule, mark: u16) bool {
        if (rule.flags.has_mark_list) return placeIn(self.mark_lists.followLong(4 + @as(usize, rule.mark_list) * 4), mark) == null;
        return rule.flags.mark_class != 0 and classOf(self.mark_classes, mark) != rule.flags.mark_class;
    }

    fn after(self: *const Rules, run: *const Run, rule: Rule, at: usize) ?usize {
        for (at + 1..@max(at + 1, run.count)) |next| if (!self.skips(rule, run.room[next])) return next;
        return null;
    }

    fn earlier(self: *const Rules, run: *const Run, rule: Rule, at: usize) ?usize {
        var next = at;
        while (next > 0) {
            next -= 1;
            if (!self.skips(rule, run.room[next])) return next;
        }
        return null;
    }
};

const max_together = 16;

const one_for_one = 1;
const one_for_many = 4;
const context = 6;
const elsewhere_replacing = 7;

const pairs = 2;
const mark_on_letter = 4;
const mark_on_joined = 5;
const mark_on_mark = 6;
const elsewhere_placing = 9;

/// One lookup. Its parts are tried in their order until one fits.
const Rule = struct {
    table: Bytes,
    kind: u16,
    flags: Flags,
    part_count: u16,
    is_elsewhere: bool,
    mark_list: u16,

    const Flags = packed struct(u16) {
        for_cursive: bool,
        skips_bases: bool,
        skips_joined: bool,
        skips_marks: bool,
        has_mark_list: bool,
        _: u3,
        mark_class: u8,
    };

    fn of(table: Bytes, number: u16) Rule {
        const lookup = table.follow(8).follow(2 + @as(usize, number) * 2);
        const kind = lookup.number(0);
        const first = lookup.follow(6);
        // A part that is too far away for a short number is behind a long one.
        const is_elsewhere = first.number(0) == 1 and first.long(4) != 0 and
            (kind == elsewhere_replacing or kind == elsewhere_placing);
        return .{
            .table = lookup,
            .kind = if (is_elsewhere) first.number(2) else kind,
            .flags = @bitCast(lookup.number(2)),
            .part_count = lookup.number(4),
            .is_elsewhere = is_elsewhere,
            .mark_list = lookup.number(6 + @as(usize, lookup.number(4)) * 2),
        };
    }

    fn part(self: Rule, number: usize) Bytes {
        const found = self.table.follow(6 + number * 2);
        return if (self.is_elsewhere) found.followLong(4) else found;
    }
};

fn checkReplacing(rule: Rule) !void {
    for (0..rule.part_count) |i| {
        const format = rule.part(i).number(0);
        const is_known = switch (rule.kind) {
            one_for_one => format == 1 or format == 2,
            one_for_many => format == 1,
            context => format == 3,
            else => false,
        };
        if (!is_known) return error.UnknownRule;
    }
}

fn checkPlacing(rule: Rule) !void {
    for (0..rule.part_count) |i| {
        const format = rule.part(i).number(0);
        const is_known = switch (rule.kind) {
            pairs => format == 1 or format == 2,
            mark_on_letter, mark_on_joined, mark_on_mark => format == 1,
            else => false,
        };
        if (!is_known) return error.UnknownRule;
    }
}

/// Where `inner`, which is a later part of `outer`, begins in it.
fn beginOf(inner: Bytes, outer: Bytes) usize {
    return outer.all.len - inner.all.len;
}

fn pointAt(table: Bytes, at: usize) ?Bytes {
    return if (table.number(at) == 0) null else table.follow(at);
}

/// Which place a letter has in a list of letters.
fn placeIn(list: Bytes, letter: u16) ?usize {
    const is_ranges = list.number(0) == 2;
    var low: usize = 0;
    var high: usize = list.number(2);
    while (low < high) {
        const middle = (low + high) / 2;
        const entry = list.from(4 + middle * @as(usize, if (is_ranges) 6 else 2));
        const first = entry.number(0);
        const last = if (is_ranges) entry.number(2) else first;
        if (letter < first) high = middle else if (letter > last) low = middle + 1 else {
            return if (is_ranges) @as(usize, entry.number(4)) + (letter - first) else middle;
        }
    }
    return null;
}

/// 0 when the letter is not among them.
fn classOf(classes: Bytes, letter: u16) u16 {
    if (classes.number(0) == 1) {
        const first = classes.number(2);
        const is_there = letter >= first and letter - first < classes.number(4);
        return if (is_there) classes.number(6 + @as(usize, letter - first) * 2) else 0;
    }
    var low: usize = 0;
    var high: usize = classes.number(2);
    while (low < high) {
        const middle = (low + high) / 2;
        const entry = classes.from(4 + middle * 6);
        if (letter < entry.number(0)) high = middle else if (letter > entry.number(2)) low = middle + 1 else return entry.number(4);
    }
    return 0;
}

/// One bit of `format` for each number that is there: to the right, up, wider, higher, and four that change with the size.
fn move(letter: *Letter, value: Bytes, format: u16) void {
    var at: usize = 0;
    for (0..8) |bit| {
        if (format >> @intCast(bit) & 1 == 0) continue;
        const amount = value.signed(at);
        at += 2;
        switch (bit) {
            0 => letter.moved[0] += amount,
            1 => letter.moved[1] += amount,
            2 => letter.width += amount,
            else => {},
        }
    }
}
