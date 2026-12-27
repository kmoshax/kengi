//! Folders of files, and the names that are declared in them.
const std = @import("std");
const tree = @import("../tree.zig");
const file_reader = @import("../read/file.zig");
const Mistakes = @import("../source.zig").Mistakes;
const Source = @import("../source.zig").Source;
const sources = @import("../sources.zig");

pub const Module = struct {
    /// `gun.parts` is the folder `parts` in the folder `gun`.
    name: []const u8,
    /// The folder, or the file when it is only one.
    path: []const u8 = "",
    root: *Root,
    files: []const *File = &.{},
    names: std.StringHashMapUnmanaged(Declared) = .empty,
    /// `actor`, which a kind adds to the language.
    words: std.StringHashMapUnmanaged(Declared) = .empty,

    pub const File = struct {
        source: *const Source,
        tree: tree.File,
        /// `files` in `files.read`.
        short: std.StringHashMapUnmanaged(*Module) = .empty,
        /// From `import files.*`.
        open: std.ArrayList(*Module) = .empty,
        /// Those have a name as well, for when something else is called the same: `files.Path`. It is missing when two share it.
        behind: std.StringHashMapUnmanaged(?*Module) = .empty,
        /// All of them.
        imported: std.ArrayList(*Module) = .empty,
    };

    pub const Declared = struct { item: *const tree.Item, file: *const File, module: *Module };

    /// Where a program begins.
    pub fn isMain(self: *const Module) bool {
        return self.root.is_program and self.root.first == self;
    }

    /// What it is called where it was imported: `sight` of `gun.sight`.
    pub fn shortName(self: *const Module) []const u8 {
        const dot = std.mem.lastIndexOfScalar(u8, self.name, '.') orelse return self.name;
        return self.name[dot + 1 ..];
    }

    /// For those who read about it.
    pub fn what(self: *const Module) []const u8 {
        return if (self.root.is_program) "folder" else "library";
    }
};

/// A program or a library, together with the folders inside. Each of them is a module of its own.
pub const Root = struct {
    /// Empty when it is in no file.
    folder: []const u8,
    is_program: bool,
    /// The one that it begins with, which is made before all others.
    first: ?*Module = null,
};

pub const Modules = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    mistakes: *Mistakes,
    /// Where `import files` looks for a folder of that name.
    libraries: []const []const u8,
    /// By their path.
    known: std.StringHashMapUnmanaged(*Module) = .empty,

    /// `path` is a folder, or a file that is a module by itself.
    pub fn program(self: *Modules, path: []const u8) anyerror!*Module {
        const is_file = std.mem.endsWith(u8, path, ".kf");
        const folder = if (is_file) std.fs.path.dirname(path) orelse "." else path;
        const name = if (is_file) std.fs.path.stem(path) else std.fs.path.basename(try std.Io.Dir.cwd().realPathFileAlloc(self.io, path, self.arena));
        const root = try self.newRoot(folder, true);
        const module = try self.make(root, name, path, try sources.inFolder(self.arena, self.io, path, .only_this_folder));
        if (!is_file) try self.findForgotten(path, "");
        return module;
    }

    /// Things are there without anybody saying their names, so nothing else would tell that their folder was never imported.
    fn findForgotten(self: *Modules, path: []const u8, name: []const u8) anyerror!void {
        var folder = try std.Io.Dir.cwd().openDir(self.io, path, .{ .iterate = true });
        defer folder.close(self.io);
        var each = folder.iterate();
        while (try each.next(self.io)) |entry| {
            if (entry.kind != .directory or entry.name[0] == '.') continue;
            const inside = try std.fs.path.join(self.arena, &.{ path, entry.name });
            const dot = if (name.len > 0) "." else "";
            const inside_name = try std.mem.concat(self.arena, u8, &.{ name, dot, entry.name });

            const is_other_program = !self.known.contains(inside) and try self.isProgram(inside, inside_name);
            if (!is_other_program) try self.findForgotten(inside, inside_name);
        }
    }

    /// Says what was forgotten when it is none.
    fn isProgram(self: *Modules, path: []const u8, name: []const u8) !bool {
        var forgotten: ?struct { source: *const Source, item: tree.Name } = null;
        for (try sources.inFolder(self.arena, self.io, path, .only_this_folder)) |source| {
            var unsaid: Mistakes = .{ .arena = self.arena };
            const file = file_reader.read(self.arena, source, &unsaid) catch continue;
            for (file.items) |item| {
                if (item.is == .function and std.mem.eql(u8, item.name().text, "main")) return true;
                if (item.is == .thing and forgotten == null) forgotten = .{ .source = source, .item = item.name() };
            }
        }
        if (forgotten) |found| {
            const words = "{s} is never there, because nothing in the program imports {s}";
            try self.mistakes.add(found.source, found.item.span, words, .{ found.item.text, name });
        }
        return false;
    }

    /// A program that is in no file.
    pub fn text(self: *Modules, source: *const Source) anyerror!*Module {
        return self.make(try self.newRoot("", true), "program", "", &.{source});
    }

    pub fn library(self: *Modules, name: []const u8, path: []const u8) anyerror!*Module {
        const written = try sources.inFolder(self.arena, self.io, path, .only_this_folder);
        return self.make(try self.newRoot(path, false), name, path, written);
    }

    fn newRoot(self: *Modules, folder: []const u8, is_program: bool) !*Root {
        const root = try self.arena.create(Root);
        root.* = .{ .folder = folder, .is_program = is_program };
        return root;
    }

    fn make(self: *Modules, root: *Root, name: []const u8, path: []const u8, written: []const *const Source) anyerror!*Module {
        const module = try self.arena.create(Module);
        module.* = .{ .name = name, .path = path, .root = root };
        if (root.first == null) root.first = module;
        // Two modules may import each other, so it is known before its files are read.
        if (path.len > 0) try self.known.put(self.arena, path, module);

        const files = try self.arena.alloc(*Module.File, written.len);
        for (written, files) |source, *file| {
            file.* = try self.arena.create(Module.File);
            file.*.* = .{ .source = source, .tree = try file_reader.read(self.arena, source, self.mistakes) };
        }
        module.files = files;

        for (files) |file| {
            for (file.tree.items) |*item| try self.declare(module, file, item);
            for (file.tree.imports) |import| try self.addImport(module, file, import);
        }
        return module;
    }

    fn declare(self: *Modules, module: *Module, file: *const Module.File, item: *const tree.Item) !void {
        var only_name = [_]tree.Name{item.name()};
        if (item.is == .kind) {
            const word = only_name[0].text;
            try module.words.put(self.arena, word, .{ .item = item, .file = file, .module = module });
            only_name[0].text = try nameOfKind(self.arena, word);
        }
        const names: []const tree.Name = if (item.is == .unit) item.is.unit.names else &only_name;

        for (names) |name| {
            const entry = try module.names.getOrPut(self.arena, name.text);
            if (!entry.found_existing) {
                entry.value_ptr.* = .{ .item = item, .file = file, .module = module };
                continue;
            }
            const other = entry.value_ptr.*;
            const line, _ = other.file.source.lineAndColumn(other.item.name().span.from);
            try self.mistakes.add(file.source, name.span, "there is already a {s}, in {s}:{d}", .{ name.text, other.file.source.path, line });
        }
    }

    /// `Actor` is any thing that was made with the word `actor`.
    pub fn nameOfKind(arena: std.mem.Allocator, word: []const u8) ![]const u8 {
        const name = try arena.dupe(u8, word);
        name[0] = std.ascii.toUpper(name[0]);
        return name;
    }

    fn addImport(self: *Modules, to: *const Module, file: *Module.File, import: tree.Import) !void {
        const name = import.module;
        const module = try self.find(to, name.text) orelse
            return self.mistakes.add(file.source, name.span, "there is no folder with kaflang in it called {s}, and no library", .{name.text});
        if (module == to) return self.mistakes.add(file.source, name.span, "this is {s} already, and its files see each other", .{name.text});

        try file.imported.append(self.arena, module);
        if (import.all) return self.open(file, module);

        const short = import.short orelse tree.Name{ .text = module.shortName(), .span = name.span };
        const entry = try file.short.getOrPut(self.arena, short.text);
        if (entry.found_existing) {
            return self.mistakes.add(file.source, short.span, "there is already a {s} here. Write import {s} as something else", .{ short.text, name.text });
        }
        entry.value_ptr.* = module;
    }

    fn open(self: *Modules, file: *Module.File, module: *Module) !void {
        try file.open.append(self.arena, module);
        const entry = try file.behind.getOrPut(self.arena, module.shortName());
        entry.value_ptr.* = if (entry.found_existing) null else module;
    }

    /// `gun.parts` means the same everywhere in a program: a folder in it, or else a library. A program is called like its folder.
    fn find(self: *Modules, from: *const Module, name: []const u8) !?*Module {
        const path = try self.arena.dupe(u8, name);
        std.mem.replaceScalar(u8, path, '.', std.fs.path.sep);

        const root = from.root;
        if (root.folder.len > 0) if (try self.inFolder(root.folder, path, try self.nameIn(root, name), root)) |own| return own;
        for (self.libraries) |folder| if (try self.inFolder(folder, path, name, null)) |module| return module;

        const means_the_program = root.is_program and std.mem.eql(u8, name, root.first.?.name);
        return if (means_the_program) root.first else null;
    }

    /// A folder in a library is called the same by whoever is outside.
    fn nameIn(self: *Modules, root: *const Root, name: []const u8) ![]const u8 {
        return if (root.is_program) name else std.mem.concat(self.arena, u8, &.{ root.first.?.name, ".", name });
    }

    /// Without a root it is a library, or a folder in one. A folder counts only when there is kaflang in it, because pictures and sounds
    /// have folders too.
    fn inFolder(self: *Modules, folder: []const u8, path: []const u8, name: []const u8, known_root: ?*Root) !?*Module {
        const whole = try std.fs.path.join(self.arena, &.{ folder, path });
        if (self.known.get(whole)) |module| return module;

        const written = sources.inFolder(self.arena, self.io, whole, .only_this_folder) catch |why| switch (why) {
            error.FileNotFound, error.NotDir => return null,
            else => return why,
        };
        if (written.len == 0) return null;
        if (known_root) |root| return try self.make(root, name, whole, written);

        const first = std.mem.sliceTo(path, std.fs.path.sep);
        if (first.len == path.len) return try self.make(try self.newRoot(whole, false), name, whole, written);
        const around = try self.inFolder(folder, first, first, null) orelse return null;
        return try self.make(around.root, name, whole, written);
    }
};
