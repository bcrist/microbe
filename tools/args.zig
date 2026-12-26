pub fn try_chip_args(arena: std.mem.Allocator, arg_iter: *std.process.Args.Iterator, arg: []const u8, chip: *Chip) !bool {
    if (std.mem.eql(u8, arg, "--chip")) {
        chip.name = arg_iter.next() orelse return error.ExpectedChipName;
    } else if (std.mem.eql(u8, arg, "--core") or std.mem.eql(u8, arg, "-c")) {
        const core_name = arg_iter.next() orelse return error.ExpectedCoreName;
        var found_core = false;
        inline for (comptime struct_decl_names(Core)) |decl_name| {
            if (std.mem.eql(u8, core_name, decl_name) or std.mem.eql(u8, core_name, @field(Core, decl_name).name)) {
                chip.core = @field(Core, decl_name);
                found_core = true;
            }
        }
        if (!found_core) {
            return error.InvalidCoreName;
        }
    } else if (std.mem.eql(u8, arg, "--region") or std.mem.eql(u8, arg, "-m")) {
        var region: Memory_Region = .{
            .offset = 0,
            .length = 0,
            .name = "",
            .access = .empty,
        };

        const name_str = arg_iter.next() orelse return error.ExpectedMemoryRegionName;
        const offset_str = arg_iter.next() orelse return error.ExpectedMemoryRegionOffset;
        const length_str = arg_iter.next() orelse return error.ExpectedMemoryRegionLength;
        const access_str = arg_iter.next() orelse return error.ExpectedMemoryRegionAccessFlags;

        region.offset = std.fmt.parseInt(usize, offset_str, 0) catch return error.InvalidMemoryRegionOffset;
        region.length = std.fmt.parseInt(usize, length_str, 0) catch return error.InvalidMemoryRegionLength;
        region.name = name_str;

        for (access_str) |flag| region.access.insert(switch (flag) {
            'r' => .readable,
            'w' => .writable,
            'x' => .executable,
            else => return error.InvalidMemoryRegionAccessFlags,
        });

        const new_regions = try arena.alloc(Memory_Region, chip.memory_regions.len + 1);
        @memcpy(new_regions.ptr, chip.memory_regions);
        new_regions[new_regions.len - 1] = region;
        chip.memory_regions = new_regions;
    } else if (std.mem.eql(u8, arg, "--entry")) {
        chip.entry_point = arg_iter.next() orelse return error.ExpectedEntryPointName;
    } else if (std.mem.eql(u8, arg, "--multi-core")) {
        chip.single_threaded = false;
    } else if (std.mem.eql(u8, arg, "--extra")) {
        const new_extra = try arena.alloc(Chip.Extra_Option, chip.extra_config.len + 1);
        @memcpy(new_extra.ptr, chip.extra_config);
        new_extra[new_extra.len - 1] = .{
            .name = arg_iter.next() orelse return error.ExpectedConfigName,
            .value = arg_iter.next() orelse return error.ExpectedConfigValue,
            .escape = false,
        };
        chip.extra_config = new_extra;
    } else if (std.mem.eql(u8, arg, "--extra-escaped")) {
        const new_extra = try arena.alloc(Chip.Extra_Option, chip.extra_config.len + 1);
        @memcpy(new_extra.ptr, chip.extra_config);
        new_extra[new_extra.len - 1] = .{
            .name = arg_iter.next() orelse return error.ExpectedConfigName,
            .value = arg_iter.next() orelse return error.ExpectedConfigValue,
            .escape = true,
        };
        chip.extra_config = new_extra;
    } else return false;
    return true;
}

pub fn try_section(arena: std.mem.Allocator, gpa: std.mem.Allocator, arg_iter: *std.process.Args.Iterator, arg: []const u8, sections: *std.ArrayList(Section)) !bool {
    if (std.mem.eql(u8, arg, "--keep-rom")) {
        const name_str = arg_iter.next() orelse return error.ExpectedSectionName;
        const region_str = arg_iter.next() orelse return error.RomRegionName;
        const contents = try arena.alloc([]const u8, 1);
        contents[0] = try arena.print("KEEP(*(.{s}*))", .{name_str});
        try sections.append(gpa, .{
            .name = name_str,
            .contents = contents,
            .rom_region = region_str,
        });
    } else if (std.mem.eql(u8, arg, "--rom")) {
        const name_str = arg_iter.next() orelse return error.ExpectedSectionName;
        const region_str = arg_iter.next() orelse return error.RomRegionName;
        const contents = try arena.alloc([]const u8, 1);
        contents[0] = try arena.print("*(.{s}*)", .{name_str});
        try sections.append(gpa, .{
            .name = name_str,
            .contents = contents,
            .rom_region = region_str,
        });
    } else if (std.mem.eql(u8, arg, "--uram")) {
        const name_str = arg_iter.next() orelse return error.ExpectedSectionName;
        const ram_region_str = arg_iter.next() orelse return error.RamRegionName;
        const contents = try arena.alloc([]const u8, 1);
        contents[0] = try arena.print("*(.{s}*)", .{name_str});
        try sections.append(gpa, .{
            .name = name_str,
            .contents = contents,
            .ram_region = ram_region_str,
        });
    } else if (std.mem.eql(u8, arg, "--zram")) {
        const name_str = arg_iter.next() orelse return error.ExpectedSectionName;
        const ram_region_str = arg_iter.next() orelse return error.RamRegionName;
        const contents = try arena.alloc([]const u8, 1);
        contents[0] = try arena.print("*(.{s}*)", .{name_str});
        try sections.append(gpa, .{
            .name = name_str,
            .contents = contents,
            .ram_region = ram_region_str,
            .init_value = 0,
        });
    } else if (std.mem.eql(u8, arg, "--load")) {
        const name_str = arg_iter.next() orelse return error.ExpectedSectionName;
        const rom_region_str = arg_iter.next() orelse return error.RomRegionName;
        const ram_region_str = arg_iter.next() orelse return error.RamRegionName;
        const contents = try arena.alloc([]const u8, 1);
        contents[0] = try arena.print("*(.{s}*)", .{name_str});
        try sections.append(gpa, .{
            .name = name_str,
            .contents = contents,
            .rom_region = rom_region_str,
            .ram_region = ram_region_str,
        });
    } else if (std.mem.eql(u8, arg, "--section")) {
        const name_str = arg_iter.next() orelse return error.ExpectedSectionName;
        const start_alignment_bytes = arg_iter.next() orelse return error.ExpectedStartAlignment;
        const end_alignment_bytes = arg_iter.next() orelse return error.ExpectedEndAlignment;
        const rom_region_str = arg_iter.next() orelse return error.ExpectedRomRegionName;
        const rom_addr_str = arg_iter.next() orelse return error.ExpectedRomAddress;
        const ram_region_str = arg_iter.next() orelse return error.ExpectedRamRegionName;
        const ram_addr_str = arg_iter.next() orelse return error.ExpectedRamAddress;
        const init_str = arg_iter.next() orelse return error.ExpectedSectionInitValue;
        const contents_length_str = arg_iter.next() orelse return error.ExpectedContentsLength;

        const contents_length = std.fmt.parseInt(usize, contents_length_str, 0) catch return error.InvalidContentsLength;
        const contents: [][]const u8 = try arena.alloc([]const u8, contents_length);
        for (0..contents_length) |i| {
            contents[i] = arg_iter.next() orelse return error.ExpectedSectionContents;
        }

        var section: Section = .{
            .name = name_str,
            .contents = contents,
            .start_alignment_bytes = null,
            .end_alignment_bytes = null,
        };

        if (start_alignment_bytes.len > 0) section.start_alignment_bytes = std.fmt.parseInt(u32, start_alignment_bytes, 0) catch return error.InvalidSectionStartAlignmentBytes;
        if (end_alignment_bytes.len > 0) section.end_alignment_bytes = std.fmt.parseInt(u32, end_alignment_bytes, 0) catch return error.InvalidSectionEndAlignmentBytes;
        if (rom_region_str.len > 0) section.rom_region = rom_region_str;
        if (ram_region_str.len > 0) section.ram_region = ram_region_str;
        if (rom_addr_str.len > 0) section.rom_address = std.fmt.parseInt(u32, rom_addr_str, 0) catch return error.InvalidSectionRomAddress;
        if (ram_addr_str.len > 0) section.ram_address = std.fmt.parseInt(u32, ram_addr_str, 0) catch return error.InvalidSectionRamAddress;

        if (std.ascii.eqlIgnoreCase(init_str, "skip")) {
            section.skip_init = true;
        } else if (init_str.len > 0) {
            section.init_value = std.fmt.parseInt(u8, init_str, 0) catch return error.InvalidSectionInitValue;
        }

        try sections.append(gpa, section);
    } else return false;
    return true;
}

fn struct_decl_names(comptime T: type) []const [:0]const u8 {
    return @typeInfo(T).@"struct".decl_names;
}

const Chip = build.Chip;
const Core = build.Core;
const Memory_Region = build.Memory_Region;
const Section = build.Section;
const build = @import("build");
const std = @import("std");
