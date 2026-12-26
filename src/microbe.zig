pub const cdif = @import("cdif.zig");
pub const MMIO = @import("mmio.zig").MMIO;
pub const timing = @import("timing.zig");
pub const Tick = timing.Tick;
pub const Microtick = timing.Microtick;
pub const Frequency = @import("frequency.zig").Frequency;
pub const Critical_Section = @import("Critical_Section.zig");
pub const bus = @import("bus.zig");
pub const Bus = bus.Bus;
pub const usb = @import("usb.zig");
pub const USB = usb.USB;
pub const debug = @import("debug.zig");

const validation = @import("resource_validation.zig");
pub const Runtime_Resource_Validator = if (config.runtime_resource_validation)
    validation.Runtime_Resource_Validator
else
    validation.Null_Resource_Validator;
pub const Bitset_Resource_Validator = validation.Bitset_Resource_Validator;

pub const Register_Atomic_Operation = enum {
    set_bits,
    clear_bits,
    toggle_bits,
    set_clear_bits,
    exclusive, // e.g. RISC-V lr/sc or ARM ldrex/strex
};

pub const IO_Overflow_Mode = enum {
    block,
    err,
    truncate,
};

pub const Stack_Trace_Mode = enum {
    none, // disable unwinding; only the current PC will be available in stack traces
    fp, // frame pointer unwinding; only available when using -fno-omit-frame-pointer
    cdif, // Using compact debug info pointed to by CDIF header in config module
    eh, // use either .ARM.exidx/extab or .debug_frame debug info; only when these sections are linked
};

pub fn default_log_prefix(comptime message_level: std.log.Level, comptime scope: @EnumLiteral(), terminal: std.Io.Terminal) void {
    const scope_name = if (std.mem.eql(u8, @tagName(scope), "default")) "" else @tagName(scope);

    const ch: u8, const color: std.Io.Terminal.Color = switch (message_level) {
        .err => .{ 'E', .red },
        .warn => .{ 'W', .yellow },
        .info => .{ 'I', .cyan },
        .debug => .{ 'D', .green },
    };
    terminal.setColor(color) catch {};
    terminal.writer.writeByte(ch) catch return;
    terminal.setColor(.dim) catch {};
    terminal.writer.print("{: <11} {s}: ", .{
        @backingInt(timing.Microtick.now()),
        scope_name,
    }) catch return;
    terminal.setColor(.reset) catch return;
}

pub fn default_log(
    comptime message_level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    const con: debug.Console = .acquire();
    defer con.release() catch {};
    default_log_prefix(message_level, scope, con.terminal);
    con.terminal.writer.print(format ++ "\n", args) catch {};
}

pub const default_panic = std.debug.FullPanic(default_panic_fn);

var panic_stage: u8 = 0;
var panic_stack_trace_buf: [10]usize = undefined;

pub fn default_panic_fn(message: []const u8, first_trace_addr: ?usize) noreturn {
    @branchHint(.cold);

    switch (panic_stage) {
        0 => {
            panic_stage = 1;

            trace: {
                const con: debug.Console = .acquire();
                defer con.release() catch {};

                con.terminal.setColor(.bright_red) catch break :trace;
                con.terminal.writer.writeAll("panic: ") catch break :trace;
                con.terminal.setColor(.reset) catch break :trace;
                con.terminal.writer.writeAll(message) catch break :trace;
                con.terminal.writer.writeByte('\n') catch break :trace;

                if (@errorReturnTrace()) |t| if (t.index > 0) {
                    con.terminal.writer.writeAll("error return context:\n") catch break :trace;
                    debug.writeErrorReturnTrace(t, con.terminal) catch break :trace;
                    con.terminal.writer.writeAll("\nstack trace:\n") catch break :trace;
                };
                debug.writeCurrentStackTrace(.{
                    .first_address = first_trace_addr orelse @returnAddress(),
                    .allow_unsafe_unwind = true, // we're crashing anyway, give it our all!
                }, &panic_stack_trace_buf, con.terminal) catch break :trace;
            }

            if (config.breakpoint_on_panic) {
                @breakpoint();
            }

            if (@hasDecl(root, "panic_hang")) {
                root.panic_hang();
            } else if (@hasDecl(chip, "panic_hang")) {
                chip.panic_hang();
            }
        },
        1 => {
            panic_stage = 2;
            // A panic happened while trying to print a previous panic message.
            // We're still holding the mutex but that's fine as we're going to
            // call abort().
            trace: {
                const con: debug.Console = .acquire();
                defer con.release() catch {};
                con.terminal.writer.writeAll("aborting due to recursive panic\n") catch break :trace;
            }

            if (@hasDecl(root, "panic_hang")) {
                root.panic_hang();
            } else if (@hasDecl(chip, "panic_hang")) {
                chip.panic_hang();
            }
        },
        else => {}, // Panicked while printing the recursive panic message.
    }

    hang();
}

pub fn hang() noreturn {
    while (true) {
        // "this loop has side effects, don't optimize the endless loop away please. thanks!"
        asm volatile ("" ::: .{ .memory = true });
    }
}

pub fn size_bits(comptime T: type) comptime_int {
    return switch (@typeInfo(T)) {
        .@"struct" => |info| if (info.layout == .@"packed") @bitSizeOf(T) else @sizeOf(T) * 8,
        .@"union" => |info| if (info.layout == .@"packed") @bitSizeOf(T) else @sizeOf(T) * 8,
        .int, .@"enum" => @bitSizeOf(T),
        else => @sizeOf(T) * 8,
    };
}

pub fn size_bytes(comptime T: type) comptime_int {
    return (size_bits(T) + 7) / 8;
}

pub fn size_bytes_exact(comptime T: type) comptime_int {
    return @divExact(size_bits(T), 8);
}

/// @sizeOf() and std.mem.asBytes() have some issues with
/// packed structs...
///
/// They round the backing integer size up to a multiple of
/// the native word size (usually 4 bytes) which often causes
/// it to add extra bytes on the end.
///
/// This function makes sure those are sliced off.
pub fn bytes(ptr: anytype) Bytes_Return_Type(@TypeOf(ptr)) {
    return std.mem.asBytes(ptr)[0..size_bytes_exact(@TypeOf(ptr.*))];
}

fn Bytes_Return_Type(comptime P: type) type {
    const pointer = @typeInfo(P).pointer;
    std.debug.assert(pointer.size == .one);
    const size = size_bytes_exact(pointer.child);
    return Copy_Ptr_Attrs(P, .one, [size]u8);
}

fn Copy_Ptr_Attrs(
    comptime source: type,
    comptime size: std.lang.Type.Pointer.Size,
    comptime child: type,
) type {
    const ptr = @typeInfo(source).pointer;
    var attrs: std.lang.Type.Pointer.Attributes = ptr.attrs;
    if (attrs.@"align" == null) {
        const want = @alignOf(ptr.child);
        if (@alignOf(child) != want) {
            attrs.@"align" = want;
        }
    }
    return @Pointer(size, attrs, child, null);
}

pub fn fn_callconv(@"fn": type) std.lang.CallingConvention {
    return @typeInfo(@"fn").@"fn".attrs.@"callconv";
}

pub fn fn_param_count(@"fn": type) comptime_int {
    return @typeInfo(@"fn").@"fn".param_types.len;
}

pub fn decl_names(comptime T: type) []const [:0]const u8 {
    return std.meta.declarations(T);
}

// This intentionally converts to strings and looks for equality there, so that you can check a
// Pad_ID against a tuple of enum literals, some of which might not be valid Pad_IDs.  That's
// useful when writing generic chip code, where some packages will be missing some Pad_IDs that
// other related chips do have.
pub fn is_pad_in_set(comptime pad: chip.Pad_ID, comptime set: anytype) bool {
    comptime {
        for (set) |p| {
            switch (@typeInfo(@TypeOf(p))) {
                .EnumLiteral => {
                    if (std.mem.eql(u8, @tagName(p), @tagName(pad))) {
                        return true;
                    }
                },
                .Pointer => {
                    if (std.mem.eql(u8, p, @tagName(pad))) {
                        return true;
                    }
                },
                else => @compileError("Expected enum or string literal!"),
            }
        }
        return false;
    }
}

pub fn error_set_contains_any(comptime Haystack: type, comptime Needle: type) bool {
    const haystack_set = @typeInfo(Haystack).error_set orelse &.{};
    const needle_set = @typeInfo(Needle).error_set orelse &.{};

    inline for (needle_set) |nerr| {
        inline for (haystack_set) |herr| {
            if (comptime std.mem.eql(u8, nerr.name, herr.name)) {
                return true;
            }
        }
    }
    return false;
}

pub fn error_set_contains_all(comptime Haystack: type, comptime Needle: type) bool {
    const haystack_set = @typeInfo(Haystack).error_set orelse &.{};
    const needle_set = @typeInfo(Needle).error_set orelse &.{};

    outer: inline for (needle_set) |nerr| {
        inline for (haystack_set) |herr| {
            if (comptime std.mem.eql(u8, nerr.name, herr.name)) {
                continue :outer;
            }
        }
        return false;
    }
    return true;
}

pub inline fn to_int(comptime T: type, value: anytype) T {
    return switch (@typeInfo(@TypeOf(value))) {
        .@"enum" => @backingInt(value),
        .pointer => @intFromPtr(value),
        else => @bitCast(value),
    };
}

pub inline fn from_int(comptime T: type, int_value: anytype) T {
    return switch (@typeInfo(T)) {
        .@"enum" => @fromBackingInt(@intCast(int_value)),
        .pointer => @ptrFromInt(int_value),
        else => @bitCast(int_value),
    };
}

pub fn configure_interrupt_enables(comptime cfg: anytype) void {
    const info = @typeInfo(@TypeOf(cfg));
    switch (info) {
        .Struct => |struct_info| {
            for (struct_info.fields) |field| {
                chip.interrupts.set_enabled(std.enums.nameCast(chip.interrupts.Interrupt, field.name), @field(config, field.name));
            }
        },
        else => {
            @compileError("Expected a struct literal containing interrupts to enable or disable!");
        },
    }
}

pub fn configure_interrupt_priorities(comptime cfg: anytype) void {
    const info = @typeInfo(@TypeOf(cfg));
    switch (info) {
        .Struct => |struct_info| {
            for (struct_info.fields) |field| {
                chip.interrupts.set_priority(std.enums.nameCast(chip.interrupts.Exception, field.name), @field(config, field.name));
            }
        },
        else => {
            @compileError("Expected a struct literal containing interrupts and priorities!");
        },
    }
}

pub fn get_ports(comptime pads: []const chip.Pad_ID) []const chip.gpio.Port_ID {
    comptime {
        var ports: [pads.len]chip.gpio.Port_ID = undefined;
        var n = 0;
        outer: for (pads) |pad| {
            const port = chip.gpio.get_port(pad);
            for (ports[0..n]) |p| {
                if (p == port) continue :outer;
            }
            ports[n] = port;
            n += 1;
        }
        const ports_copy: [n]chip.gpio.Port_ID = ports[0..n].*;
        return &ports_copy;
    }
}

pub fn get_pads_in_port(
    comptime pads: []const chip.Pad_ID,
    comptime port: chip.gpio.Port_ID,
    comptime min_offset: comptime_int,
    comptime max_offset: comptime_int,
) []const chip.Pad_ID {
    comptime {
        var pads_in_port: []const chip.Pad_ID = &.{};
        for (pads) |pad| {
            const pad_port = chip.gpio.get_port(pad);
            const pad_offset = chip.gpio.get_offset(pad);
            if (pad_port == port and pad_offset >= min_offset and pad_offset <= max_offset) {
                pads_in_port = pads_in_port ++ &[_]chip.Pad_ID{pad};
            }
        }
        const pads_copy: [pads_in_port.len]chip.Pad_ID = pads_in_port.*;
        return &pads_copy;
    }
}

pub inline fn read_input(comptime pad: chip.Pad_ID) u1 {
    const offset = comptime chip.gpio.get_offset(pad);
    return @truncate(chip.gpio.read_input_port(comptime chip.gpio.get_port(pad)) >> offset);
}

pub inline fn read_output(comptime pad: chip.Pad_ID) u1 {
    const offset = comptime chip.gpio.get_offset(pad);
    return @truncate(chip.gpio.read_output_port(comptime chip.gpio.get_port(pad)) >> offset);
}

pub inline fn write_output(comptime pad: chip.Pad_ID, state: u1) void {
    const port = comptime chip.gpio.get_port(pad);
    const mask = @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
    if (state == 0) {
        chip.gpio.clear_output_port_bits(port, mask);
    } else {
        chip.gpio.set_output_port_bits(port, mask);
    }
}

pub inline fn set_outputs(comptime pads: []const chip.Pad_ID) void {
    inline for (comptime chip.gpio.get_ports(pads)) |port| {
        var mask: chip.gpio.Port_Data_Type = 0;
        inline for (pads) |pad| {
            if (comptime chip.gpio.get_port(pad) == port) {
                mask |= @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
            }
        }
        chip.gpio.set_output_port_bits(port, mask);
    }
}
pub inline fn clear_outputs(comptime pads: []const chip.Pad_ID) void {
    inline for (comptime chip.gpio.get_ports(pads)) |port| {
        var mask: chip.gpio.Port_Data_Type = 0;
        inline for (pads) |pad| {
            if (comptime chip.gpio.get_port(pad) == port) {
                mask |= @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
            }
        }
        chip.gpio.clear_output_port_bits(port, mask);
    }
}
pub inline fn toggle_outputs(comptime pads: []const chip.Pad_ID) void {
    inline for (comptime chip.gpio.get_ports(pads)) |port| {
        var mask: chip.gpio.Port_Data_Type = 0;
        inline for (pads) |pad| {
            if (comptime chip.gpio.get_port(pad) == port) {
                mask |= @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
            }
        }
        chip.gpio.toggle_output_port_bits(port, mask);
    }
}

pub inline fn read_output_enable(comptime pad: chip.Pad_ID) u1 {
    const offset = comptime chip.gpio.get_offset(pad);
    return @truncate(chip.gpio.read_output_port_enables(comptime chip.gpio.get_port(pad)) >> offset);
}

pub inline fn write_output_enable(comptime pad: chip.Pad_ID, state: u1) void {
    const port = comptime chip.gpio.get_port(pad);
    const mask = @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
    if (state == 0) {
        chip.gpio.clear_output_port_enable_bits(port, mask);
    } else {
        chip.gpio.set_output_port_enable_bits(port, mask);
    }
}

pub inline fn set_output_enables(comptime pads: []const chip.Pad_ID) void {
    inline for (comptime chip.gpio.get_ports(pads)) |port| {
        var mask: chip.gpio.Port_Data_Type = 0;
        inline for (pads) |pad| {
            if (comptime chip.gpio.get_port(pad) == port) {
                mask |= @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
            }
        }
        chip.gpio.set_output_port_enable_bits(port, mask);
    }
}
pub inline fn clear_output_enables(comptime pads: []const chip.Pad_ID) void {
    inline for (comptime chip.gpio.get_ports(pads)) |port| {
        var mask: chip.gpio.Port_Data_Type = 0;
        inline for (pads) |pad| {
            if (comptime chip.gpio.get_port(pad) == port) {
                mask |= @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
            }
        }
        chip.gpio.clear_output_port_enable_bits(port, mask);
    }
}
pub inline fn toggle_output_enables(comptime pads: []const chip.Pad_ID) void {
    inline for (comptime chip.gpio.get_ports(pads)) |port| {
        var mask: chip.gpio.Port_Data_Type = 0;
        inline for (pads) |pad| {
            if (comptime chip.gpio.get_port(pad) == port) {
                mask |= @as(chip.gpio.Port_Data_Type, 1) << comptime chip.gpio.get_offset(pad);
            }
        }
        chip.gpio.toggle_output_port_enable_bits(port, mask);
    }
}

const chip = @import("chip");
const config = @import("config");
const root = @import("root");
const builtin = @import("builtin");
const std = @import("std");
