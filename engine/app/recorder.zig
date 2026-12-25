//! Takes the place of the speakers while the engine checks itself: it asks for as much
//! sound as the match has time, and keeps it.
const std = @import("std");
const sound = @import("sound");
const units = sound.units;
const Watch = @import("watch").Watch;
const Block = @import("hearing.zig").Block;
const Hearing = @import("hearing.zig").Hearing;

/// The highest pressure that a speaker can do.
const full = 1.0;
/// Short tips may be rounded, but when so much of a whole block is, one hears it as a rattle.
const most_rounded = 0.5;
/// How much sharper than what is around it a bend in the wave may be, where nothing begins.
const sharpest = 4;
/// Anything quieter than this is no click that somebody could hear.
const barely = 0.0003;
/// Below this a match with sounds counts as silent.
const silent = 0.001;

pub const Recorder = struct {
    gpa: std.mem.Allocator,
    hearing: *Hearing,
    heard: std.ArrayList([2]f32) = .empty,
    /// For each block, whether something in it began.
    begins: std.ArrayList(bool) = .empty,

    pub fn free(self: *Recorder) void {
        self.heard.deinit(self.gpa);
        self.begins.deinit(self.gpa);
    }

    /// Mixes everything up to this second of the match.
    pub fn listenUntil(self: *Recorder, second: f32) !void {
        while (units.seconds(self.heard.items.len) < second) {
            var block: Block = undefined;
            self.hearing.mix(&block);
            try self.heard.appendSlice(self.gpa, &block);
            try self.begins.append(self.gpa, self.hearing.mixer.has_beginning);
        }
    }

    pub fn save(self: *const Recorder, path: []const u8) !void {
        try sound.wave.write(self.gpa, self.hearing.clock.io, path, self.heard.items);
    }

    /// The highest pressure of all, where 1 is what a speaker can do.
    pub fn loudest(self: *const Recorder) f32 {
        var highest: f32 = 0;
        for (self.heard.items) |both| highest = @max(highest, @abs(both[0]), @abs(both[1]));
        return highest;
    }

    pub fn examine(self: *const Recorder, watch: *Watch) void {
        const stage = &self.hearing.stage;
        const nowhere = .{ 0, 0, 0 };
        if (stage.begun == 0) return;

        watch.second = 0;
        _ = watch.look(.{ .what = "sounds that go on for ever", .amount = @floatFromInt(stage.endless), .limit = 0, .at = nowhere, .who = 0 });
        _ = watch.look(.{ .what = "a match with sounds is silent", .amount = @floatFromInt(@intFromBool(self.loudest() < silent)), .limit = 0, .at = nowhere, .who = 0 });

        const blocks = self.begins.items.len;
        for (0..blocks) |number| {
            watch.second = units.seconds(number * units.block);
            const block = self.heard.items[number * units.block ..][0..units.block];
            var highest: f32 = 0;
            var rounded: u32 = 0;
            for (block) |both| for (both) |sample| {
                rounded += @intFromBool(@abs(sample) > sound.rounded_from);
                highest = if (std.math.isFinite(sample)) @max(highest, @abs(sample)) else std.math.inf(f32);
            };
            _ = watch.look(.{ .what = "sound is cut off at the top", .amount = highest, .limit = full, .at = nowhere, .who = 0 });
            const share = @as(f32, @floatFromInt(rounded)) / (2 * units.block);
            _ = watch.look(.{ .what = "the wave has no tips left", .amount = share, .limit = most_rounded, .at = nowhere, .who = 0 });
            if (number < 2 or number + 2 > blocks or self.beginsNear(number)) continue;

            const around = @max(barely, self.sharpnessOf(number - 1), self.sharpnessOf(number + 1));
            _ = watch.look(.{ .what = "a click in the sound", .amount = self.sharpnessOf(number) / around, .limit = sharpest, .at = nowhere, .who = 0 });
        }
    }

    /// The window holds back one block.
    fn beginsNear(self: *const Recorder, number: usize) bool {
        for (self.begins.items[number - 2 .. number + 1]) |begins| if (begins) return true;
        return false;
    }

    /// How sharply the wave bends in this block at most.
    fn sharpnessOf(self: *const Recorder, number: usize) f32 {
        const from = number * units.block;
        var highest: f32 = 0;
        for (from..from + units.block) |place| {
            for (0..2) |ear| {
                const bend = self.heard.items[place][ear] - 2 * self.heard.items[place - 1][ear] + self.heard.items[place - 2][ear];
                highest = @max(highest, @abs(bend));
            }
        }
        return highest;
    }
};
