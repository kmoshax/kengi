const std = @import("std");
const vk = @import("vulkan");
const plants = @import("plants");
const layout = plants.layout;
const Draw = layout.Draw;

const draw_count = @typeInfo(layout.Drawn).@"enum".field_names.len;

/// Everything that grows, on the GPU.
pub const Garden = struct {
    version: u32,
    squares: vk.Buffer(plants.Square),
    herbs: vk.Buffer(layout.Herb),
    swards: vk.Buffer(layout.Sward),
    /// The colour of the first sward, all herbs together.
    color: [3]f32,

    /// The triangles of a bunch of blades, with many pieces and then with few.
    indices: vk.Buffer(u32),
    /// What is drawn, before the GPU has counted it.
    draws: [draw_count]Draw,
    bunches: vk.Buffer(u32),
    lights: vk.Buffer(layout.Around),

    pub fn init(gpu: *vk.Gpu, share: *const plants.Share) !Garden {
        const near = layout.bunch * indicesOfBlade(layout.pieces_near);
        const far = layout.bunch * indicesOfBlade(layout.pieces_far);
        const indices: vk.Buffer(u32) = try .init(gpu, near + far, .gpu);
        writeBlades(indices.items[0..near], layout.pieces_near);
        writeBlades(indices.items[near..], layout.pieces_far);

        const corners = layout.near_squares + 1;
        return .{
            .version = share.version,
            .squares = try .with(gpu, share.squares[0 .. @as(usize, share.side) * share.side]),
            .herbs = try .with(gpu, &share.herbs),
            .swards = try .with(gpu, &share.swards),
            .color = colorOf(share.herbs[share.swards[0].first..][0..share.swards[0].count]),
            .indices = indices,
            .draws = .{
                .{ .indices = near },
                .{ .indices = far, .first_index = near, .first = layout.most_bunches / 2 },
            },
            .bunches = try .init(gpu, layout.most_bunches, .gpu),
            .lights = try .init(gpu, corners * corners, .gpu),
        };
    }

    pub fn free(self: *Garden, gpu: *vk.Gpu) void {
        inline for (.{ self.squares, self.herbs, self.swards, self.indices, self.bunches, self.lights }) |buffer| buffer.free(gpu);
    }

    pub fn describe(self: *const Garden, share: *const plants.Share, eye: [3]f32) layout.Plants {
        const half = layout.near_squares / 2;
        return .{
            .squares = self.squares.address.as(u32),
            .side = share.side,
            .dense = share.dense,
            .herbs = self.herbs.address,
            .swards = self.swards.address,
            .draws = .nowhere,
            .bunches = self.bunches.address,
            .lights = self.lights.address,
            .corner = .{ squareOf(eye[0]) - half, squareOf(eye[2]) - half },
        };
    }

    fn squareOf(place: f32) i32 {
        return @intFromFloat(@floor(place / layout.square));
    }

    fn colorOf(herbs: []const layout.Herb) [3]f32 {
        var sum: @Vector(3, f32) = @splat(0);
        var before: f32 = 0;
        for (herbs) |herb| {
            sum += @as(@Vector(3, f32), herb.color) * @as(@Vector(3, f32), @splat(herb.until - before));
            before = herb.until;
        }
        return sum;
    }

    fn indicesOfBlade(pieces: u32) u32 {
        return (pieces * 2 - 1) * 3;
    }

    /// Corners go left and right up the strip, and end with the point.
    fn writeBlades(out: []u32, pieces: u32) void {
        const each = indicesOfBlade(pieces);
        for (0..layout.bunch) |blade| {
            const first: u32 = @intCast(blade * (pieces * 2 + 1));
            const strip = out[blade * each ..][0..each];
            for (0..pieces * 2 - 1) |number| {
                const corner = first + @as(u32, @intCast(number));
                const is_turned = number % 2 == 1;
                strip[number * 3 ..][0..3].* = if (is_turned) .{ corner + 1, corner, corner + 2 } else .{ corner, corner + 1, corner + 2 };
            }
        }
    }
};
