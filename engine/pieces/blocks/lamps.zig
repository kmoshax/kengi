const math = @import("math");
const Lamp = @import("shaders").Lamp;
const V3 = math.V3;

/// Lamps that shine at the same time.
pub const max_lamps = 24;
/// Metres that the light of one goes, and from how far away that can be seen.
const reach = 9;
const furthest = 70;

/// Keeps the lamps nearest to the eye, sorted by distance.
pub const NearestLamps = struct {
    eye: V3,
    out: []Lamp,
    distances: [max_lamps]f32 = undefined,
    count: usize = 0,

    pub fn add(self: *NearestLamps, position: V3) void {
        const distance = math.length(position - self.eye);
        const is_full = self.count == max_lamps;
        if (distance > furthest or (is_full and distance >= self.distances[max_lamps - 1])) return;

        var place = if (is_full) max_lamps - 1 else self.count;
        if (!is_full) self.count += 1;
        while (place > 0 and self.distances[place - 1] > distance) : (place -= 1) {
            self.distances[place] = self.distances[place - 1];
            self.out[place] = self.out[place - 1];
        }
        self.distances[place] = distance;
        self.out[place] = .{ .position = position, .reach = reach };
    }
};
