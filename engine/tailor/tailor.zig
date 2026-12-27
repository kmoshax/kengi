//! Makes people: joins a head and a body that were scanned, hangs cloth on them, lets hair grow, and says what a file has to say about them.
pub const Bone = bones.Bone;
pub const Features = @import("people").layout.Features;
pub const Hair = @import("head/strands.zig").Hair;
pub const Holds = bones.Holds;
pub const Knot = @import("cloth/piece.zig").Knot;
pub const Layer = under.Layer;
pub const Mix = person.Mix;
pub const Part = person.Part;
pub const Person = person.Person;
pub const Piece = @import("cloth/piece.zig").Piece;
pub const Rays = @import("rays.zig").Rays;
pub const Reading = @import("scans/scans.zig").Reading;
pub const Scans = @import("scans/scans.zig").Scans;
pub const Sheet = @import("cloth/sheet.zig").Sheet;
pub const Side = bones.Side;
pub const Scan = @import("people").parts.Scan;
pub const Surface = @import("shaders").Surface;
pub const Stuff = @import("cloth/piece.zig").Stuff;
pub const Trouble = @import("scans/scans.zig").Trouble;
pub const Under = under.Under;
pub const Way = ways.Way;

pub const bones = @import("bones.zig");
pub const hanging = @import("cloth/hanging.zig");
pub const laying = @import("cloth/laying.zig");
pub const ways = @import("cloth/ways.zig");
pub const vectors = @import("vectors.zig");

pub const bridge = @import("cloth/sheet.zig").bridge;
pub const finish = person.finish;
pub const hidden = @import("whole/hidden.zig");
pub const worn = @import("cloth/piece.zig").worn;
pub const write = @import("file.zig").write;

const person = @import("person.zig");
const under = @import("cloth/under.zig");

/// What works through so many numbers that hot/tailoring.zig has it compiled apart.
pub const hot_functions = .{
    Rays.init,
    bridge,
    hanging.hang,
    hidden.measure,
    laying.lay,
    laying.layOver,
    person.findNormals,
    person.look,
    @import("hand/hand_map.zig").draw,
    @import("head/face_map.zig").draw,
    @import("head/sewing.zig").sew,
    @import("scans/make_human.zig").read,
    @import("scans/obj.zig").read,
    @import("scans/obj.zig").readMoves,
    @import("whole/moving.zig").follow,
    @import("whole/seen.zig").uncovered,
    @import("whole/sky.zig").watch,
};
