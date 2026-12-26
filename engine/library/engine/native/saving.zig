//! The world as rows of numbers, in memory that belongs to the engine. Other computers get them, and so does the next program when this
//! one crashes or its code changes.
const std = @import("std");
const bridge = @import("bridge");
const work = @import("work.zig");
const worlds = @import("world.zig");
const written = @import("written.zig");
const Part = written.Part;
const rows = bridge.rows;
const things = worlds.things;

fn Place(comptime Known: type) type {
    return worlds.Pool(Known).Place;
}

/// Its life, and then what it holds.
fn widthOf(comptime Known: type) u32 {
    return 1 + written.widthOf(Known.Data);
}

const sorts = list: {
    var list: [things.len]rows.Sort = undefined;
    var number: u32 = 0;
    var row: u32 = 0;
    var column: u32 = 0;
    for (things, &list) |Known, *sort| {
        sort.* = .{
            .first_number = number,
            .first_row = row,
            .first_column = column,
            .width = widthOf(Known),
            .count = Known.max,
            .is_played = Known.is_played,
        };
        number += sort.width * sort.count;
        row += sort.count;
        column += sort.width;
    }
    check("entities", row, rows.max_rows, "Give them a smaller max");
    check("numbers in all entities", number, rows.max_numbers, "Give them a smaller max");
    check("numbers in one entity of each name", column, rows.max_columns, "Let them hold less");
    check("names of entities", things.len, rows.max_sorts, "Let some of them be one");
    break :list list;
};

const count = sorts[things.len - 1].first_number + sorts[things.len - 1].width * sorts[things.len - 1].count;

fn check(comptime what: []const u8, comptime wanted: u32, comptime most: u32, comptime advice: []const u8) void {
    if (wanted > most) @compileError(std.fmt.comptimePrint("there are {d} {s}, and at most {d} are possible. {s}", .{ wanted, what, most, advice }));
}

/// Writes the world down, and goes on with exactly what others can read there.
pub fn keep() void {
    inline for (things) |Known| {
        for (0..Known.max) |slot| keepOne(Known, slot);
    }
}

pub fn keepOne(comptime Known: type, slot: usize) void {
    const place = &work.now.pool(Known).places[slot];
    const row = keptRow(Known, slot);
    write(Known, row, place);
    place.* = read(Known, row) catch unreachable;
}

fn keptRow(comptime Known: type, slot: usize) []i64 {
    const sort = &sorts[Known.index()];
    return work.shared.kept[sort.start(rowOf(Known, slot))..][0..sort.width];
}

fn write(comptime Known: type, row: []i64, place: *const Place(Known)) void {
    var out: written.Writer = .{ .left = row };
    out.put(if (place.is_taken) place.life else -@as(i64, place.life));
    if (place.is_taken) out.write(place.data) else out.skip(Known.Data);
}

fn read(comptime Known: type, row: []const i64) written.Reader.Error!Place(Known) {
    var in: written.Reader = .{ .left = row };
    const head = in.take();
    const life = std.math.cast(u16, @abs(head)) orelse return error.Impossible;
    if (head <= 0) return .{ .life = life };
    return .{ .is_taken = true, .life = life, .data = try in.read(Known.Data) };
}

/// What the server told of somebody at a tick that is known. A server that tells what cannot be is broken, and then nobody is there.
pub fn told(comptime Known: type, slot: usize, tick: u32) Place(Known) {
    const row = work.shared.knowledge.at(&sorts[Known.index()], rowOf(Known, slot), tick);
    return read(Known, row) catch .{};
}

pub fn rowOf(comptime Known: type, slot: usize) u32 {
    return sorts[Known.index()].first_row + @as(u32, @intCast(slot));
}

/// Whether what the server told means the same to this build of the game.
pub fn understandsServer() bool {
    return work.shared.knowledge.layout == layout;
}

/// Goes on with the world of the program before this one. False when there is none.
pub fn takeOver() bool {
    const shared = work.shared;
    const known = shared.fields[0..@min(shared.field_count, shared.fields.len)];
    if (known.len == 0) return false;

    const has_same = std.mem.eql(u8, std.mem.sliceAsBytes(known), std.mem.sliceAsBytes(&fields));
    if (!has_same) translate(known) catch return false;
    inline for (things) |Known| {
        for (&work.now.pool(Known).places, 0..) |*place, slot| place.* = read(Known, keptRow(Known, slot)) catch return false;
    }
    return true;
}

/// Tells the engine and the next program what the numbers mean.
pub fn describe() void {
    const shared = work.shared;
    @memcpy(shared.fields[0..fields.len], &fields);
    shared.field_count = fields.len;
    @memcpy(shared.sorts.list[0..sorts.len], &sorts);
    shared.sorts.count = sorts.len;
    shared.layout = layout;
    shared.kept_count = count;
}

/// From what an older program wrote to what this one reads. What has the same name and type is the same, and what is new begins
/// as it does for somebody who comes.
fn translate(known: []const bridge.Field) !void {
    const gpa = std.heap.page_allocator;
    const old = try gpa.dupe(i64, &work.shared.kept);
    defer gpa.free(old);

    var out: written.Writer = .{ .left = work.shared.kept[0..count] };
    inline for (things) |Known| {
        for (0..Known.max) |_| {
            out.put(0);
            if (Known.can_begin) out.write(Known.begin()) else out.skip(Known.Data);
        }
    }
    for (fields) |to| for (known) |from| {
        if (!isSame(to, from)) continue;
        for (0..@min(to.count, from.count)) |i| work.shared.kept[to.first + i * to.stride] = old[from.first + i * from.stride];
    };
}

fn isSame(one: bridge.Field, other: bridge.Field) bool {
    return std.mem.eql(u8, &one.entity, &other.entity) and std.mem.eql(u8, &one.name, &other.name) and std.mem.eql(u8, &one.type, &other.type);
}

fn partsOf(comptime Known: type) []const Part {
    return [_]Part{.{ .name = "", .type = "life" }} ++ written.partsOf(Known.Data, "");
}

const fields = list: {
    @setEvalBranchQuota(400_000);
    var list: []const bridge.Field = &.{};
    for (things, sorts) |Known, sort| {
        for (partsOf(Known), 0..) |part, column| {
            list = list ++ .{bridge.Field{
                .entity = short(32, Known.word),
                .name = short(32, part.name),
                .type = short(64, part.type),
                .first = sort.first_number + column,
                .stride = sort.width,
                .count = sort.count,
            }};
        }
    }
    break :list list[0..list.len].*;
};

/// The same for every program that writes the same numbers. Computers with different ones cannot play together.
const layout: u64 = hash: {
    @setEvalBranchQuota(4_000_000);
    var hash = std.hash.Fnv1a_64.init();
    for (things) |Known| {
        hash.update(std.fmt.comptimePrint("{s} {d};", .{ Known.word, Known.max }));
        for (partsOf(Known)) |part| hash.update(part.name ++ ":" ++ part.type ++ ";");
    }
    break :hash hash.final();
};

/// Text that is too long becomes a number made from all of it, which still tells different ones apart.
fn short(comptime room: usize, comptime text: []const u8) [room]u8 {
    const fitting = if (text.len <= room) text else std.fmt.comptimePrint("#{x}", .{std.hash.Fnv1a_64.hash(text)});
    var out: [room]u8 = @splat(0);
    @memcpy(out[0..fitting.len], fitting);
    return out;
}
