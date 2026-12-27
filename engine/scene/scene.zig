//! .kengi files. The structs below are what is in them, for whoever reads one and for whoever makes one.
//! The bytes are used where they are: nothing is converted here.
//!
//! A file starts with "KENGI002" and the number of sections. Then comes for each its name, place and size, and the mark of its items.
const std = @import("std");
const gpu = @import("shaders");
const math = @import("math");
const physics = @import("physics");
pub const members = @import("members.zig");
pub const solids = @import("solids.zig");
pub const Solids = solids.Solids;
pub const Making = @import("making.zig").Making;

pub const Map = File(struct {
    vertices: gpu.Vertex,
    indices: u32,
    /// Those of `kinds` come last, and all before them are the map itself.
    parts: Part,
    kinds: Kind,
    copies: Copy,
    /// Nothing when all of them look as they were made. Else one for the map itself, and then one for each copy.
    dyes: Dye,
    /// Only a map that is too large to be drawn as a whole has them.
    cells: Cell,
    /// Its kind is a surface that is made from numbers, or `gpu.first_scan` and the number of one of the scans below.
    material: gpu.Material,
    scans: Scan,
    solids: Solid,
    faces: physics.Plane,
    places: Place,
    lamps: Lamp,
    waters: Water,
    loose: Loose,
    regions: Region,
});

/// Triangles that share a material.
pub const Part = extern struct { first: u32, count: u32, material: u32, unused: u32 };

/// Something that is seen wherever there is a copy of it. Its corners follow each other, and nobody else has them. With `count` 0 none
/// of its parts are here, and the game knows by its name what it looks like.
pub const Kind = extern struct { name: [12]u8, first: u32, count: u32 };

/// Where the middle of a kind is, and where its x, y and z go: right, up and back. Those three are at right angles and as long as each
/// other, longer than 1 for a copy that is larger.
pub const Copy = extern struct { position: [3]f32, right: [3]f32, up: [3]f32, back: [3]f32, kind: u32 };
/// So many copies can be drawn from the file.
pub const max_copies = (1 << 22) - 1;

/// What the colours of all corners are multiplied with. More than 1 makes them brighter.
pub const Dye = extern struct { color: [3]f32 };

/// A piece of a large map. From near its own parts and copies are seen, and from far away other parts that show the same with less.
/// Parts that belong to no cell are always seen.
pub const Cell = extern struct {
    low: [3]f32,
    high: [3]f32,
    near: Span,
    far: Span,
    copies: Span,
};

/// Items of another section that follow each other.
pub const Span = extern struct { first: u32, count: u32 };

/// The parts of a map that are not of a kind.
pub fn ownParts(map: Map) []const Part {
    const parts = map.list(.parts);
    for (map.list(.kinds)) |kind| if (kind.count > 0) return parts[0..kind.first];
    return parts;
}

/// Pictures of something real, in a folder of that name. A game says it in the same way.
pub const Scan = extern struct {
    /// With zeros after it.
    name: [48]u8 = @splat(0),
    /// How many metres its pictures show from left to right.
    wide: f32 = 0,
    /// The colour of a material may dye what the pictures show, or be what all of it together looks like from far away.
    colors: enum(u32) { dyed, matched, _ } = .dyed,

    pub fn text(self: *const Scan) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }

    /// Files from anywhere must not reach other folders.
    pub fn isFine(self: *const Scan) bool {
        for (self.text()) |letter| if (!std.ascii.isAlphanumeric(letter) and letter != '_') return false;
        return self.text().len > 0 and std.math.isFinite(self.wide) and self.wide > 0;
    }
};
pub const max_scans = 512;

/// A solid shape without dents: everything behind all of its planes.
pub const Solid = extern struct {
    low: [3]f32,
    first: u32,
    high: [3]f32,
    planes: packed struct(u32) {
        count: u31,
        /// Stops what moves, but not rays.
        lets_rays_through: bool,
    },
    stuff: physics.Stuff,
};

/// Somewhere the game wants to find again by its name, and which way to look there.
pub const Place = extern struct { position: [3]f32, yaw: f32, pitch: f32, name: [12]u8 };

/// What it says about light is meant as in `Lamp` of shaders/layout.zig.
/// A lamp shines into a cone around `ahead`, and `narrow` is the cosine of how far to the side. With -1 it shines everywhere.
pub const Lamp = extern struct { position: [3]f32, reach: f32, color: [3]f32, ahead: [3]f32, narrow: f32 };

/// A box full of water up to its top. The game says what water with this name looks like.
pub const Water = extern struct {
    low: [3]f32,
    high: [3]f32,
    name: [12]u8,

    fn isFine(self: *const Water) bool {
        for (self.low, self.high) |low, high| if (!(low < high) or !std.math.isFinite(high - low)) return false;
        return true;
    }
};

/// A part of the map that the game moves itself, such as a door. It has a kind of its own, whose middle is at its ground, and it is
/// solid where the game says so.
pub const Loose = extern struct {
    name: [12]u8,
    /// Its middle, and how it is turned as the map was made.
    position: [3]f32,
    yaw: f32,
    size: [3]f32,
    /// What it turns around, seen from its middle.
    hinge: [3]f32,
    kind: u32,
    stuff: physics.Stuff,

    fn isFine(self: *const Loose, kinds: []const Kind) bool {
        return self.kind < kinds.len and kinds[self.kind].count > 0;
    }
};

/// Everything in a box, where the game wants something else to be possible, such as climbing. Whoever is ahead looks to its `yaw`.
pub const Region = extern struct {
    name: [12]u8,
    middle: [3]f32,
    size: [3]f32,
    yaw: f32,

    pub fn holds(self: *const Region, place: math.V3) bool {
        const back = math.rotation.back(math.rotation.ofAngles(.{ .yaw = self.yaw }));
        const away = @abs(math.rotation.turn(back, place - @as(math.V3, self.middle)));
        return @reduce(.And, away <= @as(math.V3, self.size) * math.splat(0.5));
    }
};

/// Files may come from anywhere, so every number that points somewhere is looked at once, here.
pub fn readMap(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Map {
    const map = try Map.read(gpa, io, path);
    errdefer map.free(gpa);

    const vertex_count = map.list(.vertices).len;
    const indices = map.list(.indices);
    for (indices) |index| {
        if (index >= vertex_count) return error.BrokenFile;
    }

    const scans = map.list(.scans);
    if (scans.len > max_scans) return error.TooManyScans;
    for (scans) |*scan| {
        if (!scan.isFine()) return error.BrokenFile;
    }
    for (map.list(.material)) |material| {
        if (@backingInt(material.kind) >= gpu.first_scan + scans.len) return error.BrokenFile;
    }

    const material_count = map.list(.material).len;
    for (map.list(.parts)) |part| {
        if (!within(part.first, part.count, indices.len) or part.material >= material_count) return error.BrokenFile;
    }

    for (map.list(.waters)) |*water| {
        if (!water.isFine()) return error.BrokenFile;
    }

    const kinds = map.list(.kinds);
    const own = ownParts(map).len;
    for (kinds) |kind| {
        if (kind.count > 0 and (kind.first < own or !within(kind.first, kind.count, map.list(.parts).len))) return error.BrokenFile;
    }
    for (map.list(.loose)) |*loose| {
        if (!loose.isFine(kinds)) return error.BrokenFile;
    }
    var drawn: usize = 0;
    for (map.list(.copies)) |copy| {
        if (copy.kind >= kinds.len) return error.BrokenFile;
        if (kinds[copy.kind].count > 0) drawn += 1;
    }
    if (drawn > max_copies) return error.TooManyCopies;

    const dyes = map.list(.dyes).len;
    if (dyes > 0 and dyes != map.list(.copies).len + 1) return error.BrokenFile;
    for (map.list(.cells)) |cell| {
        for ([_]Span{ cell.near, cell.far }) |span| if (!within(span.first, span.count, own)) return error.BrokenFile;
        if (!within(cell.copies.first, cell.copies.count, map.list(.copies).len)) return error.BrokenFile;
    }

    const face_count = map.list(.faces).len;
    for (map.list(.solids)) |solid| {
        if (!within(solid.first, solid.planes.count, face_count)) return error.BrokenFile;
    }

    return map;
}

/// True when `count` items from `first` on are inside a list of `len`.
pub fn within(first: u32, count: u32, len: usize) bool {
    return @as(u64, first) + count <= len;
}

/// A file with these sections. Each field is named like its section, and its type is what the section is a list of.
pub fn File(comptime Sections: type) type {
    return struct {
        bytes: []align(16) const u8,

        const Self = @This();
        pub const Section = std.meta.FieldEnum(Sections);
        pub const Header = extern struct { name: [8]u8 = "KENGI002".*, sections: u32, unused: u32 = 0 };
        pub const Entry = extern struct { name: [8]u8, at: u32, size: u32, mark: u32, unused: [3]u32 = @splat(0) };

        const header_size = @sizeOf(Header);
        const most_sections = 64;

        /// Afterwards no section reaches outside the file. Numbers inside a section are for the caller to check.
        pub fn read(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Self {
            const bytes = try std.Io.Dir.cwd().readFileAllocOptions(io, path, gpa, .unlimited, .@"16", null);
            errdefer gpa.free(bytes);

            const self: Self = .{ .bytes = bytes };
            try self.check();
            return self;
        }

        pub fn free(self: Self, gpa: std.mem.Allocator) void {
            gpa.free(self.bytes);
        }

        /// Empty when the file has no such section.
        pub fn list(self: Self, comptime section: Section) []const Item(section) {
            const entry = self.find(section) orelse return &.{};
            const bytes = self.bytes[entry.at..][0..entry.size];
            return @as([*]const Item(section), @ptrCast(@alignCast(bytes.ptr)))[0 .. bytes.len / @sizeOf(Item(section))];
        }

        fn check(self: Self) !void {
            if (self.bytes.len < header_size or !std.mem.eql(u8, self.bytes[0..8], "KENGI002")) return error.NotAKengiFile;

            const count: usize = self.entryCount();
            if (count > most_sections or header_size + count * @sizeOf(Entry) > self.bytes.len) return error.BrokenFile;

            for (self.entries()) |entry| {
                if (entry.at % 16 != 0 or @as(u64, entry.at) + entry.size > self.bytes.len) return error.BrokenFile;
            }

            inline for (comptime std.enums.values(Section)) |section| {
                if (self.find(section)) |entry| {
                    if (entry.mark != comptime markOf(Item(section))) return error.MadeForAnotherEngine;
                    if (entry.size % @sizeOf(Item(section)) != 0) return error.BrokenFile;
                }
            }
        }

        pub fn Item(comptime section: Section) type {
            return @FieldType(Sections, @tagName(section));
        }

        fn find(self: Self, section: Section) ?Entry {
            for (self.entries()) |*entry| {
                if (std.mem.eql(u8, std.mem.sliceTo(&entry.name, 0), @tagName(section))) return entry.*;
            }
            return null;
        }

        fn entries(self: Self) []const Entry {
            return @as([*]const Entry, @ptrCast(self.bytes[header_size..].ptr))[0..self.entryCount()];
        }

        fn entryCount(self: Self) u32 {
            return std.mem.readInt(u32, self.bytes[8..12], .little);
        }
    };
}

/// Changes with every field, so that a file from before the change is never taken for one from after it.
pub fn markOf(comptime Item: type) u32 {
    @setEvalBranchQuota(100_000);
    var text: []const u8 = "";
    switch (@typeInfo(Item)) {
        .@"struct" => |item| for (item.field_names, item.field_types) |name, Type| {
            text = text ++ std.fmt.comptimePrint("{s} {d}, ", .{ name, @sizeOf(Type) });
        },
        else => text = std.fmt.comptimePrint("{d}", .{@sizeOf(Item)}),
    }
    return std.hash.Fnv1a_32.hash(text);
}
