//! Runs the test programs with the real engine code, then prints every field of every living entity.
const std = @import("std");
const bridge = @import("bridge");
const game = @import("play").Game(@import("game"));
const print = std.debug.print;

var shared: bridge.Shared = undefined;

pub fn main() void {
    @memset(std.mem.asBytes(&shared), 0);
    shared.dt = 0.1;
    game.attach(&shared);
    ask(.start);
    for (0..2) |player| {
        shared.me = @intCast(player);
        ask(.join);
    }

    shared.me = 0;
    shared.inputs[0].move = .{ 0.5, 1 };
    shared.inputs[0].yaw = 1;
    shared.inputs[0].press(1);
    for (1..11) |tick| {
        shared.tick = @intCast(tick);
        ask(.tick);
    }
    shared.blend = 1;
    ask(.view);

    print("level={d} boxes={d} camera={d}\n", .{ shared.level_count, shared.box_count, shared.camera.position[0] });
    for (shared.fields[0..shared.field_count]) |field| {
        if (std.mem.eql(u8, word(&field.name), "(alive)")) printEntities(field);
    }
}

fn ask(command: bridge.Command) void {
    shared.command = command;
    game.run(&shared);
}

fn printEntities(alive: bridge.Field) void {
    for (0..alive.count) |slot| {
        const is_alive = shared.world[alive.offset + slot * alive.stride] != 0;
        if (!is_alive) continue;

        print("{s} {d}:", .{ word(&alive.entity), slot });
        for (shared.fields[0..shared.field_count]) |field| {
            const is_our_own = field.name[0] == '(';
            if (is_our_own or !std.mem.eql(u8, &field.entity, &alive.entity)) continue;
            print(" {s}=", .{word(&field.name)});
            printValue(word(&field.type), shared.world[field.offset + slot * field.stride ..][0..field.size]);
        }
        print("\n", .{});
    }
}

fn word(text: []const u8) []const u8 {
    return std.mem.sliceTo(text, 0);
}

fn printValue(kind: []const u8, bytes: []const u8) void {
    if (std.mem.eql(u8, kind, "bool")) return print("{}", .{bytes[0] == 1});
    if (std.mem.startsWith(u8, kind, "enum ")) {
        var names = std.mem.tokenizeScalar(u8, kind["enum ".len..], ' ');
        for (0..bytes[0]) |_| _ = names.next();
        return print("{s}", .{names.next() orelse "?"});
    }
    if (!std.mem.endsWith(u8, kind, "f32")) return print("?", .{});

    const has_many = bytes.len > 4;
    if (has_many) print("(", .{});
    for (0..bytes.len / 4) |i| {
        if (i > 0) print(",", .{});
        print("{d:.4}", .{std.mem.bytesToValue(f32, bytes[i * 4 ..][0..4])});
    }
    if (has_many) print(")", .{});
}
