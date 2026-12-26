//! Writes down flat things for the engine.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const gpu = @import("shaders");
const outlines = @import("outlines");

/// The game calculates with twice as many digits.
const Place = @Vector(2, f64);

pub fn halfWidth() f64 {
    const size = engine.shared.*.picture_size;
    return size[0] / @max(1, size[1]) / 2;
}

pub fn pixel() f64 {
    return 1 / @max(1, engine.shared.*.picture_size[1]);
}

pub fn loaded() f64 {
    return engine.shared.*.loaded;
}

pub fn level() core.Text {
    return .part(engine.shared.*.level.name());
}

pub fn lens(exposure: f64, blur: f64, color: f64, edges: f64) void {
    const all = &(engine.canvas() orelse return).shared.lens;
    all.exposure *= @floatCast(@max(0, exposure));
    all.blur = @max(all.blur, @as(f32, @floatCast(std.math.clamp(blur, 0, 1))));
    all.color *= @floatCast(std.math.clamp(color, 0, 1));
    all.edges = @max(all.edges, @as(f32, @floatCast(edges)));
}

pub fn lightOnReliefs(share: f64) void {
    const all = &(engine.canvas() orelse return).shared.lens;
    all.on_reliefs *= @floatCast(std.math.clamp(share, 0, 1));
}

/// Nothing when no picture is being made, when it is full, or when nobody could see it.
pub fn add(flat: anytype, shape: gpu.FlatShape) ?*gpu.Flat {
    const shared = (engine.canvas() orelse return null).shared;
    const is_seen = flat.lowStrength > 0.002 or flat.highStrength > 0.002;
    if (!is_seen) return null;

    const new = shared.takePlace(.flats, &shared.overlay.flats, &shared.overlay.flat_count) orelse return null;
    new.* = .{
        .at = near(flat.at),
        .along = .{ @floatCast(@cos(flat.turn)), @floatCast(@sin(flat.turn)) },
        .half = near(flat.half),
        .corner = @floatCast(flat.corner),
        .soft = @floatCast(flat.soft),
        .border = @floatCast(flat.border),
        .shape = shape,
        .low_color = colorOf(flat.low, flat.lowStrength),
        .high_color = colorOf(flat.high, flat.highStrength),
    };
    if (flat.window) |window| {
        new.window = near(window.middle) ++ near(window.half);
        new.window_soft = near(window.soft);
    }
    return new;
}

fn near(place: Place) [2]f32 {
    return @as(@Vector(2, f32), @floatCast(place));
}

/// As 0xAABBGGRR.
fn colorOf(color: @Vector(3, f64), strength: f64) u32 {
    var out: u32 = 0;
    for ([4]f64{ color[0], color[1], color[2], strength }, 0..) |part, i| {
        const byte: u32 = @intFromFloat(@round(std.math.clamp(part, 0, 1) * 255));
        out |= byte << @intCast(i * 8);
    }
    return out;
}

pub fn putBox(flat: anytype) void {
    _ = add(flat, .box);
}

pub fn putArc(flat: anytype, open: f64) void {
    const new = add(flat, .arc) orelse return;
    new.open = @floatCast(@min(open / 2, std.math.pi));
}

/// So many steps are 1 in an outline. The farthest place that can be written is 16.
const steps = 2048;

pub fn putShape(flat: anytype, strokes: anytype) void {
    const new = add(flat, .drawn) orelse return;
    new.half[0] /= steps;
    if (shapeOf(strokes)) |number| {
        new.number = number;
    } else {
        engine.shared.*.overlay.flat_count -= 1;
    }
}

pub fn putPicture(flat: anytype, name: core.Text) void {
    const new = add(flat, .picture) orelse return;
    new.number = numberOf(name);
}

pub fn putBand(flat: anytype, name: core.Text, open: f64, turned: f64, seen: f64) void {
    const new = add(flat, .band) orelse return;
    new.number = numberOf(name);
    new.open = @floatCast(open / 2);
    new.turned = @floatCast(turned);
    new.seen = @floatCast(@min(seen / 2, std.math.pi * 0.499));
}

fn numberOf(name: core.Text) u32 {
    for (engine.shared.*.pictureFiles(), 0..) |*file, number| {
        if (std.mem.eql(u8, file.name(), name.slice())) return @intCast(number);
    }
    std.debug.panic("there is no picture {s} beside the game", .{name.slice()});
}

pub fn putLamp(at: Place, reach: f64, color: @Vector(3, f64)) void {
    const shared = (engine.canvas() orelse return).shared;
    const place = shared.takePlace(.lights, &shared.overlay.lamps, &shared.overlay.lamp_count) orelse return;
    place.* = .{ .at = near(at), .reach = @floatCast(reach), .color = @as(@Vector(3, f32), @floatCast(color)) };
}

/// Those that lie in this picture already, by what they were made of.
var known: [256]u64 = undefined;

/// An outline that is drawn several times in one picture lies there once.
fn shapeOf(strokes: anytype) ?u32 {
    const overlay = &engine.shared.*.overlay;
    var room: [outlines.max_curves]outlines.Curve = undefined;
    var pen: outlines.Pen = .{ .room = &room };
    for (strokes.items) |stroke| switch (stroke) {
        .move => |given| pen.move(near(given.to)),
        .line => |given| pen.line(near(given.to)),
        .curve => |given| pen.curve(near(given.via), near(given.to)),
    };
    pen.close();

    const hash = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(pen.curves()));
    for (known[0..overlay.shape_count], 0..) |other, number| if (other == hash) return @intCast(number);

    var shelf: outlines.Shelf = .{
        .shapes = &overlay.shapes,
        .bands = &overlay.bands,
        .curves = &overlay.curves,
        .shape_count = overlay.shape_count,
        .band_count = overlay.band_count,
        .curve_count = overlay.curve_count,
    };
    shelf.add(pen.curves(), steps);
    if (shelf.is_full) {
        engine.shared.*.leaveOut(.outlines);
        return null;
    }

    const number = overlay.shape_count;
    known[number] = hash;
    overlay.shape_count = @intCast(shelf.shape_count);
    overlay.band_count = @intCast(shelf.band_count);
    overlay.curve_count = @intCast(shelf.curve_count);
    return number;
}
