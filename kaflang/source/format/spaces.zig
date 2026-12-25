//! What stands between two words or signs on the same line: one space, or nothing.
const Token = @import("../read/tokens.zig").Token;
const Tag = Token.Tag;

pub fn between(left: Token, right: Token) bool {
    // `>>` is two signs that belong together.
    if (left.tag == .@">" and right.tag == .@">") return false;
    if (standsApart(left) or standsApart(right)) return true;

    if (left.tag == .@"{" or right.tag == .@"}") return !(left.tag == .@"{" and right.tag == .@"}");
    return switch (tagOf(right)) {
        .@",", .@";", .@":", .@")", .@"]", .@"<", .@">", .@"?", .@"?.", .@"..<", .@"..=", .@"/", .@"*" => false,
        .@"{" => !opens(left),
        .@"(", .@"[", .@".", .@"!" => !endsValue(left) and !hugs(left),
        else => right.role != .unit and !hugs(left),
    };
}

fn tagOf(token: Token) Tag {
    return if (token.role == .name) .name else token.tag;
}

/// Signs that have a space on both sides.
pub fn standsApart(token: Token) bool {
    return token.role == .between or switch (tagOf(token)) {
        .@"=>", .@"->", .@"??", .@"&&", .@"||", .@"^", .@"|", .@"+", .@"%", .@"+%", .@"-%", .@"*%", .@"<<" => true,
        .@"=", .@"+=", .@"-=", .@"*=", .@"/=", .@"%=", .@"&=", .@"|=", .@"^=", .@"==", .@"!=", .@"<=", .@">=" => true,
        else => false,
    };
}

/// Whatever comes next touches it: `(a`, `!a`, `.a`, `m/s`.
fn hugs(token: Token) bool {
    return opens(token) or switch (tagOf(token)) {
        .@".", .@"?.", .@"!", .@"-", .@"~", .@"&", .@"/", .@"*", .@"..<", .@"..=" => true,
        else => false,
    };
}

pub fn opens(token: Token) bool {
    return switch (token.tag) {
        .@"(", .@"[", .@"{" => true,
        // Around types. Two values have a space on both sides of it.
        .@"<" => token.role == .usual,
        else => false,
    };
}

pub fn closes(token: Token) bool {
    return switch (token.tag) {
        .@")", .@"]", .@"}" => true,
        .@">" => token.role == .usual,
        else => false,
    };
}

/// A `(`, `[`, `.` or `!` that follows belongs to it: `list[0]`, `print(1)`, `int!`.
fn endsValue(token: Token) bool {
    return token.role != .word and switch (tagOf(token)) {
        .name, .number, .letter, .text, .long_text, .self, .true, .false, .null, .@"fn" => true,
        .@")", .@"]", .@"}", .@">", .@"?" => true,
        else => false,
    };
}
