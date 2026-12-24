const std = @import("std");

pub fn build(b: *std.Build) void {
    const compiler = b.addExecutable(.{
        .name = "kaf",
        .root_module = b.createModule(.{
            .root_source_file = b.path("source/main.zig"),
            .target = b.standardTargetOptions(.{}),
            .optimize = b.standardOptimizeOption(.{ .preferred_optimize_mode = .safe }),
        }),
    });
    b.installArtifact(compiler);

    const checks = b.addRunArtifact(compiler);
    checks.addArg("self");
    checks.setCwd(b.path("."));
    b.step("check", "Check the language itself").dependOn(&checks.step);
}
