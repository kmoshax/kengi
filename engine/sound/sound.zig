//! Everything that is heard. A game says what sounds where, as it says what is seen, and this package finds out what that is like for
//! whoever listens. It knows nothing of loudspeakers: whoever has some asks for one block after the other.
pub const Share = @import("share.zig").Share;
pub const Recipe = @import("share.zig").Recipe;
pub const Layer = @import("share.zig").Layer;
pub const Said = @import("share.zig").Said;
pub const max_sounds = @import("share.zig").max_sounds;
pub const max_layers = @import("share.zig").max_layers;

pub const Shelf = @import("shelf.zig").Shelf;
pub const Mixer = @import("mixer.zig").Mixer;
pub const Ear = @import("mixer.zig").Ear;
pub const Stage = @import("stage.zig").Stage;
pub const Picture = @import("stage.zig").Picture;
pub const Around = @import("around.zig").Around;
pub const Finder = @import("ways.zig").Finder;
pub const Ways = @import("mixer.zig").Ways;
pub const Surroundings = @import("surroundings.zig").Surroundings;
pub const Room = @import("room.zig").Room;
pub const rounded_from = @import("window.zig").rounded_from;
pub const World = @import("world.zig").World;
pub const Ray = @import("world.zig").Ray;
pub const Ring = @import("ring.zig").Ring;

pub const units = @import("units.zig");
pub const stuffs = @import("stuffs.zig");
pub const wave = @import("wave.zig");
pub const takes = @import("takes.zig");
