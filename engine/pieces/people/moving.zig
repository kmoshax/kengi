//! Moves everybody through the world that the game and the engine share.
const std = @import("std");
const hot = @import("hot");
const Company = @import("people").Company;
const Shared = @import("bridge").Shared;

/// Those who are shown now, by one picture.
pub const move = hot.function("people.move", moveNow);

fn moveNow(company: *Company, gpa: std.mem.Allocator, shared: *Shared, moment: *const Company.Moment) std.mem.Allocator.Error!void {
    try company.move(gpa, shared.pieces.people.shown(), shared.walls(), moment.*);
}
