//! Stands where the renderer would, moves everybody's body as it does, and draws nothing.
const std = @import("std");
const Camera = @import("bridge").Camera;
const Company = @import("people").Company;
const move = @import("moving").move;
const Model = @import("people").Model;
const Shared = @import("bridge").Shared;
const Watch = @import("watch").Watch;
const viewFrom = @import("renderer").viewFrom;

pub const Blind = struct {
    gpa: std.mem.Allocator,
    company: Company,
    last: f32 = 0,

    pub fn init(gpa: std.mem.Allocator, io: std.Io, models: []const Model) !Blind {
        return .{ .gpa = gpa, .company = try .init(gpa, io, models) };
    }

    pub fn free(self: *Blind) void {
        self.company.free(self.gpa);
    }

    pub fn look(self: *Blind, camera: Camera, shared: *Shared, watch: *Watch, time: f32) !void {
        const frame = viewFrom(camera, 1, .{ 0, 0 }, shared, time);
        try move(&self.company, self.gpa, shared, &.{
            .dt = time - self.last,
            .eye = frame.eye,
            .light = frame.sun_direction,
            .day = frame.day,
            .things = shared.movingThings(),
            .watch = watch,
        });
        self.company.tellWhoLies(&shared.pieces.people);
        self.last = time;
    }
};
