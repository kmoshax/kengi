//! Lines of text, with the fonts that lie beside the game.
const std = @import("std");
const bridge = @import("bridge");
const core = @import("core");
const engine = @import("engine");
const outlines = @import("outlines");
const flats = @import("flats.zig");
const Font = outlines.Font;
const Line = outlines.Line;

/// Read when the first text is wanted, and kept as long as the program runs.
const Fonts = struct {
    room: [bridge.max_fonts]Font = undefined,
    /// The number of its first letter among those of all fonts.
    first_letters: [bridge.max_fonts]u32 = undefined,
    count: usize = 0,
    is_read: bool = false,

    fn all(self: *Fonts) []const Font {
        if (!self.is_read) self.read();
        return self.room[0..self.count];
    }

    fn read(self: *Fonts) void {
        self.is_read = true;
        var letter_count: u32 = 0;
        for (engine.shared.*.fontFiles()) |*file| {
            const path = std.mem.sliceTo(&file.path, 0);
            const bytes = std.Io.Dir.cwd().readFileAlloc(core.io.*, path, std.heap.page_allocator, .unlimited) catch |reason| failed(path, reason);
            self.room[self.count] = Font.read(bytes) catch |reason| failed(path, reason);
            self.first_letters[self.count] = letter_count;
            letter_count += self.room[self.count].letter_count;
            self.count += 1;
        }
    }

    fn failed(path: []const u8, reason: anyerror) noreturn {
        std.debug.panic("cannot use the font {s}: {t}", .{ path, reason });
    }

    fn numberOf(self: *Fonts, wanted: []const u8) u8 {
        _ = self.all();
        for (engine.shared.*.fontFiles(), 0..) |*file, number| {
            if (std.mem.eql(u8, std.fs.path.stem(std.mem.sliceTo(&file.path, 0)), wanted)) return @intCast(number);
        }
        std.debug.panic("there is no font {s} beside the game", .{wanted});
    }
};

var fonts: Fonts = .{};
var line: Line = .{};

pub fn widthOf(text: core.Text, font: anytype) f64 {
    const number = fonts.numberOf(font.name.slice());
    line.set(fonts.all(), number, text.slice());
    return line.width * sizeOf(&fonts.all()[number]);
}

/// How large a font is when its capital letters are 1 high.
fn sizeOf(font: *const Font) f32 {
    return font.units / font.capital;
}

pub fn putText(flat: anytype, text: core.Text, font: anytype, side: anytype, apart: f64) void {
    const number = fonts.numberOf(font.name.slice());
    const all = fonts.all();
    line.set(all, number, text.slice());
    if (line.count == 0) return;

    const size = flat.half[0] * sizeOf(&all[number]);
    const between = if (line.is_joined) 0 else apart;
    const width = line.width * size + between * @as(f64, @floatFromInt(line.count - 1));
    const begin: f64 = switch (side) {
        .right => 0,
        .middle => -width / 2,
        .left => -width,
    };

    const along: @Vector(2, f64) = .{ @cos(flat.turn), @sin(flat.turn) };
    const above: @Vector(2, f64) = .{ -along[1], along[0] };
    for (line.letters(), 0..) |letter, i| {
        const right = begin + letter.at[0] * size + between * @as(f64, @floatFromInt(i));
        const up = letter.at[1] * size - flat.half[1] / 2;

        const new = flats.add(flat, .letter) orelse return;
        const place = flat.at + along * @as(@Vector(2, f64), @splat(right)) + above * @as(@Vector(2, f64), @splat(up));
        new.at = @as(@Vector(2, f32), @floatCast(place));
        new.half[0] = @floatCast(size / (all[letter.font].units * outlines.steps));
        new.number = fonts.first_letters[letter.font] + letter.letter;
    }
}
