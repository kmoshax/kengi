const Level = @import("level.zig").Level;

/// Whether something lies in straight rows, such as planks: then the average of every column, or of every row, differs almost as
/// much as single pixels do. Of the scans that we have, planks reach 0.8 and everything that grew or fell stays below 0.4.
pub fn inRows(levels: []const Level) bool {
    const small = for (levels, 0..) |level, number| {
        if (level.width <= 256) break number;
    } else return false;
    const much_smaller = small + 4;
    if (much_smaller >= levels.len) return false;
    return @max(shareOfLines(levels[small], levels[much_smaller], .columns), shareOfLines(levels[small], levels[much_smaller], .rows)) > 0.55;
}

/// Measures heights, without what changes slowly from one side to the other.
fn shareOfLines(level: Level, slow: Level, direction: enum { columns, rows }) f64 {
    const count = if (direction == .columns) level.width else level.height;
    const length = if (direction == .columns) level.height else level.width;
    var all: f64 = 0;
    var of_lines: f64 = 0;
    for (0..count) |line| {
        var sum: f64 = 0;
        for (0..length) |along| {
            const x, const y = if (direction == .columns) .{ line, along } else .{ along, line };
            const height = heightAt(level, x, y) - heightAt(slow, x * slow.width / level.width, y * slow.height / level.height);
            sum += height;
            all += height * height;
        }
        of_lines += sum * sum / @as(f64, @floatFromInt(length));
    }
    return if (all == 0) 0 else of_lines / all;
}

fn heightAt(level: Level, x: usize, y: usize) f64 {
    return @floatFromInt(level.row(y)[x][3]);
}
