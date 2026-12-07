//! Saves a terminal's text so it can be drawn back into a new terminal
//! after the app restarts. The text keeps its colors and styles because
//! it is written as the same escape sequences a program would print.
const std = @import("std");
const terminal = @import("../terminal/main.zig");

const Terminal = terminal.Terminal;

/// The most bytes a restore reads back. It is far above what the
/// scrollback limits produce, and only guards against a damaged file.
pub const max_file_bytes: usize = 512 * 1024 * 1024;

/// Returns the primary screen, scrollback included, as escape sequences.
/// The primary screen is used even when a full screen program such as an
/// editor is showing, because that program does not survive a restart
/// and the shell text under it is what the user expects back. The text
/// ends by resetting the style and moving to a new line, so the next
/// prompt starts clean below the old text. An empty screen gives an empty
/// slice. The text is returned rather than written so the caller can hold
/// the terminal lock only while it is built, not while it goes to disk.
/// The caller frees the result.
pub fn dump(alloc: std.mem.Allocator, t: *Terminal) ![]u8 {
    const screen = t.screens.get(.primary) orelse return &.{};

    var out: std.Io.Writer.Allocating = .init(alloc);
    defer out.deinit();

    var formatter: terminal.formatter.ScreenFormatter = .init(screen, .{
        .emit = .vt,
        .unwrap = true,
        .trim = true,
    });
    formatter.content = .{ .selection = null };
    try formatter.format(&out.writer);

    if (out.writer.buffered().len == 0) return &.{};
    try out.writer.writeAll("\x1b[0m\r\n");
    return try out.toOwnedSlice();
}

/// Draws bytes made by dump into t, as if a program had printed them.
pub fn replay(t: *Terminal, bytes: []const u8) void {
    var s = t.vtStream();
    defer s.deinit();
    s.nextSlice(bytes);
}

fn testTerminal(cols: u16, rows: u16) !Terminal {
    return try Terminal.init(std.testing.io, std.testing.allocator, .{
        .cols = cols,
        .rows = rows,
    });
}

/// Saves t and draws the result into a new terminal of the given size.
/// The caller deinits the returned terminal.
fn roundTrip(t: *Terminal, cols: u16, rows: u16) !Terminal {
    const alloc = std.testing.allocator;
    const bytes = try dump(alloc, t);
    defer alloc.free(bytes);

    var t2 = try testTerminal(cols, rows);
    errdefer t2.deinit(alloc);
    replay(&t2, bytes);
    return t2;
}

fn screenText(t: *Terminal) ![]const u8 {
    return try t.screens.active.dumpStringAlloc(
        std.testing.allocator,
        .{ .screen = .{} },
    );
}

test "restore round trip keeps text and color" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("\x1b[31mred\x1b[0m plain\r\n");
    for (0..30) |i| {
        var buf: [32]u8 = undefined;
        s.nextSlice(try std.fmt.bufPrint(&buf, "line {d}\r\n", .{i}));
    }

    var t2 = try roundTrip(&t1, 80, 24);
    defer t2.deinit(alloc);

    const text = try screenText(&t2);
    defer alloc.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "red plain") != null);
    try testing.expect(std.mem.indexOf(u8, text, "line 0\n") != null);
    try testing.expect(std.mem.indexOf(u8, text, "line 29") != null);

    const cell = t2.screens.active.pages.getCell(.{ .screen = .{ .x = 0, .y = 0 } }).?;
    try testing.expectEqual('r', cell.cell.codepoint());
    try testing.expectEqual(
        terminal.Style.Color{ .palette = 1 },
        cell.style().fg_color,
    );
}

test "restore dump uses primary screen" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("shell text\r\n");
    s.nextSlice("\x1b[?1049h");
    s.nextSlice("emacs text");

    const bytes = try dump(alloc, &t1);
    defer alloc.free(bytes);
    try testing.expect(std.mem.indexOf(u8, bytes, "shell text") != null);
    try testing.expect(std.mem.indexOf(u8, bytes, "emacs text") == null);
}

test "restore replay leaves default style" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("\x1b[1;32mbold green");

    var t2 = try roundTrip(&t1, 80, 24);
    defer t2.deinit(alloc);

    const cursor = &t2.screens.active.cursor;
    try testing.expect(cursor.style.eql(.{}));
    try testing.expectEqual(0, cursor.x);
    try testing.expect(cursor.y > 0);
}

test "restore dump of empty terminal" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);

    const bytes = try dump(alloc, &t1);
    defer alloc.free(bytes);
    try testing.expectEqual(0, bytes.len);
}

test "restore replay at narrower width" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    const line: [70]u8 = @splat('x');
    s.nextSlice(&line);

    var t2 = try roundTrip(&t1, 40, 24);
    defer t2.deinit(alloc);

    const text = try screenText(&t2);
    defer alloc.free(text);
    const full: [40]u8 = @splat('x');
    const rest: [30]u8 = @splat('x');
    try testing.expect(std.mem.startsWith(u8, text, full ++ "\n" ++ rest));

    const row0 = t2.screens.active.pages.getCell(.{ .screen = .{ .x = 0, .y = 0 } }).?;
    try testing.expect(row0.row.wrap);
}
