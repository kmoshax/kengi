//! What is done with every pixel of a picture before it is drawn for the first time.
const foam = @import("foam");
const images = @import("images");
const scans = @import("scans");

pub const panic = @import("hot").panic;

comptime {
    _ = foam.make;
    _ = images.read;
    _ = images.readEighth;
    _ = images.bc5.pack;
    _ = images.bc7.pack;
    _ = images.Texture.make;
    _ = images.exact.levelsOf;
    _ = scans.pack;
}
