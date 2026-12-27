//! What a server can be told on the command line. `tools/kengi` reads it too, to know which options are for the server.

pub const help =
    \\kengi-server            runs a match without a window
    \\
    \\  --game <file>          the program of the game
    \\  --map <file>           a .kengi map to play in. After it come the others in its folder
    \\  --levels <folders>     more folders with maps, with commas between
    \\  --port <n>             where players find it
    \\  --bots <n>             so many players that nobody controls
    \\  --rules <word>         what the match is about. Which words there are is up to the game
    \\  --clock <seconds>      starts at another time of the game's day
    \\  --home <folder>        where matches are saved
    \\  --save <name>          the match is saved under this name again and again, and goes on from there the next time
    \\  --delay <ms>           pretends to have a bad connection, and --loss <percent>. The delay counts both ways
    \\  --owned                for whoever plays alone: it ends with the program that has started it, and without a --port nobody
    \\                         comes from another computer
    \\
;

pub const Plan = struct {
    game: [:0]const u8 = "",
    map: []const u8 = "",
    levels: []const u8 = "",
    port: ?u16 = null,
    bots: u32 = 0,
    rules: []const u8 = "",
    clock: f32 = 0,
    home: []const u8 = "",
    save: []const u8 = "",
    delay: f32 = 0,
    loss: f32 = 0,
    owned: bool = false,
};
