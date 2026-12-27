//! Something that moves and can be pushed, as whoever bumps into it sees it: loose things, vehicles.
const math = @import("math");
const physics = @import("physics.zig");
const Hull = @import("hull.zig").Hull;
const Matrix = @import("matrix.zig").Matrix;
const Mover = @import("mover.zig").Mover;
const touch = @import("touch.zig");
const V3 = math.V3;

pub const Heavy = extern struct {
    /// Which part of the world it belongs to, its place among all in there, and which one it is of those who had that place.
    part: u32,
    index: u32,
    life: u32,
    /// Tells it apart from all others in the world.
    key: u32,
    /// Where it belongs to knows by this what else there is to say about it.
    kind: u32 = 0,
    /// Somebody decides where it goes.
    is_led: bool = false,
    position: [3]f32,
    rotation: [4]f32,
    velocity: [3]f32,
    spin: [3]f32,
    /// Nothing moves what has no mass.
    mass: f32,
    inertia: [3]f32,
    boxes: [most_boxes]Piece,
    box_count: u32,
    /// So much faster it goes, and spins, after somebody bumped into it.
    faster: [3]f32 = @splat(0),
    spun: [3]f32 = @splat(0),

    pub const most_boxes = 4;

    /// A box of it, from the middle of its weight.
    pub const Piece = extern struct { middle: [3]f32, half: [3]f32 };

    pub fn allBoxes(self: *const Heavy) []const Piece {
        return self.boxes[0..self.box_count];
    }

    pub fn turnedBox(self: *const Heavy, piece: Piece) physics.TurnedBox {
        const middle = @as(V3, self.position) + math.rotation.turn(self.rotation, piece.middle);
        var box: physics.TurnedBox = .init(middle, self.rotation, @as(V3, piece.half) * math.splat(2));
        box.key = self.key;
        box.is_fixed = self.mass == 0;
        return box;
    }

    /// Whether anything of them is in the same place.
    pub fn overlaps(self: *const Heavy, other: *const Heavy) bool {
        const turned: Matrix = .fromRotation(self.rotation);
        const other_turned: Matrix = .fromRotation(other.rotation);
        var hull: Hull = undefined;
        var other_hull: Hull = undefined;
        for (self.allBoxes()) |piece| {
            hull.setBox(@as(V3, self.position) + turned.apply(piece.middle), turned, piece.half);
            for (other.allBoxes()) |other_piece| {
                other_hull.setBox(@as(V3, other.position) + other_turned.apply(other_piece.middle), other_turned, other_piece.half);
                if (touch.find(.{ .hull = &hull, .radius = 0 }, .{ .hull = &other_hull, .radius = 0 }, 0).count > 0) return true;
            }
        }
        return false;
    }

    pub fn mover(self: *const Heavy) Mover {
        var made: Mover = .{ .position = self.position, .rotation = self.rotation, .turned = .fromRotation(self.rotation) };
        if (self.mass == 0) return made;

        made.velocity = self.velocity;
        made.spin = self.spin;
        made.inverse_mass = 1 / self.mass;
        made.own_inverse_inertia = math.splat(1) / @as(V3, self.inertia);
        made.inverse_inertia = made.turned.scaled(made.own_inverse_inertia);
        return made;
    }
};

/// Those that somebody may bump into.
pub const Heavies = struct {
    list: [most]Heavy = undefined,
    count: usize = 0,

    pub const most = 24;

    pub fn add(self: *Heavies, heavy: Heavy) void {
        if (self.count == most) return;
        self.list[self.count] = heavy;
        self.count += 1;
    }

    pub fn all(self: *Heavies) []Heavy {
        return self.list[0..self.count];
    }
};
