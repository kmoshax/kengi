//! Expressions: lists of points that move, and what changes about the materials.
const std = @import("std");
const parts = @import("people").parts;
const gltf = @import("gltf.zig");
const vrm0 = @import("vrm0.zig");
const vrm1 = @import("vrm1.zig");
const Meshes = @import("meshes.zig").Meshes;
const Expression = parts.Expression;
const Face = parts.Face;
const Somebody = parts.Somebody;

/// Points that move less than this, in metres, stay where they are.
const least_move = 1e-6;

pub const Faces = struct {
    arena: std.mem.Allocator,
    /// Emptied after every face, because each one needs many numbers for a moment.
    scratch: std.heap.ArenaAllocator,
    document: gltf.Document,
    meshes: Meshes,
    material_count: usize,
    list: std.ArrayList(Face) = .empty,

    pub const Read = struct { faces: []const Face, people: []const Somebody };

    pub fn read(
        arena: std.mem.Allocator,
        gpa: std.mem.Allocator,
        document: gltf.Document,
        version: gltf.Version,
        meshes: Meshes,
        material_count: usize,
    ) !Faces.Read {
        var self: Faces = .{
            .arena = arena,
            .scratch = .init(gpa),
            .document = document,
            .meshes = meshes,
            .material_count = material_count,
        };
        defer self.scratch.deinit();

        switch (version) {
            .zero => |person| for (person.blendShapeMaster.blendShapeGroups) |from| try self.add0(from),
            .one => |person| {
                try self.addAll1(person.expressions.preset);
                try self.addAll1(person.expressions.custom);
            },
        }
        const people = try self.addPeople();
        return .{ .faces = self.list.items, .people = people };
    }

    /// Theirs come after all others.
    fn addPeople(self: *Faces) ![]const Somebody {
        const from = self.document.description.extensions.KENGI_people.people;
        const out = try self.arena.alloc(Somebody, from.len);
        for (from, out) |known, *somebody| {
            somebody.* = .{ .face = @intCast(self.list.items.len), .features = known.features };
            try self.list.append(self.arena, .{
                .expression = null,
                .moves = try self.movesOf(&.{.{ .node = known.node, .index = known.index, .weight = 1 }}),
                .changes = &.{},
                .all_or_nothing = false,
                .takes = .{},
            });
        }
        return out;
    }

    fn movesOf(self: *Faces, binds: []const vrm1.Expression.Bind) ![]const Face.Move {
        defer _ = self.scratch.reset(.retain_capacity);
        var moving: Moving = try .init(self);
        for (binds) |bind| {
            const node = try gltf.at(self.document.description.nodes, bind.node);
            try moving.add(node.mesh orelse return error.BrokenFile, bind.index, bind.weight);
        }
        return moving.finish();
    }

    fn add0(self: *Faces, from: vrm0.Expression) !void {
        defer _ = self.scratch.reset(.retain_capacity);
        var moving: Moving = try .init(self);
        for (from.binds) |bind| try moving.add(bind.mesh, bind.index, bind.weight / 100);

        try self.list.append(self.arena, .{
            .expression = expressionOfVersion0(from),
            .moves = try moving.finish(),
            .changes = &.{},
            .all_or_nothing = from.isBinary,
            .takes = .{},
        });
    }

    fn expressionOfVersion0(from: vrm0.Expression) ?Expression {
        const renamed: std.StaticStringMap(Expression) = .initComptime(.{
            .{ "joy", .happy },          .{ "fun", .relaxed },         .{ "sorrow", .sad },
            .{ "a", .aa },               .{ "i", .ih },                .{ "u", .ou },
            .{ "e", .ee },               .{ "o", .oh },                .{ "blink_l", .blinkLeft },
            .{ "blink_r", .blinkRight }, .{ "lookup", .lookUp },       .{ "lookdown", .lookDown },
            .{ "lookleft", .lookLeft },  .{ "lookright", .lookRight },
        });
        if (renamed.get(from.presetName)) |expression| return expression;
        if (std.meta.stringToEnum(Expression, from.presetName)) |expression| return expression;
        return for (std.enums.values(Expression)) |expression| {
            if (std.ascii.eqlIgnoreCase(@tagName(expression), from.name)) break expression;
        } else null;
    }

    fn addAll1(self: *Faces, expressions: std.json.ArrayHashMap(vrm1.Expression)) !void {
        var each = expressions.map.iterator();
        while (each.next()) |entry| try self.add1(entry.key_ptr.*, entry.value_ptr.*);
    }

    fn add1(self: *Faces, name: []const u8, from: vrm1.Expression) !void {
        try self.list.append(self.arena, .{
            .expression = std.meta.stringToEnum(Expression, name),
            .moves = try self.movesOf(from.morphTargetBinds),
            .changes = try self.changes(from),
            .all_or_nothing = from.isBinary,
            .takes = .{
                .blinking = shareOf(from.overrideBlink),
                .looking = shareOf(from.overrideLookAt),
                .talking = shareOf(from.overrideMouth),
            },
        });
    }

    fn shareOf(override: vrm1.Expression.Override) Face.Share {
        return switch (override) {
            .none => .nothing,
            .block => .everything,
            .blend => .as_much_as_it_shows,
        };
    }

    fn changes(self: *Faces, from: vrm1.Expression) ![]const parts.Change {
        var out: std.ArrayList(parts.Change) = .empty;
        for (from.materialColorBinds) |bind| {
            if (bind.material >= self.material_count) return error.BrokenFile;
            const color = bind.targetValue[0..3].*;
            try out.append(self.arena, .{ .material = bind.material, .to = switch (bind.type) {
                .color => .{ .base = bind.targetValue },
                .emissionColor => .{ .emissive = color },
                .shadeColor => .{ .shade = color },
                .matcapColor => .{ .matcap = color },
                .rimColor => .{ .rim = color },
                .outlineColor => .{ .outline = color },
            } });
        }
        for (from.textureTransformBinds) |bind| {
            if (bind.material >= self.material_count) return error.BrokenFile;
            try out.append(self.arena, .{ .material = bind.material, .to = .{ .uv = bind.offset ++ bind.scale } });
        }
        return out.items;
    }
};

/// Adds up what several targets do to the same points.
const Moving = struct {
    faces: *Faces,
    positions: [][3]f32,
    normals: [][3]f32,

    fn init(faces: *Faces) !Moving {
        const scratch = faces.scratch.allocator();
        const count = faces.meshes.vertices.items.len;
        const self: Moving = .{
            .faces = faces,
            .positions = try scratch.alloc([3]f32, count),
            .normals = try scratch.alloc([3]f32, count),
        };
        @memset(self.positions, @splat(0));
        @memset(self.normals, @splat(0));
        return self;
    }

    fn add(self: *Moving, mesh: u32, index: u32, weight: f32) !void {
        for (self.faces.meshes.runs.items) |run| {
            if (run.mesh != mesh or index >= run.targets.len) continue;
            const target = run.targets[index];
            try self.addList(self.positions, run, target.POSITION, weight);
            try self.addList(self.normals, run, target.NORMAL, weight);
        }
    }

    fn addList(self: *Moving, sums: [][3]f32, run: Meshes.Run, list: ?u32, weight: f32) !void {
        const shifts = try self.faces.document.numbers(f32, 3, self.faces.scratch.allocator(), list orelse return);
        if (shifts.len != run.count) return error.BrokenFile;
        for (sums[run.first..][0..run.count], shifts) |*sum, shift| {
            for (sum, shift) |*value, change| value.* += change * weight;
        }
    }

    fn finish(self: Moving) ![]const Face.Move {
        var count: usize = 0;
        for (self.positions) |position| count += @intFromBool(isMoved(position));

        const out = try self.faces.arena.alloc(Face.Move, count);
        var next: usize = 0;
        for (self.positions, self.normals, 0..) |position, normal, vertex| {
            if (!isMoved(position)) continue;
            out[next] = .{ .vertex = @intCast(vertex), .position = position, .normal = normal };
            next += 1;
        }
        return out;
    }

    fn isMoved(position: [3]f32) bool {
        return @reduce(.Max, @abs(@as(@Vector(3, f32), position))) >= least_move;
    }
};
