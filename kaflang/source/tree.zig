//! What a file says, before anybody knows what its names mean.
const std = @import("std");
const Span = @import("source.zig").Span;

pub const File = struct {
    imports: []const Import,
    items: []const Item,
};

pub const Import = struct {
    /// `files.paths`
    module: Name,
    /// `import paths.*` gives the names themselves.
    all: bool,
    short: ?Name,
};

pub const Name = struct {
    text: []const u8,
    span: Span,

    /// `_` stands where nobody needs a name.
    pub fn isNobody(self: Name) bool {
        return std.mem.eql(u8, self.text, "_");
    }
};

pub const Item = struct {
    public: bool,
    is: union(enum) {
        unit: Unit,
        constant: Field,
        /// `now: Moment => ...` is worked out whenever it is read, and `native clock: s` in Zig.
        value: Field,
        function: Function,
        structure: Struct,
        interface: Interface,
        enumeration: Enum,
        kind: Kind,
        thing: Thing,
    },

    pub fn name(self: Item) Name {
        return switch (self.is) {
            .unit => |unit| unit.names[0],
            inline else => |declaration| declaration.name,
        };
    }
};

/// `unit m, kg`, `unit ms = 0.001s` or `unit piastre: int`.
pub const Unit = struct {
    names: []const Name,
    value: ?*const Expr = null,
    type: ?*const Type = null,
};

/// A constant, a field, or something that a function receives.
pub const Field = struct {
    name: Name,
    type: ?*const Type = null,
    value: ?*const Expr = null,
    /// `area => ...` is worked out whenever it is read.
    worked_out: ?*const Expr = null,
    public: bool = false,
    /// `pub var`: others may change it too.
    open: bool = false,
    /// `using log = Log()` lends its own fields to whatever it is in.
    using: bool = false,
    /// `_ a: T` never has to be named.
    unnamed: bool = false,
    /// `native count: int` is worked out in Zig.
    native: bool = false,
};

pub const Generic = struct { name: Name, type: ?*const Type };

pub const Function = struct {
    /// Also one of `+ - * / <`.
    name: Name,
    generics: []const Generic,
    receives: []const Field,
    gives: ?*const Type,
    /// Missing in an interface, in a kind, and when it is `native`.
    body: ?Body,
    native: bool = false,
    /// `(&self, ...)`. Only a native one has to say so.
    changes_self: bool = false,
    /// `native on` takes long, so whoever calls it has to wait.
    waits: bool = false,
    public: bool = false,
};

/// `{ ... }` or `=> value`.
pub const Body = union(enum) {
    block: []const Statement,
    value: *const Expr,
};

pub const Struct = struct {
    name: Name,
    /// Written in Zig.
    native: bool = false,
    generics: []const Generic,
    follows: []const *const Type,
    members: []const Member,
};

pub const Interface = struct {
    name: Name,
    generics: []const Generic,
    follows: []const *const Type,
    members: []const Member,
};

pub const Enum = struct {
    name: Name,
    generics: []const Generic,
    /// `enum Planet(mass: kg)`: what every case has.
    has: []const Field,
    follows: []const *const Type,
    cases: []const Case,
    members: []const Member,

    pub const Case = struct {
        name: Name,
        /// When every case has the same, the values of this one.
        values: []const Argument = &.{},
        /// Otherwise what this case carries.
        carries: []const Field = &.{},
    };
};

/// A word that a library adds, such as `actor`, and the handlers that go with it.
pub const Kind = struct {
    name: Name,
    /// The library keeps these things itself, in Zig.
    native: bool = false,
    receives: []const Field,
    handlers: []const Handler,
    /// What every thing of this kind has.
    members: []const Member,
};

/// `actor Printer(max: 64) { ... }`. Only the library that brought `actor` knows what it is.
pub const Thing = struct {
    kind: Name,
    name: Name,
    /// `Printer(job: Job)` receives, and `Printer(max: 64)` is given values.
    receives: []const Field,
    values: []const Argument,
    members: []const Member,
};

pub const Member = union(enum) {
    field: Field,
    function: Function,
    handler: Handler,
    state: State,
    statement: Statement,
};

pub const State = struct {
    name: Name,
    carries: []const Field,
    members: []const Member,
};

/// `on paid(amount: int, from: Account) { ... }`
pub const Handler = struct {
    name: Name,
    /// One without a type takes it from the library. One without a name must be exactly that value.
    receives: []const Field,
    gives: ?*const Type,
    /// Missing in a kind, which only says what may arrive.
    body: ?Body = null,
};

pub const Statement = struct {
    span: Span,
    is: Is,

    pub const Is = union(enum) {
        variable: Variable,
        choice: If,
        loop: For,
        repeat: While,
        leave: Leave,
        /// Only a call.
        later: *const Expr,
        send: *const Expr,
        change: Change,
        /// A call, `try`, `wait` or `match`.
        do: *const Expr,
        function: Function,
        handler: Handler,
    };
};

pub const Variable = struct {
    /// More than one takes a tuple apart.
    names: []const Name,
    changes: bool,
    type: ?*const Type,
    value: *const Expr,
};

pub const Condition = struct {
    /// `if let user = find(id)`, and several for a tuple. None when it is only a question.
    names: []const Name = &.{},
    /// `if let &user = users[id]` changes the user itself.
    lent: bool = false,
    value: *const Expr,
};

pub const If = struct {
    condition: Condition,
    then: []const Statement,
    /// `else if` is one statement inside it.
    otherwise: []const Statement,
};

pub const For = struct {
    /// `for &ball in balls` changes the balls themselves.
    lent: bool,
    names: []const Name,
    of: *const Expr,
    body: []const Statement,
};

pub const While = struct { condition: Condition, body: []const Statement };

pub const Leave = struct {
    how: enum { @"return", @"break", @"continue", fail },
    value: ?*const Expr,
};

pub const Change = struct {
    to: []const *const Expr,
    /// What stands before the `=` in `+=`.
    with: ?Operator,
    value: *const Expr,
};

pub const Operator = enum { @"||", @"&&", @"==", @"!=", @"<", @">", @"<=", @">=", @"..<", @"..=", @"+", @"-", @"|", @"^", @"+%", @"-%", @"*", @"*%", @"/", @"%", @"&", @"<<", @">>" };

pub const Argument = struct {
    name: ?Name,
    value: *const Expr,
    /// It stands in braces behind the call.
    is_contents: bool = false,
};

pub const Expr = struct {
    span: Span,
    is: Is,

    pub const Is = union(enum) {
        whole: struct { value: u64, unit: []const u8 },
        /// Its digits, because most of these have no `f64` that is the same.
        decimal: struct { digits: []const u8, unit: []const u8 },
        text: []const Piece,
        letter: u21,
        boolean: bool,
        null,
        self,
        /// `.done`
        case: []const u8,
        name: struct { text: []const u8, types: []const Type.Of },
        /// `(0.6, 1.75)m`. One without a name in brackets is only a group, and its unit holds for all of it.
        tuple: struct { values: []const Argument, unit: []const u8 },
        list: []const *const Expr,
        /// `[0; 100]`
        repeated: struct { value: *const Expr, count: *const Expr },
        map: []const [2]*const Expr,
        member: struct { of: *const Expr, name: Name, types: []const Type.Of, maybe: bool },
        call: struct { of: *const Expr, values: []const Argument, contents: ?[]const Statement },
        index: struct { of: *const Expr, values: []const Argument },
        /// `shape as? Circle`
        as: struct { of: *const Expr, type: *const Type },
        two: struct { operator: Operator, left: *const Expr, right: *const Expr },
        not: *const Expr,
        minus: *const Expr,
        flip: *const Expr,
        lend: *const Expr,
        @"try": *const Expr,
        wait: *const Expr,
        /// `a ? b : c`
        choice: struct { condition: *const Expr, yes: *const Expr, no: *const Expr },
        /// `a ?? b`
        missing: struct { of: *const Expr, then: Body },
        /// `a catch error { ... }`
        failed: struct { of: *const Expr, mistake: ?Name, then: Body },
        function: struct { receives: []const Name, body: Body },
        match: Match,
        /// `?? return`, and `=> fail notFound()`
        leave: Leave,
    };

    pub const Piece = union(enum) { text: []const u8, code: *const Expr };
};

pub const Match = struct {
    /// Without one, the arms are asked one after another.
    of: ?*const Expr,
    arms: []const Arm,

    pub const Arm = struct {
        span: Span,
        is: union(enum) { otherwise, question: *const Expr, cases: []const Pattern },
        body: Body,
    };

    pub const Pattern = union(enum) {
        case: struct { name: Name, carries: []const Name },
        value: *const Expr,
        range: struct { from: *const Expr, operator: Operator, to: *const Expr },
    };
};

pub const Type = struct {
    span: Span,
    /// `&T` is lent for the length of a call.
    lent: bool = false,
    /// `T?`
    maybe: bool = false,
    /// `T!` and `T!Mistake`
    fails: union(enum) { never, anyhow, with: Name } = .never,
    is: Is,

    pub const Is = union(enum) {
        /// `Circle`, `files.Path`, or a unit such as `m/s`.
        name: struct { text: []const u8, of: []const Of },
        list: *const Type,
        /// `[u8; 64]`
        array: struct { of: *const Type, size: *const Expr },
        map: struct { from: *const Type, to: *const Type },
        tuple: []const Part,
        function: struct { receives: []const *const Type, gives: ?*const Type },
    };

    pub const Part = struct { name: ?Name, type: *const Type };
    pub const Of = union(enum) { type: *const Type, number: *const Expr };
};
