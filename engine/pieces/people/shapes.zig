//! What the usual expressions are made of, for a face that only has the single shapes that ARKit names. Both kinds of faces can then
//! be told the same things.
const std = @import("std");
const parts = @import("parts.zig");
const Expression = parts.Expression;
const Face = parts.Face;

const Share = struct { Expression, f32 };

/// Nothing for a shape that is made of no others.
fn sharesOf(expression: Expression) []const Share {
    return switch (expression) {
        inline else => |known| comptime listOf(known),
    };
}

/// Only while compiling, because the lists would be gone when it returns.
fn listOf(comptime expression: Expression) []const Share {
    return switch (expression) {
        .blink => &(both("eyeBlink", 1)),
        .blinkLeft => &.{.{ .eyeBlinkLeft, 1 }},
        .blinkRight => &.{.{ .eyeBlinkRight, 1 }},

        .happy => &(both("mouthSmile", 0.7) ++ both("cheekSquint", 0.55) ++ both("eyeSquint", 0.3)),
        .angry => &(both("browDown", 1) ++ both("eyeSquint", 0.7) ++ both("noseSneer", 0.75) ++ both("mouthUpperUp", 0.3) ++
            both("mouthFrown", 0.35) ++ both("mouthStretch", 0.3) ++ both("cheekSquint", 0.35)),
        .sad => &(both("browInnerUp", 0.9) ++ both("mouthFrown", 0.65) ++ both("eyeSquint", 0.15) ++ .{.{ .mouthShrugLower, 0.25 }}),
        .relaxed => &(both("mouthSmile", 0.3) ++ both("eyeBlink", 0.12) ++ both("cheekSquint", 0.15)),
        .surprised => &(both("browInnerUp", 0.8) ++ both("browOuterUp", 0.7) ++ both("eyeWide", 0.8) ++ .{.{ .jawOpen, 0.3 }}),
        .pained => &(both("browDown", 0.9) ++ both("eyeSquint", 0.9) ++ both("eyeBlink", 0.45) ++ both("cheekSquint", 0.8) ++
            both("noseSneer", 0.7) ++ both("mouthStretch", 0.7) ++ both("mouthUpperUp", 0.4) ++ both("mouthLowerDown", 0.3)),

        .aa => &(.{.{ .jawOpen, 0.5 }} ++ both("mouthLowerDown", 0.35) ++ both("mouthUpperUp", 0.2)),
        .ih => &(.{.{ .jawOpen, 0.16 }} ++ both("mouthStretch", 0.3) ++ both("mouthLowerDown", 0.35) ++ both("mouthUpperUp", 0.25)),
        .ou => &.{ .{ .jawOpen, 0.14 }, .{ .mouthPucker, 0.7 }, .{ .mouthFunnel, 0.3 } },
        .ee => &(.{.{ .jawOpen, 0.24 }} ++ both("mouthSmile", 0.22) ++ both("mouthStretch", 0.2) ++ both("mouthLowerDown", 0.3)),
        .oh => &.{ .{ .jawOpen, 0.4 }, .{ .mouthFunnel, 0.6 }, .{ .mouthPucker, 0.2 } },
        else => &.{},
    };
}

fn both(comptime name: []const u8, amount: f32) [2]Share {
    return .{ .{ @field(Expression, name ++ "Left"), amount }, .{ @field(Expression, name ++ "Right"), amount } };
}

/// The faces of the file, and then those that are missing in it and can be made of them.
pub fn completed(arena: std.mem.Allocator, faces: []const Face) ![]const Face {
    var all: std.ArrayList(Face) = .empty;
    try all.appendSlice(arena, faces);
    for (all.items) |*face| {
        if (face.expression == .jawOpen) face.opens_jaw = 1;
    }
    for (std.enums.values(Expression)) |expression| {
        const shares = sharesOf(expression);
        if (shares.len == 0 or find(faces, expression) != null) continue;
        if (try mixed(arena, faces, expression, shares)) |face| try all.append(arena, face);
    }
    return all.items;
}

/// Nothing when the file does not have all of it.
fn mixed(arena: std.mem.Allocator, faces: []const Face, expression: Expression, shares: []const Share) !?Face {
    var moves: std.AutoArrayHashMapUnmanaged(u32, Face.Move) = .empty;
    var opens_jaw: f32 = 0;
    for (shares) |share| {
        const shape, const amount = share;
        const face = find(faces, shape) orelse return null;
        if (shape == .jawOpen) opens_jaw = amount;
        for (face.moves) |move| {
            const known = try moves.getOrPutValue(arena, move.vertex, .{ .vertex = move.vertex, .position = @splat(0), .normal = @splat(0) });
            for (&known.value_ptr.position, move.position) |*sum, value| sum.* += value * amount;
            for (&known.value_ptr.normal, move.normal) |*sum, value| sum.* += value * amount;
        }
    }
    return .{
        .expression = expression,
        .moves = moves.values(),
        .changes = &.{},
        .all_or_nothing = false,
        .takes = .{},
        .opens_jaw = opens_jaw,
    };
}

fn find(faces: []const Face, expression: Expression) ?Face {
    return for (faces) |face| {
        if (face.expression == expression) break face;
    } else null;
}
