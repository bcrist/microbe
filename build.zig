pub const Core = @import("build/Core.zig");
pub const Chip = @import("build/Chip.zig");
pub const Section = @import("build/Section.zig");
pub const Memory_Region = @import("build/Memory_Region.zig");
pub const Frequency = @import("src/frequency.zig").Frequency;
pub const Stack_Trace_Mode = @import("src/microbe.zig").Stack_Trace_Mode;

pub const CDIF_Named_Path = struct {
    name: []const u8,
    path: std.Build.LazyPath,
};

pub const CDIF_Options = struct {
    return_addresses: ?bool = null, // by default, only when stack trace mode is .cdif
    function_names: bool = true,
    source_locations: enum {
        none,
        filename,
        path,
        filename_line_column,
        path_line_column,
    } = .path_line_column,
    named_paths: []const CDIF_Named_Path = &.{},
    filter_func_prefixes: []const []const u8 = &.{},
    filter_line_column_func_prefixes: []const []const u8 = &.{},
    filter_line_column_path_prefixes: []const []const u8 = &.{},
    region_size: u32 = 256,
    sp_reg_number: ?u16 = null, // by default, auto detect
    dump_eval: bool = false,
    dump_strings: bool = false,
    dump_stats: bool = false,
    install_stats: bool = false,
    install_cdif: bool = false,
};

pub fn add_cdif_args(b: *std.Build, run: *std.Build.Step.Run, artifact: *std.Build.Step.Compile, st_mode: Stack_Trace_Mode, base_named_paths: []const CDIF_Named_Path, options: CDIF_Options) std.Build.LazyPath {
    run.addArg("-i");
    run.addFileArg(artifact.getEmittedBin());

    run.addArg("-o");
    const result = run.addOutputFileArg("cdif");

    if (options.install_cdif) {
        const cdif_path = if (artifact.version) |version| b.fmt("{s}-{f}.cdif", .{ artifact.name, version }) else b.fmt("{s}.cdif", .{artifact.name});
        b.getInstallStep().dependOn(&b.addInstallBinFile(result, cdif_path).step);
    }

    run.addArg("--project-root");
    run.addDirectoryArg(b.path("."));

    run.addArg("--named-path");
    run.addArg("$lib");
    run.addDirectoryArg(.zig_lib);

    run.addArg("--named-path");
    run.addArg("$cache");
    run.addDirectoryArg(.cache_root);

    for (base_named_paths) |p| {
        run.addArg("--named-path");
        run.addArg(p.name);
        run.addDirectoryArg(p.path);
    }

    for (options.named_paths) |p| {
        run.addArg("--named-path");
        run.addArg(p.name);
        run.addDirectoryArg(p.path);
    }

    if (options.return_addresses orelse (st_mode == .cdif)) {
        run.addArg("-freturn-addresses");
    } else {
        run.addArg("-fno-return-addresses");
    }

    if (options.function_names) {
        run.addArg("-ffunction-names");
    } else {
        run.addArg("-fno-function-names");
    }

    run.addArg("--source-locations");
    run.addArg(@tagName(options.source_locations));

    for (options.filter_func_prefixes) |fp| {
        run.addArg("--filter-func-prefix");
        run.addArg(fp);
    }

    for (options.filter_line_column_func_prefixes) |fp| {
        run.addArg("--filter-line-column-func-prefix");
        run.addArg(fp);
    }

    for (options.filter_line_column_path_prefixes) |fp| {
        run.addArg("--filter-line-column-path-prefix");
        run.addArg(fp);
    }

    run.addArg("--region-size");
    run.addArg(b.fmt("{}", .{options.region_size}));

    if (options.sp_reg_number) |sp| {
        run.addArg("--sp-reg");
        run.addArg(b.fmt("{}", .{sp}));
    }

    if (options.dump_eval) {
        run.addArg("-fdump-eval-programs");
    }
    if (options.dump_strings) {
        run.addArg("-fdump-strings");
    }
    if (options.dump_stats) {
        run.addArg("-fstats");
    }
    if (options.install_stats) {
        run.addArg("--stats-file");
        const stats_file = run.addOutputFileArg("cdif_stats.txt");
        const stats_path = b.fmt("{s}.cdif_stats.txt", .{artifact.name});
        b.getInstallStep().dependOn(&b.addInstallFile(stats_file, stats_path).step);
    }

    return result;
}

pub fn add_chip_and_section_args(run: *std.Build.Step.Run, chip: Chip, sections: []const Section) void {
    run.addArgs(&.{
        "--chip",  chip.name,
        "-c",      chip.core.name,
        "--entry", chip.entry_point,
    });
    if (!chip.single_threaded) run.addArg("--multi-core");
    for (chip.extra_config) |extra| {
        run.addArg(if (extra.escape) "--extra-escaped" else "--extra");
        run.addArgs(&.{ extra.name, extra.value });
    }

    for (chip.memory_regions) |region| {
        var access_buf: [3]u8 = undefined;
        var access_writer = std.Io.Writer.fixed(&access_buf);
        var access_iter = region.access.iterator();
        while (access_iter.next()) |access| {
            access_writer.writeByte(switch (access) {
                .readable => 'r',
                .writable => 'w',
                .executable => 'x',
            }) catch unreachable;
        }

        run.addArgs(&.{
            "-m",
            region.name,
            run.step.owner.fmt("0x{X}", .{region.offset}),
            run.step.owner.fmt("0x{X}", .{region.length}),
            access_writer.buffered(),
        });
    }

    for (sections) |section| {
        if (section.contents.len == 1 and section.is_align4() and section.rom_address == null and section.ram_address == null and section.skip_init == false) {
            if (std.mem.eql(u8, section.contents[0], run.step.owner.fmt("*(.{s}*)", .{section.name}))) {
                if (section.rom_region) |rom_region| {
                    if (section.init_value == null) {
                        if (section.ram_region) |ram_region| {
                            run.addArgs(&.{ "--load", section.name, rom_region, ram_region });
                        } else {
                            run.addArgs(&.{ "--rom", section.name, rom_region });
                        }
                        continue;
                    }
                } else if (section.ram_region) |ram_region| {
                    if (section.init_value) |init_value| {
                        if (init_value == 0) {
                            run.addArgs(&.{ "--zram", section.name, ram_region });
                            continue;
                        }
                    } else {
                        run.addArgs(&.{ "--uram", section.name, ram_region });
                        continue;
                    }
                }
            } else if (std.mem.eql(u8, section.contents[0], run.step.owner.fmt("KEEP(*(.{s}*))", .{section.name}))) {
                if (section.ram_region == null and section.init_value == null) {
                    if (section.rom_region) |rom_region| {
                        run.addArgs(&.{ "--keep-rom", section.name, rom_region });
                        continue;
                    }
                }
            }
        }

        run.addArgs(&.{
            "--section",
            section.name,
            fmt_maybe_u32(run.step.owner, section.start_alignment_bytes),
            fmt_maybe_u32(run.step.owner, section.end_alignment_bytes),
            section.rom_region orelse "",
            fmt_maybe_u32(run.step.owner, section.rom_address),
            section.ram_region orelse "",
            fmt_maybe_u32(run.step.owner, section.ram_address),
            if (section.skip_init) "skip" else if (section.init_value) |init| run.step.owner.fmt("{}", .{init}) else "",
            run.step.owner.fmt("{}", .{section.contents.len}),
        });
        for (section.contents) |contents| {
            run.addArg(contents);
        }
    }
}

fn fmt_maybe_u32(b: *std.Build, maybe_num: ?u32) []const u8 {
    if (maybe_num) |num| {
        if (num <= 0x100) {
            return b.fmt("{}", .{num});
        } else {
            return b.fmt("0x{X}", .{num});
        }
    }
    return "";
}

pub fn build(b: *std.Build) void {
    // Note: The modules created here shouldn't actually be used; they're only here for
    // building the tools defined here and to help ZLS out when working in this repository.
    // Platform specific microbe repositories will create their own versions of these modules
    // for each embedded firmware step.
    const microbe_mod = b.createModule(.{ .root_source_file = b.path("src/microbe.zig") });
    const placeholder_chip_mod = b.createModule(.{ .root_source_file = b.path("template/chip.zig") });
    const placeholder_config_mod = b.createModule(.{ .root_source_file = b.path("template/config.zig") });
    const build_mod = b.createModule(.{ .root_source_file = b.path("build/build.zig") });
    microbe_mod.addImport("chip", placeholder_chip_mod);
    microbe_mod.addImport("config", placeholder_config_mod);
    placeholder_chip_mod.addImport("microbe", microbe_mod);
    placeholder_chip_mod.addImport("config", placeholder_config_mod);
    placeholder_config_mod.addImport("chip", placeholder_chip_mod);
    placeholder_config_mod.addImport("microbe", microbe_mod);

    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "build", .module = build_mod },
        .{ .name = "microbe", .module = microbe_mod },
    };

    b.installArtifact(b.addExecutable(.{
        .name = "bin_to_uf2",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/bin_to_uf2.zig"),
            .target = b.graph.host,
            .optimize = .safe,
            .imports = imports,
        }),
    }));

    b.installArtifact(b.addExecutable(.{
        .name = "generate_linkerscript",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/generate_linkerscript.zig"),
            .target = b.graph.host,
            .optimize = .safe,
            .imports = imports,
        }),
    }));

    b.installArtifact(b.addExecutable(.{
        .name = "generate_config",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/generate_config.zig"),
            .target = b.graph.host,
            .optimize = .safe,
            .imports = imports,
        }),
    }));

    b.installArtifact(b.addExecutable(.{
        .name = "generate_cdif",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/generate_cdif.zig"),
            .target = b.graph.host,
            .optimize = .debug,
            .imports = imports,
        }),
    }));
}

const std = @import("std");
