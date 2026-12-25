//! Folders of files, and the names that are declared in them.
const std = @import("std");
const tree = @import("../tree.zig");
const file_reader = @import("../read/file.zig");
const Mistakes = @import("../source.zig").Mistakes;
const Source = @import("../source.zig").Source;
const sources = @import("../sources.zig");

pub const Module = struct {
    name: []const u8,
    /// The folder, or the file when it is only one.
    path: []const u8 = "",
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
        /// All of them.
        imported: std.ArrayList(*Module) = .empty,
    };

    pub const Declared = struct { item: *const tree.Item, file: *const File, module: *Module };
};

pub const Modules = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    mistakes: *Mistakes,
    /// Where `import files` looks for a folder of that name.
    libraries: []const []const u8,
    known: std.StringHashMapUnmanaged(*Module) = .empty,

    /// `path` is a folder, or a file that is a module by itself.
    pub fn load(self: *Modules, name: []const u8, path: []const u8) anyerror!*Module {
        const module = try self.of(name, try sources.inFolder(self.arena, self.io, path, .only_this_folder));
        module.path = path;
        return module;
    }

    pub fn of(self: *Modules, name: []const u8, written: []const *const Source) anyerror!*Module {
        const module = try self.arena.create(Module);
        module.* = .{ .name = name };
        // Two modules may import each other, so it is known before its files are read.
        try self.known.put(self.arena, name, module);

        const files = try self.arena.alloc(*Module.File, written.len);
        for (written, files) |source, *file| {
            file.* = try self.arena.create(Module.File);
            file.*.* = .{ .source = source, .tree = try file_reader.read(self.arena, source, self.mistakes) };
        }
        module.files = files;

        for (files) |file| {
            for (file.tree.items) |*item| try self.declare(module, file, item);
            for (file.tree.imports) |import| try self.addImport(file, import);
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

    fn addImport(self: *Modules, file: *Module.File, import: tree.Import) !void {
        const name = import.module;
        const module = self.known.get(name.text) orelse try self.loadLibrary(name.text) orelse {
            return self.mistakes.add(file.source, name.span, "there is no library called {s}", .{name.text});
        };
        try file.imported.append(self.arena, module);
        if (import.all) return file.open.append(self.arena, module);

        const short = import.short orelse name;
        try file.short.put(self.arena, short.text, module);
    }

    fn loadLibrary(self: *Modules, name: []const u8) !?*Module {
        for (self.libraries) |library| {
            const path = try std.fs.path.join(self.arena, &.{ library, name });
            std.Io.Dir.cwd().access(self.io, path, .{}) catch continue;
            return try self.load(name, path);
        }
        return null;
    }
};
