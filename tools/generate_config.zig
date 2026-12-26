const Options = struct {
    firmware_name: []const u8 = "",
    version: ?std.SemanticVersion = null,
    runtime_resource_validation: bool = false,
    breakpoint_on_panic: bool = false,
    include_cdif_header: bool = false,
    stack_trace_mode: microbe.Stack_Trace_Mode = .none,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    var output_path: []const u8 = "config.zig";
    var options: Options = .{};

    var chip: Chip = .{
        .name = "",
        .core = Core.cortex_m0,
        .memory_regions = &.{},
    };

    var sections: std.ArrayList(Section) = .empty;
    defer sections.deinit(init.gpa);

    var arg_iter = try init.minimal.args.iterateAllocator(arena);
    defer arg_iter.deinit();
    std.debug.assert(arg_iter.skip());
    while (arg_iter.next()) |arg| {
        if (std.mem.eql(u8, arg, "--output") or std.mem.eql(u8, arg, "-o")) {
            output_path = arg_iter.next() orelse return error.ExpectedOutputPath;
        } else if (std.mem.eql(u8, arg, "--runtime-resource-validation")) {
            options.runtime_resource_validation = true;
        } else if (std.mem.eql(u8, arg, "--breakpoint-on-panic")) {
            options.breakpoint_on_panic = true;
        } else if (std.mem.eql(u8, arg, "--name")) {
            options.firmware_name = arg_iter.next() orelse return error.ExpectedFirmwareNameString;
        } else if (std.mem.eql(u8, arg, "--version")) {
            const version_str = arg_iter.next() orelse return error.ExpectedVersionString;
            options.version = try std.SemanticVersion.parse(version_str);
        } else if (std.mem.eql(u8, arg, "--cdif")) {
            options.include_cdif_header = true;
        } else if (std.mem.eql(u8, arg, "--stack-tracing")) {
            const raw = arg_iter.next() orelse return error.ExpectedStackTraceMode;
            options.stack_trace_mode = std.meta.stringToEnum(microbe.Stack_Trace_Mode, raw) orelse return error.InvalidStackTraceMode;
        } else if (!(try args.try_chip_args(arena, &arg_iter, arg, &chip)) and !(try args.try_section(arena, init.gpa, &arg_iter, arg, &sections))) {
            log.err("Unrecognized argument: {s}", .{arg});
            return error.InvalidArgument;
        }
    }

    var out_file = try std.Io.Dir.cwd().createFile(init.io, output_path, .{});
    defer out_file.close(init.io);
    var buf: [16384]u8 = undefined;
    var writer = out_file.writer(init.io, &buf);
    try make(arena, chip, sections.items, options, &writer.interface);
    try writer.interface.flush();
}

fn make(arena: std.mem.Allocator, chip: Chip, sections: []const Section, options: Options, writer: *std.Io.Writer) !void {
    try writer.print(
        \\pub const chip_name = "{f}";
        \\pub const core_name = "{f}";
        \\
        \\pub const target = "{f}";
        \\
    , .{
        std.zig.fmtString(chip.name),
        std.zig.fmtString(chip.core.name),
        std.zig.fmtString(try std.Target.Query.zigTriple(chip.core.target, arena)),
    });

    if (options.firmware_name.len > 0) {
        try writer.print(
            \\
            \\pub const firmware_name = {q};
            \\
        , .{
            options.firmware_name,
        });
    }

    if (options.version) |version| {
        try writer.print(
            \\
            \\pub const version: std.SemanticVersion = .{{
            \\    .major = {d},
            \\    .minor = {d},
            \\    .patch = {d},
            \\
        , .{
            version.major,
            version.minor,
            version.patch,
        });
        if (version.pre) |pre| {
            try writer.print(
                \\    .pre = "{f}",
                \\
            , .{
                std.zig.fmtString(pre),
            });
        }
        if (version.build) |v_build| {
            try writer.print(
                \\    .build = "{f}",
                \\
            , .{
                std.zig.fmtString(v_build),
            });
        }
        try writer.writeAll("};\n");
    }
    try writer.print(
        \\
        \\pub const runtime_resource_validation = {};
        \\pub const breakpoint_on_panic = {};
        \\
        \\pub const stack_trace_mode: microbe.Stack_Trace_Mode = .{t};
        \\
        \\
    , .{
        options.runtime_resource_validation,
        options.breakpoint_on_panic,
        options.stack_trace_mode,
    });

    if (options.include_cdif_header) {
        try writer.writeAll(
            \\pub extern const cdif_header: microbe.cdif.Header;
            \\
            \\
        );
    }

    for (chip.extra_config) |option| {
        if (option.escape) {
            try writer.print("pub const {f} = \"{f}\";\n", .{ std.zig.fmtId(option.name), std.zig.fmtString(option.value) });
        } else {
            try writer.print("pub const {f} = {s};\n", .{ std.zig.fmtId(option.name), option.value });
        }
    }

    try writer.writeAll(
        \\
        \\comptime {
        \\    if (!std.mem.startsWith(u8, chip_name, chip.base_name)) {
        \\        @compileError("Chip module's name does not match root configuration!");
        \\    }
        \\
        \\    if (!std.mem.eql(u8, core_name, chip.core_name)) {
        \\        @compileError("Core module's name does not match root configuration!");
        \\    }
        \\}
        \\
        \\pub const regions = struct {
        \\
    );
    for (chip.memory_regions) |region| {
        try writer.print("    pub const {f} = mem_slice(0x{X}, 0x{X});\n", .{ std.zig.fmtId(region.name), region.offset, region.length });
    }
    try writer.writeAll(
        \\};
        \\
    );

    var final_sections = try arena.alloc(?usize, chip.memory_regions.len);
    @memset(final_sections, null);
    for (sections, 0..) |section, i| {
        if (section.ram_region orelse section.rom_region) |region_name| {
            for (chip.memory_regions, 0..) |region, r| {
                if (std.mem.eql(u8, region_name, region.name)) {
                    final_sections[r] = i;
                }
            }
        }
    }

    for (sections, 0..) |section, i| {
        var load = false;
        var start = false;
        var min = false;
        var end = false;
        for (final_sections) |section_index| {
            if (section_index == i) {
                min = true;
                end = true;
            }
        }
        if (section.ram_region) |_| {
            if (section.rom_region) |_| {
                load = true;
                start = true;
                end = true;
            } else if (section.init_value) |_| {
                start = true;
                end = true;
            }
        }
        if (load) try writer.print("extern const _{s}_load: anyopaque;\n", .{section.name});
        if (start) try writer.print("extern var _{s}_start: anyopaque;\n", .{section.name});
        if (min) try writer.print("extern const _{s}_min: anyopaque;\n", .{section.name});
        if (end) try writer.print("extern const _{s}_end: anyopaque;\n", .{section.name});
    }

    try writer.writeAll(
        \\
        \\pub fn init_ram() callconv(.c) void {
        \\    @branchHint(.cold);
        \\
    );

    for (sections) |section| {
        if (section.skip_init) continue;

        if (section.ram_region) |_| {
            if (section.rom_region) |_| {
                try writer.print(
                    \\    {{
                    \\        const load: [*]const u8 = @ptrCast(&_{s}_load);
                    \\        const start: [*]u8 = @ptrCast(&_{s}_start);
                    \\        const end: [*]const u8 = @ptrCast(&_{s}_end);
                    \\        const len = @intFromPtr(end) - @intFromPtr(start);
                    \\        @memcpy(start[0..len], load);
                    \\    }}
                    \\
                , .{ section.name, section.name, section.name });
            } else if (section.init_value) |v| {
                try writer.print(
                    \\    {{
                    \\        const start: [*]u8 = @ptrCast(&_{s}_start);
                    \\        const end: [*]const u8 = @ptrCast(&_{s}_end);
                    \\        const len = @intFromPtr(end) - @intFromPtr(start);
                    \\        @memset(start[0..len], {});
                    \\    }}
                    \\
                , .{ section.name, section.name, v });
            }
        }
    }

    try writer.writeAll(
        \\}
        \\
        \\
    );

    try writer.writeAll(
        \\fn mem_slice(comptime begin: u32, comptime len: u32) []u8 {
        \\    var slice: []u8 = undefined;
        \\    slice.ptr = @ptrFromInt(begin);
        \\    slice.len = len;
        \\    return slice;
        \\}
        \\
        \\const chip = @import("chip");
        \\const microbe = @import("microbe");
        \\const std = @import("std");
        \\
    );
}

const log = std.log.scoped(.generate_microbe_config);

const args = @import("args.zig");
const Chip = build.Chip;
const Core = build.Core;
const Memory_Region = build.Memory_Region;
const Section = build.Section;
const build = @import("build");
const microbe = @import("microbe");
const std = @import("std");
