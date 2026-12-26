pub const chip_name = "Placeholder";
pub const core_name = "Placeholder";

pub const target = "Placeholder";

pub const version: std.SemanticVersion = .{
    .major = 0,
    .minor = 0,
    .patch = 0,
};

pub const runtime_resource_validation = true;
pub const breakpoint_on_panic = false;

pub const stack_trace_mode: microbe.Stack_Trace_Mode = .none;

pub const regions = struct {
    pub const flash = mem_slice(0x0, 0x100);
    pub const ram = mem_slice(0x100, 0x200);
};

pub fn init_ram() callconv(.c) void {
    @branchHint(.cold);
}

fn mem_slice(comptime begin: u32, comptime len: u32) []u8 {
    var slice: []u8 = undefined;
    slice.ptr = @ptrFromInt(begin);
    slice.len = len;
    return slice;
}

const chip = @import("chip");
const microbe = @import("microbe");
const std = @import("std");
