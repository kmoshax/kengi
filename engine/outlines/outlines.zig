//! Shapes out of curves: letters from font files, and what is drawn with a pen. Nothing here knows how they come onto a picture.
const std = @import("std");

pub const Font = @import("font.zig").Font;
pub const Line = @import("line.zig").Line;
pub const Placed = @import("line.zig").Placed;
pub const max_letters = @import("line.zig").max_letters;
pub const Pen = @import("path.zig").Pen;
pub const Curve = @import("path.zig").Curve;
pub const Shelf = @import("bands.zig").Shelf;
pub const steps = @import("bands.zig").steps;
pub const max_curves = @import("bands.zig").max_curves;
