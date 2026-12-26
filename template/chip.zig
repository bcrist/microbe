pub fn init_exports() void {
    @compileError("TODO");
}

pub const validation = @import("chip/validation.zig");
pub const interrupts = @import("chip/interrupts.zig");
pub const Interrupt = interrupts.Interrupt;
pub const Exception = interrupts.Exception;
pub const clocks = @import("chip/clocks.zig");
pub const timing = @import("chip/timing.zig");
pub const gpio = @import("chip/gpio.zig");
pub const usb = @import("chip/usb.zig");

pub const base_name = "My Chip Name";
pub const core_name = "My Chip's Core Name";

pub const Pad_ID = enum {};

pub fn register_has_atomic(reg: *volatile u32, operation: microbe.Register_Atomic_Operation) bool {
    _ = reg;
    _ = operation;
    return false;
}

pub inline fn atomic_toggle_register_bits(comptime reg: *volatile u32, bits_to_toggle: u32) void {
    _ = reg;
    _ = bits_to_toggle;
    @compileError("unsupported");
}

pub inline fn atomic_set_register_bits(comptime reg: *volatile u32, bits_to_set: u32) void {
    _ = reg;
    _ = bits_to_set;
    @compileError("unsupported");
}

pub inline fn atomic_clear_register_bits(comptime reg: *volatile u32, bits_to_clear: u32) void {
    _ = reg;
    _ = bits_to_clear;
    @compileError("unsupported");
}

pub inline fn atomic_set_clear_register_bits(comptime reg: *volatile u32, bits_to_set: u32, bits_to_clear: u32) void {
    _ = reg;
    _ = bits_to_set;
    _ = bits_to_clear;
    @compileError("unsupported");
}

pub inline fn atomic_read_register_exclusive(comptime reg: *volatile u32) u32 {
    _ = reg;
    @compileError("unsupported");
}

pub inline fn atomic_read_register_exclusive_rt(reg: *volatile u32) u32 {
    _ = reg;
    @compileError("unsupported");
}

pub inline fn atomic_write_register_exclusive(comptime reg: *volatile u32, value: u32) void {
    _ = reg;
    _ = value;
    @compileError("unsupported");
}

pub inline fn atomic_write_register_exclusive_rt(reg: *volatile u32, value: u32) void {
    _ = reg;
    _ = value;
    @compileError("unsupported");
}

const microbe = @import("microbe");
