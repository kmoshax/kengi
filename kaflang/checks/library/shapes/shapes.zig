const core = @import("core");
const types = @import("root").types.shapes;

pub fn measure(text: core.Text) types.Size {
    var parts: core.List(types.Part) = .empty(0);
    parts.append(.{ .name = core.copy(text) });
    return .{ .wide = @floatFromInt(text.slice().len), .parts = parts, .form = .square };
}

pub fn many(count: i64) core.List(types.Size) {
    var all: core.List(types.Size) = .empty(0);
    for (0..@intCast(count)) |_| all.append(measure(core.Text.fixed("ab")));
    return all;
}

pub fn wide(sizes: core.List(types.Size)) f64 {
    var sum: f64 = 0;
    for (sizes.items) |size| sum += size.wide;
    return sum;
}

pub fn turned(form: types.Form) ?types.Form {
    return if (form == .round) .square else null;
}
