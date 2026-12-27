//! Passes on which match somebody wants, and what has become of it.
const core = @import("core");
const engine = @import("engine");
const bridge = @import("bridge");

pub fn hasMatch() bool {
    const matches = &engine.shared.*.matches;
    matches.is_asked = true;
    return matches.state == .coming or matches.state == .here;
}

pub fn isLost() bool {
    return engine.shared.*.matches.state == .lost;
}

pub fn isWatching() bool {
    return engine.shared.*.matches.wish.only_looks;
}

pub fn levels() core.List(core.Text) {
    var names: core.List(core.Text) = .{};
    for (engine.shared.*.matches.known()) |*level| names.append(.part(level.name()));
    return names;
}

pub fn startMatch(level: core.Text, bots: i64, rules: core.Text, is_open: bool, plays: bool) void {
    want(.{ .where = .here, .name = fileOf(level), .bots = @intCast(@max(bots, 0)), .rules = fileOf(rules), .is_open = is_open, .only_looks = !plays });
}

pub fn joinMatch(address: core.Text, plays: bool) void {
    want(.{ .where = .elsewhere, .name = fileOf(address), .only_looks = !plays });
}

pub fn endProgram() void {
    const to = engine.canvas() orelse return;
    to.shared.wishes.ends_program = true;
}

fn want(wish: bridge.MatchWish) void {
    const to = engine.canvas() orelse return;
    const edition = to.shared.matches.wish.edition +% 1;
    to.shared.matches.wish = wish;
    to.shared.matches.wish.edition = edition;
}

/// Nothing has a name as long as that, so what is cut off finds nothing either.
fn fileOf(text: core.Text) bridge.File {
    return bridge.File.of(text.slice()) catch .{};
}
