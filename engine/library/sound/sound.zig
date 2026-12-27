//! Sounds for games. The engine's package `sound` makes them and brings them to the ear.
const std = @import("std");
const engine = @import("engine");
const math = @import("math");
const heard = @import("sound");

/// The game calculates with twice as many digits.
const Place = @Vector(3, f64);

/// Those that this program described so far. Most are described before the engine can be told.
var recipes: [heard.max_sounds]heard.Recipe = undefined;
var recipe_count: u32 = 0;
var is_told = false;

pub const Sound = struct { number: u32 };
pub const Steady = struct { number: u32 };

pub fn sound(loudness: f64, layers: anytype) Sound {
    return .{ .number = describe(loudness, layers, .{}) };
}

pub fn recorded(name: anytype, loudness: f64, layers: anytype) Sound {
    return .{ .number = describe(loudness, layers, ofRecording(name)) };
}

pub fn steady(loudness: f64, layers: anytype) Steady {
    return .{ .number = describe(loudness, layers, .{ .is_steady = true }) };
}

pub fn recordedSteady(name: anytype, loudness: f64, layers: anytype) Steady {
    var recipe = ofRecording(name);
    recipe.is_steady = true;
    return .{ .number = describe(loudness, layers, recipe) };
}

fn ofRecording(name: anytype) heard.Recipe {
    var recipe: heard.Recipe = .{ .is_replaced = true, .layer_count = 1 };
    recipe.layers[0] = .{ .kind = .recording, .name = nameOf(name.slice()) };
    return recipe;
}

/// The layers come after those that `first` has.
fn describe(loudness: f64, layers: anytype, first: heard.Recipe) u32 {
    if (is_told) @panic("a sound is made when the game begins, so it belongs into a const");
    if (recipe_count == recipes.len) std.debug.panic("a game can have {d} sounds", .{recipes.len});
    if (first.layer_count + layers.items.len > heard.max_layers) std.debug.panic("a sound can have {d} layers", .{heard.max_layers});

    var recipe = first;
    recipe.loudness = @floatCast(loudness);
    recipe.layer_count += @intCast(layers.items.len);
    for (layers.items, recipe.layers[first.layer_count..recipe.layer_count]) |layer, *to| to.* = .{
        .kind = switch (layer.kind) {
            inline else => |kind| @field(heard.Layer.Kind, @tagName(kind)),
        },
        .louder = @floatCast(layer.louder),
        .after = @floatCast(layer.after),
        .rises = @floatCast(layer.rises),
        .fades = @floatCast(layer.fades),
        .low = @floatCast(layer.low),
        .high = @floatCast(layer.high),
        .count = @intCast(layer.count),
        .name = nameOf(layer.name.slice()),
    };
    recipes[recipe_count] = recipe;
    recipe_count += 1;
    return recipe_count - 1;
}

fn nameOf(name: []const u8) [32]u8 {
    var result: [32]u8 = @splat(0);
    if (name.len >= result.len) std.debug.panic("the name of the recording {s} is too long", .{name});
    @memcpy(result[0..name.len], name);
    return result;
}

/// What the engine's library asks.
pub const PartOfWorld = struct {
    pub fn begin(_: bool) void {
        is_told = true;
        const share = &engine.shared.*.sounds;
        @memcpy(share.recipes[0..recipe_count], recipes[0..recipe_count]);
        share.recipe_count = recipe_count;
        @atomicStore(u32, &share.edition, share.edition +% 1, .release);
    }
};

pub fn play(what: Sound, at: Place, age: f64, louder: f64) void {
    say(.{ .sound = what.number, .painter = 0, .where = .place, .from = near(at), .louder = @floatCast(louder) }, age);
}

pub fn goOn(what: Steady, at: Place, louder: f64, faster: f64) void {
    say(.{ .sound = what.number, .painter = 0, .where = .place, .from = near(at), .louder = @floatCast(louder), .faster = @floatCast(faster) }, null);
}

pub fn fly(what: Sound, from: Place, to: Place, speed: f64, age: f64) void {
    say(.{ .sound = what.number, .painter = 0, .where = .way, .from = near(from), .to = near(to), .speed = @floatCast(speed) }, age);
}

pub fn tell(what: Sound, age: f64, louder: f64) void {
    say(.{ .sound = what.number, .painter = 0, .where = .head, .louder = @floatCast(louder) }, age);
}

fn say(what: heard.Said, age: ?f64) void {
    const canvas = engine.canvas() orelse return;
    var said = what;
    said.painter = canvas.painter;
    if (age) |known| {
        said.age = @floatCast(known);
        said.began = engine.clock() - known;
    }
    canvas.shared.sounds.say(said);
}

fn near(place: Place) [3]f32 {
    return @as(math.V3, @floatCast(place));
}
