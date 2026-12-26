//! What functions do, once it is understood.
const tree = @import("../tree.zig");
const program = @import("program.zig");
const Enum = program.Enum;
const Constant = program.Constant;
const Function = program.Function;
const Local = program.Local;
const Span = @import("../source.zig").Span;
const Source = @import("../source.zig").Source;
const Some = @import("changes.zig").Some;
const Type = @import("types.zig").Type;

pub const Block = struct {
    statements: []const Statement,
    /// What the block is worth, if anything.
    value: ?*const Expr = null,
    /// The end is never reached.
    leaves: bool = false,
};

/// Missing where `_` says that nobody needs what comes there.
pub const Place = ?*const Expr;

pub const Statement = union(enum) {
    /// `let name, age = split(line)` has two.
    local: struct { locals: []const *Local, value: *const Expr },
    /// All values are worked out before anything changes.
    change: struct { to: []const Place, value: *const Expr },
    do: *const Expr,
    /// `defer`
    later: *const Expr,
    choice: struct { condition: Condition, then: Block, otherwise: Block },
    repeat: struct { condition: Condition, body: Block },
    /// `for i in 0..<10`
    count: struct { local: *Local, range: Range, body: Block },
    each: struct { locals: []const *Local, of: *const Expr, lent: bool, body: Block },
    leave: Leave,
    send: Message,
};

/// What reaches a thing from outside, through one of its handlers.
pub const Message = struct {
    to: *const Expr,
    handler: union(enum) {
        own: *program.Handler,
        /// The place in the kind of `to`.
        promise: usize,
    },
    values: []const *const Expr,
};

pub const Condition = struct {
    /// `if let`: filled when the value is there.
    local: ?*Local = null,
    value: *const Expr,
};

pub const Leave = union(enum) { @"break", @"continue", @"return": ?*const Expr, fail: *const Expr };

pub const Range = struct { from: *const Expr, to: *const Expr, reached: bool };

pub const Expr = struct {
    type: *const Type,
    is: Is,
    /// Missing when nobody wrote it.
    at: ?At = null,

    /// Where it is written.
    pub const At = struct { source: *const Source, place: u32 };

    /// What comes behind everything that is there already: `more` in `list += more`.
    pub fn addition(self: *const Expr) ?*const Expr {
        if (self.is != .join) return null;
        const parts = self.is.join;
        return if (parts.len == 2 and parts[0].is == .before) parts[1] else null;
    }

    /// A field whose value lies elsewhere, because its type leads back to whoever has it.
    pub fn isDeep(self: *const Expr) bool {
        if (self.is != .field or self.is.field.of.type.is != .structure) return false;
        return self.is.field.of.type.is.structure.fields[self.is.field.index].deep;
    }

    pub const Is = union(enum) {
        whole: i128,
        decimal: f64,
        text: []const u8,
        letter: u21,
        boolean: bool,
        null,
        /// Pieces of a text put together, or lists one after another.
        join: []const *const Expr,

        local: *Local,
        /// What the place that is being changed holds until then: `a` in `a += 1`.
        before,
        constant: *Constant,
        /// A function that is used as a value.
        named: *Function,
        /// Of a struct, a tuple or a vector.
        field: struct { of: *const Expr, index: usize },
        /// What every case of an enum has.
        case_field: struct { of: *const Expr, index: usize },
        /// Inside a list or an array.
        item: struct { of: *const Expr, at: *const Expr },
        /// Some of a list, still belonging to it.
        some: struct { of: *const Expr, range: Range },
        /// `counts[word]`, and what it is when nobody put anything there.
        entry: struct { of: *const Expr, key: *const Expr, default: ?*const Expr },

        call: struct { function: *Function, self: ?*const Expr, values: []const *const Expr },
        call_value: struct { of: *const Expr, values: []const *const Expr },
        /// Through an interface, or a kind.
        ask: struct { of: *const Expr, promise: usize, values: []const *const Expr },
        crash: *const Expr,

        /// A struct, a tuple or a vector: one value for each field.
        make: []const *const Expr,
        case: struct { index: usize, carries: []const *const Expr },
        list: []const *const Expr,
        /// The same value everywhere in an array or a vector.
        fill: *const Expr,
        /// The same value as many times as somebody works out.
        repeated: struct { value: *const Expr, count: *const Expr },
        map: []const [2]*const Expr,
        range: Range,
        function: Inner,

        two: struct { operator: tree.Operator, left: *const Expr, right: *const Expr },
        not: *const Expr,
        minus: *const Expr,
        flip: *const Expr,
        lend: *const Expr,
        round: struct { how: enum { floor, ceil, round }, value: *const Expr },
        sqrt: *const Expr,
        abs: *const Expr,
        /// Into the type of this expression.
        convert: *const Expr,
        /// `shape as? Circle`: into what may be missing here.
        as: *const Expr,

        choice: struct { condition: *const Expr, yes: *const Expr, no: *const Expr },
        /// `a ?? b`
        missing: struct { of: *const Expr, then: Block },
        /// `a?.name`: `local` is `a` when it is there.
        there: struct { of: *const Expr, local: *Local, then: *const Expr },
        /// `a catch mistake { ... }`
        failed: struct { of: *const Expr, mistake: ?*Local, then: Block },
        /// Hands the mistake on.
        attempt: *const Expr,

        /// What a thing holds, as a struct.
        held: *const Expr,
        /// What the state holds that a thing is in, seen from inside of that state.
        inside_state: struct { of: *const Expr, index: usize, span: Span },
        /// The same from elsewhere, where the thing may be in another state.
        in_state: struct { of: *const Expr, index: usize },
        /// `state == .dead`, whatever it carries.
        is_case: struct { of: *const Expr, index: usize },
        /// `Player.all`
        everyone,
        remove: *const Expr,
        wait: Message,
        /// Functions that run at the same time, and what each of them gives.
        together: []const *const Expr,
        match: Match,
        /// `match` without a value.
        questions: []const Question,
        leave: Leave,
    };

    /// `else` asks nothing.
    /// A function without a name.
    pub const Inner = struct {
        receives: []const *Local,
        body: Block,
        /// What it uses from around it.
        uses: []const *Local,
        /// It looks at those where they are, and is gone before they are. Otherwise it has copies.
        is_lent: bool = false,
        /// It fails, and a `try` or `fail` in it says so.
        says_failing: bool = false,
        /// Whatever changes in it.
        changes: Some,
        /// Whatever has a name in it has a larger number than this.
        first_id: usize,
    };

    pub const Question = struct { asked: ?*const Expr, body: Block };
};

pub const Match = struct {
    of: *const Expr,
    arms: []const Arm,

    /// The enum whose cases have answers. The value itself may still be missing.
    pub fn enumeration(self: Match) ?*const Enum {
        const type_ = self.of.type.present();
        return if (type_.is == .enumeration) type_.is.enumeration else null;
    }

    /// `else` has no patterns.
    pub const Arm = struct { patterns: []const Pattern, body: Block };

    pub const Pattern = union(enum) {
        /// A carried value that is not used is missing here.
        case: struct { index: usize, carries: []const ?*Local },
        /// `null`
        missing,
        value: *const Expr,
        range: Range,
    };
};
