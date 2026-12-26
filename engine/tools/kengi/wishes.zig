//! What somebody has written behind `engine/kengi`.
const std = @import("std");

pub const help =
    \\engine/kengi play|serve|join|check|build <game folder> [options]     add --help for all options
    \\engine/kengi play <game folder> --release                            as fast as it can run, without watching for changes
    \\engine/kengi join <game folder> <address> [--port <n>]               plays on the server of another computer
    \\engine/kengi serve <game folder> --to <folder>                       puts a server and all that it needs into this folder, to be taken
    \\                                                                     to another computer
    \\engine/kengi check <game folder> <game folder> ...                   checks them all at the same time
    \\engine/kengi run <game folder> <tool> [--release] [words]             runs a program of the game's folder `tools`, with these words
    \\engine/kengi tour <game folder> --maps <folder> [--bots 8,12,16]     checks a game in every map of a folder, and sums up
    \\
;

pub const Mode = enum { play, serve, join, check, tour, build, run };

/// What is for this tool. All other options are for the engine.
pub const Own = enum {
    /// Everything as fast as it can run. Compiling takes a minute or two, and what is saved while playing does not show up.
    release,
    /// A check of the game as it is compiled for quick changes.
    live,
    /// Whoever has just built it plays many matches with it.
    built,
};

pub const Wishes = struct {
    mode: Mode,
    games: []const []const u8,
    /// All that follows the games.
    given: []const []const u8,
    /// Those that are not our own. For `run` they begin with the name of the tool, and for `join` with an address, if there is one.
    options: []const []const u8,
    own: std.EnumSet(Own),
    /// The folder for a server that goes to another computer.
    to: []const u8 = "",

    pub fn read(arena: std.mem.Allocator, words: []const []const u8) !Wishes {
        if (words.len < 2) return error.Unknown;
        const mode = std.meta.stringToEnum(Mode, words[0]) orelse return error.Unknown;

        const rest = words[1..];
        const has_words = mode == .run or mode == .join;
        const count = if (has_words) 1 else for (rest, 0..) |word, i| {
            if (std.mem.startsWith(u8, word, "--")) break i;
        } else rest.len;
        if (count == 0 or (count > 1 and mode != .check)) return error.Unknown;

        var options: std.ArrayList([]const u8) = .empty;
        var own: std.EnumSet(Own) = .empty;
        var to: []const u8 = "";
        var is_folder = false;
        for (rest[count..]) |word| {
            if (is_folder) to = word else if (ownOf(word)) |one| own.insert(one) else if (!std.mem.eql(u8, word, "--to")) try options.append(arena, word);
            is_folder = std.mem.eql(u8, word, "--to");
        }
        if (is_folder or (to.len > 0 and mode != .serve)) return error.Unknown;
        if (mode == .run and options.items.len == 0) return error.Unknown;
        return .{ .mode = mode, .games = rest[0..count], .given = rest[count..], .options = options.items, .own = own, .to = to };
    }

    pub fn has(self: *const Wishes, one: Own) bool {
        return self.own.contains(one);
    }

    /// Whether the engine is told so.
    pub fn asks(self: *const Wishes, option: []const u8) bool {
        for (self.options) |word| if (std.mem.eql(u8, word, option)) return true;
        return false;
    }

    fn ownOf(word: []const u8) ?Own {
        return if (std.mem.startsWith(u8, word, "--")) std.meta.stringToEnum(Own, word[2..]) else null;
    }
};
