name: []const u8,
core: Core,
memory_regions: []const Memory_Region,
single_threaded: bool = true,
entry_point: []const u8 = "_start",
extra_config: []const Extra_Option = &.{},

pub const Extra_Option = struct {
    name: []const u8,
    value: []const u8,
    escape: bool = false,
};

const Core = @import("Core.zig");
const Memory_Region = @import("Memory_Region.zig");
