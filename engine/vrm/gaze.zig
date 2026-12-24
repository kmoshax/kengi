const Gaze = @import("characters").parts.Gaze;
const Version = @import("gltf.zig").Version;
const vrm0 = @import("vrm0.zig");
const vrm1 = @import("vrm1.zig");

pub fn read(version: Version) Gaze {
    switch (version) {
        .zero => |person| {
            const looking = person.firstPerson;
            return .{
                .moves = switch (looking.lookAtTypeName) {
                    .Bone => .bones,
                    .BlendShape => .faces,
                },
                .inward = reach0(looking.lookAtHorizontalInner),
                .outward = reach0(looking.lookAtHorizontalOuter),
                .down = reach0(looking.lookAtVerticalDown),
                .up = reach0(looking.lookAtVerticalUp),
            };
        },
        .one => |person| {
            const looking = person.lookAt;
            return .{
                .moves = switch (looking.type) {
                    .bone => .bones,
                    .expression => .faces,
                },
                .inward = reach1(looking.rangeMapHorizontalInner),
                .outward = reach1(looking.rangeMapHorizontalOuter),
                .down = reach1(looking.rangeMapVerticalDown),
                .up = reach1(looking.rangeMapVerticalUp),
            };
        },
    }
}

fn reach0(curve: vrm0.Looking.Curve) Gaze.Reach {
    return .{ .angle = curve.xRange, .becomes = curve.yRange };
}

fn reach1(range: vrm1.LookAt.Range) Gaze.Reach {
    return .{ .angle = range.inputMaxValue, .becomes = range.outputScale };
}
