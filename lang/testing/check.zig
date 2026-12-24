//! Makes Zig look at every generated function, including those that nothing calls.
const g = @import("game");
const play = @import("play");

comptime {
    @setEvalBranchQuota(100_000);
    visit(g);
    for (g.entities) |Entity| visit(Entity);
    for (@typeInfo(play.Game(g)).@"struct".decl_names) |name| _ = &@field(play.Game(g), name);
}
fn visit(comptime T: type) void {
    for (@typeInfo(T).@"struct".decl_names) |name| _ = &@field(T, name);
}
