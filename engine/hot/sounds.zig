//! What works through every sample that is heard, and through every way that sound takes.
const sound = @import("sound");

pub const panic = @import("hot").panic;

comptime {
    _ = sound.takes.read;
    _ = sound.takes.make;
    _ = sound.Around.start;
    _ = sound.Stage.show;
    _ = sound.Mixer.mix;
}
