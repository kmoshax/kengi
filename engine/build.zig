const std = @import("std");

const Module = std.Build.Module;
const Mode = std.lang.OptimizeMode;

/// Every package, and the packages that it may use. A package cannot reach anything else.
const packages = .{
    .math = .{ "math/math.zig", .{} },
    .physics = .{ "physics/physics.zig", .{.math} },
    .meshes = .{ "meshes/meshes.zig", .{.math} },
    .watch = .{ "watch/watch.zig", .{.math} },
    .input = .{ "input/input.zig", .{} },
    .sound = .{ "sound/sound.zig", .{ .math, .physics } },
    .shaders = .{ "shaders/layout.zig", .{} },
    .images = .{ "images/images.zig", .{} },
    .outlines = .{ "outlines/outlines.zig", .{.shaders} },
    .scans = .{ "scans/scans.zig", .{.images} },
    .scene = .{ "scene/scene.zig", .{ .math, .shaders, .physics } },
    .crew = .{ "crew/crew.zig", .{} },
    .blocks = .{ "pieces/blocks/blocks.zig", .{ .math, .shaders, .physics } },
    .hills = .{ "pieces/hills/hills.zig", .{ .math, .shaders, .physics } },
    .map = .{ "pieces/map/map.zig", .{.shaders} },
    .shapes = .{ "pieces/shapes/shapes.zig", .{.shaders} },
    .plants = .{ "pieces/plants/plants.zig", .{ .math, .shaders, .physics } },
    .water = .{ "pieces/water/water.zig", .{ .math, .watch, .shaders } },
    .bridge = .{ "bridge/bridge.zig", .{ .math, .input, .shaders, .physics, .scene, .sound, .shares } },
    .host = .{ "host/host.zig", .{ .bridge, .scene } },
    .network = .{ "network/network.zig", .{ .math, .input, .bridge, .host } },
    .people = .{ "pieces/people/people.zig", .{ .math, .meshes, .physics, .watch, .images, .shaders } },
    .vrm = .{ "vrm/vrm.zig", .{ .images, .shaders, .people } },
    .vulkan = .{ "vulkan/vulkan.zig", .{ .shaders, .c } },
    .drawing = .{ "drawing/drawing.zig", .{ .math, .watch, .shaders, .bridge, .vulkan } },
    .map_drawing = .{ "pieces/map/drawing.zig", .{ .math, .meshes, .shaders, .scene, .bridge, .vulkan, .drawing, .map } },
    .people_drawing = .{ "pieces/people/drawing.zig", .{ .math, .images, .shaders, .bridge, .vulkan, .drawing, .people } },
    .blocks_drawing = .{ "pieces/blocks/drawing.zig", .{ .math, .crew, .watch, .shaders, .bridge, .vulkan, .drawing, .blocks } },
    .hills_drawing = .{ "pieces/hills/drawing.zig", .{ .math, .shaders, .bridge, .vulkan, .drawing, .hills } },
    .shapes_drawing = .{ "pieces/shapes/drawing.zig", .{ .math, .shaders, .scene, .bridge, .vulkan, .drawing, .shapes } },
    .plants_drawing = .{ "pieces/plants/drawing.zig", .{ .math, .shaders, .bridge, .vulkan, .drawing, .plants } },
    .water_drawing = .{ "pieces/water/drawing.zig", .{ .math, .shaders, .bridge, .vulkan, .drawing, .water } },
    .renderer = .{ "renderer/renderer.zig", .{ .math, .watch, .images, .outlines, .scans, .shaders, .bridge, .vulkan, .drawing, .pieces } },
    .app = .{ "app/main.zig", .{ .math, .physics, .watch, .input, .images, .outlines, .scans, .scene, .sound, .bridge, .host, .network, .people, .water, .vrm, .vulkan, .renderer } },
};
const Package = std.meta.FieldEnum(@TypeOf(packages));

/// What a game can import from library/, and the packages that the Zig in there may use. Each may also use kaflang's `core`, and
/// the libraries before it.
const libraries = .{
    .engine = .{ .math, .input, .physics, .scene, .shaders, .bridge },
    .screen = .{ .shaders, .bridge, .outlines },
    .people = .{.math},
    .blocks = .{ .math, .crew, .shaders, .blocks },
    .hills = .{ .math, .shaders, .hills },
    .plants = .{ .math, .shaders, .plants },
    .water = .{ .math, .water },
    .physics = .{ .math, .physics },
    .sound = .{ .math, .sound },
};

/// What the world can be made of. This is the only list of them, and the order in which they are asked and drawn. Water comes
/// first, because glass and hair let it shine through. Each has a folder in pieces/, a package with a `layout` for the GPU and a `Share` for
/// the game, which has `walls` if they stop anybody, and a package that draws it.
const pieces = .{ .water, .map, .people, .shapes, .blocks, .plants, .hills };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const engine_mode = b.option(Mode, "engine", "How to compile the engine (default: safe)") orelse .safe;
    const game_mode = b.option(Mode, "game", "How to compile the game (default: debug, the quickest to rebuild)") orelse .debug;
    const code = b.option([]const u8, "code", "The Zig file that kaf wrote for a game");
    const kaflang = b.option([]const u8, "kaflang", "The folder with the libraries of the language itself") orelse "";

    buildEngine(.{ .b = b, .target = target, .mode = engine_mode });
    if (code) |path| buildGame(.{ .b = b, .target = target, .mode = game_mode }, path, kaflang);
    buildShaders(b);
}

const Maker = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    mode: Mode,
    made: std.EnumArray(Package, ?*Module) = .initFill(null),

    fn module(self: *Maker, comptime package: Package) *Module {
        if (self.made.get(package)) |known| return known;

        const path, const uses = @field(packages, @tagName(package));
        const new = self.b.createModule(.{
            .root_source_file = self.b.path(path),
            .target = self.target,
            .optimize = self.mode,
        });
        self.made.set(package, new);

        inline for (uses) |used| new.addImport(@tagName(used), switch (used) {
            .c => self.headers(),
            .pieces => self.drawnPieces(),
            .shares => self.shares(),
            else => self.module(used),
        });
        return new;
    }

    /// The package `pieces`: a struct with a field for each piece.
    fn drawnPieces(self: *Maker) *Module {
        comptime var text: []const u8 = "";
        inline for (pieces) |piece| text = text ++ "    " ++ @tagName(piece) ++ ": @import(\"" ++ @tagName(piece) ++ "_drawing\").Piece = .{},\n";
        return self.fromList("pieces.zig", "pub const Pieces = struct {\n" ++ text ++ "};\n", "_drawing");
    }

    /// The package `shares`: what a game says about each piece.
    fn shares(self: *Maker) *Module {
        comptime var text: []const u8 = "";
        inline for (pieces) |piece| text = text ++ "    " ++ @tagName(piece) ++ ": @import(\"" ++ @tagName(piece) ++ "\").Share,\n";
        return self.fromList("shares.zig", "pub const Shares = extern struct {\n" ++ text ++ "};\n", "");
    }

    /// The package `layouts`: what the shaders of each piece read.
    fn layouts(self: *Maker) *Module {
        comptime var text: []const u8 = "";
        inline for (pieces) |piece| text = text ++ "pub const " ++ @tagName(piece) ++ " = @import(\"" ++ @tagName(piece) ++ "\").layout;\n";
        return self.fromList("layouts.zig", text, "");
    }

    fn fromList(self: *Maker, name: []const u8, text: []const u8, comptime ending: []const u8) *Module {
        const new = self.b.createModule(.{
            .root_source_file = self.b.addWriteFiles().add(name, text),
            .target = self.target,
            .optimize = self.mode,
        });
        inline for (pieces) |piece| {
            const package = @tagName(piece) ++ ending;
            new.addImport(package, self.module(@field(Package, package)));
        }
        return new;
    }

    fn file(self: *Maker, path: std.Build.LazyPath) *Module {
        return self.b.createModule(.{ .root_source_file = path, .target = self.target, .optimize = self.mode });
    }

    fn headers(self: *Maker) *Module {
        return self.b.addTranslateC(.{
            .root_source_file = self.b.path("vulkan/c.h"),
            .target = self.target,
            .optimize = self.mode,
        }).createModule();
    }
};

fn buildEngine(settings: Maker) void {
    var maker = settings;
    const b = maker.b;

    const app = maker.module(.app);
    app.link_libc = true;
    app.linkSystemLibrary("SDL3", .{});

    const engine = b.addExecutable(.{ .name = "kengi", .root_module = app });
    b.step("engine", "Compile the engine").dependOn(&b.addInstallArtifact(engine, .{}).step);
}

/// The game is a program of its own, so that it can be replaced while the engine runs.
fn buildGame(settings: Maker, code: []const u8, kaflang: []const u8) void {
    var maker = settings;
    const b = maker.b;

    const core = maker.file(.{ .cwd_relative = b.pathJoin(&.{ kaflang, "core/core.zig" }) });
    const math = maker.file(.{ .cwd_relative = b.pathJoin(&.{ kaflang, "math/math.zig" }) });
    math.addImport("core", core);

    const game = maker.file(.{ .cwd_relative = code });
    game.addImport("core", core);
    game.addImport("math", math);

    const names = comptime std.meta.fieldNames(@TypeOf(libraries));
    var earlier: [names.len]*Module = undefined;
    inline for (names, 0..) |name, number| {
        const library = maker.file(b.path("library/" ++ name ++ "/" ++ name ++ ".zig"));
        library.addImport("core", core);
        inline for (@field(libraries, name)) |used| library.addImport(@tagName(used), maker.module(used));
        inline for (names[0..number], earlier[0..number]) |other, module| library.addImport(other, module);

        game.addImport(name, library);
        earlier[number] = library;
    }

    game.addObject(quickPart(maker));
    const program = b.addExecutable(.{ .name = "game", .root_module = game });
    b.step("game", "Compile the game").dependOn(&b.addInstallArtifact(program, .{}).step);
}

/// The same in every game, however that is compiled.
fn quickPart(settings: Maker) *std.Build.Step.Compile {
    var maker: Maker = .{ .b = settings.b, .target = settings.target, .mode = .safe };
    const quick = maker.file(maker.b.path("library/quick.zig"));
    quick.addImport("math", maker.module(.math));
    return maker.b.addObject(.{ .name = "quick", .root_module = quick });
}

/// The core's own shaders. Each file is compiled by itself, so a mistake in one holds up no other, and only what changed is
/// made again.
const shader_files = [_][]const u8{ "atmosphere", "things", "lamps", "probes", "boxes", "marks", "puffs", "solid", "gather", "finish", "flat" };

fn buildShaders(b: *std.Build) void {
    const step = b.step("shaders", "Compile the shaders");
    const generated = generateShaders(b);

    for (shader_files) |name| compileShader(b, step, generated, name, b.fmt("shaders/{s}.slang", .{name}));
    inline for (pieces) |piece| {
        const name = @tagName(piece);
        compileShader(b, step, generated, name, "pieces/" ++ name ++ "/drawing.slang");
    }
}

/// Runs tools/shaders.zig, and returns the folder with what it wrote.
fn generateShaders(b: *std.Build) std.Build.LazyPath {
    var maker: Maker = .{ .b = b, .target = b.graph.host, .mode = .debug };
    const root = b.createModule(.{ .root_source_file = b.path("tools/shaders.zig"), .target = maker.target, .optimize = maker.mode });
    root.addImport("shaders", maker.module(.shaders));
    root.addImport("layouts", maker.layouts());

    const run = b.addRunArtifact(b.addExecutable(.{ .name = "shaders", .root_module = root }));
    return run.addOutputDirectoryArg("generated");
}

/// slangc reports which files it read, so a change in any of them is noticed.
fn compileShader(b: *std.Build, step: *std.Build.Step, generated: std.Build.LazyPath, name: []const u8, path: []const u8) void {
    const compile = b.addSystemCommand(&.{ "slangc", "-Wno-41012", "-target", "spirv", "-profile", "spirv_1_6" });
    compile.addArgs(&.{ "-fvk-use-entrypoint-name", "-matrix-layout-column-major", "-O2" });
    for ([_]std.Build.LazyPath{ b.path("shaders"), b.path("pieces"), generated }) |folder| compile.addPrefixedDirectoryArg("-I", folder);
    compile.addFileArg(b.path(path));
    compile.addArg("-depfile");
    _ = compile.addDepFileOutputArg("shader.d");
    compile.addArg("-o");
    const spirv = compile.addOutputFileArg("shader.spv");
    step.dependOn(&b.addInstallFile(spirv, b.fmt("shaders/{s}.spv", .{name})).step);
}
