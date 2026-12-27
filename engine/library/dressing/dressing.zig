//! What the library for making people does in Zig: it hands everything on to the tailor.
const std = @import("std");
const core = @import("core");
const tailor = @import("tailor");
const V2 = tailor.vectors.V2;
const V3 = tailor.vectors.V3;
const float = tailor.vectors.float;

/// What is made stays until the program ends.
fn lasting() std.mem.Allocator {
    return core.memory.*;
}

fn kept(value: anytype) *@TypeOf(value) {
    const place = lasting().create(@TypeOf(value)) catch noMemory();
    place.* = value;
    return place;
}

fn list(comptime Item: type, count: usize) []Item {
    return lasting().alloc(Item, count) catch noMemory();
}

fn noMemory() noreturn {
    @panic("there is no memory left");
}

pub fn readScans(head: core.Text, body: core.Text) Scans {
    var trouble: tailor.Trouble = .{};
    const reading: tailor.Reading = .{ .arena = lasting(), .io = core.io.*, .trouble = &trouble };
    const scans = reading.read(head.slice(), body.slice()) catch std.debug.panic("cannot read {s}: {t}", .{ trouble.file, trouble.why });
    return .{ .scans = kept(scans) };
}

pub const Scans = struct {
    scans: *const tailor.Scans,

    pub fn body(self: Scans, soles: f64) Body {
        const person = tailor.Person.init(lasting(), self.scans, soles) catch |why|
            std.debug.panic("the head does not fit on the body: {t}", .{why});
        return .{ .person = kept(person) };
    }
};

pub const Body = struct {
    person: *tailor.Person,

    pub fn eyes(self: Body) V3 {
        return (self.person.joint(.leftEye) + self.person.joint(.rightEye)) / @as(V3, @splat(2));
    }

    pub fn soles(self: Body) f64 {
        return self.person.soles;
    }

    pub fn joint(self: Body, which: anytype) V3 {
        return self.person.joint(boneOf(which));
    }

    pub fn skin(self: Body, part: anytype) Layer {
        return .{ .layer = kept(self.person.skin(partOf(part)) catch noMemory()) };
    }

    pub fn limb(self: Body, part: anytype) Layer {
        return .{ .layer = kept(self.person.limb(partOf(part)) catch noMemory()) };
    }

    pub fn start(self: Body, material: anytype) Piece {
        return .{ .piece = self.person.start(stuffOf(material)) catch noMemory() };
    }

    pub fn save(self: Body, name: core.Text, faces: anytype, hair: anytype) void {
        self.write(name.slice(), faces, hair) catch |why| std.debug.panic("cannot save {s}: {t}", .{ name.slice(), why });
    }

    fn write(self: Body, name: []const u8, faces: anytype, hair: anytype) !void {
        var arena: std.heap.ArenaAllocator = .init(lasting());
        defer arena.deinit();

        const features = try arena.allocator().alloc(tailor.Features, faces.items.len);
        const mixes = try arena.allocator().alloc(tailor.Mix, faces.items.len);
        for (faces.items, features, mixes) |face, *of, *mix| {
            of.* = featuresOf(face);
            mix.* = face.mix.items;
            if (mix.len > self.person.scans.head.people.len) return error.FaceMixesTooManyPeople;
        }

        const whole = if (hair) |known|
            try tailor.finish(self.person, mixes, hairOf(known), Grows(@TypeOf(known.grows)){ .function = known.grows })
        else
            try tailor.finish(self.person, mixes, no_hair, Nowhere{});
        const file = try tailor.write(arena.allocator(), &whole, self.person.scans.head.shapes, features);

        const folder = std.Io.Dir.cwd();
        if (std.fs.path.dirname(name)) |parent| try folder.createDirPath(core.io.*, parent);
        const path = try std.fmt.allocPrint(arena.allocator(), "{s}.vrm", .{name});
        try folder.writeFile(core.io.*, .{ .sub_path = path, .data = file });
    }
};

fn boneOf(joint: anytype) tailor.Bone {
    return switch (joint) {
        inline else => |of, which| if (@TypeOf(of) == void)
            @field(tailor.Bone, @tagName(which))
        else
            sideOf(of.side).bone(capitalized(@tagName(which))),
    };
}

fn capitalized(comptime name: []const u8) []const u8 {
    return .{std.ascii.toUpper(name[0])} ++ name[1..];
}

fn sideOf(side: anytype) tailor.Side {
    return switch (side) {
        inline else => |known| @field(tailor.Side, @tagName(known)),
    };
}

fn partOf(part: anytype) tailor.Part {
    return switch (part) {
        .trunk => .trunk,
        .head => .head,
        .arm => |of| .{ .arm = sideOf(of.side) },
        .leg => |of| .{ .leg = sideOf(of.side) },
    };
}

fn stuffOf(material: anytype) tailor.Stuff {
    if (material.glow > 0) @panic("what people wear cannot glow");
    const color: [3]f32 = @as(@Vector(3, f32), @floatCast(material.color));
    return switch (material.surface) {
        .scanned => |of| .{
            .scan = .{ .name = lasting().dupe(u8, of.scan.name.slice()) catch noMemory(), .wide = @floatCast(of.scan.wide) },
            .surface = .plaster,
            .color = color,
        },
        inline else => |_, surface| .{ .scan = null, .surface = @field(tailor.Surface, @tagName(surface)), .color = color },
    };
}

fn featuresOf(face: anytype) tailor.Features {
    return .{
        .tone = @floatCast(face.tone),
        .freckles = @floatCast(face.freckles),
        .blush = @floatCast(face.blush),
        .oil = @floatCast(face.oil),
        .iris = tailor.vectors.kept(face.iris),
        .hair = tailor.vectors.kept(face.hair),
        .beard = @floatCast(face.beard),
        .age = @floatCast(face.age),
        .dirt = @floatCast(face.dirt),
    };
}

fn hairOf(hair: anytype) tailor.Hair {
    return .{
        .strands = @intCast(hair.strands),
        .shortest = hair.shortest,
        .longest = hair.longest,
        .width = hair.width,
        .combed = hair.combed,
        .scatter = hair.scatter,
        .lift = hair.lift,
        .darkness = hair.darkness,
        .shade = hair.shade,
    };
}

fn Grows(comptime Function: type) type {
    return struct {
        function: Function,

        pub fn at(self: @This(), place: V3) f64 {
            return self.function.run(.{place});
        }
    };
}

const no_hair: tailor.Hair = .{
    .strands = 0,
    .shortest = 0,
    .longest = 0,
    .width = 0,
    .combed = tailor.vectors.up,
    .scatter = @splat(0),
    .lift = 0,
    .darkness = 0,
    .shade = 0,
};

const Nowhere = struct {
    pub fn at(_: Nowhere, _: V3) f64 {
        return 0;
    }
};

pub const Way = struct {
    way: *const tailor.Way,

    pub fn long(self: Way) f64 {
        return self.way.long();
    }

    pub fn middle(self: Way, at: f64) V3 {
        return self.way.look(at, 0).from;
    }

    pub fn along(self: Way, height: f64) f64 {
        return self.way.alongTo(height);
    }
};

pub fn wayThrough(joints: core.List(V3), front: V3) Way {
    const most = tailor.ways.Limb.most + 1;
    if (joints.items.len < 2 or joints.items.len > most) std.debug.panic("a way goes through 2 to {d} joints, not {d}", .{ most, joints.items.len });
    return .{ .way = kept(tailor.Way{ .limb = .init(joints.items, front) }) };
}

pub fn wayAroundTrunk(neck: V3, neckline: anytype, chest: V3, hem: f64) Way {
    const collar: tailor.ways.Trunk.Collar = .{ .at = neck, .wide = neckline.wide, .tilt = neckline.tilt };
    return .{ .way = kept(tailor.Way{ .trunk = .init(collar, chest, hem) }) };
}

pub fn wayDown(top: V3, foot: V3, from: f64, to: f64, long: f64) Way {
    return .{ .way = kept(tailor.Way{ .upright = .{ .top = top, .foot = foot, .from = from, .to = to, .long = long } }) };
}

pub const Layer = struct {
    layer: *const tailor.Layer,

    pub fn height(self: Layer, above: V3, out: V3) f64 {
        const reach = 0.04;
        const hit = self.layer.hit(above + out * @as(V3, @splat(reach)), -out, reach) orelse return 0;
        return reach - hit.on.far;
    }
};

pub fn worn(pieces: core.List(Piece)) Layer {
    const known = list(*const tailor.Piece, pieces.items.len);
    for (known, pieces.items) |*to, piece| to.* = piece.piece;
    return .{ .layer = kept(tailor.worn(lasting(), known) catch noMemory()) };
}

fn under(over: core.List(Layer), ground: ?f64) tailor.Under {
    const layers = list(*const tailor.Layer, over.items.len);
    for (layers, over.items) |*to, layer| to.* = layer.layer;
    return .{ .layers = layers, .shoe = if (ground) |known| .{ .ground = known } else null };
}

pub fn hangOver(way: Way, over: core.List(Layer), cut: anytype, ground: ?f64) Cloth {
    const size: tailor.laying.Size = .{ .from = cut.from, .to = cut.to, .cell = cut.cell };
    if (!(size.to > size.from) or !(size.cell > 0)) std.debug.panic("cloth cannot go from {d} m to {d} m in cells of {d} m", .{ size.from, size.to, size.cell });

    const spans = list(bool, size.rows() + 2 * tailor.laying.margin);
    for (spans, 0..) |*is_straight, row| is_straight.* = cut.spans.run(.{size.begin() + float(row) * size.cell});
    const laid = tailor.laying.lay(lasting(), way.way, &under(over, ground), &size, spans) catch |why| switch (why) {
        error.OutOfMemory => noMemory(),
        error.NothingUnder => std.debug.panic("there is nothing under cloth that goes from {d} m to {d} m", .{ size.from, size.to }),
    };

    const rows = list(tailor.hanging.Cut.Row, size.rows());
    const sewn = list(bool, rows.len * laid.columns);
    const folds = list(?f64, sewn.len);
    for (rows, 0..) |*row, number| {
        const along = size.from + float(number) * size.cell;
        row.* = .{ .around = cut.around.run(.{along}), .along = cut.along.run(.{along}), .tied = cut.tied.run(.{along}) };
        const first = number * laid.columns;
        for (sewn[first..][0..laid.columns], folds[first..][0..laid.columns], 0..) |*is_sewn, *fold, column| {
            const around = float(column) / float(laid.columns);
            is_sewn.* = cut.sewn.run(.{ along, around });
            fold.* = cut.folds.run(.{ along, around });
        }
    }
    const hung: tailor.hanging.Cut = .{
        .gap = cut.gap,
        .stiff = cut.stiff,
        .falls = cut.falls,
        .seconds = cut.hangs,
        .rows = rows,
        .is_sewn = sewn,
        .folds = folds,
    };
    return .{ .sheet = kept(tailor.hanging.hang(lasting(), &laid, &hung) catch noMemory()) };
}

pub const Cloth = struct {
    sheet: *const tailor.Sheet,

    pub fn from(self: Cloth) f64 {
        return self.sheet.from;
    }

    pub fn cell(self: Cloth) f64 {
        return self.sheet.cell;
    }

    pub fn end(self: Cloth) core.List(struct { V3, Holds }) {
        const ring = list(struct { V3, Holds }, self.sheet.columns);
        for (ring, self.sheet.points.len - ring.len..) |*to, i| to.* = .{ self.sheet.point(i), .{ .holds = &self.sheet.holds[i] } };
        return .part(ring);
    }

    pub fn laid(self: Cloth, over: core.List(Layer), until: f64) Cloth {
        const seam: tailor.laying.Seam = .{ .over = under(over, null), .until = until };
        return .{ .sheet = kept(tailor.laying.layOver(lasting(), self.sheet, &seam) catch noMemory()) };
    }

    pub fn bridged(self: Cloth, times: i64) Cloth {
        return .{ .sheet = kept(tailor.bridge(lasting(), self.sheet, @intCast(times)) catch noMemory()) };
    }

    pub fn surface(self: Cloth, along: f64, around: f64) struct { V3, V3, Holds } {
        const place = self.sheet.surfaceAt(along, around);
        return .{ place.at, place.normal, .{ .holds = kept(self.sheet.holdsAt(along, around)) } };
    }

    pub fn girth(self: Cloth, along: f64) f64 {
        return self.sheet.girthAt(along);
    }
};

pub const Holds = struct { holds: *const tailor.Holds };

pub fn heldBy(joint: anytype) Holds {
    return .{ .holds = kept(tailor.bones.heldBy(boneOf(joint))) };
}

pub const Piece = struct {
    piece: *tailor.Piece,

    pub fn net(self: Piece, rows: anytype, closed: bool) void {
        const columns = rows.items[0].items.len;
        const knots = list(tailor.Knot, rows.items.len * columns);
        for (rows.items, 0..) |row, number| {
            if (row.items.len != columns) std.debug.panic("a net has rows of {d} and of {d} points", .{ columns, row.items.len });
            for (knots[number * columns ..][0..columns], row.items) |*to, knot| to.* = .{ .at = knot.at, .on = knot.on, .holds = knot.holds.holds };
        }
        self.piece.net(lasting(), knots, columns, closed) catch noMemory();
    }

    pub fn cover(self: Piece, sheet: Cloth, turned_in: f64) void {
        self.piece.cover(lasting(), sheet.sheet, turned_in) catch noMemory();
    }
};
