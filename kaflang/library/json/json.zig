//! JSON, and values of any type that is only data.
const core = @import("core");
const reading = @import("native/reading.zig");
const writing = @import("native/writing.zig");
const Text = core.Text;

pub const read = reading.read;
pub const write = writing.write;

pub const Raw = struct {
    json: Text,

    pub const is_raw_json = true;

    pub fn text(self: Raw) Text {
        return self.json.lent();
    }
};
