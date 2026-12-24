//! The memory that the engine and the game program share, and a way to wait for each other without burning the CPU.
//! Linux only for now. Windows needs `create`, `open`, `wait` and `wake` with a named section and events.
const std = @import("std");
const math = @import("math");
const gpu = @import("shaders");
const pack = @import("scene");
const Cells = @import("blocks").Cells;
const input = @import("input");
const linux = std.os.linux;
const V3 = math.V3;

pub const max_players = 64;
pub const max_boxes = 131_072;
pub const max_message = 64 * 1024;
pub const max_solids = 8192;
pub const max_bodies = 128;
pub const max_cells = 8 * 1024 * 1024;
pub const max_kinds = 64;
pub const max_changes = 256 * 1024;
pub const max_panels = 64;

/// One character to draw. The engine moves its bones, hair and face.
pub const DrawBody = extern struct {
    feet: [3]f32,
    yaw: f32,
    velocity: [3]f32,
    pitch: f32,
    /// Tells characters apart from one picture to the next.
    key: u32,
    model: u32,
    /// An expression by number, and how far the mouth is open from talking.
    mood: u32 = 255,
    talk: f32 = 0,
    /// How far the knees are bent, and how far the body lies on the ground, each from 0 to 1.
    bent: f32 = 0,
    lying: f32 = 0,
    /// Something long in both hands, along `yaw` and `pitch`: where it begins, and how far along it each hand is.
    bar: [3]f32 = @splat(0),
    right_hand: f32 = 0,
    left_hand: f32 = 0,
    holds_bar: bool = false,
    grounded: bool = true,
};

pub const Camera = extern struct {
    position: [3]f32 = .{ 0, 2, 6 },
    yaw: f32 = 0,
    pitch: f32 = 0,
    /// Top to bottom, in radians.
    view: f32 = 1.2,
};

/// One block that became another.
pub const Change = extern struct { cell: u32, now: u8, before: u8, unused: u16 = 0 };

pub const Command = enum(u32) {
    /// Start a fresh world.
    start,
    /// One step for every entity, using `inputs`.
    tick,
    /// One step for the entity in `me` only. Used to predict our own player.
    predict,
    /// Fill `camera` and `boxes` for the player in `me`.
    view,
    /// Write what other computers need to know into `message`.
    save,
    /// Replace the world with the one in `message`.
    load,
    /// Everyone except our own player is drawn moving toward the world in `message`. It does not change the world.
    show,
    /// Give a joining player the place in `me`, or free it.
    join,
    leave,
};

/// Describes one stored field, so a new build of the game can pick up a world saved by an older build.
pub const Field = extern struct {
    entity: [32]u8,
    name: [32]u8,
    type: [64]u8,
    /// From the start of the world to this field in the first entity, then `stride` bytes to the next one.
    offset: u32,
    size: u32,
    stride: u32,
    count: u32,
};
pub const max_fields = 512;

pub const Shared = extern struct {
    /// The engine raises `asked` to run `command`. The game sets `answered` to the same number when it is done.
    asked: u32,
    answered: u32,
    /// Goes up each time a game program has started and can take commands.
    ready: u32,
    command: Command,
    me: u32,
    dt: f32,
    tick: u32,
    /// How far between the last two ticks to draw our own player, from 0 to 1, and everyone else.
    blend: f32,
    blend_others: f32,
    inputs: [max_players]input.Input,
    /// What the game calls its buttons is its own affair. The engine only needs the keys.
    button_count: u32,
    buttons: [input.max_buttons]input.Button,
    camera: Camera,
    box_count: u32,
    /// Characters the engine has loaded, and the ones to draw now.
    model_count: u32,
    body_count: u32,
    bodies: [max_bodies]DrawBody,
    /// Seconds since the match began.
    clock: f32,
    /// Added to it, to look at another time of day.
    clock_from: f32,
    /// Where the sun is: its yaw, its height in radians, and dust from 0 to 1. Height 9 means nobody chose.
    sky: [3]f32,
    panel_count: u32,
    panels: [max_panels]gpu.Panel,
    /// Boxes [0..level_count] never change after `start`.
    level_count: u32,
    message_len: u32,
    message: [max_message]u8,
    boxes: [max_boxes]gpu.Box,
    /// The layout of `world`, written by the game that last used it. Zero fields means there is no world yet.
    field_count: u32,
    fields: [max_fields]Field,
    /// The same for every build with the same networked data. Computers with different numbers cannot play together.
    layout: u64,
    /// Events and entities that did not fit. Anything but zero means a limit in the game is too small.
    dropped: u32,
    /// The part of `world` that lasts from tick to tick. The engine keeps a copy, in case a tick crashes halfway.
    state_start: u32,
    state_size: u32,
    /// From the map file. The engine fills these before the game starts.
    solid_count: u32,
    plane_count: u32,
    place_count: u32,
    solids: [max_solids]pack.Solid,
    planes: [max_solids * 12]pack.Plane,
    places: [64]pack.Place,
    /// The world of blocks. Zeros when the game has none.
    grid: [3]u32,
    /// Goes up when all cells may have changed at once. Single changes are in `changes`.
    grid_version: u32,
    /// The same on every computer that built the same world.
    grid_hash: u64,
    change_count: u32,
    kinds: [max_kinds]gpu.Kind,
    /// Everything players changed since the world was made, in order.
    changes: [max_changes]Change,
    cells: [max_cells]u8,
    /// The game's own memory. Its layout belongs to the compiled game.
    world: [8 * 1024 * 1024]u8 align(64),

    pub fn blocks(self: *Shared) Cells {
        return .{ .size = .{ @intCast(self.grid[0]), @intCast(self.grid[1]), @intCast(self.grid[2]) }, .kinds = &self.kinds, .at = &self.cells };
    }

    /// Changes one block, in a way that others can follow.
    pub fn setCell(self: *Shared, cell: u32, kind: u8) void {
        if (cell >= self.grid[0] * self.grid[1] * self.grid[2] or kind >= max_kinds or self.cells[cell] == kind) return;
        if (self.change_count == max_changes) {
            self.dropped += 1;
            return;
        }
        self.changes[self.change_count] = .{ .cell = cell, .now = kind, .before = self.cells[cell] };
        self.cells[cell] = kind;
        @atomicStore(u32, &self.change_count, self.change_count + 1, .release);
    }

    pub fn box(self: *Shared, center: V3, size: V3, yaw: f32, pitch: f32, color: V3) void {
        if (self.box_count == max_boxes) return;
        self.boxes[self.box_count] = .{ .center = center, .yaw = yaw, .size = size, .color = rgb(color), .pitch = pitch };
        self.box_count += 1;
    }
};
/// As 0xBBGGRR.
pub fn rgb(color: V3) u32 {
    const c: @Vector(3, u32) = @intFromFloat(@min(@max(color, @as(V3, @splat(0))), @as(V3, @splat(1))) * @as(V3, @splat(255)));
    return c[0] | c[1] << 8 | c[2] << 16;
}

// ---- the operating system --------------------------------------------------------------------------------------------

pub fn create() !struct { file: std.posix.fd_t, shared: *Shared } {
    const file = try std.posix.memfd_create("kengi", 0);
    if (linux.errno(linux.ftruncate(file, @sizeOf(Shared))) != .SUCCESS) return error.OutOfMemory;
    return .{ .file = file, .shared = try open(file) };
}

pub fn open(file: std.posix.fd_t) !*Shared {
    const bytes = try std.posix.mmap(null, @sizeOf(Shared), .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, file, 0);
    return @ptrCast(@alignCast(bytes.ptr));
}

/// Returns when `word` is no longer `old`, or after about `ms` milliseconds.
pub fn wait(word: *const u32, old: u32, ms: u32) void {
    // Most answers arrive within microseconds, sooner than sleeping and waking would take.
    for (0..2000) |_| {
        if (@atomicLoad(u32, word, .acquire) != old) return;
        std.atomic.spinLoopHint();
    }
    const time: linux.timespec = .{ .sec = ms / 1000, .nsec = @as(isize, ms % 1000) * 1_000_000 };
    _ = linux.futex_4arg(word, .{ .cmd = .WAIT, .private = false }, old, &time);
}

pub fn wake(word: *const u32) void {
    _ = linux.futex_3arg(word, .{ .cmd = .WAKE, .private = false }, 1);
}
