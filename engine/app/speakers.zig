//! The speakers of this computer. Only somebody who plays opens them.
const std = @import("std");
const c = @import("vulkan").c;
const units = @import("sound").units;
const Block = @import("hearing.zig").Block;
const Hearing = @import("hearing.zig").Hearing;

/// Nothing should be loud before somebody has chosen how loud.
const volume = 0.35;

pub const Speakers = struct {
    stream: *c.SDL_AudioStream,

    /// Nothing when this computer has no speakers, because one can play without.
    pub fn open(hearing: *Hearing) ?Speakers {
        _ = c.SDL_SetHint(c.SDL_HINT_AUDIO_DEVICE_SAMPLE_FRAMES, std.fmt.comptimePrint("{d}", .{units.block}));
        if (!c.SDL_InitSubSystem(c.SDL_INIT_AUDIO)) return complain();
        const wanted: c.SDL_AudioSpec = .{ .format = c.SDL_AUDIO_F32LE, .channels = 2, .freq = units.rate };
        const stream = c.SDL_OpenAudioDeviceStream(c.SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK, &wanted, fill, hearing) orelse return complain();
        _ = c.SDL_SetAudioStreamGain(stream, volume);
        _ = c.SDL_ResumeAudioStreamDevice(stream);
        return .{ .stream = stream };
    }

    /// Nothing is asked for any more when this returns.
    pub fn close(self: Speakers) void {
        c.SDL_DestroyAudioStream(self.stream);
    }

    fn complain() ?Speakers {
        std.log.warn("there will be no sound: {s}", .{std.mem.span(c.SDL_GetError())});
        return null;
    }

    fn fill(context: ?*anyopaque, stream: ?*c.SDL_AudioStream, needed: c_int, _: c_int) callconv(.c) void {
        const hearing: *Hearing = @ptrCast(@alignCast(context.?));
        var left = needed;
        while (left > 0) : (left -= @sizeOf(Block)) {
            var block: Block = undefined;
            hearing.mix(&block);
            _ = c.SDL_PutAudioStreamData(stream, &block, @sizeOf(Block));
        }
    }
};
