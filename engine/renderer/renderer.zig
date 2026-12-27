//! Draws one picture: light, shadows, the world, then the finished colours, to a window or to an image.
//! `record` holds the order.
//!
//! In the beginning there is only what lies flat, over nothing. The app gives the rest when it has it: what the driver knows about the
//! pipelines, the pictures of the game, and the world, which then comes into the picture one thing after the other.
const std = @import("std");
const math = @import("math");
const shaders = @import("shaders");
const bridge = @import("bridge");
const Watch = @import("watch").Watch;
const vk = @import("vulkan");
const drawing = @import("drawing");
const Font = @import("outlines").Font;
const noise = @import("noise.zig");
const pass = @import("pass.zig");
const targets = @import("targets.zig");
const view = @import("view.zig");
const Air = @import("air.zig").Air;
const Flats = @import("flats.zig").Flats;
pub const Shown = @import("flats.zig").Shown;
pub const Light = @import("light.zig").Light;
const LampCells = @import("lamp_cells.zig").LampCells;
const Movement = @import("movement.zig").Movement;
const Resolution = @import("resolution.zig").Resolution;
const Scans = @import("scans.zig").Scans;
const Shadows = @import("shadows.zig").Shadows;
const Shelf = @import("scans").Shelf;
const Targets = targets.Targets;
pub const Times = @import("clock.zig").Times;
pub const Measured = @import("clock.zig").Measured;
const Turn = @import("turn.zig").Turn;
const Weather = @import("weather.zig").Weather;
const Bindings = drawing.Bindings;
const Computing = drawing.Computing;
const Drawing = drawing.Drawing;
const Grid = drawing.Grid;
const Kept = @import("kept").Kept;
const Plan = drawing.Plan;
const Room = drawing.Room;
const Workshop = drawing.Workshop;
const Camera = bridge.Camera;
const Shared = bridge.Shared;
const farthestFirst = @import("puffs").farthestFirst;
const V3 = math.V3;
const c = vk.c;
const device = vk.device;

/// What the world is made of. The app fills in what a piece needs from it.
pub const Pieces = @import("pieces").Pieces;
const layouts = @import("layouts");
pub const Part = @import("clock.zig").Part;
pub const viewFrom = view.look;

const piece_names = std.meta.fieldNames(Pieces);

/// Boxes that bounced light can see. The level comes first, so this drops players before walls.
const max_traced = 512;

const Boxes = drawing.Pipelines("boxes", .{
    .solid = Drawing{ .vertex = "boxVertex", .pixel = "boxPixel" },
    .shadow = Drawing{ .vertex = "boxShadowVertex", .shadow = true },
});

const Solid = drawing.Pipelines("solid", .{
    .air = Computing{ .shader = "air" },
    .light = Computing{ .shader = "lightSolid" },
});

const Puffs = drawing.Pipelines("puffs", .{
    .soft = Drawing{ .vertex = "puffVertex", .pixel = "puffPixel", .clear = true },
});

const Choosing = drawing.Pipelines("things", .{
    .choose = Computing{ .shader = "choose" },
    .choose_late = Computing{ .shader = "chooseLate" },
    .find_farthest = Computing{ .shader = "findFarthest" },
    .join_farthest = Computing{ .shader = "joinFarthest" },
});

const Gather = drawing.Pipelines("gather", .{
    .gather = Computing{ .shader = "gather" },
});

const Finish = drawing.Pipelines("finish", .{
    .glow = Computing{ .shader = "glow" },
    .sort_light = Computing{ .shader = "sortLight" },
    .mix_areas = Computing{ .shader = "mixAreas" },
    .adapt = Computing{ .shader = "adapt" },
    .finish = Computing{ .shader = "finish" },
    .enlarge = Computing{ .shader = "enlarge" },
});

/// How many there are in this picture of what the game draws itself.
const Counts = struct { boxes: u32, puffs: u32, flats: u32 };

pub const Settings = struct {
    window: ?*c.SDL_Window = null,
    /// Part of a GPU's name, or empty for the strongest one.
    gpu: []const u8,
    weaker: f32 = 1,
    width: u32,
    height: u32,
    vsync: bool = false,
    /// The folder with compiled shaders.
    shaders: []const u8,
    /// Where what the driver makes of them is kept.
    kept: Kept,
    /// What each of them is made of may still be missing.
    pieces: Pieces,
    fonts: []const Font = &.{},
};

/// All of it must live as long as the renderer.
pub const World = struct {
    pieces: Pieces,
    /// The scanned materials that the game may name.
    shelf: ?Shelf = null,
    /// Those that the world itself names.
    scans: []const bridge.Scan = &.{},
};

/// The GPU and the window can take another picture. Only `wait` gives this, so that nobody reads hands too early.
pub const Ready = struct {
    /// Which image of the window it will be in.
    image: u32,
    since: i96,
};

pub const Renderer = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    gpu: vk.Gpu,
    /// The folder with compiled shaders.
    shaders: []const u8,
    window: ?vk.Window,
    turns: [drawing.turns]Turn,
    /// How many pictures were drawn, and when the last one was.
    count: u64 = 0,
    drawn_at: f32 = 0,

    bindings: Bindings,
    /// Where pipelines are kept for the next start.
    kept: Kept,
    things: drawing.Things,
    choosing: Choosing = .{},
    boxes: Boxes = .{},
    solid: Solid = .{},
    puffs: Puffs = .{},
    gather: Gather = .{},
    finish: Finish = .{},
    movement: Movement,
    shadows: Shadows,
    targets: Targets,
    /// How bright the picture is made, and since when.
    adapted: vk.Buffer(shaders.Adapted),

    pieces: Pieces,
    /// Which of them are in the world, and have everything that it takes to draw them.
    present: [piece_names.len]bool = @splat(false),
    /// Which of them have been in a picture. The first one takes long, so only one begins in each picture.
    begun: [piece_names.len]bool = @splat(false),
    are_all_begun: bool = false,
    has_world: bool = false,
    is_hidden: bool = false,
    /// Whether everything can be drawn that is not a piece.
    are_basics_made: bool = false,
    progress: drawing.Progress = .{},
    scans: Scans = .{ .shelf = null, .of_world = &.{} },
    air: Air,
    weather: Weather = .{},
    light: Light,
    flats: Flats,
    lamp_cells: LampCells,

    resolution: Resolution = .{},
    drawn: [2]u32 = .{ 0, 0 },
    /// How many times as long the GPU seems to take.
    weaker: f32 = 1,
    /// Of the newest finished picture, and when it was finished.
    times: Times = .{},
    finished_at: i96 = 0,
    /// Looks for mistakes in what is drawn.
    watch: ?*Watch = null,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, settings: Settings) !Renderer {
        var gpu: vk.Gpu = try .init(gpa, settings.window, settings.gpu);
        var bindings: Bindings = try .init(&gpu);
        // It must come first, because the shaders look for it at picture 0.
        try addNoise(gpa, &gpu, &bindings);
        const adapted: vk.Buffer(shaders.Adapted) = try .init(&gpu, 1, .gpu);
        @memset(std.mem.sliceAsBytes(adapted.items), 0);

        gpu.who = "turns";
        var turns: [drawing.turns]Turn = undefined;
        for (&turns, 0..) |*turn, place| turn.* = try .init(&gpu, place);
        gpu.who = "shadows";
        const shadows: Shadows = try .init(&gpu, if (gpu.strong) 2048 else 1024);
        gpu.who = "air";
        const air: Air = try .init(&gpu);
        gpu.who = "targets";
        const images: Targets = try .init(&gpu, .{ .width = settings.width, .height = settings.height }, false, false);
        images.bind(&bindings, shadows.image, air.sky);
        gpu.who = "probes";
        const light: Light = try .init(&gpu);
        gpu.who = "flats";
        const flats: Flats = try .init(gpa, &gpu, settings.fonts);
        gpu.who = "lamps";
        const lamp_cells: LampCells = try .init(&gpu);
        gpu.who = "core";

        return .{
            .gpa = gpa,
            .io = io,
            .shaders = settings.shaders,
            .weaker = settings.weaker,
            .window = if (settings.window) |sdl| .{ .sdl = sdl, .vsync = settings.vsync } else null,
            .turns = turns,
            .things = .{ .gpa = gpa },
            .shadows = shadows,
            .targets = images,
            .adapted = adapted,
            .movement = .{ .gpa = gpa },
            .pieces = settings.pieces,
            .air = air,
            .light = light,
            .flats = flats,
            .lamp_cells = lamp_cells,
            .bindings = bindings,
            .kept = settings.kept,
            .gpu = gpu,
        };
    }

    pub fn deinit(self: *Renderer) void {
        const gpu = &self.gpu;
        gpu.waitUntilIdle();
        if (self.window) |*window| window.free(gpu);
        inline for (piece_names) |name| @field(self.pieces, name).free(gpu);
        self.scans.free(self.gpa);
        self.light.free(gpu);
        self.flats.free(gpu);
        self.lamp_cells.free(gpu);
        self.air.free(gpu);
        self.weather.pipelines.free(gpu);
        self.adapted.free(gpu);
        self.targets.free(gpu);
        self.shadows.free(gpu);
        self.things.free(gpu);
        self.choosing.free(gpu);
        self.boxes.free(gpu);
        self.solid.free(gpu);
        self.puffs.free(gpu);
        self.gather.free(gpu);
        self.finish.free(gpu);
        self.movement.free();
        self.bindings.free(self.gpa, gpu);
        for (self.turns) |turn| turn.free(gpu);
        gpu.deinit();
    }

    pub fn hang(self: *Renderer, number: usize, shown: Shown) !void {
        try self.flats.hang(self.gpa, &self.gpu, &self.bindings, number, shown);
    }

    /// From now on this world is in the picture, or as much of it as is ready. The one before is gone.
    pub fn show(self: *Renderer, world: World) !void {
        inline for (piece_names, &self.begun) |name, *is_begun| {
            const piece = &@field(self.pieces, name);
            const new = @field(world.pieces, name);
            if (!self.has_world) {
                const pipelines = piece.pipelines;
                piece.* = new;
                piece.pipelines = pipelines;
            } else if (@hasDecl(@TypeOf(new), "change")) {
                is_begun.* = false;
                piece.change(&self.gpu, new);
            }
        }
        try self.scans.change(self.gpa, world.shelf, world.scans);
        self.has_world = true;
        self.is_hidden = false;
        self.are_all_begun = false;
    }

    /// The game leaves this world, and speaks of the next one before that can be shown. Until then only what lies over the picture is drawn.
    pub fn hide(self: *Renderer) void {
        self.is_hidden = true;
    }

    /// Whether nothing is missing from the picture any more. Some of it may still be made better beside the pictures.
    pub fn isComplete(self: *const Renderer) bool {
        return self.canDrawWorld() and self.progress.missing == 0 and self.scans.areShown() and self.are_all_begun;
    }

    /// Whether it will not get any better by itself.
    pub fn isFinest(self: *const Renderer) bool {
        return self.isComplete() and self.progress.making == 0 and self.scans.areFinest();
    }

    /// How much of what the world needs is there, from 0 to 1.
    pub fn share(self: *const Renderer) f32 {
        const made = self.progress.share();
        const shown = if (self.has_world and !self.is_hidden) self.scans.share() else 0;
        return made * 0.6 + shown * 0.4;
    }

    /// Some of its pieces may still be missing.
    fn canDrawWorld(self: *const Renderer) bool {
        return self.has_world and !self.is_hidden and self.are_basics_made;
    }

    /// Returns when all of them are made.
    pub fn waitForPipelines(self: *Renderer, shared: *const Shared) !void {
        while (true) {
            try self.refreshPipelines(shared);
            if (self.progress.making == 0) break;
            try std.Io.sleep(self.io, .fromMilliseconds(1), .awake);
        }
    }

    /// Has pipelines made again when their shaders were compiled or another piece is in the world. Nobody waits for them: the old
    /// ones stay in use, and a new piece comes into the picture when its own are done.
    fn refreshPipelines(self: *Renderer, shared: *const Shared) !void {
        const progress = &self.progress;
        progress.* = .{};
        try self.refreshFlats();
        // The driver makes one after the other when it is asked for many, and these are the first that anybody sees.
        if (!self.flats.areMade()) return;

        var shop = self.workshop();
        inline for (piece_names, 0..) |name, place| {
            if (@field(layouts, name).stops_rays) shop.constants.uses[place] = @intFromBool(@field(self.pieces, name).isUsed(shared));
        }

        try self.air.pipelines.refresh(&shop);
        try self.weather.pipelines.refresh(&shop);
        try self.light.pipelines.refresh(&shop);
        try self.choosing.refresh(&shop);
        try self.lamp_cells.pipelines.refresh(&shop);
        try self.boxes.refresh(&shop);
        try self.solid.refresh(&shop);
        try self.puffs.refresh(&shop);
        try self.gather.refresh(&shop);
        try self.finish.refresh(&shop);
        self.are_basics_made = progress.missing == 0;
        inline for (piece_names, &self.present) |name, *is_present| {
            const piece = &@field(self.pieces, name);
            const missing_before = progress.missing;
            if (piece.isUsed(shared)) try piece.refresh(&shop);
            is_present.* = piece.isUsed(shared) and progress.missing == missing_before;
        }
    }

    /// They need no world, so they are the same in every game.
    fn refreshFlats(self: *Renderer) !void {
        const shop = self.workshop();
        try self.flats.pipelines.refresh(&shop);
    }

    fn workshop(self: *Renderer) Workshop {
        return .{
            .gpa = self.gpa,
            .io = self.io,
            .folder = self.shaders,
            .gpu = &self.gpu,
            .layout = self.bindings.layout,
            .kept = self.kept,
            .progress = &self.progress,
            .constants = .{ .is_strong = @intFromBool(self.gpu.strong) },
        };
    }

    /// Makes the images anew when the window has another size, when the world begins or ends to need what is behind clear things, and when
    /// something falls for the first time.
    fn fitTargets(self: *Renderer, width: u32, height: u32, looks_behind: bool, falls: bool) !void {
        const old = &self.targets;
        const has_weather = falls or old.falling != null;
        const canvas = self.resolution.canvas;
        if (width == old.width and height == old.height and canvas == old.share and looks_behind == (old.behind != null) and has_weather == (old.falling != null)) return;
        const gpu = &self.gpu;
        gpu.who = "targets";
        defer gpu.who = "core";
        const new: Targets = try .init(gpu, .{ .width = width, .height = height, .share = canvas }, looks_behind, has_weather);
        old.free(gpu);
        self.targets = new;
        self.movement.forget();
        self.targets.bind(&self.bindings, self.shadows.image, self.air.sky);
    }

    /// How many pixels of the world there are for each pixel of a row on the screen.
    pub fn shareOfRow(self: *const Renderer) f32 {
        return @as(f32, @floatFromInt(self.drawn[0])) / @as(f32, @floatFromInt(@max(1, self.targets.width)));
    }

    /// Waits until another picture can be made. Read hands and move things after this, so that the picture shows them as they are
    /// now. Nothing while the window is hidden.
    pub fn wait(self: *Renderer) !?Ready {
        const gpu = &self.gpu;
        const turn = self.nextTurn();
        try gpu.waitFor(turn.work);

        var image: u32 = 0;
        if (self.window) |*window| {
            if (window.old) {
                try window.make(gpu);
                if (window.speed()) |speed| self.resolution.aimAt(speed);
            }
            const is_hidden = window.chain == null;
            if (is_hidden) return null;
            image = try window.next(gpu, turn.acquired) orelse return null;
        }
        if (turn.work > 0) {
            self.takeTimes(turn);
            self.report(turn.broken.items[0]);
        }
        return .{ .image = image, .since = self.now() };
    }

    fn nextTurn(self: *Renderer) *Turn {
        const turn = &self.turns[self.count % drawing.turns];
        turn.broken.items[0] = .{};
        return turn;
    }

    fn now(self: *const Renderer) i96 {
        return std.Io.Clock.awake.now(self.io).nanoseconds;
    }

    /// Before there is a game.
    pub fn drawNothing(self: *Renderer, ready: Ready) !void {
        const turn = self.nextTurn();
        turn.ready_at = ready.since;
        turn.began_at = self.now();
        if (self.window) |window| try self.fitTargets(window.width, window.height, false, false);
        self.count += 1;
        try self.refreshFlats();
        try self.recordFlats(ready, turn, 0);
    }

    /// Draws what the game put into `shared`.
    pub fn draw(self: *Renderer, ready: Ready, camera: Camera, shared: *Shared, time: f32) !void {
        const gpu = &self.gpu;
        const turn = self.nextTurn();
        turn.ready_at = ready.since;
        turn.began_at = self.now();

        const size = if (self.window) |window| .{ window.width, window.height } else .{ self.targets.width, self.targets.height };
        try self.refreshPipelines(shared);
        try self.fitTargets(size[0], size[1], self.looksBehind(), Weather.isThere(shared.weather));
        self.count += 1;

        if (!self.canDrawWorld()) return self.drawFlats(ready, turn, camera, shared, time);

        const boxes = shared.boxes[0..@min(shared.box_count, bridge.max_boxes)];
        @memcpy(turn.boxes.items[0..boxes.len], boxes);
        var room: Room = .{ .buffer = turn.room };
        const frame = try self.describe(turn, &room, camera, shared, boxes, time) orelse return self.drawFlats(ready, turn, camera, shared, time);
        turn.frame.items[0] = frame;
        self.drawn_at = time;

        const commands = try gpu.begin(turn.list);
        self.record(commands, turn, &frame, .{ .boxes = @intCast(boxes.len), .puffs = @min(shared.puff_count, bridge.max_puffs), .flats = @min(shared.overlay.flat_count, bridge.max_flats) });
        if (self.window) |*window| window.copy(commands, self.targets.screen, ready.image);
        turn.clock.finish(commands, .flat);
        try self.finishTurn(ready, turn, commands);
    }

    /// While there is no world. The light that falls on pictures is missing too, but lamps shine on them.
    fn drawFlats(self: *Renderer, ready: Ready, turn: *Turn, camera: Camera, shared: *Shared, time: f32) !void {
        const screen = self.targets.screen;
        const shape = @as(f32, @floatFromInt(screen.width)) / @as(f32, @floatFromInt(screen.height));
        var room: Room = .{ .buffer = turn.room };
        var frame = view.look(if (camera.view > 0) camera else .{}, shape, .{ 0, 0 }, shared, time);
        frame.picture = .{ @floatFromInt(screen.width), @floatFromInt(screen.height) };
        frame.adapted = self.adapted.address;
        try self.flats.describe(&frame, &room, shared);
        turn.frame.items[0] = frame;
        self.drawn_at = time;

        try self.recordFlats(ready, turn, if (self.flats.areMade()) @min(shared.overlay.flat_count, bridge.max_flats) else 0);
    }

    fn recordFlats(self: *Renderer, ready: Ready, turn: *Turn, count: u32) !void {
        const gpu = &self.gpu;
        const screen = self.targets.screen;
        const commands = try gpu.begin(turn.list);
        turn.clock.start(commands);
        self.bindings.bind(gpu, commands, turn.place);
        self.bindings.push(commands, .{ .frame = turn.frame.address, .thing = 0, .numbers = .{ 0, 0 }, .view = 0 });
        self.flats.draw(commands, screen, count, .nothing);
        if (self.window) |*window| window.copy(commands, screen, ready.image);
        for (std.enums.values(Part)) |part| turn.clock.finish(commands, part);
        try self.finishTurn(ready, turn, commands);
    }

    fn finishTurn(self: *Renderer, ready: Ready, turn: *Turn, commands: c.VkCommandBuffer) !void {
        const gpu = &self.gpu;
        try turn.list.end();
        turn.given_at = self.now();

        const window = if (self.window) |*window| window else {
            turn.work = try gpu.submit(commands, .{});
            return;
        };
        turn.work = try gpu.submit(commands, .{ .after = turn.acquired, .before = window.ready[ready.image] });
        try window.show(gpu, ready.image);
    }

    fn takeTimes(self: *Renderer, turn: *const Turn) void {
        const times = turn.clock.read(&self.gpu) orelse return;
        self.times = times.dividedBy(1 / self.weaker);
        self.resolution.follow(self.times.total, self.count);

        // The GPU begins a picture when it has it and is done with the one before.
        const took: i96 = @intFromFloat(times.total * std.time.ns_per_ms);
        self.finished_at = @max(self.finished_at, turn.given_at) + took;
        self.times.cpu = milliseconds(turn.given_at - turn.began_at);
        self.times.age = milliseconds(self.finished_at - turn.ready_at);
    }

    /// About a picture that is done by now, so it comes a little later than everything else that is watched.
    fn report(self: *Renderer, broken: shaders.Broken) void {
        const eye = self.movement.eye;
        self.tell("points of the picture are not a number", @floatFromInt(broken.count), 0, broken.at);
        self.tell("lamps find no room in the lists of their cells", @floatFromInt(broken.lost_lamps), 0, broken.at);
        self.tell("most of the picture is only white", broken.burnt, 0.5, eye);
        self.tell("most of the picture is only black", broken.black, 0.7, eye);
    }

    fn tell(self: *Renderer, what: []const u8, amount: f32, limit: f32, at: V3) void {
        const watch = self.watch orelse return;
        _ = watch.look(.{ .what = what, .amount = amount, .limit = limit, .at = at, .who = 0, .seen = .in_the_picture });
    }

    /// Everything the shaders need to know about this picture. Nothing while a piece of the world is missing, because light falls on all of
    /// them together, and nothing before the game has said from where to look. The pieces make themselves ready even so.
    fn describe(self: *Renderer, turn: *Turn, room: *Room, camera: Camera, shared: *Shared, boxes: []const shaders.Box, time: f32) !?shaders.Frame {
        const strong = self.gpu.strong;
        const level = boxes[0..@min(shared.level_count, boxes.len)];

        const shape = @as(f32, @floatFromInt(self.targets.width)) / @as(f32, @floatFromInt(self.targets.height));
        self.drawn = self.resolution.of(self.targets.inner);
        const is_seen = camera.view > 0;
        var frame = view.look(if (is_seen) camera else .{}, shape, Movement.offsetOf(self.count, self.drawn), shared, time);
        frame.turn = Movement.turnOf(self.count);
        self.weather.describe(&frame, shared.weather, std.math.clamp(time - self.drawn_at, 0, 0.1));
        try self.movement.describe(&frame, room, boxes);
        frame.tick = @truncate(self.count);
        frame.drawn = self.drawn;
        frame.adapted = self.adapted.address;
        if (self.watch != null) frame.broken = turn.broken.address;
        frame.scattered = self.air.scattered.address;
        frame.boxes = turn.boxes.address;
        frame.picture = .{ @floatFromInt(self.targets.width), @floatFromInt(self.targets.height) };
        frame.lens = shared.lens;
        try self.flats.describe(&frame, room, shared);
        try describePuffs(&frame, room, shared.puffs[0..@min(shared.puff_count, bridge.max_puffs)]);

        frame.level = @intCast(@min(level.len, max_traced));
        frame.traced = @intCast(@min(if (strong) boxes.len else level.len, max_traced));

        var plan: ?Plan = null;
        var lamps: drawing.Lamps = try .init(room);
        self.things.forget();
        var shot: drawing.Shot = .{
            .gpa = self.gpa,
            .gpu = &self.gpu,
            .shared = shared,
            .count = self.count,
            .dt = time - self.drawn_at,
            .room = room,
            .bindings = &self.bindings,
            .frame = &frame,
            .things = &self.things,
            .lamps = &lamps,
            .plan = &plan,
            .watch = self.watch,
        };
        const gpu = &self.gpu;
        defer gpu.who = "core";
        gpu.who = "scans";
        frame.scans = try self.scans.prepare(&shot);
        shot.scans = self.scans.table.items;
        self.are_all_begun = true;
        var begins = false;
        inline for (piece_names, self.present, &self.begun, 0..) |name, is_present, *is_begun, place| {
            gpu.who = name;
            const has_to_wait = is_present and !is_begun.* and (begins or !self.scans.areShown());
            if (has_to_wait) self.are_all_begun = false;
            if (is_present and !has_to_wait) {
                begins = begins or !is_begun.*;
                is_begun.* = true;
                frame.pieces[place] = try @field(self.pieces, name).prepare(&shot);
            }
        }
        if (!self.are_all_begun or !is_seen) {
            self.movement.forget();
            return null;
        }

        self.shadows.describe(&frame, self.count, self.resolution.share);
        gpu.who = "things";
        try self.things.describe(gpu, room, &turn.things, &frame);
        frame.lasting_lamps = lamps.count;
        _ = try lamps.add(shared.flashes[0..@min(shared.flash_count, bridge.max_flashes)]);
        frame.lamps = lamps.list.address;
        frame.lamp_count = lamps.count;
        self.lamp_cells.describe(&frame);
        gpu.who = "probes";
        try self.light.describe(gpu, &frame, plan orelse self.planFor(level, frame.eye), self.resolution.share);
        return frame;
    }

    fn describePuffs(frame: *shaders.Frame, room: *Room, puffs: []const shaders.Puff) !void {
        const places = room.take(shaders.Puff, puffs.len) orelse return error.NoRoom;
        @memcpy(places.items, puffs);
        farthestFirst(places.items, frame.eye);
        frame.puffs = places.address;
    }

    fn copied(comptime Item: type, room: *Room, items: []const Item) !shaders.At(Item) {
        const places = room.take(Item, items.len) orelse return error.NoRoom;
        @memcpy(places.items, items);
        return places.address;
    }

    fn planFor(self: *const Renderer, level: []const shaders.Box, eye: [3]f32) Plan {
        const number = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(level));
        const grid: Grid = if (number == self.light.grid.level) self.light.grid else .overBoxes(level, number);
        return .still(grid, eye, 2048, self.gpu.strong);
    }

    /// Tells the GPU what to draw, in this order.
    fn record(self: *Renderer, commands: c.VkCommandBuffer, turn: *const Turn, frame: *const shaders.Frame, counts: Counts) void {
        const clock = turn.clock;
        const canvas: drawing.Canvas = .{ .commands = commands, .bindings = &self.bindings, .frame = frame, .frame_at = turn.frame.address, .things = &self.things };
        clock.start(commands);
        self.bindings.bind(&self.gpu, commands, turn.place);
        canvas.say(0, .{ 0, 0 });

        self.chooseThings(&canvas);
        self.computePieces(&canvas);
        clock.finish(commands, .pieces);

        self.targets.discard(commands, frame.before.is_known != 0);
        self.drawShadows(&canvas, counts);
        clock.finish(commands, .shadows);

        canvas.say(0, .{ 0, 0 });
        self.air.compute(commands, frame);
        self.lamp_cells.compute(commands, frame.lamp_count);
        self.light.compute(commands, frame);
        clock.finish(commands, .light);

        self.drawSolid(&canvas, counts);
        clock.finish(commands, .solid);

        self.lightSolid(&canvas);
        clock.finish(commands, .lit);

        self.drawClear(&canvas, counts);
        self.drawFalling(&canvas);
        clock.finish(commands, .clear);

        self.gatherPicture(commands, frame);
        clock.finish(commands, .gather);

        self.finishPicture(&canvas);
        clock.finish(commands, .finish);

        self.flats.draw(commands, self.targets.screen, counts.flats, .picture);
    }

    /// For the picture, and for every shadow map that is made now.
    fn chooseThings(self: *const Renderer, canvas: *const drawing.Canvas) void {
        const wide = groups(canvas.frame.thing_count, 64);
        const choose = self.choosing.get(.choose);
        vk.clear(canvas.commands, self.things.counts.handle);
        canvas.say(0, .{ 0, 0 });
        vk.computeBeside(canvas.commands, choose, wide, 1);

        var due = self.shadows.due.iterator(.{});
        while (due.next()) |number| {
            canvas.of(@intCast(1 + number)).say(0, .{ 0, 0 });
            vk.computeBeside(canvas.commands, choose, wide, 1);
        }
        vk.finishWritingBuffers(canvas.commands);
        canvas.say(0, .{ 0, 0 });
    }

    fn drawShadows(self: *const Renderer, canvas: *const drawing.Canvas, counts: Counts) void {
        var due = self.shadows.due.iterator(.{});
        while (due.next()) |number| {
            const of_map = canvas.of(@intCast(1 + number));
            of_map.say(0, .{ 0, 0 });
            pass.beginShadows(canvas.commands, self.shadows.image, self.shadows.areaOf(number));
            if (number == Shadows.front) {
                self.drawPieces(&of_map, .shadow_in_front);
            } else {
                drawBoxes(canvas.commands, self.boxes.get(.shadow), counts.boxes);
                self.drawPieces(&of_map, .shadow);
            }
            pass.end(canvas.commands, &.{self.shadows.image});
        }
    }

    /// Solid things tell what they are.
    fn drawSolid(self: *Renderer, canvas: *const drawing.Canvas, counts: Counts) void {
        const images = &self.targets;
        pass.beginSolid(canvas.commands, images, self.drawn, .nothing);
        drawBoxes(canvas.commands, self.boxes.get(.solid), counts.boxes);
        self.drawPieces(canvas, .solid);
        pass.end(canvas.commands, &(images.solid ++ .{images.depth}));

        self.chooseLateThings(canvas);
        pass.beginSolid(canvas.commands, images, self.drawn, .picture);
        self.drawPieces(&canvas.late(), .late);
        self.drawPieces(canvas, .stain);
        pass.end(canvas.commands, &(images.solid ++ .{images.depth}));
    }

    /// What was hidden before may be seen now, and what is clear is chosen for the first time.
    fn chooseLateThings(self: *const Renderer, canvas: *const drawing.Canvas) void {
        const commands = canvas.commands;
        canvas.say(0, .{ 0, 0 });
        vk.compute(commands, self.choosing.get(.find_farthest), shaders.farthest_wide / 8, shaders.farthest_high / 8);
        for (1..shaders.farthest_levels) |level| {
            canvas.say(@intCast(level), .{ 0, 0 });
            const wide = @as(u32, shaders.farthest_wide) >> @intCast(level);
            vk.compute(commands, self.choosing.get(.join_farthest), groups(wide, 8), groups(wide / 2, 8));
        }
        canvas.say(0, .{ 0, 0 });
        vk.compute(commands, self.choosing.get(.choose_late), groups(canvas.frame.thing_count, 64), 1);
    }

    /// How many pixels one group works on. A weak card does two by two together.
    fn groupWidth(self: *const Renderer) u32 {
        return if (self.gpu.strong) 8 else 16;
    }

    /// All of them at once.
    fn lightSolid(self: *Renderer, canvas: *const drawing.Canvas) void {
        const images = &self.targets;
        canvas.say(@intFromBool(images.behind != null), .{ 0, 0 });
        if (self.gpu.strong) vk.compute(canvas.commands, self.solid.get(.air), groups(self.drawn[0], 16), groups(self.drawn[1], 16));
        const wide = self.groupWidth();
        vk.compute(canvas.commands, self.solid.get(.light), groups(self.drawn[0], wide), groups(self.drawn[1], wide));
        vk.finishWriting(canvas.commands, images.hdr());
        if (images.behind) |behind| vk.finishWriting(canvas.commands, behind);
    }

    /// Whether a piece in the world reads what was drawn before it.
    fn looksBehind(self: *const Renderer) bool {
        inline for (piece_names, self.present) |name, is_present| {
            if (@hasDecl(@FieldType(Pieces, name), "looks_behind") and is_present) return true;
        }
        return false;
    }

    /// What lets something shine through comes last.
    fn drawClear(self: *Renderer, canvas: *const drawing.Canvas, counts: Counts) void {
        const images = &self.targets;
        pass.beginClear(canvas.commands, images, self.drawn);
        self.drawPieces(&canvas.late(), .clear);

        canvas.say(0, .{ 0, 0 });
        vk.use(canvas.commands, self.puffs.get(.soft));
        device.CmdDraw(canvas.commands, 6, counts.puffs, 0, 0);
        pass.end(canvas.commands, &.{ images.hdr(), images.moved() });
    }

    fn drawFalling(self: *const Renderer, canvas: *const drawing.Canvas) void {
        if (canvas.frame.weather.is_there == 0) return;
        const falling = self.targets.falling.?;
        pass.beginFalling(canvas.commands, falling, self.targets.depth, self.drawn);
        self.weather.draw(canvas);
        pass.end(canvas.commands, &.{falling});
    }

    fn computePieces(self: *Renderer, canvas: *const drawing.Canvas) void {
        inline for (piece_names, 0..) |name, place| {
            const is_used = canvas.frame.pieces[place] != .nowhere;
            if (is_used) @field(self.pieces, name).compute(canvas);
        }
    }

    fn drawPieces(self: *const Renderer, canvas: *const drawing.Canvas, stage: drawing.Stage) void {
        inline for (piece_names, 0..) |name, place| {
            const is_used = canvas.frame.pieces[place] != .nowhere;
            if (is_used) @field(self.pieces, name).draw(canvas, stage);
        }
    }

    /// The shader makes the three sides of each box that the eye can see.
    fn drawBoxes(commands: c.VkCommandBuffer, pipeline: c.VkPipeline, count: u32) void {
        const corners = 3 * 6;
        vk.use(commands, pipeline);
        device.CmdDraw(commands, corners, count, 0, 0);
    }

    /// Adds this picture to all before it.
    fn gatherPicture(self: *Renderer, commands: c.VkCommandBuffer, frame: *const shaders.Frame) void {
        const wide = self.groupWidth();
        vk.compute(commands, self.gather.get(.gather), groups(self.targets.inner[0], wide), groups(self.targets.inner[1], wide));
        vk.finishWriting(commands, self.targets.gathered[frame.tick % 2]);
    }

    /// From light to the colours of the screen.
    fn finishPicture(self: *Renderer, canvas: *const drawing.Canvas) void {
        const commands = canvas.commands;
        for (self.targets.glow, 0..) |image, level| {
            canvas.say(@intCast(level), .{ 0, 0 });
            vk.compute(commands, self.finish.get(.glow), groups(image.width, 8), groups(image.height, 8));
        }
        vk.compute(commands, self.finish.get(.sort_light), groups(shaders.area_columns, 8), groups(shaders.area_rows, 8));
        vk.compute(commands, self.finish.get(.mix_areas), groups(shaders.area_columns, 8), groups(shaders.area_rows, 8));
        vk.compute(commands, self.finish.get(.adapt), 1, 1);
        const wide = self.groupWidth();
        vk.compute(commands, self.finish.get(.finish), groups(self.targets.inner[0], wide), groups(self.targets.inner[1], wide));
        if (self.targets.finished) |finished| {
            vk.finishWriting(commands, finished);
            vk.compute(commands, self.finish.get(.enlarge), groups(self.targets.width, 8), groups(self.targets.height, 8));
        }
        vk.finishWriting(commands, self.targets.screen);
        showCpu(commands);
    }

    /// Reads back the newest picture as rows of red, green, blue, alpha. The caller frees it.
    pub fn picture(self: *Renderer, gpa: std.mem.Allocator) ![]u8 {
        const size = @as(usize, self.targets.width) * self.targets.height * 4;
        const pixels: vk.Buffer(u8) = try .init(&self.gpu, size, .cpu);
        defer pixels.free(&self.gpu);

        const commands = try self.gpu.beginAlone();
        copyToCpu(commands, self.targets.screen, pixels.handle);
        try self.gpu.runAlone();
        return gpa.dupe(u8, pixels.items);
    }
};

fn milliseconds(nanoseconds: i96) f32 {
    return @as(f32, @floatFromInt(nanoseconds)) / std.time.ns_per_ms;
}

/// How many groups a compute shader runs in, when each does `size`.
fn groups(amount: u32, size: u32) u32 {
    return (amount + size - 1) / size;
}

fn addNoise(gpa: std.mem.Allocator, gpu: *vk.Gpu, bindings: *Bindings) !void {
    const pixels = try gpa.alloc(u8, noise.max_bytes);
    defer gpa.free(pixels);
    const made = try noise.make(gpa, pixels);
    try bindings.addPicture(gpa, gpu, .{
        .width = noise.size,
        .height = noise.size,
        .levels = made.levels,
        .format = .gray,
        .bytes = pixels[0..made.bytes],
    });
}

fn copyToCpu(commands: c.VkCommandBuffer, from: vk.Image, to: c.VkBuffer) void {
    const region = c.VkBufferImageCopy2{
        .sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
        .imageSubresource = .{ .aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
        .imageExtent = .{ .width = from.width, .height = from.height, .depth = 1 },
    };
    device.CmdCopyImageToBuffer2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_COPY_IMAGE_TO_BUFFER_INFO_2,
        .srcImage = from.handle,
        .srcImageLayout = vk.general,
        .dstBuffer = to,
        .regionCount = 1,
        .pRegions = &region,
    });
    showCpu(commands);
}

/// The CPU may read what was written, as soon as the GPU is done.
fn showCpu(commands: c.VkCommandBuffer) void {
    const visible = c.VkMemoryBarrier2{
        .sType = c.VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
        .srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
        .srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
        .dstStageMask = c.VK_PIPELINE_STAGE_2_HOST_BIT,
        .dstAccessMask = c.VK_ACCESS_2_HOST_READ_BIT,
    };
    device.CmdPipelineBarrier2(commands, &.{
        .sType = c.VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .memoryBarrierCount = 1,
        .pMemoryBarriers = &visible,
    });
}
