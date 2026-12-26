//! What of a map is near one place, picked once for all the steps that are tried from there.
const std = @import("std");
const math = @import("math");
const physics = @import("physics");
const Solids = @import("scene").Solids;
const V3 = math.V3;

/// Whether a ray is stopped by all of it is not known here: rays have to ask the map.
pub const Around = struct {
    shapes: [most]physics.Shape = undefined,
    count: usize = 0,

    /// More than this near one place is not looked at, and nobody goes on from there.
    const most = 1024;

    pub fn find(self: *Around, map: Solids, low: V3, high: V3) bool {
        self.count = 0;
        var walls = map.between(low, high);
        while (walls.next()) |shape| {
            if (self.count == most) return false;
            self.shapes[self.count] = shape;
            self.count += 1;
        }
        return true;
    }

    pub fn near(self: *const Around, low: V3, high: V3, found: *physics.Near) void {
        for (self.shapes[0..self.count]) |shape| {
            const is_apart = @reduce(.Or, @as(V3, shape.low) > high) or @reduce(.Or, @as(V3, shape.high) < low);
            if (!is_apart) found.addShape(shape);
        }
    }
};
