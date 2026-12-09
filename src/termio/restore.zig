//! Saves a terminal's text so it can be drawn back into a new terminal
//! after the app restarts. The text keeps its colors and styles because
//! it is written as the same escape sequences a program would print.
const std = @import("std");
const terminal = @import("../terminal/main.zig");

const Terminal = terminal.Terminal;

/// The most bytes a restore reads back. It is far above what the
/// scrollback limits produce, and only guards against a damaged file.
pub const max_file_bytes: usize = 512 * 1024 * 1024;

/// The saved text starts with this, then the width and height it was saved
/// at and a newline, such as "ghostty-restore 120x40\n". The text moves the
/// cursor to put things in place (a right aligned prompt, a background
/// filled gap), and those moves are only right at that size.
const header_prefix = "ghostty-restore ";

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
    try out.writer.print(header_prefix ++ "{d}x{d}\n", .{ t.cols, t.rows });
    const header_len = out.writer.buffered().len;

    var formatter: terminal.formatter.ScreenFormatter = .init(screen, .{
        .emit = .vt,
        .unwrap = true,
        .trim = true,
    });
    const end = contentEnd(screen) orelse return &.{};
    formatter.content = .{ .selection = terminal.Selection.init(
        screen.pages.getTopLeft(.screen),
        end,
        false,
    ) };
    try formatter.format(&out.writer);

    if (out.writer.buffered().len == header_len) return &.{};
    try out.writer.writeAll("\x1b[0m\r\n");
    return try out.toOwnedSlice();
}

/// Returns the last cell to save, or null when nothing should be saved.
/// When the shell sits idle at a prompt, that prompt is left out, because
/// the restored shell prints a fresh one right below and the old one would
/// show up twice. The shell is idle when no output follows the start of
/// the last prompt. Prompts are known from the marks that shell
/// integration sets. Without marks, everything is saved.
fn contentEnd(screen: *const terminal.Screen) ?terminal.Pin {
    const pages = &screen.pages;
    const all_end = pages.getBottomRight(.screen) orelse return null;

    var prompts = pages.promptIterator(.left_up, .{ .screen = .{} }, null);
    const prompt = prompts.next() orelse return all_end;

    // A command that printed output after the prompt is still running, or
    // was interrupted, so its prompt and output are kept. Only visible text
    // counts. A program that pads its rows with spaces, such as Claude Code,
    // can leave those spaces under a prompt that skips its middle with a
    // cursor move, and they must not make an idle prompt look busy.
    var rows = prompt.rowIterator(.right_down, null);
    while (rows.next()) |row| {
        for (row.cells(.all)) |cell| {
            if (cell.semantic_content == .output and
                cell.hasText() and
                cell.codepoint() != ' ') return all_end;
        }
    }

    var end = prompt.up(1) orelse return null;
    end.x = pages.cols - 1;
    return end;
}

/// Draws bytes made by dump into t, as if a program had printed them. The
/// text is drawn at the size it was saved at, then t goes back to its own
/// size, which reflows the text like any resize. Text without a size, from
/// an older save, is drawn at t's size.
pub fn replay(alloc: std.mem.Allocator, t: *Terminal, bytes: []const u8) !void {
    var body = bytes;
    const own: terminal.Terminal.Resize = .{ .cols = t.cols, .rows = t.rows };
    var saved: ?terminal.Terminal.Resize = null;
    if (std.mem.startsWith(u8, bytes, header_prefix)) {
        if (std.mem.indexOfScalar(u8, bytes, '\n')) |nl| {
            body = bytes[nl + 1 ..];
            saved = parseSize(bytes[header_prefix.len..nl]);
        }
    }

    if (saved) |size| try t.resize(alloc, size);
    {
        var s = t.vtStream();
        defer s.deinit();
        s.nextSlice(body);
    }
    if (saved != null) try t.resize(alloc, own);
}

/// Parses "120x40". A zero or malformed size gives null, so the text is
/// drawn at the current size instead.
fn parseSize(text: []const u8) ?terminal.Terminal.Resize {
    const x = std.mem.indexOfScalar(u8, text, 'x') orelse return null;
    const cols = std.fmt.parseInt(u16, text[0..x], 10) catch return null;
    const rows = std.fmt.parseInt(u16, text[x + 1 ..], 10) catch return null;
    if (cols == 0 or rows == 0) return null;
    return .{ .cols = cols, .rows = rows };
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
    try replay(alloc, &t2, bytes);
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

/// Dumps t and returns the plain text that a new terminal shows after
/// replaying it. The caller frees the result.
fn restoredText(t: *Terminal) ![]const u8 {
    var t2 = try roundTrip(t, 80, 24);
    defer t2.deinit(std.testing.allocator);
    return try screenText(&t2);
}

test "restore drops the idle prompt at the end" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("\x1b]133;A\x07old prompt $ \x1b]133;B\x07ls\r\n");
    s.nextSlice("\x1b]133;C\x07file1\r\n");
    s.nextSlice("\x1b]133;A\x07╭─ two line\r\n╰─❯ \x1b]133;B\x07");

    const text = try restoredText(&t1);
    defer alloc.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "old prompt $ ls") != null);
    try testing.expect(std.mem.indexOf(u8, text, "file1") != null);
    try testing.expect(std.mem.indexOf(u8, text, "two line") == null);
    try testing.expect(std.mem.indexOf(u8, text, "╰─❯") == null);
}

test "restore drops the idle prompt over spaces left by a program" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(40, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("\x1b]133;A\x07$ \x1b]133;B\x07claude\r\n");
    // Like a full screen program on the primary screen: it pads its rows
    // with spaces, then goes back up before it exits.
    const pad: [40]u8 = @splat(' ');
    s.nextSlice("\x1b]133;C\x07bye\r\n");
    s.nextSlice(&pad);
    s.nextSlice("\r\n");
    s.nextSlice(&pad);
    s.nextSlice("\x1b[2A\r\n");
    // The prompt jumps over the middle of its rows with a cursor move, so
    // the program's spaces stay under it.
    s.nextSlice("\x1b]133;D\x07\x1b]133;A\x07╭─\x1b[30C─╮\r\n╰─❯ \x1b[30C─╯\x1b]133;B\x07");

    const text = try restoredText(&t1);
    defer alloc.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "bye") != null);
    try testing.expect(std.mem.indexOf(u8, text, "╭─") == null);
    try testing.expect(std.mem.indexOf(u8, text, "╰─❯") == null);
}

test "restore keeps a prompt whose command is running" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("\x1b]133;A\x07prompt $ \x1b]133;B\x07make\r\n");
    s.nextSlice("\x1b]133;C\x07building\r\n");

    const text = try restoredText(&t1);
    defer alloc.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "prompt $ make") != null);
    try testing.expect(std.mem.indexOf(u8, text, "building") != null);
}

test "restore keeps everything without prompt marks" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("output\r\nplain prompt $ ");

    const text = try restoredText(&t1);
    defer alloc.free(text);
    try testing.expect(std.mem.indexOf(u8, text, "plain prompt $") != null);
}

test "restore of a pane with only an idle prompt is empty" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t1 = try testTerminal(80, 24);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("\x1b]133;A\x07prompt $ \x1b]133;B\x07");

    const bytes = try dump(alloc, &t1);
    defer alloc.free(bytes);
    try testing.expectEqual(0, bytes.len);
}

test "restore replays at the saved width" {
    const testing = std.testing;
    const alloc = testing.allocator;

    // Like a prompt that moves the cursor to put text at the right edge.
    var t1 = try testTerminal(100, 10);
    defer t1.deinit(alloc);
    var s = t1.vtStream();
    defer s.deinit();
    s.nextSlice("L\x1b[90GR\r\n");

    const bytes = try dump(alloc, &t1);
    defer alloc.free(bytes);

    // The new pane starts narrower, then grows to its real width.
    var t2 = try testTerminal(60, 10);
    defer t2.deinit(alloc);
    try replay(alloc, &t2, bytes);
    try testing.expectEqual(60, t2.cols);
    try testing.expectEqual(10, t2.rows);

    try t2.resize(alloc, .{ .cols = 100, .rows = 10 });
    const cell = t2.screens.active.pages.getCell(.{ .screen = .{ .x = 89, .y = 0 } }).?;
    try testing.expectEqual('R', cell.cell.codepoint());
}

test "restore replays text saved without a size" {
    const testing = std.testing;
    const alloc = testing.allocator;

    var t2 = try testTerminal(80, 24);
    defer t2.deinit(alloc);
    try replay(alloc, &t2, "hello\r\n");

    const text = try screenText(&t2);
    defer alloc.free(text);
    try testing.expect(std.mem.startsWith(u8, text, "hello"));
}
