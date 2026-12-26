pub const Console = struct {
    terminal: std.Io.Terminal,
    prev_mode: ?if (@hasDecl(root, "set_debug_writer_mode")) microbe.IO_Overflow_Mode else noreturn,

    pub fn acquire() Console {
        if (@hasDecl(root, "debug_writer")) {
            const term_mode: std.Io.Terminal.Mode = if (@hasDecl(root, "debug_writer_terminal_mode")) root.debug_writer_terminal_mode else .escape_codes;
            if (chip.interrupts.is_in_handler()) {
                if (@hasDecl(root, "set_debug_writer_mode")) {
                    const prev_mode = root.set_debug_writer_mode(.truncate);
                    return .{
                        .terminal = .{
                            .writer = root.debug_writer,
                            .mode = term_mode,
                        },
                        .prev_mode = prev_mode,
                    };
                }
            } else {
                return .{
                    .terminal = .{
                        .writer = root.debug_writer,
                        .mode = term_mode,
                    },
                    .prev_mode = null,
                };
            }
        }
        return .{
            .terminal = .{
                .writer = &unimplemented_writer,
                .mode = .no_color,
            },
            .prev_mode = null,
        };
    }

    pub fn release(self: Console) !void {
        defer if (self.prev_mode) |mode| {
            _ = root.set_debug_writer_mode(mode);
        };
        try self.terminal.setColor(.reset);
        try self.terminal.writer.flush();
    }

    const unimplemented_writer: std.Io.Writer = .{
        .vtable = &.{
            .drain = noop_drain,
        },
        .buffer = &.{},
    };

    fn noop_drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        var n: usize = w.end;
        w.end = 0;
        for (data[0 .. data.len - 1]) |d| {
            n += d.len;
        }
        n += data[data.len - 1].len * splat;
        return n;
    }
};

/// Write the current stack trace to `writer`, annotated with source locations.
/// Prefer this over std.debug.writeCurrentStackTrace.  This version does not attempt to print source code lines, but
/// also does not use `std.debug.getDebugInfoAllocator()` or any heap memory.
pub noinline fn writeCurrentStackTrace(options: std.debug.StackUnwindOptions, buf: []usize, t: std.Io.Terminal) std.Io.Writer.Error!void {
    const trace = std.debug.captureCurrentStackTrace(options, buf);
    try writeStackTrace(&trace, t);
}

/// A thin wrapper around `writeCurrentStackTrace` which writes to Console and ignores write errors.
pub fn dumpCurrentStackTrace(options: std.debug.StackUnwindOptions) void {
    const con: Console = .acquire();
    defer con.release() catch {};
    writeCurrentStackTrace(.{
        .first_address = a: {
            if (options.first_address) |a| break :a a;
            if (options.context != null) break :a null;
            break :a @returnAddress(); // don't include this frame in the trace
        },
        .context = options.context,
        .allow_unsafe_unwind = options.allow_unsafe_unwind,
    }, con.terminal) catch |err| switch (err) {
        error.WriteFailed => {},
    };
}

pub const FormatStackTrace = struct {
    stack_trace: std.debug.StackTrace,
    terminal_mode: std.debug.Io.Terminal.Mode = .no_color,

    pub fn format(fst: FormatStackTrace, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.writeByte('\n');
        try writeStackTrace(&fst.stack_trace, .{ .writer = writer, .mode = fst.terminal_mode });
    }
};

/// A thin wrapper around `writeStackTrace` which writes to stderr and ignores write errors.
/// Prefer this over std.debug.dumpStackTrace.  This version does not attempt to print source code lines, but
/// also does not use `std.debug.getDebugInfoAllocator()` or any heap memory.
pub fn dumpStackTrace(st: *const std.debug.StackTrace) void {
    const con: Console = .acquire();
    defer con.release() catch {};
    writeStackTrace(st, con.terminal) catch |err| switch (err) {
        error.WriteFailed => {},
    };
}

/// A thin wrapper around `writeErrorReturnTrace` which writes to stderr and ignores write errors.
/// Prefer this over std.debug.dumpErrorReturnTrace.  This version does not attempt to print source code lines, but
/// also does not use `std.debug.getDebugInfoAllocator()` or any heap memory.
pub fn dumpErrorReturnTrace(et: *const std.builtin.StackTrace) void {
    const con: Console = .acquire();
    defer con.release() catch {};
    writeErrorReturnTrace(et, con.terminal) catch |err| switch (err) {
        error.WriteFailed => {},
    };
}

/// Write a previously captured error return trace to `writer`, annotated with source locations.
/// Prefer this over std.debug.writeErrorReturnTrace.  This version does not attempt to print source code lines, but
/// also does not use `std.debug.getDebugInfoAllocator()` or any heap memory.
pub fn writeErrorReturnTrace(et: *const std.builtin.StackTrace, t: std.Io.Terminal) std.Io.Writer.Error!void {
    // We take the slice by value, preventing the length from being mutated if an error occurs while
    // writing the stack trace.
    const len = @min(et.instruction_addresses.len, et.index);
    const skipped = et.index - len;
    try writeTrace(et.instruction_addresses[0..len], @fromBackingInt(@intCast(skipped)), t, false);
}

/// Write a previously captured stack trace to `writer`, annotated with source locations.
/// Prefer this over std.debug.writeStackTrace.  This version does not attempt to print source code lines, but
/// also does not use `std.debug.getDebugInfoAllocator()` or any heap memory.
pub fn writeStackTrace(st: *const std.debug.StackTrace, t: std.Io.Terminal) std.Io.Writer.Error!void {
    try writeTrace(st.return_addresses, st.skipped, t, true);
}

fn writeTrace(
    addresses: []const usize,
    skipped: std.debug.SkippedAddresses,
    t: std.Io.Terminal,
    resolve_inline_callers: bool,
) std.Io.Writer.Error!void {
    var text_arena: std.heap.ArenaAllocator = .init(std.debug.getDebugInfoAllocator());
    defer text_arena.deinit();

    const writer = t.writer;
    if (!std.options.allow_stack_tracing) {
        t.setColor(.dim) catch {};
        try writer.print("Cannot print stack trace: stack tracing is disabled\n", .{});
        t.setColor(.reset) catch {};
        return;
    }

    if (addresses.len == 0) return writer.writeAll("(empty stack trace)\n");
    const di = std.debug.getSelfDebugInfo() catch |err| switch (err) {
        error.UnsupportedTarget => {
            t.setColor(.dim) catch {};
            try writer.print("Cannot print stack trace: debug info unavailable for target\n\n", .{});
            t.setColor(.reset) catch {};
            return;
        },
    };
    for (addresses) |addr| {
        // `addr` is the return address, which is *after* the function call.
        // Subtract 1 to get an address *in* the function call for a better source location.
        try print_symbols_for_address(di, t, addr -| 1, resolve_inline_callers);
    }
    switch (skipped) {
        .none => {},
        .unknown => {
            t.setColor(.bold) catch {};
            try writer.writeAll("(additional stack frames may have been skipped...)\n");
            t.setColor(.reset) catch {};
        },
        else => |n| {
            t.setColor(.bold) catch {};
            try writer.print("({d} additional stack frames skipped due to buffer size limitations...)\n", .{n});
            t.setColor(.reset) catch {};
        },
    }
}

fn print_symbols_for_address(
    debug_info: *std.debug.SelfInfo,
    t: std.Io.Terminal,
    address: usize,
    resolve_inline_callers: bool,
) std.Io.Writer.Error!void {
    var iter = debug_info.symbol_iterator(address, resolve_inline_callers) catch |err| {
        t.setColor(.dim) catch {};
        defer t.setColor(.reset) catch {};
        try t.writer.print("{} while iterating symbols for 0x{x}, trace may be incomplete\n\n", .{ err, address });
        return;
    };

    while (iter.next()) {
        t.setColor(.bold) catch {};

        if (iter.have_file_name()) {
            try iter.write_file_name(t.writer);
            if (iter.line > 0) {
                try t.writer.print(":{d}", .{iter.line});
                if (iter.column > 0) {
                    try t.writer.print(":{d}", .{iter.column});
                }
            } else {
                try t.writer.writeAll(":?:?");
            }
        } else {
            try t.writer.writeAll("???:?:?");
        }

        t.setColor(.reset) catch {};
        try t.writer.writeAll(": ");
        t.setColor(.dim) catch {};
        try t.writer.print("0x{x} in ", .{iter.address});

        if (iter.have_function_name()) {
            try iter.write_function_name(t.writer);
        } else {
            try t.writer.writeAll("???");
        }

        if (iter.have_module_name()) {
            try t.writer.writeAll(" (");
            try iter.write_module_name(t.writer);
            try t.writer.writeByte(')');
        } else {
            try t.writer.writeAll(" (???)");
        }

        t.setColor(.reset) catch {};
        try t.writer.writeAll("\n");
    }
}

const root = @import("root");
const config = @import("config");
const chip = @import("chip");
const microbe = @import("microbe.zig");
const std = @import("std");
