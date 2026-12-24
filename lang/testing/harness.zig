//! Runs the test programs with the real engine code, then prints every field of every living entity.
const std = @import("std");
const memory = @import("shared").memory;
const game = @import("play").Game(@import("game"));

var shared: memory.Shared = undefined;

pub fn main() void {
    const s = &shared;
    @memset(std.mem.asBytes(s), 0);
    s.dt = 0.1;
    game.attach(s);
    ask(s, .start);
    for (0..2) |player| {
        s.me = @intCast(player);
        ask(s, .join);
    }
    s.me = 0;
    s.inputs[0].move = .{ 0.5, 1 };
    s.inputs[0].yaw = 1;
    s.inputs[0].fire = true;
    for (1..11) |tick| {
        s.tick = @intCast(tick);
        ask(s, .tick);
    }
    s.blend = 1;
    ask(s, .view);
    std.debug.print("level={d} boxes={d} camera={d}\n", .{ s.level_count, s.box_count, s.camera.position[0] });

    const fields = s.fields[0..s.field_count];
    for (fields) |alive| if (std.mem.eql(u8, word(&alive.name), "(alive)")) {
        for (0..alive.count) |i| {
            if (s.world[alive.offset + i * alive.stride] == 0) continue;
            std.debug.print("{s} {d}:", .{ word(&alive.entity), i });
            for (fields) |f| {
                if (!std.mem.eql(u8, &f.entity, &alive.entity) or f.name[0] == '(') continue;
                std.debug.print(" {s}=", .{word(&f.name)});
                value(word(&f.type), s.world[f.offset + i * f.stride ..][0..f.size]);
            }
            std.debug.print("\n", .{});
        }
    };
}
fn ask(s: *memory.Shared, command: memory.Command) void {
    s.command = command;
    game.run(s);
}
fn word(text: []const u8) []const u8 {
    return std.mem.sliceTo(text, 0);
}
fn value(kind: []const u8, bytes: []const u8) void {
    if (std.mem.eql(u8, kind, "bool")) return std.debug.print("{}", .{bytes[0] == 1});
    if (std.mem.startsWith(u8, kind, "enum ")) {
        var cases = std.mem.tokenizeScalar(u8, kind[5..], ' ');
        for (0..bytes[0]) |_| _ = cases.next();
        return std.debug.print("{s}", .{cases.next() orelse "?"});
    }
    if (!std.mem.endsWith(u8, kind, "f32")) return std.debug.print("?", .{});
    if (bytes.len > 4) std.debug.print("(", .{});
    for (0..bytes.len / 4) |i| std.debug.print("{s}{d:.4}", .{ if (i > 0) "," else "", std.mem.bytesToValue(f32, bytes[i * 4 ..][0..4]) });
    if (bytes.len > 4) std.debug.print(")", .{});
}
