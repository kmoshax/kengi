//! The world as bytes, in memory that belongs to the engine. Other computers get them, and so does the next program when this one
//! crashes or its code changes.
const std = @import("std");
const bridge = @import("bridge");
const work = @import("work.zig");
const worlds = @import("world.zig");
const written = @import("written.zig");
const Part = written.Part;
const World = worlds.World;
const things = worlds.things;

/// Before what a thing holds: whether there is one, and its life.
const Head = struct { is_taken: bool, life: u16 };

/// All bytes of one place.
fn strideOf(comptime Known: type) u32 {
    return written.sizeOf(Head) + written.sizeOf(Known.Data);
}

const size = total: {
    var sum: u32 = 0;
    for (things) |Known| sum += strideOf(Known) * Known.max;
    if (sum > bridge.max_message) @compileError(std.fmt.comptimePrint(
        "all entities together take {d} bytes, and there is only room for {d}. Give them a smaller max",
        .{ sum, bridge.max_message },
    ));
    break :total sum;
};

pub fn keep() void {
    var out: written.Writer = .{ .left = work.shared.kept[0..size] };
    inline for (things) |Known| {
        for (&work.now.pool(Known).places) |*place| {
            out.write(Head{ .is_taken = place.is_taken, .life = place.life });
            if (place.is_taken) out.write(place.data) else out.skip(Known.Data);
        }
    }
}

/// What the engine got from the server.
pub fn receive(to: *World) void {
    if (work.shared.message_len != size) return;
    // A server that sends what cannot be is broken, and then the rest stays as it was.
    read(to, work.shared.message[0..size]) catch {};
}

fn read(to: *World, bytes: []const u8) written.Reader.Error!void {
    var in: written.Reader = .{ .left = bytes };
    inline for (things) |Known| {
        for (&to.pool(Known).places) |*place| {
            const head = try in.read(Head);
            place.is_taken = head.is_taken;
            place.life = head.life;
            if (head.is_taken) place.data = try in.read(Known.Data) else in.skip(Known.Data);
        }
    }
}

/// Goes on with the world of the program before this one. False when there is none.
pub fn takeOver() bool {
    const shared = work.shared;
    const known = shared.fields[0..@min(shared.field_count, bridge.max_fields)];
    if (known.len == 0) return false;

    const has_same = std.mem.eql(u8, std.mem.sliceAsBytes(known), std.mem.sliceAsBytes(&fields));
    if (!has_same) translate(known);
    read(work.now, shared.kept[0..size]) catch return false;
    return true;
}

/// Tells the engine and the next program what the bytes mean.
pub fn describe() void {
    const shared = work.shared;
    @memcpy(shared.fields[0..fields.len], &fields);
    shared.field_count = fields.len;
    shared.layout = layout;
    shared.kept_len = size;
}

/// From what an older program wrote to what this one reads. What has the same name and type is the same, and what is new begins
/// as it does for somebody who comes.
fn translate(known: []const bridge.Field) void {
    const old = work.shared.message[0..];
    @memcpy(old, &work.shared.kept);

    var out: written.Writer = .{ .left = work.shared.kept[0..size] };
    inline for (things) |Known| {
        for (0..Known.max) |_| {
            out.skip(Head);
            if (Known.can_begin) out.write(Known.begin()) else out.skip(Known.Data);
        }
    }
    for (fields) |to| for (known) |from| {
        if (!isSame(to, from)) continue;
        for (0..@min(to.count, from.count)) |i| {
            const before = old[from.offset + i * from.stride ..][0..to.size];
            @memcpy(work.shared.kept[to.offset + i * to.stride ..][0..to.size], before);
        }
    };
}

fn isSame(one: bridge.Field, other: bridge.Field) bool {
    return std.mem.eql(u8, &one.entity, &other.entity) and std.mem.eql(u8, &one.name, &other.name) and std.mem.eql(u8, &one.type, &other.type);
}

fn partsOf(comptime Known: type) []const Part {
    return written.partsOf(Head, "") ++ written.partsOf(Known.Data, "");
}

const fields = list: {
    @setEvalBranchQuota(200_000);
    var list: []const bridge.Field = &.{};
    var start = 0;
    for (things) |Known| {
        var offset = start;
        for (partsOf(Known)) |part| {
            list = list ++ .{bridge.Field{
                .entity = short(32, Known.word),
                .name = short(32, part.name),
                .type = short(64, part.type),
                .offset = offset,
                .size = part.size,
                .stride = strideOf(Known),
                .count = Known.max,
            }};
            offset += part.size;
        }
        start += strideOf(Known) * Known.max;
    }
    if (list.len > bridge.max_fields) @compileError("the entities have too many fields");
    break :list list[0..list.len].*;
};

/// The same for every program that writes the same bytes. Computers with different ones cannot play together.
const layout: u64 = hash: {
    @setEvalBranchQuota(2_000_000);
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
