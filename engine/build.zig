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
    .sound = .{ "sound/sound.zig", .{ .math, .hot, .kept, .physics } },
    .shaders = .{ "shaders/layout.zig", .{} },
    .hot = .{ "hot/hot.zig", .{.side} },
    .kept = .{ "kept/kept.zig", .{.hot} },
    .images = .{ "images/images.zig", .{.hot} },
    .outlines = .{ "outlines/outlines.zig", .{ .hot, .shaders } },
    .scans = .{ "scans/scans.zig", .{ .hot, .images } },
    .scene = .{ "scene/scene.zig", .{ .math, .hot, .shaders, .physics } },
    .paths = .{ "paths/paths.zig", .{ .math, .physics, .scene } },
    .crew = .{ "crew/crew.zig", .{} },
    .blocks = .{ "pieces/blocks/blocks.zig", .{ .math, .shaders, .physics } },
    .hills = .{ "pieces/hills/hills.zig", .{ .math, .shaders, .physics } },
    .map = .{ "pieces/map/map.zig", .{ .shaders, .physics, .scene } },
    .shapes = .{ "pieces/shapes/shapes.zig", .{.shaders} },
    .marks = .{ "pieces/marks/marks.zig", .{.shaders} },
    .plants = .{ "pieces/plants/plants.zig", .{ .math, .hot, .shaders, .physics } },
    .water = .{ "pieces/water/water.zig", .{ .math, .watch, .shaders } },
    .rows = .{ "bridge/rows.zig", .{} },
    .bridge = .{ "bridge/bridge.zig", .{ .rows, .math, .hot, .input, .shaders, .physics, .scene, .sound, .shares } },
    .host = .{ "host/host.zig", .{.bridge} },
    .difference = .{ "network/difference.zig", .{ .hot, .rows } },
    .network = .{ "network/network.zig", .{ .math, .input, .bridge } },
    .files = .{ "files/files.zig", .{.bridge} },
    .levels = .{ "levels/levels.zig", .{ .bridge, .host, .scene } },
    .words = .{ "words/words.zig", .{} },
    .memory = .{ "memory/memory.zig", .{} },
    .plan = .{ "server/plan.zig", .{} },
    .server = .{ "server/server.zig", .{ .input, .crew, .scene, .bridge, .host, .network, .difference, .levels, .plan } },
    .people = .{ "pieces/people/people.zig", .{ .math, .hot, .crew, .meshes, .physics, .watch, .images, .shaders } },
    .moving = .{ "pieces/people/moving.zig", .{ .hot, .people, .bridge } },
    .vrm = .{ "vrm/vrm.zig", .{ .images, .shaders, .people } },
    .tailor = .{ "tailor/tailor.zig", .{ .hot, .images, .shaders, .people, .vrm } },
    .vulkan = .{ "vulkan/vulkan.zig", .{ .shaders, .c } },
    .drawing = .{ "drawing/drawing.zig", .{ .math, .balls, .views, .kept, .watch, .shaders, .bridge, .vulkan } },
    .balls = .{ "drawing/ball.zig", .{ .math, .shaders } },
    .views = .{ "drawing/view.zig", .{ .math, .shaders } },
    .map_cutting = .{ "pieces/map/cutting.zig", .{ .math, .hot, .meshes, .shaders, .scene, .balls, .views, .map } },
    .map_drawing = .{ "pieces/map/drawing.zig", .{ .shaders, .scene, .bridge, .vulkan, .drawing, .map, .map_cutting } },
    .people_drawing = .{ "pieces/people/drawing.zig", .{ .math, .images, .shaders, .bridge, .vulkan, .drawing, .people, .moving } },
    .block_shapes = .{ "pieces/blocks/shape.zig", .{ .math, .hot, .blocks } },
    .block_choice = .{ "pieces/blocks/choice.zig", .{ .math, .hot, .blocks } },
    .blocks_drawing = .{ "pieces/blocks/drawing.zig", .{ .block_shapes, .block_choice, .math, .crew, .watch, .shaders, .bridge, .vulkan, .drawing, .blocks } },
    .hills_drawing = .{ "pieces/hills/drawing.zig", .{ .math, .shaders, .bridge, .vulkan, .drawing, .hills } },
    .shapes_drawing = .{ "pieces/shapes/drawing.zig", .{ .math, .shaders, .scene, .bridge, .vulkan, .drawing, .shapes } },
    .marks_drawing = .{ "pieces/marks/drawing.zig", .{ .shaders, .bridge, .vulkan, .drawing, .marks } },
    .plants_drawing = .{ "pieces/plants/drawing.zig", .{ .math, .shaders, .bridge, .vulkan, .drawing, .plants } },
    .foam = .{ "pieces/water/foam.zig", .{.hot} },
    .water_drawing = .{ "pieces/water/drawing.zig", .{ .foam, .math, .shaders, .bridge, .vulkan, .drawing, .water } },
    .puffs = .{ "renderer/puffs.zig", .{ .math, .hot, .shaders } },
    .renderer = .{ "renderer/renderer.zig", .{ .math, .kept, .puffs, .watch, .images, .outlines, .scans, .shaders, .bridge, .vulkan, .drawing, .pieces, .layouts } },
    .client = .{ "client/client.zig", .{ .math, .crew, .physics, .input, .kept, .versions, .images, .outlines, .scans, .scene, .sound, .bridge, .host, .network, .difference, .files, .levels, .people, .shaders, .vrm, .vulkan, .map_cutting, .renderer } },
    .serve = .{ "programs/serve/main.zig", .{ .words, .memory, .network, .server } },
    .play = .{ "programs/play/main.zig", .{ .words, .memory, .input, .images, .sound, .bridge, .network, .vulkan, .renderer, .levels, .client } },
    .check = .{ "programs/check/main.zig", .{ .words, .memory, .math, .physics, .watch, .input, .images, .scene, .sound, .bridge, .host, .network, .levels, .people, .moving, .water, .renderer, .client, .server } },
};
const Package = std.meta.FieldEnum(@TypeOf(packages));

/// The programs of the engine: what each is called, and whether it shows anything. A server needs neither SDL nor a C library, so it runs on
/// any Linux.
const programs = .{
    .play = .{ "kengi", true },
    .serve = .{ "kengi-server", false },
    .check = .{ "kengi-check", true },
};

/// What LLVM compiles into fast parts, each apart from the others and only when something in it has changed. The files in hot/ say which
/// functions of these packages others can ask for.
const hot_parts = .{
    .pictures = .{ .images, .foam, .scans },
    .characters = .{.people},
    .sounds = .{.sound},
    .maps = .{ .map_cutting, .plants, .scene },
    .bodies = .{ .people, .moving, .bridge },
    .lists = .{ .block_shapes, .block_choice, .puffs, .outlines, .difference, .kept },
};

/// The same for what the workshop of a game makes. Nothing of it is in the engine.
const hot_parts_of_workshop = .{
    .tailoring = .{.tailor},
};

/// What takes long to make and is kept in files, and where the code begins that makes it. When any file changes that this code uses, it is
/// made again.
const made_by = .{
    .characters = "vrm/vrm.zig",
    .sounds = "sound/takes.zig",
};

/// On which side of the borders around the fast parts something is compiled, or whether there are no borders.
const Side = enum { inside, outside, whole };

/// What a game can import from the language itself. Each may use its `core`.
const libraries_of_kaflang = [_][]const u8{ "math", "time", "file", "program", "json", "deflate" };

/// What a game can import from library/, and the packages that the Zig in there may use. Each may also use kaflang's `core`, and
/// the libraries before it.
const libraries = .{
    .engine = .{ .math, .input, .physics, .scene, .shaders, .bridge },
    .screen = .{ .shaders, .bridge, .outlines },
    .settings = .{.input},
    .matches = .{.bridge},
    .people = .{.math},
    .blocks = .{ .math, .crew, .shaders, .blocks },
    .hills = .{ .math, .shaders, .hills },
    .plants = .{ .math, .shaders, .plants },
    .water = .{ .math, .water },
    .marking = .{ .math, .marks },
    .driving = .{ .math, .physics },
    .physics = .{ .math, .physics },
    .paths = .{ .scene, .paths },
    .sound = .{ .math, .sound },
    .weather = .{ .math, .bridge },
    .building = .{ .scene, .shaders },
    .dressing = .{.tailor},
};

/// What the world can be made of. This is the only list of them, and the order in which they are asked and drawn. Water comes
/// first, because glass and hair let it shine through. Each has a folder in pieces/, a package with a `layout` for the GPU and a `Share` for
/// the game, which has `walls` if they stop anybody, and a package that draws it.
const pieces = .{ .water, .map, .people, .shapes, .blocks, .plants, .hills, .marks };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const engine_mode = b.option(Mode, "engine", "How to compile the engine (default: safe)") orelse .safe;
    const game_mode = b.option(Mode, "game", "How to compile the game (default: debug, the quickest to rebuild)") orelse .debug;
    const code = b.option([]const u8, "code", "The Zig file that kaf wrote for a game");
    const name = b.option([]const u8, "name", "What the program of the game is called, which is what the computer shows to others") orelse "game";
    const kaflang = b.option([]const u8, "kaflang", "The folder with the libraries of the language itself") orelse "";

    const is_whole = b.option(bool, "whole", "Let LLVM compile the whole engine as one, which is the fastest to run and takes minutes") orelse
        !hasOwnBackend(target.result);

    buildPrograms(.{ .b = b, .target = target, .mode = engine_mode, .side = if (is_whole) .whole else .outside });
    if (code) |path| {
        const settings: Maker = .{ .b = b, .target = target, .mode = game_mode };
        const game = buildGame(settings, name, path, kaflang);
        b.step("game", "Compile the game").dependOn(&putInPlace(b, game).step);
        buildWorkshop(settings, name, path, kaflang);
    }
    if (b.option([]const u8, "own", "The folder with what was written in Slang for a game")) |own| buildShaders(b, own);
    buildTool(b);
    buildHidden(b);
}

/// A running engine looks whether there is a new program, so it has to get there every time that something changed.
fn putInPlace(b: *std.Build, program: *std.Build.Step.Compile) *std.Build.Step.Run {
    const root = b.createModule(.{ .root_source_file = b.path("tools/put.zig"), .target = b.graph.host, .optimize = .safe });
    const put = b.addRunArtifact(b.addExecutable(.{ .name = "put", .root_module = root }));
    put.has_side_effects = true;
    put.addArtifactArg(program);
    put.addDirectoryArg(.{ .relative = .{ .base = .install_bin } });
    put.addArg(program.name);
    return put;
}

/// What `engine/kengi` runs.
fn buildTool(b: *std.Build) void {
    var maker: Maker = .{ .b = b, .target = b.graph.host, .mode = .debug };
    const root = maker.file(b.path("tools/kengi/main.zig"));
    inline for (.{ .words, .plan }) |used| root.addImport(@tagName(used), maker.module(used));
    const tool = b.addExecutable(.{ .name = "tool", .root_module = root });
    b.step("tool", "Compile what builds and runs games").dependOn(&b.addInstallArtifact(tool, .{}).step);
}

/// What looks at people that we made, when their files have changed.
fn buildHidden(b: *std.Build) void {
    var maker: Maker = .{ .b = b, .target = b.graph.host, .mode = .fast };
    const root = maker.file(b.path("tools/hidden.zig"));
    root.addImport("tailor", maker.module(.tailor));
    const tool = b.addExecutable(.{ .name = "hidden", .root_module = root });
    b.step("hidden", "Compile what finds skin deep under clothes").dependOn(&b.addInstallArtifact(tool, .{}).step);
}

const Maker = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    mode: Mode,
    side: Side = .whole,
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
            .side => self.sideOfBorder(),
            .versions => self.versions(),
            .pieces => self.drawnPieces(),
            .shares => self.shares(),
            .layouts => self.layouts(),
            else => self.module(used),
        });
        return new;
    }

    fn sideOfBorder(self: *Maker) *Module {
        const options = self.b.addOptions();
        options.addOption(Side, "side", self.side);
        return options.createModule();
    }

    /// The package `versions`: a number for each thing in `made_by`.
    fn versions(self: *Maker) *Module {
        const options = self.b.addOptions();
        inline for (@typeInfo(@TypeOf(made_by)).@"struct".field_names) |name| {
            var code: Code = .{ .b = self.b };
            code.follow(@field(made_by, name));
            options.addOption(u64, name, code.hash.final());
        }
        return options.createModule();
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

/// A file, and everything that it imports.
const Code = struct {
    b: *std.Build,
    known: std.StringHashMapUnmanaged(void) = .empty,
    hash: std.hash.Wyhash = .init(0),

    fn follow(self: *Code, path: []const u8) void {
        const b = self.b;
        const entry = self.known.getOrPut(b.allocator, path) catch @panic("OOM");
        if (entry.found_existing) return;

        b.dependOnFileContents(b.path(path));
        const text = b.root.root_dir.handle.readFileAlloc(b.graph.io, b.pathJoin(&.{ b.root.sub_path, path }), b.allocator, .unlimited) catch |reason|
            std.debug.panic("cannot read {s}: {t}", .{ path, reason });
        self.hash.update(text);

        var imports = std.mem.splitSequence(u8, text, "@import(\"");
        _ = imports.first();
        while (imports.next()) |rest| {
            const name = std.mem.sliceTo(rest, '"');
            if (std.mem.endsWith(u8, name, ".zig")) {
                self.follow(std.fs.path.resolvePosix(b.allocator, &.{ std.fs.path.dirname(path).?, name }) catch @panic("OOM"));
            } else inline for (@typeInfo(@TypeOf(packages)).@"struct".field_names) |package| {
                if (std.mem.eql(u8, name, package)) self.follow(@field(packages, package)[0]);
            }
        }
    }
};

fn buildPrograms(settings: Maker) void {
    const has_borders = settings.side == .outside;
    var parts: [std.meta.fieldNames(@TypeOf(hot_parts)).len]*std.Build.Step.Compile = undefined;
    if (has_borders) inline for (comptime std.meta.fieldNames(@TypeOf(hot_parts)), &parts) |name, *part| {
        part.* = hotPart(settings, name, @field(hot_parts, name));
    };

    const b = settings.b;
    inline for (comptime std.meta.fieldNames(@TypeOf(programs))) |package| {
        const name, const shows = @field(programs, package);
        var maker = settings;
        const root = maker.module(@field(Package, package));
        if (has_borders) for (parts) |part| root.addObject(part);
        if (shows) {
            root.link_libc = true;
            root.linkSystemLibrary("SDL3", .{});
        }
        const program = b.addExecutable(.{ .name = name, .root_module = root, .use_llvm = !has_borders, .use_lld = !has_borders });
        b.step(package, "Compile " ++ name).dependOn(&b.addInstallArtifact(program, .{}).step);
    }
}

fn hotPart(settings: Maker, comptime name: []const u8, comptime uses: anytype) *std.Build.Step.Compile {
    var maker: Maker = .{ .b = settings.b, .target = settings.target, .mode = settings.mode, .side = .inside };
    const part = maker.file(maker.b.path("hot/" ++ name ++ ".zig"));
    part.addImport("hot", maker.module(.hot));
    inline for (uses) |package| part.addImport(@tagName(package), maker.module(package));
    return maker.b.addObject(.{ .name = name, .root_module = part, .use_llvm = true });
}

/// Whether the compiler can make programs for this computer without LLVM.
fn hasOwnBackend(target: std.Target) bool {
    return target.os.tag == .linux and target.cpu.arch == .x86_64;
}

/// What the workshop of a game makes once is made by fast code, however quickly the program itself is compiled.
fn buildWorkshop(settings: Maker, name: []const u8, code: []const u8, kaflang: []const u8) void {
    var maker = settings;
    const has_borders = hasOwnBackend(settings.target.result);
    if (has_borders) maker.side = .outside;

    const program = buildGame(maker, name, code, kaflang);
    if (has_borders) inline for (@typeInfo(@TypeOf(hot_parts_of_workshop)).@"struct".field_names) |part| {
        const fast: Maker = .{ .b = settings.b, .target = settings.target, .mode = .fast };
        program.root_module.addObject(hotPart(fast, part, @field(hot_parts_of_workshop, part)));
    };
    settings.b.step("workshop", "Compile what makes the things of a game").dependOn(&settings.b.addInstallArtifact(program, .{}).step);
}

/// The game is a program of its own, so that it can be replaced while the engine runs.
fn buildGame(settings: Maker, name: []const u8, code: []const u8, kaflang: []const u8) *std.Build.Step.Compile {
    var maker = settings;
    const b = maker.b;

    const core = maker.file(.{ .cwd_relative = b.pathJoin(&.{ kaflang, "core/core.zig" }) });

    const game = maker.file(.{ .cwd_relative = code });
    game.addImport("core", core);
    for (libraries_of_kaflang) |own| {
        const library = maker.file(.{ .cwd_relative = b.pathJoin(&.{ kaflang, own, b.fmt("{s}.zig", .{own}) }) });
        library.addImport("core", core);
        game.addImport(own, library);
    }

    const known = comptime std.meta.fieldNames(@TypeOf(libraries));
    var earlier: [known.len]*Module = undefined;
    inline for (known, 0..) |own, number| {
        const library = maker.file(b.path("library/" ++ own ++ "/" ++ own ++ ".zig"));
        library.addImport("core", core);
        inline for (@field(libraries, own)) |used| library.addImport(@tagName(used), maker.module(used));
        inline for (known[0..number], earlier[0..number]) |other, module| library.addImport(other, module);

        game.addImport(own, library);
        earlier[number] = library;
    }

    game.addObject(quickPart(maker));
    game.addObject(tellingPart(maker, kaflang));
    return b.addExecutable(.{ .name = name, .root_module = game });
}

/// The same in every game, however that is compiled.
fn quickPart(settings: Maker) *std.Build.Step.Compile {
    var maker: Maker = .{ .b = settings.b, .target = settings.target, .mode = .safe };
    const quick = maker.file(maker.b.path("library/quick.zig"));
    inline for (.{ .math, .paths, .physics, .scene }) |used| quick.addImport(@tagName(used), maker.module(used));
    return maker.b.addObject(.{ .name = "quick", .root_module = quick });
}

/// What a game says when it breaks. Reading its lines takes more code than most games have, and it is the same for all.
fn tellingPart(settings: Maker, kaflang: []const u8) *std.Build.Step.Compile {
    var maker: Maker = .{ .b = settings.b, .target = settings.target, .mode = .safe };
    const telling = maker.file(.{ .cwd_relative = maker.b.pathJoin(&.{ kaflang, "core/native/apart.zig" }) });
    return maker.b.addObject(.{ .name = "telling", .root_module = telling, .use_llvm = !hasOwnBackend(maker.target.result) });
}

/// The core's own shaders. Each file is compiled by itself, so a mistake in one holds up no other, and only what changed is
/// made again.
const shader_files = [_][]const u8{ "atmosphere", "things", "lamps", "probes", "boxes", "puffs", "solid", "falling", "gather", "finish", "flat" };

fn buildShaders(b: *std.Build, own: []const u8) void {
    const step = b.step("shaders", "Compile the shaders for a game");
    const folders = [_]std.Build.LazyPath{ b.path("shaders"), b.path("pieces"), generateShaders(b), .{ .cwd_relative = own } };

    for (shader_files) |name| compileShader(b, step, &folders, name, b.fmt("shaders/{s}.slang", .{name}));
    inline for (pieces) |piece| {
        const name = @tagName(piece);
        compileShader(b, step, &folders, name, "pieces/" ++ name ++ "/drawing.slang");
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
fn compileShader(b: *std.Build, step: *std.Build.Step, folders: []const std.Build.LazyPath, name: []const u8, path: []const u8) void {
    const compile = b.addSystemCommand(&.{ "slangc", "-Wno-41012", "-target", "spirv", "-profile", "spirv_1_6" });
    compile.addArgs(&.{ "-fvk-use-entrypoint-name", "-matrix-layout-column-major", "-O2" });
    for (folders) |folder| compile.addPrefixedDirectoryArg("-I", folder);
    compile.addFileArg(b.path(path));
    compile.addArg("-depfile");
    _ = compile.addDepFileOutputArg("shader.d");
    compile.addArg("-o");
    const spirv = compile.addOutputFileArg("shader.spv");
    step.dependOn(&b.addInstallFile(spirv, b.fmt("shaders/{s}.spv", .{name})).step);
}
