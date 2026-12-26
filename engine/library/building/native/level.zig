//! Collects what the file of a level will hold.
const std = @import("std");
const core = @import("core");
const gpu = @import("shaders");
const scene = @import("scene");
const Look = @import("look.zig").Look;
const things = @import("thing.zig");
const vectors = @import("vectors.zig");
const V2 = vectors.V2;
const V3 = vectors.V3;
const all = vectors.all;
const cross = vectors.cross;
const dot = vectors.dot;
const small = vectors.small;
const unit = vectors.unit;
const Stuff = @FieldType(scene.Solid, "stuff");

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

    pub fn mark(self: Level, name: core.Text, place: V3, yaw: f64, pitch: f64) void {
        const is: scene.Place = .{ .position = small(place), .yaw = @floatCast(yaw), .pitch = @floatCast(pitch), .name = shortName(name.slice()) };
        self.draft.add(.places, is);
    }

    pub fn lamp(self: Level, place: V3, reach: f64, light: V3, ahead: V3, wide: f64) void {
        self.draft.add(.lamps, .{
            .position = small(place),
            .reach = @floatCast(reach),
            .color = small(light),
            .ahead = small(ahead),
            .narrow = @floatCast(@cos(wide)),
        });
    }

    pub fn water(self: Level, name: core.Text, low: V3, high: V3) void {
        self.draft.add(.waters, .{ .low = small(low), .high = small(high), .name = shortName(name.slice()) });
    }

    pub fn region(self: Level, name: core.Text, middle: V3, size: V3, yaw: f64) void {
        self.draft.add(.regions, .{ .name = shortName(name.slice()), .middle = small(middle), .size = small(size), .yaw = @floatCast(yaw) });
    }

    pub fn mesh(self: Level, corners: anytype, indices: core.List(i64), material: anytype) void {
        const first = self.draft.map.count(.vertices);
        for (corners.items) |corner| {
            self.draft.corner(corner.place, corner.out, corner.on orelse onWorld(corner.place, corner.out), 1);
        }
        const group = self.draft.indicesOf(.of(material));
        for (indices.items) |index| group.append(self.draft.map.gpa, first + @as(u32, @intCast(index))) catch @panic("OOM");
    }

    pub fn solid(self: Level, planes: anytype, low: V3, high: V3, stuff: anytype, stops_rays: bool) void {
        const first = self.draft.map.count(.faces);
        for (planes.items) |plane| self.draft.add(.faces, .{ .normal = small(plane.out), .far = @floatCast(plane.far) });
        self.draft.add(.solids, .{
            .low = small(low),
            .high = small(high),
            .first = first,
            .planes = .{ .count = @intCast(planes.items.len), .lets_rays_through = !stops_rays },
            .stuff = stuffOf(stuff),
        });
    }

    pub fn addShape(self: Level, sides: core.List(core.List(V3)), material: anytype, stuff: anytype, is_solid: bool) void {
        self.draft.shape(sides, .of(material), if (is_solid) stuffOf(stuff) else null);
    }

    pub fn turned(self: Level, begin: V3, along: V3, profile: core.List(V2), material: anytype, sides: i64) void {
        self.draft.turned(begin, along, profile.items, .of(material), @intCast(sides));
    }

    pub fn put(self: Level, thing: things.Thing, at: anytype) void {
        self.draft.put(thing.draft, .of(at));
    }

    pub fn putKnown(self: Level, name: core.Text, at: anytype) void {
        const frame: things.Frame = .of(at);
        self.draft.add(.copies, copyIn(frame, self.draft.knownKind(shortName(name.slice()))));
    }

    pub fn loosen(self: Level, name: core.Text, thing: things.Thing, at: anytype, size: V3, hinge: V3, stuff: anytype) void {
        const frame: things.Frame = .of(at);
        const middle = frame.at + V3{ 0, size[1] / 2, 0 };
        const away = hinge - middle;
        self.draft.loose.append(self.draft.map.gpa, .{
            .thing = thing.draft,
            .is = .{
                .name = shortName(name.slice()),
                .position = small(middle),
                // Yaw 0 looks along -z, and more of it to the left.
                .yaw = @floatCast(std.math.atan2(-frame.ahead[0], -frame.ahead[2])),
                .size = small(size),
                .hinge = small(.{ dot(away, frame.right), dot(away, frame.above), dot(away, frame.ahead) }),
                .kind = undefined,
                .stuff = stuffOf(stuff),
            },
        }) catch @panic("OOM");
    }
};

const Draft = struct {
    map: scene.Making(scene.Map),
    /// What looks the same is drawn at once.
    groups: std.ArrayList(Group) = .empty,
    /// Where each thing stands. It is in the file once.
    stood: std.AutoArrayHashMapUnmanaged(*const things.Draft, std.ArrayList(scene.Copy)) = .empty,
    loose: std.ArrayList(Loose) = .empty,

    const Group = struct { look: Look, indices: std.ArrayList(u32) = .empty };
    const Loose = struct { thing: *const things.Draft, is: scene.Loose };

    fn add(self: *Draft, comptime section: scene.Map.Section, item: scene.Map.Item(section)) void {
        _ = self.number(section, item);
    }

    /// Adds it, and gives its number in the section.
    fn number(self: *Draft, comptime section: scene.Map.Section, item: scene.Map.Item(section)) u32 {
        return self.map.add(section, item) catch @panic("OOM");
    }

    fn shape(self: *Draft, sides: core.List(core.List(V3)), look: Look, solid: ?Stuff) void {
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
        for (sides.items) |side| self.flat(side.items, sum / all(count), look);
        if (solid) |stuff| self.add(.solids, .{
            .low = small(low),
            .high = small(high),
            .first = first,
            .planes = .{ .count = @intCast(sides.items.len), .lets_rays_through = false },
            .stuff = stuff,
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
            self.corner(place, out, onWorld(place, out), 1);
        }

        const indices = self.indicesOf(look);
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
        const indices = self.indicesOf(look);

        for (profile[0 .. profile.len - 1], profile[1..]) |from, to| {
            const way = to - from;
            const long = @sqrt(@reduce(.Add, way * way));
            const first = self.map.count(.vertices);

            for (0..sides + 1) |i| {
                const angle = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(sides)) * 2 * std.math.pi;
                const outward = side * all(@cos(angle)) + up * all(@sin(angle));
                const out = outward * all(way[0] / long) - along * all(way[1] / long);
                for ([_]V2{ from, to }) |ring| {
                    self.corner(begin + (along * all(ring[0]) + outward * all(ring[1])), out, .{ angle * ring[1], ring[0] }, 1);
                }
            }
            for (0..sides) |i| {
                const near = first + @as(u32, @intCast(i)) * 2;
                indices.appendSlice(self.map.gpa, &.{ near, near + 1, near + 3, near, near + 3, near + 2 }) catch @panic("OOM");
            }
        }
    }

    /// Its material is as bright there as `dye` says, from 0 to 1.
    fn corner(self: *Draft, place: V3, out: V3, uv: V2, dye: f64) void {
        const byte: u32 = @intFromFloat(@floor(255 * std.math.clamp(dye, 0, 1) + 0.5));
        self.add(.vertices, .{
            .position = small(place),
            .color = 0xff000000 | byte * 0x10101,
            .normal = small(out),
            .joints = @splat(0),
            .uv = @as(@Vector(2, f32), @floatCast(uv)),
            .weights = .{ 255, 0, 0, 0 },
        });
    }

    fn indicesOf(self: *Draft, look: Look) *std.ArrayList(u32) {
        for (self.groups.items) |*group| if (std.meta.eql(group.look, look)) return &group.indices;
        self.groups.append(self.map.gpa, .{ .look = look }) catch @panic("OOM");
        return &self.groups.items[self.groups.items.len - 1].indices;
    }

    fn put(self: *Draft, thing: *const things.Draft, frame: things.Frame) void {
        const entry = self.stood.getOrPutValue(self.map.gpa, thing, .empty) catch @panic("OOM");
        entry.value_ptr.append(self.map.gpa, copyIn(frame, undefined)) catch @panic("OOM");
    }

    /// One that has only a name in the file.
    fn knownKind(self: *Draft, name: [12]u8) u32 {
        const kinds = std.mem.bytesAsSlice(scene.Kind, self.map.sections.getPtr(.kinds).items);
        for (kinds, 0..) |kind, i| if (std.mem.eql(u8, &kind.name, &name)) return @intCast(i);
        return self.number(.kinds, .{ .name = name, .first = 0, .count = 0 });
    }

    fn save(self: *Draft, name: []const u8) !void {
        for (self.groups.items) |group| self.part(group.look, group.indices.items, 0);
        self.addThings();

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

    /// Triangles that share a look. Their indices count from the corner `start`.
    fn part(self: *Draft, look: Look, indices: []const u32, start: u32) void {
        const first = self.map.count(.indices);
        for (indices) |index| self.add(.indices, start + index);
        const material = self.number(.material, .{ .tint = look.tint, .kind = self.surfaceOf(look) });
        self.add(.parts, .{ .first = first, .count = @intCast(indices.len), .material = material, .unused = 0 });
    }

    fn surfaceOf(self: *Draft, look: Look) gpu.Surface {
        const wanted = switch (look.surface) {
            .made => |surface| return surface,
            .scanned => |scan| scan,
        };
        const known = std.mem.bytesAsSlice(scene.Scan, self.map.sections.getPtr(.scans).items);
        const place = for (known, 0..) |scan, i| {
            if (std.meta.eql(scan, wanted)) break i;
        } else self.number(.scans, wanted);
        return @fromBackingInt(@intCast(gpu.first_scan + place));
    }

    /// The reader wants their parts behind all others.
    fn addThings(self: *Draft) void {
        var kinds: std.AutoHashMapUnmanaged(*const things.Draft, u32) = .empty;
        defer kinds.deinit(self.map.gpa);

        for (self.stood.keys(), self.stood.values()) |thing, copies| {
            const kind = self.kindOf(&kinds, thing);
            for (copies.items) |known| {
                var copy = known;
                copy.kind = kind;
                self.add(.copies, copy);
            }
        }
        for (self.loose.items) |loose| {
            var own = loose.is;
            own.kind = self.kindOf(&kinds, loose.thing);
            self.add(.loose, own);
        }
    }

    fn kindOf(self: *Draft, kinds: *std.AutoHashMapUnmanaged(*const things.Draft, u32), thing: *const things.Draft) u32 {
        const entry = kinds.getOrPut(self.map.gpa, thing) catch @panic("OOM");
        if (!entry.found_existing) {
            const first = self.map.count(.parts);
            for (thing.parts.items) |one| {
                const start = self.map.count(.vertices);
                for (one.corners.items) |at| self.corner(at.place, at.out, .{ at.uv[0], -at.uv[1] }, at.dye);
                self.part(one.look, one.indices.items, start);
            }
            entry.value_ptr.* = self.number(.kinds, .{ .name = @splat(0), .first = first, .count = @intCast(thing.parts.items.len) });
        }
        return entry.value_ptr.*;
    }
};

fn copyIn(frame: things.Frame, kind: u32) scene.Copy {
    return .{
        .position = small(frame.at),
        .right = small(frame.right),
        .up = small(frame.above),
        .back = small(-frame.ahead),
        .kind = kind,
    };
}

/// Lays a picture over walls and floors so that it repeats every metre of the world.
fn onWorld(place: V3, out: V3) V2 {
    if (@abs(out[1]) > 0.7) return .{ place[0], place[2] };
    return .{ if (@abs(out[0]) > @abs(out[2])) place[2] else place[0], -place[1] };
}

fn stuffOf(stuff: anytype) Stuff {
    return switch (stuff) {
        inline else => |known| @field(Stuff, @tagName(known)),
    };
}

fn shortName(name: []const u8) [12]u8 {
    var short: [12]u8 = @splat(0);
    if (name.len > short.len) std.debug.panic("the name {s} is longer than {d} letters", .{ name, short.len });
    @memcpy(short[0..name.len], name);
    return short;
}
