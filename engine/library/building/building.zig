//! What a program that builds maps does in Zig: it collects what the file will hold.
const std = @import("std");
const core = @import("core");
const engine = @import("engine");
const gpu = @import("shaders");
const scene = @import("scene");
const Stuff = @FieldType(scene.Solid, "stuff");
const V3 = @Vector(3, f64);
const V2 = @Vector(2, f64);

pub fn beginLevel() Level {
    const draft = core.memory.create(Draft) catch @panic("OOM");
    draft.* = .{ .map = .{ .gpa = core.memory.* } };
    return .{ .draft = draft };
}

pub const Level = struct {
    draft: *Draft,

    pub fn save(self: Level, name: core.Text) void {
        self.draft.save(name.slice()) catch |why| std.debug.panic("cannot save {s}: {t}", .{ name.slice(), why });
    }

    pub fn mark(self: Level, name: core.Text, place: V3, yaw: f64) void {
        self.draft.add(.places, .{ .position = small(place), .yaw = @floatCast(yaw), .pitch = 0, .name = shortName(name.slice()) });
    }

    pub fn lamp(self: Level, place: V3, reach: f64, light: V3) void {
        const down = .{ 0, -1, 0 };
        const everywhere = -1;
        self.draft.add(.lamps, .{ .position = small(place), .reach = @floatCast(reach), .color = small(light), .ahead = down, .narrow = everywhere });
    }

    pub fn shape(self: Level, sides: core.List(core.List(V3)), material: anytype, solid: bool) void {
        self.draft.shape(sides, .of(material), solid);
    }

    pub fn turned(self: Level, begin: V3, along: V3, profile: core.List(V2), material: anytype, sides: i64) void {
        self.draft.turned(begin, along, profile.items, .of(material), @intCast(sides));
    }
};

/// A material as the file has it, and what it is made of.
const Look = struct {
    material: gpu.Material,
    stuff: Stuff,

    fn of(material: anytype) Look {
        return .{ .material = engine.materialOf(material), .stuff = switch (material.surface) {
            .plaster, .brick, .concrete, .tiles, .rock => .stone,
            .planks, .framed, .boards, .bark => .wood,
            .metal, .ribbed, .netting, .steel => .metal,
            .gravel, .soil => .earth,
            .sand => .sand,
            .grass => .grass,
            .leaves => .leaves,
            .glass => .glass,
            .water => .water,
            .scanned => .unknown,
        } };
    }
};

const Draft = struct {
    map: scene.Making(scene.Map),
    /// What shares a material is drawn at once.
    groups: std.ArrayList(Group) = .empty,

    const Group = struct { material: gpu.Material, indices: std.ArrayList(u32) = .empty };

    fn add(self: *Draft, comptime section: scene.Map.Section, item: scene.Map.Item(section)) void {
        _ = self.map.add(section, item) catch @panic("OOM");
    }

    fn shape(self: *Draft, sides: core.List(core.List(V3)), look: Look, is_solid: bool) void {
        var low: V3 = @splat(std.math.inf(f64));
        var high: V3 = -low;
        var sum: V3 = @splat(0);
        var count: f64 = 0;
        for (sides.items) |side| for (side.items) |place| {
            low = @min(low, place);
            high = @max(high, place);
            sum += place;
            count += 1;
        };

        const first = self.map.count(.faces);
        for (sides.items) |side| self.flat(side.items, sum / @as(V3, @splat(count)), look);
        if (is_solid) self.add(.solids, .{
            .low = small(low),
            .high = small(high),
            .first = first,
            .planes = .{ .count = @intCast(sides.items.len), .lets_rays_through = false },
            .stuff = look.stuff,
        });
    }

    /// One flat side of a shape around `middle`: its triangles, and the plane that everything solid is behind.
    fn flat(self: *Draft, corners: []const V3, middle: V3, look: Look) void {
        const across = unit(cross(corners[1] - corners[0], corners[2] - corners[0]));
        const is_turned = dot(across, corners[0] - middle) < 0;
        const out = if (is_turned) -across else across;

        const begin = self.map.count(.vertices);
        for (0..corners.len) |i| {
            const place = corners[if (is_turned) corners.len - 1 - i else i];
            const whole = isWhole(look.material.kind) and corners.len == 4;
            self.corner(place, out, if (whole) whole_picture[i] else onWorld(place, out));
        }

        const indices = self.indicesOf(look.material);
        for (2..corners.len) |i| {
            const last: u32 = @intCast(i);
            indices.appendSlice(self.map.gpa, &.{ begin, begin + last - 1, begin + last }) catch @panic("OOM");
        }
        const start = corners[if (is_turned) corners.len - 1 else 0];
        self.add(.faces, .{ .normal = small(out), .far = @floatCast(dot(out, start)) });
    }

    fn turned(self: *Draft, begin: V3, along: V3, profile: []const V2, look: Look, sides: u32) void {
        const side = unit(cross(along, if (@abs(along[1]) > 0.9) .{ 1, 0, 0 } else .{ 0, 1, 0 }));
        const up = cross(side, along);
        const indices = self.indicesOf(look.material);

        for (profile[0 .. profile.len - 1], profile[1..]) |from, to| {
            const way = to - from;
            const long = @sqrt(@reduce(.Add, way * way));
            const first = self.map.count(.vertices);

            for (0..sides + 1) |i| {
                const angle = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(sides)) * 2 * std.math.pi;
                const outward = side * all(@cos(angle)) + up * all(@sin(angle));
                const out = outward * all(way[0] / long) - along * all(way[1] / long);
                for ([_]V2{ from, to }) |ring| {
                    self.corner(begin + (along * all(ring[0]) + outward * all(ring[1])), out, .{ angle * ring[1], ring[0] });
                }
            }
            for (0..sides) |i| {
                const near = first + @as(u32, @intCast(i)) * 2;
                indices.appendSlice(self.map.gpa, &.{ near, near + 1, near + 3, near, near + 3, near + 2 }) catch @panic("OOM");
            }
        }
    }

    fn corner(self: *Draft, place: V3, out: V3, uv: V2) void {
        self.add(.vertices, .{
            .position = small(place),
            .color = 0xffffffff,
            .normal = small(out),
            .joints = @splat(0),
            .uv = @as(@Vector(2, f32), @floatCast(uv)),
            .weights = .{ 255, 0, 0, 0 },
        });
    }

    fn indicesOf(self: *Draft, material: gpu.Material) *std.ArrayList(u32) {
        for (self.groups.items) |*group| if (std.meta.eql(group.material, material)) return &group.indices;
        self.groups.append(self.map.gpa, .{ .material = material }) catch @panic("OOM");
        return &self.groups.items[self.groups.items.len - 1].indices;
    }

    fn save(self: *Draft, name: []const u8) !void {
        for (self.groups.items) |group| {
            const first = self.map.count(.indices);
            for (group.indices.items) |index| self.add(.indices, index);
            const material = try self.map.add(.material, group.material);
            self.add(.parts, .{ .first = first, .count = @intCast(group.indices.items.len), .material = material, .unused = 0 });
        }

        const io = core.io.*;
        const folder = std.Io.Dir.cwd();
        if (std.fs.path.dirname(name)) |parent| try folder.createDirPath(io, parent);
        const path = try std.fmt.allocPrint(self.map.gpa, "{s}.kengi", .{name});
        const file = try folder.createFile(io, path, .{});
        defer file.close(io);

        var buffer: [1 << 16]u8 = undefined;
        var writer = file.writer(io, &buffer);
        try self.map.write(&writer.interface);
        try writer.interface.flush();
        std.debug.print("{s}: {d} triangles, {d} solid parts, {d} materials\n", .{
            path, self.map.count(.indices) / 3, self.map.count(.solids), self.map.count(.material),
        });
    }
};

/// Their pictures show one whole thing, so they are stretched over a side.
fn isWhole(surface: gpu.Surface) bool {
    return surface == .framed or surface == .boards;
}
const whole_picture = [4]V2{ .{ 0, 0 }, .{ 0, 1 }, .{ 1, 1 }, .{ 1, 0 } };

/// Lays a picture over walls and floors so that it repeats every metre of the world.
fn onWorld(place: V3, out: V3) V2 {
    if (@abs(out[1]) > 0.7) return .{ place[0], place[2] };
    return .{ if (@abs(out[0]) > @abs(out[2])) place[2] else place[0], -place[1] };
}

fn shortName(name: []const u8) [12]u8 {
    var short: [12]u8 = @splat(0);
    if (name.len > short.len) std.debug.panic("the name {s} is longer than {d} letters", .{ name, short.len });
    @memcpy(short[0..name.len], name);
    return short;
}

fn small(vector: V3) [3]f32 {
    return @as(@Vector(3, f32), @floatCast(vector));
}

fn all(value: f64) V3 {
    return @splat(value);
}

fn dot(a: V3, b: V3) f64 {
    return @reduce(.Add, a * b);
}

fn cross(a: V3, b: V3) V3 {
    return .{ a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0] };
}

fn unit(vector: V3) V3 {
    return vector * all(1 / @sqrt(dot(vector, vector)));
}
