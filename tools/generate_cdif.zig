pub fn main(init: std.process.Init) !void {
    var arg_iter = try init.minimal.args.iterateAllocator(init.arena.allocator());
    _ = arg_iter.skip();

    var project_root_path: []const u8 = "";
    var elf_file_path: []const u8 = "";
    var cdif_file_path: []const u8 = "";
    var stats_file_path: []const u8 = "";

    var named_paths: std.array_hash_map.String([]const u8) = .empty;
    defer named_paths.deinit(init.gpa);

    var filter_prefixes: std.ArrayList([]const u8) = .empty;
    defer filter_prefixes.deinit(init.gpa);

    var filter_line_column_prefixes: std.ArrayList([]const u8) = .empty;
    defer filter_line_column_prefixes.deinit(init.gpa);

    var filter_line_column_path_prefixes: std.ArrayList([]const u8) = .empty;
    defer filter_line_column_path_prefixes.deinit(init.gpa);

    var dump_eval = false;
    var dump_strings = false;
    var dump_stats = false;

    var region_size: u32 = 256;
    var strip_function_names = false;
    var include_return_address_locations = true;
    var source_locations: enum {
        none,
        filename,
        path,
        filename_line_column,
        path_line_column,
    } = .path_line_column;
    var sp_reg_number: ?u16 = null;

    while (arg_iter.next()) |arg| {
        if (arg.len == 0) continue;
        if (std.mem.eql(u8, arg, "--named-path")) {
            const name = arg_iter.next() orelse {
                log.err("After --named-path, missing path!", .{});
                std.process.exit(1);
            };
            const path = arg_iter.next() orelse {
                log.err("After --zig-lib-path, missing path!", .{});
                std.process.exit(1);
            };
            try named_paths.put(init.gpa, name, path);
        } else if (std.mem.eql(u8, arg, "--project-root")) {
            project_root_path = arg_iter.next() orelse {
                log.err("After --project-root, missing path!", .{});
                std.process.exit(1);
            };
        } else if (std.mem.eql(u8, arg, "--filter-func-prefix")) {
            const path = arg_iter.next() orelse {
                log.err("After --filter-func-prefix, missing symbol prefix string to filter out!", .{});
                std.process.exit(1);
            };
            try filter_prefixes.append(init.gpa, path);
        } else if (std.mem.eql(u8, arg, "--filter-line-column-func-prefix")) {
            const path = arg_iter.next() orelse {
                log.err("After --filter-line-column-func-prefix, missing symbol prefix string to filter out!", .{});
                std.process.exit(1);
            };
            try filter_line_column_prefixes.append(init.gpa, path);
        } else if (std.mem.eql(u8, arg, "--filter-line-column-path-prefix")) {
            const path = arg_iter.next() orelse {
                log.err("After --filter-line-column-path-prefix, missing symbol prefix string to filter out!", .{});
                std.process.exit(1);
            };
            try filter_line_column_path_prefixes.append(init.gpa, path);
        } else if (std.mem.eql(u8, arg, "-i")) {
            if (elf_file_path.len > 0) {
                log.err("Multiple input files specified!", .{});
                std.process.exit(1);
            }
            elf_file_path = arg_iter.next() orelse {
                log.err("After -i, missing ELF input file path!", .{});
                std.process.exit(1);
            };
        } else if (std.mem.eql(u8, arg, "-o")) {
            if (cdif_file_path.len > 0) {
                log.err("Multiple output files specified!", .{});
                std.process.exit(1);
            }
            cdif_file_path = arg_iter.next() orelse {
                log.err("After -o, missing CDIF output file path!", .{});
                std.process.exit(1);
            };
        } else if (std.mem.eql(u8, arg, "--stats-file")) {
            if (stats_file_path.len > 0) {
                log.err("Multiple stats files specified!", .{});
                std.process.exit(1);
            }
            stats_file_path = arg_iter.next() orelse {
                log.err("After --stats-file, missing output file path!", .{});
                std.process.exit(1);
            };
        } else if (std.mem.eql(u8, arg, "--region-size")) {
            const raw = arg_iter.next() orelse {
                log.err("After --region-size, missing integer value!", .{});
                std.process.exit(1);
            };
            region_size = try std.fmt.parseInt(u32, raw, 0);
        } else if (std.mem.eql(u8, arg, "--source-locations")) {
            const raw = arg_iter.next() orelse {
                log.err("After --source-locations, missing 'none', 'filename', 'path', 'filename_line_column', or 'path_line_column'!", .{});
                std.process.exit(1);
            };
            source_locations = std.meta.stringToEnum(@TypeOf(source_locations), raw) orelse {
                log.err("After --source-locations, missing 'none', 'filename', 'path', 'filename_line_column', or 'path_line_column'!", .{});
                std.process.exit(1);
            };
        } else if (std.mem.eql(u8, arg, "--sp-reg")) {
            const raw = arg_iter.next() orelse {
                log.err("After --sp-reg, missing integer value!", .{});
                std.process.exit(1);
            };
            sp_reg_number = try std.fmt.parseInt(u16, raw, 0);
        } else if (std.mem.eql(u8, arg, "-ffunction-names")) {
            strip_function_names = false;
        } else if (std.mem.eql(u8, arg, "-fno-function-names")) {
            strip_function_names = true;
        } else if (std.mem.eql(u8, arg, "-freturn-addresses")) {
            include_return_address_locations = true;
        } else if (std.mem.eql(u8, arg, "-fno-return-addresses")) {
            include_return_address_locations = false;
        } else if (std.mem.eql(u8, arg, "-fdump-eval-programs")) {
            dump_eval = true;
        } else if (std.mem.eql(u8, arg, "-fno-dump-eval-programs")) {
            dump_eval = false;
        } else if (std.mem.eql(u8, arg, "-fdump-strings")) {
            dump_strings = true;
        } else if (std.mem.eql(u8, arg, "-fno-dump-strings")) {
            dump_strings = false;
        } else if (std.mem.eql(u8, arg, "-fstats")) {
            dump_stats = true;
        } else if (std.mem.eql(u8, arg, "-fno-stats")) {
            dump_stats = false;
        } else {
            log.err("Unrecognized command line argument: {q}", .{arg});
            std.process.exit(1);
        }
    }

    if (elf_file_path.len == 0) {
        log.err("No input ELF file specified!", .{});
        std.process.exit(1);
    } else if (cdif_file_path.len == 0) {
        log.err("No output CDIF file specified!", .{});
        std.process.exit(1);
    }

    const cwd_path: []const u8 = try std.process.currentPathAlloc(init.io, init.arena.allocator());

    const elf_file_bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, elf_file_path, init.arena.allocator(), .unlimited);
    var elf: Elf_File = try .load(init.gpa, elf_file_bytes);
    defer elf.deinit(init.gpa);

    if (include_return_address_locations and sp_reg_number == null) {
        const arch = elf.arch orelse {
            log.err("SP register cannot be autodetected; use `--sp-reg <number>` or disable return address unwinding!", .{});
            std.process.exit(2);
        };
        sp_reg_number = std.debug.Dwarf.spRegNum(arch);
    }

    const dwarf = &(elf.dwarf orelse {
        log.err("Elf file is missing DWARF debug information", .{});
        std.process.exit(2);
    });

    try dwarf.open(init.gpa, elf.endian);

    var maybe_unwind: ?std.debug.Dwarf.Unwind = null;
    if (include_return_address_locations) {
        if (elf.debug_frame) |unwind_section| {
            maybe_unwind = .initSection(.debug_frame, unwind_section.vaddr, unwind_section.bytes);
            try maybe_unwind.?.prepare(init.gpa, @sizeOf(u32), elf.endian, true, false);
        }
    }
    defer if (maybe_unwind) |*unwind| unwind.deinit(init.gpa);

    var func_iter: Func.Iterator = .{
        .dwarf = dwarf,
        .filter_prefixes = filter_prefixes.items,
    };

    var regions: std.ArrayList(Region_Info) = .empty;
    defer regions.deinit(init.gpa);

    var path_remap: std.StringHashMapUnmanaged([]const u8) = .empty;
    defer path_remap.deinit(init.gpa);

    var strings: std.StringArrayHashMapUnmanaged(void) = .empty;
    defer strings.deinit(init.gpa);
    try strings.put(init.gpa, "", {});

    var work: std.ArrayList(Address_Info) = .empty;
    defer work.deinit(init.gpa);

    var temp_arena: std.heap.ArenaAllocator = .init(init.gpa);
    defer temp_arena.deinit();

    var frame_vm: std.debug.Dwarf.Unwind.VirtualMachine = .{};
    defer frame_vm.deinit(init.gpa);

    var eval_builder: std.Io.Writer.Allocating = .init(init.gpa);
    defer eval_builder.deinit();

    var start_addr: u64 = 0;
    while (true) {
        var min_addr: u64 = std.math.maxInt(u64);

        func_iter.reset();
        while (func_iter.next()) |func| {
            if (func.start + func.len <= start_addr) continue;
            min_addr = @min(min_addr, func.start);
        }

        if (min_addr == std.math.maxInt(u64)) break;

        const end_addr = min_addr + region_size;
        var max_addr = min_addr;
        defer start_addr = max_addr + 1;

        func_iter.reset();
        while (func_iter.next()) |func| {
            if (func.start >= min_addr and func.start < end_addr) {
                max_addr = @max(max_addr, func.start + func.len - 1);
            }
        }

        const n_addrs = max_addr - min_addr + 1;
        work.clearRetainingCapacity();
        try work.ensureUnusedCapacity(init.gpa, n_addrs);
        work.items.len = n_addrs;
        @memset(work.items, .init);

        func_iter.reset();
        while (func_iter.next()) |func| {
            if (func.start >= min_addr and func.start < end_addr) {
                if (strip_function_names) {
                    for (work.items[func.start - min_addr ..][0..func.len]) |*w| {
                        w.func_name = 1; // will be overwritten back to 0 later
                    }
                } else {
                    const func_gop = try strings.getOrPut(init.gpa, func.name);
                    if (!func_gop.found_existing) func_gop.key_ptr.* = func.name;

                    for (work.items[func.start - min_addr ..][0..func.len]) |*w| {
                        w.func_name = @intCast(func_gop.index);
                    }
                }
            }
        }

        if (source_locations != .none) {
            for (min_addr.., work.items) |addr, *w| {
                if (w.func_name == 0) continue;
                const func_name = strings.keys()[w.func_name];
                const cu = dwarf.findCompileUnit(elf.endian, addr) catch continue;
                _ = temp_arena.reset(.retain_capacity);
                const source_loc = dwarf.getLineNumberInfo(init.gpa, temp_arena.allocator(), elf.endian, cu, addr) catch continue;

                var populate_line_column = switch (source_locations) {
                    .none, .filename, .path => false,
                    .filename_line_column, .path_line_column => for (filter_line_column_prefixes.items) |fp| {
                        if (std.mem.startsWith(u8, func_name, fp)) break false;
                    } else true,
                };

                if (source_loc.file_name.len > 0) {
                    const final_name = switch (source_locations) {
                        .none, .path, .path_line_column => if (std.Io.Dir.path.dirname(source_loc.file_name)) |dir_path| final: {
                            const remapped_dir_path = path_remap.get(dir_path) orelse remapped: {
                                const original = try init.arena.allocator().dupe(u8, dir_path);
                                var remapped = original;

                                for (named_paths.keys(), named_paths.values()) |name, path| {
                                    remapped = try std.Io.Dir.path.relativeAlloc(temp_arena.allocator(), cwd_path, null, path, original);
                                    var iter = std.Io.Dir.path.componentIterator(remapped);
                                    while (iter.next()) |component| {
                                        if (std.mem.eql(u8, component.name, "..")) break;
                                    } else {
                                        remapped = try std.Io.Dir.path.join(temp_arena.allocator(), &.{ name, remapped });
                                        break;
                                    }
                                } else if (project_root_path.len > 0) {
                                    remapped = try std.Io.Dir.path.relativeAlloc(temp_arena.allocator(), cwd_path, null, project_root_path, original);
                                }

                                remapped = try init.arena.allocator().dupe(u8, remapped);
                                for (0.., remapped) |i, ch| {
                                    if (ch == '\\') remapped[i] = '/';
                                }

                                try path_remap.put(init.gpa, original, remapped);
                                break :remapped remapped;
                            };
                            break :final try std.mem.join(temp_arena.allocator(), "/", &.{ remapped_dir_path, std.Io.Dir.path.basename(source_loc.file_name) });
                        } else source_loc.file_name,
                        .filename, .filename_line_column => source_loc.file_name[if (std.mem.findLastAny(u8, source_loc.file_name, "/\\")) |i| i + 1 else 0..],
                    };

                    if (populate_line_column) {
                        for (filter_line_column_path_prefixes.items) |fp| {
                            if (std.mem.startsWith(u8, final_name, fp)) {
                                populate_line_column = false;
                                break;
                            }
                        }
                    }

                    const file_gop = try strings.getOrPut(init.gpa, final_name);
                    if (!file_gop.found_existing) {
                        file_gop.key_ptr.* = try init.arena.allocator().dupe(u8, final_name);
                    }
                    w.file_name = @intCast(file_gop.index);
                }

                if (populate_line_column) {
                    w.line = @intCast(source_loc.line);
                    w.column = @intCast(source_loc.column);
                }
            }
        }

        if (maybe_unwind) |unwind| {
            var addr = min_addr;
            while (addr <= max_addr) {
                const fde_offset = unwind.lookupPc(addr, @sizeOf(u32), elf.endian) catch |err| {
                    log.warn("Failed to lookup FDE offset for address {X:0>8}: {t}", .{ addr, err });
                    addr += 1;
                    continue;
                } orelse {
                    addr += 1;
                    continue;
                };
                const cie, const fde = unwind.getFde(fde_offset, elf.endian) catch |err| {
                    log.warn("Failed to lookup CIE/FDE for address {X:0>8}: {t}", .{ addr, err });
                    addr += 1;
                    continue;
                };

                // `lookupPc` can return false positives, so check if the FDE *actually* includes addr
                if (addr < fde.pc_begin or addr >= fde.pc_begin + fde.pc_range) {
                    addr += 1;
                    continue;
                }

                frame_vm.reset();
                var processor: Unwind_Processor = .{
                    .base_addr = min_addr,
                    .work = work.items,
                    .vm = &frame_vm,
                    .cie = cie,
                    .fde = &fde,
                    .endian = elf.endian,
                    .sp_reg_num = sp_reg_number.?,
                };

                processor.process(init.gpa, cie.initial_instructions) catch |err| {
                    log.warn("Failed to process CIE CFIs for address {X:0>8}: {t}", .{ addr, err });
                    addr = @intCast(fde.pc_begin + fde.pc_range);
                    continue;
                };
                processor.process(init.gpa, fde.instructions) catch |err| {
                    log.warn("Failed to process FDE CFIs for address {X:0>8}: {t}", .{ addr, err });
                    addr = @intCast(fde.pc_begin + fde.pc_range);
                    continue;
                };

                processor.apply_current_row(fde.pc_range) catch |err| {
                    log.warn("Failed to apply final return address locations for address {X:0>8}: {t}", .{ addr, err });
                    addr = @intCast(fde.pc_begin + fde.pc_range);
                    continue;
                };

                addr = @intCast(fde.pc_begin + fde.pc_range);
            }
        }

        if (strip_function_names) {
            for (work.items) |*w| {
                w.func_name = 0;
            }
        }

        eval_builder.clearRetainingCapacity();
        var addr: u32 = @intCast(min_addr);
        var current: Address_Info = .init;
        var prev: Address_Info = .init;
        for (min_addr.., work.items) |waddr, *w| {
            try maybe_write_info(&eval_builder.writer, &addr, &current, &prev, @intCast(waddr), w);
        }
        try write_end(&eval_builder.writer);
        const data = try init.arena.allocator().dupe(u8, eval_builder.written());

        try regions.append(init.gpa, .{
            .header = .{
                .first_addr = @intCast(min_addr),
                .last_addr = @intCast(max_addr),
                .eval_offset = 0,
                .eval_len = 0,
            },
            .data = data,
        });
    }

    var sb: Strings_Builder = .init(init.gpa);
    defer sb.deinit();

    for (strings.keys()) |str| {
        try sb.intern(str);
    }

    const string_table = try sb.build(init.arena.allocator(), dump_strings);

    var out_file = try std.Io.Dir.cwd().createFile(init.io, cdif_file_path, .{});
    defer out_file.close(init.io);

    var out_buf: [8192]u8 = undefined;
    var out_writer = out_file.writer(init.io, &out_buf);

    try out_writer.interface.writeAll(string_table.data);

    var final_region_writer: std.Io.Writer.Allocating = .init(init.gpa);
    defer final_region_writer.deinit();

    var stats: Region_Stats = .{};
    var eval_offset: u32 = 0;
    for (regions.items) |*region| {
        region.header.eval_offset = eval_offset;
        final_region_writer.clearRetainingCapacity();

        var reader = std.Io.Reader.fixed(region.data);
        while (reader.bufferedLen() > 0) {
            const insn_raw = try reader.takeByte();
            const insn: cdif.Eval_Instruction = @fromBackingInt(insn_raw);
            switch (insn) {
                inline .func_u16, .func_u32 => |i| {
                    const str_index: u32 = try reader.takeInt(switch (i) {
                        .func_u16 => u16,
                        .func_u32 => u32,
                        else => unreachable,
                    }, .little);
                    const str: []const u8 = strings.keys()[str_index];
                    const new_index = string_table.lookup.get(str).?;
                    try write_func(&final_region_writer.writer, new_index);
                    stats.func_name_insn_bytes += i.len();
                },
                inline .file_func_u16_u16,
                .file_func_u16_u32,
                .file_func_u32_u16,
                .file_func_u32_u32,
                => |i| {
                    const file_index: u32 = try reader.takeInt(switch (i) {
                        .file_func_u16_u16 => u16,
                        .file_func_u16_u32 => u16,
                        .file_func_u32_u16 => u32,
                        .file_func_u32_u32 => u32,
                        else => unreachable,
                    }, .little);
                    const func_index: u32 = try reader.takeInt(switch (i) {
                        .file_func_u16_u16 => u16,
                        .file_func_u16_u32 => u32,
                        .file_func_u32_u16 => u16,
                        .file_func_u32_u32 => u32,
                        else => unreachable,
                    }, .little);
                    const file_str: []const u8 = strings.keys()[file_index];
                    const new_file_index = string_table.lookup.get(file_str).?;
                    const func_str: []const u8 = strings.keys()[func_index];
                    const new_func_index = string_table.lookup.get(func_str).?;
                    try write_file_func(&final_region_writer.writer, new_file_index, new_func_index);
                    stats.file_name_insn_bytes += i.len();
                },

                else => {
                    const len = insn.len();
                    try final_region_writer.writer.writeByte(insn_raw);
                    try final_region_writer.writer.writeAll(try reader.take(len - 1));
                    switch (insn.function()) {
                        .func_name => stats.func_name_insn_bytes += len,
                        .file_name => stats.file_name_insn_bytes += len,
                        .line_col => stats.line_col_insn_bytes += len,
                        .ra => stats.ra_insn_bytes += len,
                        .pc => {},
                    }
                },
            }
        }

        const bytes: u32 = @intCast(final_region_writer.written().len);
        region.header.eval_len = bytes;
        stats.total_region_bytes += bytes;
        stats.min_region_bytes = @min(stats.min_region_bytes, bytes);
        stats.max_region_bytes = @min(stats.max_region_bytes, bytes);
        eval_offset += bytes;
        try out_writer.interface.writeAll(final_region_writer.written());

        if (dump_eval) try dump_disassembly(region.header, final_region_writer.written(), string_table.data);
    }

    const start_of_strings: usize = 0;
    const start_of_eval = string_table.data.len;
    const start_of_region_headers = std.mem.alignForward(usize, start_of_eval + eval_offset, 4);
    try out_writer.interface.splatByteAll(0, start_of_region_headers - start_of_eval - eval_offset);

    for (regions.items) |*region| {
        try out_writer.interface.writeStruct(region.header, elf.endian);
    }

    // write cdif header as last 16 bytes of file:
    try out_writer.interface.writeInt(u32, @intCast(start_of_strings), elf.endian);
    try out_writer.interface.writeInt(u32, @intCast(start_of_eval), elf.endian);
    try out_writer.interface.writeInt(u32, @intCast(start_of_region_headers), elf.endian);
    try out_writer.interface.writeInt(u32, @intCast(regions.items.len), elf.endian);
    try out_writer.flush();

    if (dump_stats) {
        std.debug.print(
            \\
            \\CDIF Stats
            \\    Total bytes: {}
            \\    String table bytes: {}
            \\    Unique strings: {}
            \\    Eval program bytes: {}
            \\    Function name insn bytes: {}
            \\    Filename insn Bytes: {}
            \\    Line/column insn bytes: {}
            \\    Unwind bytes: {}
            \\    Region header bytes: {} ({} regions)
            \\
        , .{
            start_of_region_headers + regions.items.len * @sizeOf(cdif.Region) + @sizeOf(cdif.Header),
            string_table.data.len,
            string_table.lookup.size,
            stats.total_region_bytes,
            stats.func_name_insn_bytes,
            stats.file_name_insn_bytes,
            stats.line_col_insn_bytes,
            stats.ra_insn_bytes,
            regions.items.len * @sizeOf(cdif.Region),
            regions.items.len,
        });
    }

    if (stats_file_path.len > 0) {
        var stats_file = try std.Io.Dir.cwd().createFile(init.io, stats_file_path, .{});
        defer stats_file.close(init.io);

        var stats_writer = stats_file.writer(init.io, &out_buf);

        try stats_writer.interface.print(
            \\
            \\CDIF Stats
            \\    Total bytes: {}
            \\    String table bytes: {}
            \\    Unique strings: {}
            \\    Eval program bytes: {}
            \\    Function name insn bytes: {}
            \\    Filename insn Bytes: {}
            \\    Line/column insn bytes: {}
            \\    Unwind bytes: {}
            \\    Region header bytes: {} ({} regions)
            \\
        , .{
            start_of_region_headers + regions.items.len * @sizeOf(cdif.Region) + @sizeOf(cdif.Header),
            string_table.data.len,
            string_table.lookup.size,
            stats.total_region_bytes,
            stats.func_name_insn_bytes,
            stats.file_name_insn_bytes,
            stats.line_col_insn_bytes,
            stats.ra_insn_bytes,
            regions.items.len * @sizeOf(cdif.Region),
            regions.items.len,
        });

        try stats_writer.flush();
    }
}

fn maybe_write_info(w: *std.Io.Writer, current_pc: *u32, current: *Address_Info, prev: *Address_Info, new_pc: u32, new: *const Address_Info) !void {
    const swapped_prev_file_func = (new.file_name != current.file_name or new.func_name != current.func_name) and new.file_name == prev.file_name and new.func_name == prev.func_name;
    if (swapped_prev_file_func) {
        const temp = current.*;
        current.file_name = prev.file_name;
        current.func_name = prev.func_name;
        current.line = prev.line;
        current.column = prev.column;
        prev.* = temp;
    }

    const changed_file = current.file_name != new.file_name;
    if (changed_file) {
        prev.* = current.*;
        current.file_name = new.file_name;
        current.func_name = new.func_name;
        current.line = 0;
        current.column = 0;
    }

    const changed_func = current.func_name != new.func_name;
    if (changed_func) {
        prev.* = current.*;
        current.func_name = new.func_name;
    }

    const line_delta = @as(i64, new.line) - current.line;
    const col_delta = @as(i64, new.column) - current.column;
    const changed_pos = line_delta != 0 or col_delta != 0;
    if (changed_pos) {
        current.line = new.line;
        current.column = new.column;
    }

    const changed_ra = !std.meta.eql(current.ret_addr, new.ret_addr);
    if (changed_ra) {
        current.ret_addr = new.ret_addr;
    }

    if (swapped_prev_file_func or changed_file or changed_func or changed_pos or changed_ra) {
        const delta = new_pc - current_pc.*;
        if (delta != 0) {
            current_pc.* = new_pc;
            try write_pc_delta(w, delta);
        }
    }

    if (swapped_prev_file_func) try write_insn(w, .prev_file_func);
    if (changed_file) try write_file_func(w, new.file_name, new.func_name);
    if (changed_func) try write_func(w, new.func_name);
    if (changed_pos) try write_line_col_delta(w, line_delta, col_delta);
    if (changed_ra) try write_ra(w, new.ret_addr);
}

fn write_pc_delta(w: *std.Io.Writer, delta: u32) !void {
    if (delta > 0 and delta < @backingInt(cdif.Eval_Instruction.func_u16)) {
        try w.writeByte(@intCast(delta));
    } else if (delta > 0) {
        var remaining = delta;
        while (remaining > 0xFFFF) {
            try write_insn(w, .inc_pc_u16);
            try w.writeInt(u16, 0xFFFF, .little);
            remaining -= 0xFFFF;
        }
        try write_insn(w, .inc_pc_u16);
        try w.writeInt(u16, @intCast(remaining), .little);
    }
}

fn write_ra(w: *std.Io.Writer, ra: cdif.Return_Address_Location) !void {
    switch (ra) {
        .none => {
            try write_insn(w, .ra_none);
        },
        .default_register => {
            try write_insn(w, .ra_reg);
        },
        .sp_rel => |offset| {
            if (offset <= 0xFF) {
                try write_insn(w, .ra_sp_rel_u8);
                try w.writeInt(u8, @intCast(offset), .little);
            } else if (offset <= 0xFFFF) {
                try write_insn(w, .ra_sp_rel_u16);
                try w.writeInt(u16, @intCast(offset), .little);
            } else if (offset <= 0xFFFFFF) {
                try write_insn(w, .ra_sp_rel_u24);
                try w.writeInt(u24, @intCast(offset), .little);
            } else {
                try write_insn(w, .ra_sp_rel_u32);
                try w.writeInt(u32, offset, .little);
            }
        },
    }
}

fn write_func(w: *std.Io.Writer, index: u32) !void {
    if (index <= 0xFFFF) {
        try write_insn(w, .func_u16);
        try w.writeInt(u16, @intCast(index), .little);
    } else {
        try write_insn(w, .func_u32);
        try w.writeInt(u32, index, .little);
    }
}

fn write_file_func(w: *std.Io.Writer, file_index: u32, func_index: u32) !void {
    if (file_index <= 0xFFFF) {
        if (func_index <= 0xFFFF) {
            try write_insn(w, .file_func_u16_u16);
            try w.writeInt(u16, @intCast(file_index), .little);
            try w.writeInt(u16, @intCast(func_index), .little);
        } else {
            try write_insn(w, .file_func_u16_u32);
            try w.writeInt(u16, @intCast(file_index), .little);
            try w.writeInt(u32, func_index, .little);
        }
    } else if (func_index < 0xFFFF) {
        try write_insn(w, .file_func_u32_u16);
        try w.writeInt(u32, file_index, .little);
        try w.writeInt(u16, @intCast(func_index), .little);
    } else {
        try write_insn(w, .file_func_u32_u16);
        try w.writeInt(u32, file_index, .little);
        try w.writeInt(u32, func_index, .little);
    }
}

fn write_line_col_delta(w: *std.Io.Writer, line_delta: i64, col_delta: i64) !void {
    if (line_delta == 1) {
        if (col_delta >= -0x80 and col_delta < 0x80) {
            try write_insn(w, .inc_line_col_1_i8);
            try w.writeInt(i8, @intCast(col_delta), .little);
        } else if (col_delta >= -0x8000 and col_delta < 0x8000) {
            try write_insn(w, .inc_line_col_1_i16);
            try w.writeInt(i16, @intCast(col_delta), .little);
        } else if (col_delta >= -0x800000 and col_delta < 0x800000) {
            try write_insn(w, .inc_line_col_1_i24);
            try w.writeInt(i24, @intCast(col_delta), .little);
        } else {
            try write_insn(w, .inc_line_col_1_i32);
            try w.writeInt(i32, @intCast(col_delta), .little);
        }
    } else if (line_delta >= -0x80 and line_delta < 0x80) {
        if (col_delta >= -0x80 and col_delta < 0x80) {
            try write_insn(w, .inc_line_col_i8_i8);
            try w.writeInt(i8, @intCast(line_delta), .little);
            try w.writeInt(i8, @intCast(col_delta), .little);
        } else if (col_delta >= -0x8000 and col_delta < 0x8000) {
            try write_insn(w, .inc_line_col_i8_i16);
            try w.writeInt(i8, @intCast(line_delta), .little);
            try w.writeInt(i16, @intCast(col_delta), .little);
        } else if (col_delta >= -0x800000 and col_delta < 0x800000) {
            try write_insn(w, .inc_line_col_i8_i24);
            try w.writeInt(i8, @intCast(line_delta), .little);
            try w.writeInt(i24, @intCast(col_delta), .little);
        } else {
            try write_insn(w, .inc_line_col_i8_i32);
            try w.writeInt(i8, @intCast(line_delta), .little);
            try w.writeInt(i32, @intCast(col_delta), .little);
        }
    } else if (line_delta >= -0x8000 and line_delta < 0x8000) {
        if (col_delta >= -0x80 and col_delta < 0x80) {
            try write_insn(w, .inc_line_col_i16_i8);
            try w.writeInt(i16, @intCast(line_delta), .little);
            try w.writeInt(i8, @intCast(col_delta), .little);
        } else if (col_delta >= -0x8000 and col_delta < 0x8000) {
            try write_insn(w, .inc_line_col_i16_i16);
            try w.writeInt(i16, @intCast(line_delta), .little);
            try w.writeInt(i16, @intCast(col_delta), .little);
        } else if (col_delta >= -0x800000 and col_delta < 0x800000) {
            try write_insn(w, .inc_line_col_i16_i24);
            try w.writeInt(i16, @intCast(line_delta), .little);
            try w.writeInt(i24, @intCast(col_delta), .little);
        } else {
            try write_insn(w, .inc_line_col_i16_i32);
            try w.writeInt(i16, @intCast(line_delta), .little);
            try w.writeInt(i32, @intCast(col_delta), .little);
        }
    } else if (line_delta >= -0x800000 and line_delta < 0x800000) {
        if (col_delta >= -0x80 and col_delta < 0x80) {
            try write_insn(w, .inc_line_col_i24_i8);
            try w.writeInt(i24, @intCast(line_delta), .little);
            try w.writeInt(i8, @intCast(col_delta), .little);
        } else if (col_delta >= -0x8000 and col_delta < 0x8000) {
            try write_insn(w, .inc_line_col_i24_i16);
            try w.writeInt(i24, @intCast(line_delta), .little);
            try w.writeInt(i16, @intCast(col_delta), .little);
        } else if (col_delta >= -0x800000 and col_delta < 0x800000) {
            try write_insn(w, .inc_line_col_i24_i24);
            try w.writeInt(i24, @intCast(line_delta), .little);
            try w.writeInt(i24, @intCast(col_delta), .little);
        } else {
            try write_insn(w, .inc_line_col_i24_i32);
            try w.writeInt(i24, @intCast(line_delta), .little);
            try w.writeInt(i32, @intCast(col_delta), .little);
        }
    } else {
        if (col_delta >= -0x80 and col_delta < 0x80) {
            try write_insn(w, .inc_line_col_i32_i8);
            try w.writeInt(i32, @intCast(line_delta), .little);
            try w.writeInt(i8, @intCast(col_delta), .little);
        } else if (col_delta >= -0x8000 and col_delta < 0x8000) {
            try write_insn(w, .inc_line_col_i32_i16);
            try w.writeInt(i32, @intCast(line_delta), .little);
            try w.writeInt(i16, @intCast(col_delta), .little);
        } else if (col_delta >= -0x800000 and col_delta < 0x800000) {
            try write_insn(w, .inc_line_col_i32_i24);
            try w.writeInt(i32, @intCast(line_delta), .little);
            try w.writeInt(i24, @intCast(col_delta), .little);
        } else {
            try write_insn(w, .inc_line_col_i32_i32);
            try w.writeInt(i32, @intCast(line_delta), .little);
            try w.writeInt(i32, @intCast(col_delta), .little);
        }
    }
}

fn write_end(w: *std.Io.Writer) !void {
    try write_insn(w, .end);
}

fn write_insn(w: *std.Io.Writer, insn: cdif.Eval_Instruction) !void {
    try w.writeByte(@backingInt(insn));
}

fn dump_disassembly(header: cdif.Region, prog: []const u8, strings: ?[]const u8) !void {
    const io = std.Options.debug_io;
    const prev_cancel_prot = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(prev_cancel_prot);
    var stderr_buffer: [64]u8 = undefined;
    const stderr = std.debug.lockStderr(&stderr_buffer);
    defer std.debug.unlockStderr();
    const w = &stderr.file_writer.interface;

    try w.print("Region 0x{X:0>4}...0x{X:0>4} {}@{}:\n", .{
        header.first_addr,
        header.last_addr,
        header.eval_len,
        header.eval_offset,
    });
    var reader = std.Io.Reader.fixed(prog);
    var pc = header.first_addr;
    var prev: cdif.Eval_Source_Location_State = .unknown;
    var loc: cdif.Eval_Source_Location_State = .unknown;
    while (reader.bufferedLen() > 0) {
        const insn: cdif.Eval_Instruction = @fromBackingInt(try reader.peekByte());
        const insn_buf = reader.buffer[reader.seek..];
        const insn_len = insn.len();
        if (insn_buf.len < insn_len) {
            log.err("Invalid instruction stream!", .{});
        } else {
            try w.splatByteAll(' ', 18 - insn_len * 2);
            for (insn_buf[0..insn_len]) |b| {
                try w.print("{X:0>2}", .{b});
            }
            try w.writeAll(": ");
        }
        reader.toss(1);

        switch (insn) {
            .inc_pc_u16 => {
                const delta = try reader.takeInt(u16, .little);
                pc += delta;
                try w.print("PC += {} => 0x{X:0>8}\n", .{
                    delta, pc,
                });
            },

            inline .func_u16, .func_u32 => |i| {
                const index = try reader.takeInt(switch (i) {
                    .func_u16 => u16,
                    .func_u32 => u32,
                    else => unreachable,
                }, .little);
                try w.print("func @{} ", .{index});
                if (strings) |strtab| {
                    const str: *const cdif.String_Header = @ptrCast(strtab.ptr + index);
                    try str.write(w);
                }
                try w.writeByte('\n');
                prev = loc;
                loc.func = index;
            },

            inline .file_func_u16_u16,
            .file_func_u16_u32,
            .file_func_u32_u16,
            .file_func_u32_u32,
            => |i| {
                const file_index = try reader.takeInt(switch (i) {
                    .file_func_u16_u16 => u16,
                    .file_func_u16_u32 => u16,
                    .file_func_u32_u16 => u32,
                    .file_func_u32_u32 => u32,
                    else => unreachable,
                }, .little);
                const func_index = try reader.takeInt(switch (i) {
                    .file_func_u16_u16 => u16,
                    .file_func_u16_u32 => u32,
                    .file_func_u32_u16 => u16,
                    .file_func_u32_u32 => u32,
                    else => unreachable,
                }, .little);
                try w.print("file @{} ", .{file_index});
                if (strings) |strtab| {
                    const str: *const cdif.String_Header = @ptrCast(strtab.ptr + file_index);
                    try str.write(w);
                }
                try w.writeByte('\n');
                try w.splatByteAll(' ', 20);
                try w.print("func @{} ", .{func_index});
                if (strings) |strtab| {
                    const str: *const cdif.String_Header = @ptrCast(strtab.ptr + func_index);
                    try str.write(w);
                }
                try w.writeByte('\n');
                try w.splatByteAll(' ', 20);
                try w.print("line = 0  col = 0\n", .{});
                prev = loc;
                loc.file = file_index;
                loc.func = func_index;
                loc.line = 0;
                loc.column = 0;
            },

            .prev_file_func => {
                try w.print("prev file/func\n", .{});
                try w.splatByteAll(' ', 20);
                try w.print("file @{} ", .{prev.file});
                if (strings) |strtab| {
                    const str: *const cdif.String_Header = @ptrCast(strtab.ptr + prev.file);
                    try str.write(w);
                }
                try w.writeByte('\n');
                try w.splatByteAll(' ', 20);
                try w.print("func @{} ", .{prev.func});
                if (strings) |strtab| {
                    const str: *const cdif.String_Header = @ptrCast(strtab.ptr + prev.func);
                    try str.write(w);
                }
                try w.writeByte('\n');
                try w.splatByteAll(' ', 20);
                try w.print("line = {}  col = {}\n", .{ prev.line, prev.column });
                const temp = loc;
                loc = prev;
                prev = temp;
            },

            inline .inc_line_col_1_i8,
            .inc_line_col_1_i16,
            .inc_line_col_1_i24,
            .inc_line_col_1_i32,
            => |i| {
                loc.line += 1;
                loc.column = @intCast(@as(i64, loc.column) + try reader.takeInt(switch (i) {
                    .inc_line_col_1_i8 => i8,
                    .inc_line_col_1_i16 => i16,
                    .inc_line_col_1_i24 => i24,
                    .inc_line_col_1_i32 => i32,
                    else => unreachable,
                }, .little));
                try w.print("line = {}  col = {}\n", .{ loc.line, loc.column });
            },

            inline .inc_line_col_i8_i8,
            .inc_line_col_i16_i8,
            .inc_line_col_i24_i8,
            .inc_line_col_i32_i8,
            .inc_line_col_i8_i16,
            .inc_line_col_i16_i16,
            .inc_line_col_i24_i16,
            .inc_line_col_i32_i16,
            .inc_line_col_i8_i24,
            .inc_line_col_i16_i24,
            .inc_line_col_i24_i24,
            .inc_line_col_i32_i24,
            .inc_line_col_i8_i32,
            .inc_line_col_i16_i32,
            .inc_line_col_i24_i32,
            .inc_line_col_i32_i32,
            => |i| {
                loc.line = @intCast(@as(i64, loc.line) + try reader.takeInt(switch (i) {
                    .inc_line_col_i8_i8,
                    .inc_line_col_i8_i16,
                    .inc_line_col_i8_i24,
                    .inc_line_col_i8_i32,
                    => i8,
                    .inc_line_col_i16_i8,
                    .inc_line_col_i16_i16,
                    .inc_line_col_i16_i24,
                    .inc_line_col_i16_i32,
                    => i16,
                    .inc_line_col_i24_i8,
                    .inc_line_col_i24_i16,
                    .inc_line_col_i24_i24,
                    .inc_line_col_i24_i32,
                    => i24,
                    .inc_line_col_i32_i8,
                    .inc_line_col_i32_i16,
                    .inc_line_col_i32_i24,
                    .inc_line_col_i32_i32,
                    => i32,
                    else => unreachable,
                }, .little));
                loc.column = @intCast(@as(i64, loc.column) + try reader.takeInt(switch (i) {
                    .inc_line_col_i8_i8,
                    .inc_line_col_i16_i8,
                    .inc_line_col_i24_i8,
                    .inc_line_col_i32_i8,
                    => i8,
                    .inc_line_col_i8_i16,
                    .inc_line_col_i16_i16,
                    .inc_line_col_i24_i16,
                    .inc_line_col_i32_i16,
                    => i16,
                    .inc_line_col_i8_i24,
                    .inc_line_col_i16_i24,
                    .inc_line_col_i24_i24,
                    .inc_line_col_i32_i24,
                    => i24,
                    .inc_line_col_i8_i32,
                    .inc_line_col_i16_i32,
                    .inc_line_col_i24_i32,
                    .inc_line_col_i32_i32,
                    => i32,
                    else => unreachable,
                }, .little));
                try w.print("line = {}  col = {}\n", .{ loc.line, loc.column });
            },

            inline .ra_sp_rel_u8,
            .ra_sp_rel_u16,
            .ra_sp_rel_u24,
            .ra_sp_rel_u32,
            => |i| {
                try w.print("RA = [SP + {}]\n", .{try reader.takeInt(switch (i) {
                    .ra_sp_rel_u8 => u8,
                    .ra_sp_rel_u16 => u16,
                    .ra_sp_rel_u24 => u24,
                    .ra_sp_rel_u32 => u32,
                    else => unreachable,
                }, .little)});
            },
            .ra_reg => {
                try w.print("RA = reg\n", .{});
            },
            .ra_none => {
                try w.print("no RA\n", .{});
            },

            .end => {
                try w.print("end\n", .{});
            },

            _ => {
                pc += @backingInt(insn);
                try w.print("PC += {} => 0x{X:0>8}\n", .{
                    @backingInt(insn),
                    pc,
                });
            },
        }
    }
}

const Region_Stats = struct {
    total_region_bytes: usize = 0,
    min_region_bytes: usize = std.math.maxInt(usize),
    max_region_bytes: usize = 0,
    func_name_insn_bytes: usize = 0,
    file_name_insn_bytes: usize = 0,
    line_col_insn_bytes: usize = 0,
    ra_insn_bytes: usize = 0,
};

const Func = struct {
    name: []const u8,
    start: u32,
    len: u32,

    const Iterator = struct {
        dwarf: *const std.debug.Dwarf,
        filter_prefixes: []const []const u8,
        begin: usize = 0,

        pub fn reset(self: *Iterator) void {
            self.begin = 0;
        }

        pub fn next(self: *Iterator) ?Func {
            for (self.begin.., self.dwarf.func_list.items[self.begin..]) |i, *func| {
                if (func.pc_range) |range| {
                    if (func.name) |func_name| {
                        if (range.start < 2 or range.end == range.start) continue;
                        for (self.filter_prefixes) |prefix| {
                            if (std.mem.startsWith(u8, func_name, prefix)) {
                                break;
                            }
                        } else {
                            self.begin = i + 1;
                            return .{
                                .name = func_name,
                                .start = @intCast(range.start),
                                .len = @intCast(range.end - range.start),
                            };
                        }
                    }
                }
            }
            self.begin = self.dwarf.func_list.items.len;
            return null;
        }
    };
};

const Elf_File = struct {
    endian: std.lang.Endian,
    arch: ?std.Target.Cpu.Arch,

    /// This is `null` iff any of the required DWARF sections were missing. `ElfFile.load` does *not*
    /// call `Dwarf.open`, `Dwarf.scanAllFunctions`, etc; that is the caller's responsibility.
    dwarf: ?std.debug.Dwarf,

    /// If non-`null`, describes the `.debug_frame` section, which can be used with `Dwarf.Unwind`.
    debug_frame: ?std.debug.ElfFile.UnwindSection,

    /// If non-`null`, this is the contents of the `.strtab` section.
    strtab: ?[]const u8,
    /// If non-`null`, describes the `.symtab` section.
    symtab: ?std.debug.ElfFile.SymtabSection,

    arena: std.heap.ArenaAllocator.State,

    pub fn load(gpa: std.mem.Allocator, elf_file_bytes: []const u8) !Elf_File {
        var arena_instance: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena_instance.deinit();
        const arena = arena_instance.allocator();

        var fr: std.Io.Reader = .fixed(elf_file_bytes);

        const header = std.elf.Header.read(&fr) catch |err| switch (err) {
            error.ReadFailed => unreachable,
            error.EndOfStream => return error.TruncatedElfFile,

            error.InvalidElfMagic,
            error.InvalidElfVersion,
            error.InvalidElfClass,
            error.InvalidElfEndian,
            => |e| return e,
        };
        const endian = header.endian;

        const arch: ?std.Target.Cpu.Arch = switch (header.machine) {
            .ARM => .arm,
            .RISCV => .riscv32,
            .@"68K" => .m68k,
            else => null,
        };

        if (header.is_64) return error.InvalidArch;

        const shstrtab_shdr_off = try std.math.add(
            u64,
            header.shoff,
            try std.math.mul(u64, header.shstrndx, header.shentsize),
        );
        fr.seek = std.math.cast(usize, shstrtab_shdr_off) orelse return error.Overflow;
        const shstrtab: []const u8 = shstrtab: {
            const shdr = fr.takeStruct(std.elf.Elf32.Shdr, endian) catch return error.TruncatedElfFile;
            if (shdr.offset + shdr.size > elf_file_bytes.len) return error.TruncatedElfFile;
            break :shstrtab elf_file_bytes[@intCast(shdr.offset)..][0..@intCast(shdr.size)];
        };

        var sections: Section.Array = .initFill(null);

        var it = header.iterateSectionHeadersBuffer(elf_file_bytes);
        while (it.next() catch return error.TruncatedElfFile) |shdr| {
            if (shdr.sh_type == std.elf.SHT_NULL or shdr.sh_type == std.elf.SHT_NOBITS) continue;
            if (shdr.sh_name > shstrtab.len) return error.TruncatedElfFile;
            const name = std.mem.sliceTo(shstrtab[@intCast(shdr.sh_name)..], 0);

            const id_info = @typeInfo(Section.Id).@"enum";
            const section_id: Section.Id = inline for (id_info.field_names, id_info.field_values) |s_name, s_value| {
                if (std.mem.eql(u8, "." ++ s_name, name)) {
                    break @fromBackingInt(@intCast(s_value));
                }
            } else continue;

            if (sections.get(section_id) != null) continue;

            if (shdr.sh_offset + shdr.sh_size > elf_file_bytes.len) return error.TruncatedElfFile;
            const raw_section_bytes = elf_file_bytes[@intCast(shdr.sh_offset)..][0..@intCast(shdr.sh_size)];
            const section_bytes: []const u8 = bytes: {
                if ((shdr.sh_flags & std.elf.SHF_COMPRESSED) == 0) break :bytes raw_section_bytes;

                var section_reader: std.Io.Reader = .fixed(raw_section_bytes);
                const ch_type: std.elf.COMPRESS, const ch_size: u64 = ch: {
                    const chdr = section_reader.takeStruct(std.elf.Elf32_Chdr, endian) catch return error.InvalidCompressedSection;
                    break :ch .{ chdr.ch_type, chdr.ch_size };
                };
                if (ch_type != .ZLIB) {
                    // The compression algorithm is unsupported, but don't make that a hard error; the
                    // file might still be valid, and we might still be okay without this section.
                    continue;
                }

                const buf = try arena.alloc(u8, std.math.cast(usize, ch_size) orelse return error.Overflow);
                var fw: std.Io.Writer = .fixed(buf);
                var decompress: std.compress.flate.Decompress = .init(&section_reader, .zlib, &.{});
                const n = decompress.reader.streamRemaining(&fw) catch |err| switch (err) {
                    // If a write failed, then `buf` filled up, so `ch_size` was incorrect
                    error.WriteFailed => return error.InvalidCompressedSection,
                    // If a read failed, flate expected the section to have more data
                    error.ReadFailed => return error.InvalidCompressedSection,
                };
                // It's also an error if the data is shorter than expected.
                if (n != buf.len) return error.InvalidCompressedSection;
                break :bytes buf;
            };
            sections.set(section_id, .{ .header = @as(*const std.elf.Elf64.Shdr, @ptrCast(&shdr)).*, .bytes = section_bytes });
        }

        errdefer comptime unreachable;

        return .{
            .endian = header.endian,
            .arch = arch,
            .dwarf = dwarf: {
                if (sections.get(.debug_info) == null or
                    sections.get(.debug_abbrev) == null or
                    sections.get(.debug_str) == null or
                    sections.get(.debug_line) == null)
                {
                    break :dwarf null; // debug info not present
                }
                var dwarf_sections: std.debug.Dwarf.SectionArray = @splat(null);
                const info = @typeInfo(std.debug.Dwarf.Section.Id).@"enum";
                inline for (info.field_names, info.field_values) |f_name, f_value| {
                    if (sections.get(@field(Section.Id, f_name))) |s| {
                        dwarf_sections[f_value] = .{ .data = s.bytes, .owned = false };
                    }
                }
                break :dwarf .{ .sections = dwarf_sections };
            },
            .debug_frame = if (sections.get(.debug_frame)) |s| .{
                .vaddr = s.header.addr,
                .bytes = s.bytes,
            } else null,
            .strtab = if (sections.get(.strtab)) |s| s.bytes else null,
            .symtab = if (sections.get(.symtab)) |s| .{
                .entry_size = s.header.entsize,
                .bytes = s.bytes,
            } else null,
            .arena = arena_instance.state,
        };
    }

    pub fn deinit(self: *Elf_File, gpa: std.mem.Allocator) void {
        if (self.dwarf) |*dwarf| dwarf.deinit(gpa);
        var arena = self.arena.promote(gpa);
        arena.deinit();
        self.* = undefined;
    }
};

const Section = struct {
    header: std.elf.Elf64.Shdr,
    bytes: []const u8,
    const Id = enum {
        // DWARF sections: see `std.deubg.Dwarf.Section.Id`.
        debug_info,
        debug_abbrev,
        debug_str,
        debug_str_offsets,
        debug_line,
        debug_line_str,
        debug_ranges,
        debug_loclists,
        debug_rnglists,
        debug_addr,
        debug_names,
        // Then anything else we're interested in.
        debug_frame,
        symtab,
        strtab,
    };
    const Array = std.enums.EnumArray(Section.Id, ?Section);
};

const Address_Info = struct {
    func_name: u32,
    file_name: u32,
    line: u32,
    column: u32,
    ret_addr: cdif.Return_Address_Location,

    pub const init: Address_Info = .{
        .func_name = 0,
        .file_name = 0,
        .line = 0,
        .column = 0,
        .ret_addr = .none,
    };
};

const Region_Info = struct {
    header: cdif.Region,
    data: []const u8,
};

const Unwind_Processor = struct {
    base_addr: u64,
    work: []Address_Info,
    vm: *std.debug.Dwarf.Unwind.VirtualMachine,
    cie: *const std.debug.Dwarf.Unwind.CommonInformationEntry,
    fde: *const std.debug.Dwarf.Unwind.FrameDescriptionEntry,
    endian: std.lang.Endian,
    sp_reg_num: u16,

    const Instruction = std.debug.Dwarf.Unwind.VirtualMachine.Instruction;

    pub fn apply_current_row(self: *Unwind_Processor, next_offset: u64) !void {
        const row = self.vm.current_row;

        var min_addr: u64 = @intCast(self.fde.pc_begin + row.offset);
        if (min_addr < self.base_addr) min_addr = self.base_addr;

        const next_addr: u64 = @intCast(self.fde.pc_begin + next_offset);
        if (min_addr >= next_addr) return;

        const len = next_addr - min_addr;
        var work = self.work[min_addr - self.base_addr ..];
        if (work.len > len) work.len = len;

        const ra: cdif.Return_Address_Location = for (self.vm.rowColumns(&row)) |*c| {
            if (c.register == self.cie.return_address_register) {
                if (c.rule == .offset and row.cfa == .reg_off and row.cfa.reg_off.register == self.sp_reg_num) {
                    const offset = row.cfa.reg_off.offset + c.rule.offset;
                    if (offset >= 0 and offset <= std.math.maxInt(u32)) {
                        break .{ .sp_rel = @intCast(offset) };
                    }
                }
                log.warn("Unsupported return address location for address range {X:0>8}..{X:0>8}: r{}={any}  cfa={any}", .{
                    min_addr,
                    min_addr + work.len - 1,
                    c.register,
                    c.rule,
                    self.vm.current_row.cfa,
                });
                break .none;
            }
        } else .default_register;

        for (work[0..len]) |*w| {
            w.ret_addr = ra;
        }
    }

    pub fn process(self: *Unwind_Processor, gpa: std.mem.Allocator, instructions: []const u8) !void {
        var reader = std.Io.Reader.fixed(instructions);
        while (reader.bufferedLen() > 0) {
            switch (try Instruction.read(&reader, self.cie.addr_size_bytes, self.endian)) {
                .nop => {
                    // If there was one nop, there's a good chance we've reached the padding and so
                    // everything left is a nop, which is represented by a 0 byte.
                    if (std.mem.allEqual(u8, reader.buffered(), 0)) return;
                },

                .remember_state => {
                    try self.vm.stack.append(gpa, .{
                        .cfa = self.vm.current_row.cfa,
                        .columns = self.vm.current_row.columns,
                    });
                    const cols_len = self.vm.current_row.columns.len;
                    const copy_start = self.vm.columns.items.len;
                    std.debug.assert(self.vm.current_row.columns.start == copy_start - cols_len);
                    try self.vm.columns.ensureUnusedCapacity(gpa, cols_len); // to prevent aliasing issues
                    self.vm.columns.appendSliceAssumeCapacity(self.vm.columns.items[copy_start - cols_len ..]);
                    self.vm.current_row.columns.start = copy_start;
                },
                .restore_state => {
                    const restored = self.vm.stack.pop() orelse return error.InvalidOperation;
                    self.vm.columns.shrinkRetainingCapacity(restored.columns.start + restored.columns.len);

                    self.vm.current_row.cfa = restored.cfa;
                    self.vm.current_row.columns = restored.columns;
                },

                .advance_loc => |delta| {
                    const new_offset = self.vm.current_row.offset + delta * self.cie.code_alignment_factor;
                    try self.apply_current_row(new_offset);
                    self.vm.current_row.offset = new_offset;
                },
                .set_loc => |new_offset| {
                    if (new_offset <= self.vm.current_row.offset) return error.InvalidOperation;
                    if (self.cie.segment_selector_size != 0) return error.InvalidOperation; // unsupported
                    // TODO: Check cie.segment_selector_size != 0 for DWARFV4

                    try self.apply_current_row(new_offset);
                    self.vm.current_row.offset = new_offset;
                },

                .register => |reg| {
                    const column = try getOrAddColumn(self.vm, gpa, reg.index);
                    column.rule = switch (reg.rule) {
                        .restore => rule: {
                            const cie_row = &(self.vm.cie_row orelse return error.InvalidOperation);
                            for (self.vm.rowColumns(cie_row)) |cie_col| {
                                if (cie_col.register == reg.index) break :rule cie_col.rule;
                            }
                            break :rule .default;
                        },
                        .undefined => .undefined,
                        .same_value => .same_value,
                        .offset_uf => |off| .{ .offset = @as(i64, @intCast(off)) * self.cie.data_alignment_factor },
                        .offset_sf => |off| .{ .offset = off * self.cie.data_alignment_factor },
                        .val_offset_uf => |off| .{ .val_offset = @as(i64, @intCast(off)) * self.cie.data_alignment_factor },
                        .val_offset_sf => |off| .{ .val_offset = off * self.cie.data_alignment_factor },
                        .register => |callee_reg| .{ .register = callee_reg },
                        .expr => |len| .{ .expression = try takeExprBlock(&reader, len) },
                        .val_expr => |len| .{ .val_expression = try takeExprBlock(&reader, len) },
                    };
                },
                .def_cfa => |cfa| self.vm.current_row.cfa = .{
                    .reg_off = .{
                        .register = cfa.register,
                        // Unfortunately, LLVM emits negative CFI directives as their unsigned variants
                        // rather than the signed variants that DWARF has for exactly that purpose, hence
                        // `@bitCast` instead of `@intCast`.
                        .offset = @bitCast(cfa.offset),
                    },
                },
                .def_cfa_sf => |cfa| self.vm.current_row.cfa = .{ .reg_off = .{
                    .register = cfa.register,
                    .offset = cfa.offset_sf * self.cie.data_alignment_factor,
                } },
                .def_cfa_reg => |register| switch (self.vm.current_row.cfa) {
                    .none => {
                        // According to the DWARF specification, this is not valid, because this
                        // instruction can only be used to replace the register if the rule is already a
                        // `.reg_off`. However, this is emitted in practice by GNU toolchains for some
                        // targets, and so by convention is interpreted as equivalent to `.def_cfa` with
                        // an offset of 0.
                        self.vm.current_row.cfa = .{ .reg_off = .{
                            .register = register,
                            .offset = 0,
                        } };
                    },
                    .expression => return error.InvalidOperation,
                    .reg_off => |*ro| ro.register = register,
                },
                .def_cfa_offset => |offset| switch (self.vm.current_row.cfa) {
                    .none, .expression => return error.InvalidOperation,
                    // See the comment for `def_cfa` above.
                    .reg_off => |*ro| ro.offset = @bitCast(offset),
                },
                .def_cfa_offset_sf => |offset_sf| switch (self.vm.current_row.cfa) {
                    .none, .expression => return error.InvalidOperation,
                    .reg_off => |*ro| ro.offset = offset_sf * self.cie.data_alignment_factor,
                },
                .def_cfa_expr => |len| {
                    self.vm.current_row.cfa = .{ .expression = try takeExprBlock(&reader, len) };
                },
            }
        }
    }

    fn takeExprBlock(r: *std.Io.Reader, len: usize) error{ ReadFailed, InvalidOperand }![]const u8 {
        return r.take(len) catch |err| switch (err) {
            error.ReadFailed => |e| return e,
            error.EndOfStream => return error.InvalidOperand,
        };
    }

    /// Either retrieves or adds a column for `register` (non-CFA) in the current row.
    fn getOrAddColumn(vm: *std.debug.Dwarf.Unwind.VirtualMachine, gpa: std.mem.Allocator, register: u8) !*std.debug.Dwarf.Unwind.VirtualMachine.Column {
        for (vm.rowColumns(&vm.current_row)) |*c| {
            if (c.register == register) return c;
        }

        if (vm.current_row.columns.len == 0) {
            vm.current_row.columns.start = vm.columns.items.len;
        } else {
            std.debug.assert(vm.current_row.columns.start + vm.current_row.columns.len == vm.columns.items.len);
        }
        vm.current_row.columns.len += 1;

        const column = try vm.columns.addOne(gpa);
        column.* = .{
            .register = register,
            .rule = .default,
        };

        return column;
    }
};

/// Used to convert symbol table data to the CDIF strings format:
///
/// 1. Call `Strings_Builder.intern(str)` for each symbol required.
/// 2. Call `Strings_Builder.build()`.
/// 3. Call `Strings_Builder.Result.lookup(str)` to get the offset of a string (which must have been previously passed to `Strings_Builder.intern`).
/// 4. Include `Strings_Builder.Result.data` in ROM and point Header.strings to it.
///
/// Not intended for use at runtime.
const Strings_Builder = struct {
    gpa: std.mem.Allocator,
    trie: std.ArrayList(Node),

    pub fn init(gpa: std.mem.Allocator) Strings_Builder {
        return .{
            .gpa = gpa,
            .trie = .empty,
        };
    }

    pub fn deinit(self: *Strings_Builder) void {
        self.trie.deinit(self.gpa);
    }

    pub fn intern(self: *Strings_Builder, str: []const u8) !void {
        if (str.len == 0) return; // an empty terminal is always added as the first string, so no need to process it here
        if (self.trie.items.len == 0) {
            // add a dummy root node to simplify `insert()` logic
            try self.trie.ensureUnusedCapacity(self.gpa, str.len + 2);
            self.trie.appendAssumeCapacity(.init(-1));
        } else {
            try self.trie.ensureUnusedCapacity(self.gpa, str.len + 1);
        }
        self.insert(0, str);
    }

    fn insert(self: *Strings_Builder, parent_index: u32, str: []const u8) void {
        const parent = self.trie.items[parent_index];

        if (str.len == 0) {
            if (!parent.has_child) {
                self.trie.items[parent_index].set_child(self.add_node(.init(-1)));
            } else if (self.trie.items[parent.child_index].char >= 0) {
                self.trie.items[parent_index].set_child(self.add_node(.init_with_sibling(-1, parent.child_index)));
            }
            return;
        }

        if (!parent.has_child) {
            const new_index = self.add_node(.init(str[0]));
            self.trie.items[parent_index].set_child(new_index);
            self.insert(new_index, str[1..]);
            return;
        }

        const target_char = str[0];

        const first_child = self.trie.items[parent.child_index];
        if (first_child.char == target_char) {
            self.insert(parent.child_index, str[1..]);
            return;
        } else if (first_child.char > target_char) {
            const new_index = self.add_node(.init_with_sibling(target_char, parent.child_index));
            self.trie.items[parent_index].set_child(new_index);
            self.insert(new_index, str[1..]);
            return;
        }

        var prev_node_index: u32 = undefined;
        var node_index = parent.child_index;
        var node = first_child;
        while (node.has_sibling) {
            prev_node_index = node_index;
            node_index = node.sibling_index;
            node = self.trie.items[node_index];

            if (node.char == target_char) {
                self.insert(node_index, str[1..]);
                return;
            } else if (node.char > target_char) {
                const new_index = self.add_node(.init_with_sibling(target_char, node_index));
                self.trie.items[prev_node_index].set_sibling(new_index);
                self.insert(new_index, str[1..]);
                return;
            }
        }

        const new_index = self.add_node(.init(target_char));
        self.trie.items[node_index].set_sibling(new_index);
        self.insert(new_index, str[1..]);
    }

    fn add_node(self: *Strings_Builder, node: Node) u32 {
        const index: u32 = @intCast(self.trie.items.len);
        self.trie.appendAssumeCapacity(node);
        return index;
    }

    const Node = struct {
        char: i9,
        has_child: bool,
        has_sibling: bool,
        child_index: u32,
        sibling_index: u32,

        pub fn init(ch: i9) Node {
            return .{
                .char = ch,
                .has_child = false,
                .has_sibling = false,
                .child_index = 0,
                .sibling_index = 0,
            };
        }

        pub fn init_with_sibling(ch: i9, sibling: u32) Node {
            return .{
                .char = ch,
                .has_child = false,
                .has_sibling = true,
                .child_index = 0,
                .sibling_index = sibling,
            };
        }

        pub fn set_child(self: *Node, index: u32) void {
            self.child_index = index;
            self.has_child = true;
        }

        pub fn set_sibling(self: *Node, index: u32) void {
            self.sibling_index = index;
            self.has_sibling = true;
        }
    };

    const Wip_String = struct {
        prefix_index: ?u32,
        slice: []const u8,
        is_terminal: bool,
        n_dependents: u32,
        total_len: u32,
        header_offset: u32 = 0,

        pub fn is_unused(self: *const Wip_String) bool {
            return !self.is_terminal and self.n_dependents == 0;
        }

        pub fn single_dep_prefix_depth(self: *const Wip_String, wip: []const Wip_String) usize {
            if (self.prefix_index) |pi| {
                if (wip[pi].n_dependents == 1) return wip[pi].single_dep_prefix_depth(wip) + 1;
            }
            return 0;
        }
    };

    pub const Result = struct {
        data: []const u8,
        lookup: std.StringHashMapUnmanaged(u32),
    };

    pub fn build(self: *const Strings_Builder, result_arena: std.mem.Allocator, dump: bool) !Result {
        var temp: std.ArrayList(u8) = .empty;
        defer temp.deinit(self.gpa);

        var wip: std.ArrayList(Wip_String) = .empty;
        defer wip.deinit(self.gpa);

        try wip.append(self.gpa, .{
            .prefix_index = null,
            .slice = "",
            .is_terminal = true,
            .n_dependents = 0,
            .total_len = 0,
        });

        var temp_arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer temp_arena.deinit();

        if (self.trie.items.len > 1) {
            const root = self.trie.items[0];
            std.debug.assert(root.char < 0);
            std.debug.assert(root.has_child);
            std.debug.assert(!root.has_sibling);
            try self.build_traverse(temp_arena.allocator(), &temp, &wip, null, root.child_index);
        }

        for (0..1000) |attempt| {
            if (!try self.build_optimize_wip(temp_arena.allocator(), &wip, attempt < 500)) break;
            if (attempt == 500) {
                log.warn("cdif.Strings_Builder.build_optimize_wip() spinning out after 500 iterations; disabling merging...", .{});
            }
        } else unreachable;

        if (dump) {
            for (0..wip.items.len) |i| {
                if (!wip.items[i].is_unused()) {
                    debug_print_string(&wip, i);
                }
            }
        }

        const last = wip.last().?;
        std.debug.assert(!last.is_unused());
        const result_data_len = last.header_offset + last.slice.len + 2;

        const data = try result_arena.alloc(u8, result_data_len);
        errdefer result_arena.free(data);

        var lookup: std.StringHashMapUnmanaged(u32) = .empty;
        errdefer lookup.deinit(result_arena);

        try lookup.ensureUnusedCapacity(result_arena, @intCast(wip.items.len));

        for (0.., wip.items) |i, str| {
            if (str.is_unused()) continue;

            data[str.header_offset] = if (str.prefix_index) |pi| p: {
                const dp = str.header_offset - wip.items[pi].header_offset;
                break :p @intCast(dp - 2);
            } else 0;
            data[str.header_offset + 1] = @intCast(str.slice.len);
            if (str.slice.len == 0) {
                if (i > 0) data[str.header_offset + 2] = 0;
            } else {
                @memcpy(data[str.header_offset + 2 ..][0..str.slice.len], str.slice);
            }

            if (str.is_terminal) {
                const hdr: *const cdif.String_Header = @ptrCast(&data[str.header_offset]);
                const key = try hdr.compose(result_arena);

                lookup.putAssumeCapacity(key, str.header_offset);
            }
        }

        return .{
            .data = data,
            .lookup = lookup,
        };
    }

    fn debug_print_string(wip: *std.ArrayList(Wip_String), i: usize) void {
        const str = wip.items[i];
        if (str.is_unused()) {
            std.debug.print("- {}\n", .{i});
        } else {
            std.debug.print("{d: >4}: {c} @{}: d={} l={} tl={} ", .{
                i,
                @as(u8, if (str.is_terminal) 'T' else if (str.n_dependents == 0) '-' else ' '),
                str.header_offset,
                str.n_dependents,
                str.slice.len,
                str.total_len,
            });

            if (str.prefix_index) |pi| {
                var dp: i64 = str.header_offset;
                dp -= wip.items[pi].header_offset;
                std.debug.print("p={} dp={} ", .{ pi, dp });
                if (str.slice.len > 0) debug_print_prefix_string(wip, pi);
            }
            if (str.slice.len > 0) std.debug.print("{q}", .{str.slice});
            std.debug.print("\n", .{});
        }
    }

    fn debug_print_prefix_string(wip: *std.ArrayList(Wip_String), index: usize) void {
        const str = wip.items[index];
        if (str.prefix_index) |pi| {
            debug_print_prefix_string(wip, pi);
        }
        if (str.slice.len > 16) {
            std.debug.print("... ", .{});
        } else {
            std.debug.print("{q} ", .{str.slice});
        }
    }

    fn build_traverse(self: *const Strings_Builder, arena: std.mem.Allocator, temp: *std.ArrayList(u8), wip: *std.ArrayList(Wip_String), prefix_index: ?u32, node_index: u32) !void {
        var node = self.trie.items[node_index];

        if (node.char < 0 or node.has_sibling) {
            var new_prefix_index = prefix_index;
            if (temp.items.len > 0) {
                new_prefix_index = @intCast(wip.items.len);
                const slice = try arena.dupe(u8, temp.items);
                var total_len: u32 = @intCast(slice.len);
                if (prefix_index) |pi| {
                    total_len += wip.items[pi].total_len;
                    wip.items[pi].n_dependents += 1;
                }
                try wip.append(self.gpa, .{
                    .prefix_index = prefix_index,
                    .slice = slice,
                    .is_terminal = node.char < 0,
                    .n_dependents = 0,
                    .total_len = total_len,
                });
            }

            while (true) {
                temp.clearRetainingCapacity();
                if (node.has_child) {
                    try temp.append(self.gpa, @intCast(node.char));
                    try self.build_traverse(arena, temp, wip, new_prefix_index, node.child_index);
                }

                if (!node.has_sibling) break;
                node = self.trie.items[node.sibling_index];
            }
        } else if (node.has_child) {
            try temp.append(self.gpa, @intCast(node.char));
            try self.build_traverse(arena, temp, wip, prefix_index, node.child_index);
        }
    }

    fn build_optimize_wip(self: *const Strings_Builder, arena: std.mem.Allocator, wip: *std.ArrayList(Wip_String), allow_merge: bool) !bool {
        var made_changes = false;

        // update header offsets:
        var header_offset: u32 = 0;
        for (wip.items) |*str| {
            if (str.is_unused()) continue;
            str.header_offset = header_offset;
            var size = 2 + str.slice.len;
            if (size == 2 and str.n_dependents > 0) size += 1;
            header_offset += @intCast(size);
        }

        // remove any nonterminal prefixes that don't save any memory:
        if (allow_merge) {
            for (0.., wip.items) |i, str| {
                if (str.is_terminal) continue;
                if (str.n_dependents == 0) {
                    if (str.prefix_index) |pi| {
                        wip.items[i].prefix_index = null;
                        wip.items[pi].n_dependents -= 1;
                        made_changes = true;
                    }
                    continue;
                }

                switch (str.n_dependents) {
                    1 => {},
                    2, 3 => if (str.slice.len > 1) continue,
                    else => if (str.slice.len > 0) continue,
                }
                for (i + 1.., wip.items[i + 1 ..]) |j, *dstr| {
                    if (dstr.prefix_index == null) continue;
                    if (dstr.prefix_index.? != i) continue;
                    if (str.slice.len + dstr.slice.len > 255) continue;
                    if (str.prefix_index) |pi| {
                        if (dstr.header_offset - wip.items[pi].header_offset >= 257) {
                            if (str.total_len <= dstr.single_dep_prefix_depth(wip.items) * 2) {
                                // std.debug.print("merge short prefix {} (l={}) into {}\n", .{ i, str.slice.len, j });
                                var s: Wip_String = dstr.*;
                                var new_slice = try arena.alloc(u8, dstr.total_len);
                                dstr.slice = new_slice;
                                dstr.prefix_index = null;
                                while (true) {
                                    @memcpy(new_slice[new_slice.len - s.slice.len ..], s.slice);
                                    new_slice = new_slice[0 .. new_slice.len - s.slice.len];
                                    s = wip.items[s.prefix_index orelse break];
                                }
                                wip.items[i].n_dependents -= 1;
                                made_changes = true;
                            }
                            continue;
                        }
                        wip.items[pi].n_dependents += 1;
                    }
                    _ = j;
                    // std.debug.print("merge short prefix {} (l={}) into {}\n", .{ i, str.slice.len, j });
                    dstr.prefix_index = str.prefix_index;
                    dstr.slice = try std.mem.concat(arena, u8, &.{ str.slice, dstr.slice });
                    wip.items[i].n_dependents -= 1;
                    made_changes = true;
                }
            }
        }

        // split any strings that are > 255 bytes long
        var i: u32 = 0;
        while (i < wip.items.len) {
            defer i += 1;

            const str = wip.items[i];

            if (str.is_unused()) continue;
            if (str.slice.len <= 255) continue;

            if (!try self.build_split_string(wip, i, 255)) {
                // std.debug.print("split long string {} => {}, {}\n", .{ i, i - 1, i });
                i -= 1;
            } else {
                // std.debug.print("split long string {} => {}, {}\n", .{ i, i, i + 1 });
            }
            made_changes = true;
        }

        // duplicate any prefixes that are too far from their antecedent
        i = 0;
        header_offset = 0;
        while (i < wip.items.len) {
            defer i += 1;

            const str = &wip.items[i];

            if (str.is_unused()) continue;

            str.header_offset = header_offset;

            if (str.prefix_index) |pi| {
                const prefix = wip.items[pi];
                const dp = header_offset - prefix.header_offset;
                if (dp > 257) {
                    // std.debug.print("found invalid prefix offset {} between {} (l={}, tl={}) and {}\n", .{ dp, pi, prefix.slice.len, prefix.total_len, i });

                    if (prefix.total_len > 1) {
                        var insertion_point = i - 1;
                        while (insertion_point > pi) {
                            defer insertion_point -= 1;

                            if (wip.items[insertion_point].header_offset - prefix.header_offset <= 257) {
                                // std.debug.print("insert empty prefix at {}, duplicating {}\n", .{ insertion_point, pi });
                                _ = try self.build_insert_empty_prefix(wip, pi, insertion_point);
                                return true;
                            }
                        }
                    }

                    // std.debug.print("insert prefix at {}, duplicating {}\n", .{ i, pi });
                    _ = try self.build_insert_duplicate_prefix(wip, pi, i);
                    return true;
                }
            }

            var size = 2 + str.slice.len;
            if (size == 2 and str.n_dependents > 0) size += 1;
            header_offset += @intCast(size);
        }

        return made_changes;
    }

    /// returns false when wip.items[str_index - 1] contains the first half of the split string and wip.items[str_index] contains the second half
    /// returns true when wip.items[str_index] contains the first half of the split string and wip.items[str_index + 1] contains the second half (and wip[str_index + 1 ..] have been shifted to make room)
    fn build_split_string(self: *const Strings_Builder, wip: *std.ArrayList(Wip_String), str_index: u32, prefix_chars: u32) !bool {
        const str = wip.items[str_index];
        const new_prefix: Wip_String = .{
            .prefix_index = str.prefix_index,
            .slice = str.slice[0..prefix_chars],
            .is_terminal = str.is_terminal and prefix_chars == str.slice.len,
            .n_dependents = 1,
            .total_len = str.total_len - @as(u32, @intCast(str.slice.len)) + prefix_chars,
        };

        if (str_index > 0 and wip.items[str_index - 1].is_unused()) {
            wip.items[str_index - 1] = new_prefix;
            wip.items[str_index] = .{
                .prefix_index = str_index - 1,
                .slice = str.slice[prefix_chars..],
                .is_terminal = str.is_terminal and prefix_chars < str.slice.len,
                .n_dependents = str.n_dependents,
                .total_len = str.total_len,
            };
            return false;
        }

        try wip.insert(self.gpa, str_index, new_prefix);
        wip.items[str_index + 1] = .{
            .prefix_index = str_index,
            .slice = str.slice[prefix_chars..],
            .is_terminal = str.is_terminal and prefix_chars < str.slice.len,
            .n_dependents = str.n_dependents,
            .total_len = str.total_len,
        };
        // adjust prefix indices since we shifted the indices of wip.items[i..] by 1
        for (wip.items[str_index + 2 ..]) |*future_str| {
            if (future_str.prefix_index) |pi| {
                if (pi >= str_index) future_str.prefix_index = pi + 1;
            }
        }

        return true;
    }

    /// returns false when wip.items[inserted_index] was previously unused
    /// returns true when wip.items[inserted_index..] had to be shifted to make room for the inserted index
    fn build_insert_empty_prefix(self: *const Strings_Builder, wip: *std.ArrayList(Wip_String), prefix_index: u32, inserted_index: u32) !bool {
        const new_str: Wip_String = .{
            .prefix_index = prefix_index,
            .slice = "",
            .is_terminal = false,
            .n_dependents = 0,
            .total_len = wip.items[prefix_index].total_len,
        };
        wip.items[prefix_index].n_dependents += 1;

        if (wip.items[inserted_index].is_unused()) {
            wip.items[inserted_index] = new_str;

            for (wip.items[inserted_index + 1 ..]) |*future_str| {
                if (future_str.prefix_index != null and future_str.prefix_index.? == prefix_index) {
                    future_str.prefix_index = inserted_index;
                    wip.items[inserted_index].n_dependents += 1;
                    wip.items[prefix_index].n_dependents -= 1;
                }
            }

            return false;
        }

        try wip.insert(self.gpa, inserted_index, new_str);
        for (wip.items[inserted_index + 1 ..]) |*future_str| {
            if (future_str.prefix_index) |pi| {
                if (pi == prefix_index) {
                    future_str.prefix_index = inserted_index;
                    wip.items[inserted_index].n_dependents += 1;
                    wip.items[prefix_index].n_dependents -= 1;
                } else if (pi >= inserted_index) {
                    future_str.prefix_index = pi + 1;
                }
            }
        }

        return true;
    }

    /// returns false when wip.items[inserted_index] was previously unused
    /// returns true when wip.items[inserted_index..] had to be shifted to make room for the inserted index
    fn build_insert_duplicate_prefix(self: *const Strings_Builder, wip: *std.ArrayList(Wip_String), prefix_index: u32, inserted_index: u32) !bool {
        const prefix = wip.items[prefix_index];

        const new_str: Wip_String = .{
            .prefix_index = prefix.prefix_index,
            .slice = prefix.slice,
            .is_terminal = false,
            .n_dependents = 0,
            .total_len = prefix.total_len,
        };
        if (prefix.prefix_index) |pi| {
            wip.items[pi].n_dependents += 1;
        }

        if (wip.items[inserted_index].is_unused()) {
            wip.items[inserted_index] = new_str;

            for (wip.items[inserted_index + 1 ..]) |*future_str| {
                if (future_str.prefix_index != null and future_str.prefix_index.? == prefix_index) {
                    future_str.prefix_index = inserted_index;
                    wip.items[inserted_index].n_dependents += 1;
                    wip.items[prefix_index].n_dependents -= 1;
                }
            }

            return false;
        }

        try wip.insert(self.gpa, inserted_index, new_str);
        for (wip.items[inserted_index + 1 ..]) |*future_str| {
            if (future_str.prefix_index) |pi| {
                if (pi == prefix_index) {
                    future_str.prefix_index = inserted_index;
                    wip.items[inserted_index].n_dependents += 1;
                    wip.items[prefix_index].n_dependents -= 1;
                } else if (pi >= inserted_index) {
                    future_str.prefix_index = pi + 1;
                }
            }
        }

        return true;
    }
};

test Strings_Builder {
    const strings = [_][]const u8{
        "rp2040.boot._boot3",
        "rp2040.boot._start",
        "rp2040.clocks.init",
        "main.main",
        "rp2040.boot.core0_vt",
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abc abc1111111111111111111111111111111111111111111111",
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789abc 1232222222222222222222222222222222222222222222222",
        "__anon_2499",
        "rp2040.panic_hang",
        "usb.USB(usb).update",
        "Io.Writer.writeAll",
        "usb.device",
        "__anon_14829",
        "__anon_17518",
        "Io.Writer.writeByte",
        "__anon_4619",
        "__anon_4705",
        "__anon_4743",
        "__anon_4767",
        "__anon_4792",
        "__anon_16973",
        "usb.uart",
        "main.usb_writer_buf",
        "main.usb_reader_buf",
        "__anon_6515",
        "mem.eql__func_110",
        "__anon_6769",
        "__anon_6765",
        "__anon_6761",
        "__anon_6757",
        "__anon_6753",
        "__anon_6798",
        "__anon_6799",
        "__anon_6800",
        "__anon_6804",
        "__anon_6713",
        "__anon_6718",
        "__anon_5349",
        "__anon_4960",
        "__anon_5095",
        "__anon_5332",
        "microbe.hang",
        "__anon_5235",
        "Io.Writer.write",
        "Io.Writer.writeSplat",
        "__anon_15209",
        "__anon_5073",
        "usb.is_endpoint_ready",
        "__anon_7566",
        "__anon_7594",
        "__anon_7598",
        "__anon_7665",
        "__anon_7717",
        "__anon_7767",
        "__anon_7708",
        "__anon_8531",
        "__anon_8921",
        "__anon_8945",
        "__anon_8985",
        "__anon_9008",
        "__anon_9243",
        "__anon_9284",
        "__anon_9307",
        "__anon_9332",
        "Io.Writer.writeVecAll",
        "__anon_9530",
        "__anon_9549",
        "__anon_9572",
        "__anon_9620",
        "__anon_9626",
        "__anon_9623",
        "__anon_9667",
        "__anon_9677",
        "__anon_9614",
        "__anon_9651",
        "__anon_7602",
        "__anon_9746",
        "__anon_9786",
        "__anon_9842",
        "__anon_9886",
        "__anon_9958",
        "__anon_10015",
        "__anon_10039",
        "usb.languages",
        "__anon_10595",
        "__anon_10682",
        "__anon_10704",
        "__anon_13288",
        "__anon_12907",
        "__anon_12913",
        "__anon_12916",
        "__anon_12919",
        "__anon_13021",
        "__anon_12973",
        "__anon_12961",
        "__anon_12976",
        "__anon_12928",
        "__anon_13285",
        "__anon_13282",
        "__anon_13279",
        "__anon_13276",
        "__anon_13273",
        "__anon_13270",
        "__anon_13267",
        "__anon_13264",
        "__anon_13261",
        "__anon_13258",
        "__anon_13255",
        "__anon_12955",
        "__anon_13294",
        "__anon_20253",
        "__anon_20303",
        "__anon_20337",
        "Io.Writer.fixedDrain",
        "rp2040.boot.core1_vt",
        "usb.strings.mfr_name",
        "main.debug_uart",
        "compiler_rt",
        "compiler_rt.strlen",
        ".lut",
        "__aeabi_memcpy4",
        "__aeabi_memclr4",
        "__aeabi_memcpy",
        "__aeabi_memmove",
        "__aeabi_uidiv",
        "__aeabi_memset",
        "__aeabi_uldivmod",
        "__aeabi_lmul",
        "strlen",
        "__clzsi2",
        "__aeabi_unwind_c[...]",
        "__aeabi_memclr8",
        "memmove",
        "memcpy",
        "memset",
        "__aeabi_memcpy8",
        "__aeabi_memmove4",
        "__aeabi_memmove8",
        "__aeabi_memset4",
        "__aeabi_memset8",
        "__aeabi_memclr",
        "__udivmoddi4",
        "$t",
        "$d",
        "_boot3",
        "_boot2",
        "_start",
        "_core0_vt",
        "_core1_vt",
        "_core0_stack_end",
        "_core1_stack_end",
        "_data_start",
        "_data_end",
        "_bss_start",
        "_bss_end",
        "_boot2_start",
        "_boot2_end",
        "_boot2_load",
        "_core0_vt_start",
        "_core0_vt_end",
        "_core1_vt_start",
        "_core1_vt_end",
        "_boot3_start",
        "_boot3_end",
        "_text_start",
        "_text_end",
        "_rodata_start",
        "_rodata_min",
        "_data_load",
        "_core0_stack_start",
        "_core0_stack_min",
        "_core1_stack_start",
        "_core1_stack_min",
        "_udata_start",
        "_udata_end",
        "_heap_start",
        "_heap_min",
        "_rodata_end",
        "_heap_end",
    };

    var b: Strings_Builder = .init(std.testing.allocator);
    defer b.deinit();

    for (strings) |str| {
        try b.intern(str);
    }

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();

    const result = try b.build(arena.allocator());

    var temp: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer temp.deinit();

    var total_input_size: usize = 0;
    for (strings) |str| {
        total_input_size += str.len;
        const offset = result.lookup.get(str) orelse return error.TestUnexpectedResult;
        const hdr: *const cdif.String_Header = @ptrCast(&result.data[offset]);

        const composed = try hdr.compose(std.testing.allocator);
        defer if (hdr.prefix != 0) std.testing.allocator.free(composed);

        try std.testing.expectEqualStrings(str, composed);

        temp.clearRetainingCapacity();
        try hdr.write(&temp.writer);

        try std.testing.expectEqualStrings(str, temp.written());
    }

    try std.testing.expect(result.data.len < total_input_size);
}

const log = std.log.scoped(.generate_cdif);

const cdif = microbe.cdif;
const microbe = @import("microbe");
const std = @import("std");
