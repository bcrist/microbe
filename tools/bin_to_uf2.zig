const Source = struct {
    block_size: usize,
    family_id: ?u32,
    base_address: u32,
    data: []const u8,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    var output_path: []const u8 = "out.uf2";
    var sources = try std.ArrayList(Source).initCapacity(init.gpa, 2);
    defer sources.deinit(init.gpa);

    var base_address: u32 = 0;
    var block_size: u32 = 256;
    var granularity: u32 = 1;
    var family_id: ?u32 = null;
    var expected_source = false;

    var arg_iter = try init.minimal.args.iterateAllocator(arena);
    defer arg_iter.deinit();
    std.debug.assert(arg_iter.skip());
    while (arg_iter.next()) |arg| {
        if (std.mem.eql(u8, arg, "--output") or std.mem.eql(u8, arg, "-o")) {
            output_path = arg_iter.next() orelse return error.ExpectedOutputPath;
        } else if (std.mem.eql(u8, arg, "--base-addr") or std.mem.eql(u8, arg, "-a")) {
            const base_addr_str = arg_iter.next() orelse return error.ExpectedBaseAddress;
            base_address = std.fmt.parseInt(u32, base_addr_str, 0) catch return error.InvalidBaseAddress;
            expected_source = true;
        } else if (std.mem.eql(u8, arg, "--block-size")) {
            const block_size_str = arg_iter.next() orelse return error.ExpectedBlockSize;
            block_size = std.fmt.parseInt(u32, block_size_str, 0) catch return error.InvalidBlockSize;
            if (block_size > 476) {
                log.err("{} is larger than the maximum allowed block size of 476", .{block_size});
                return error.InvalidBlockSize;
            }
            expected_source = true;
        } else if (std.mem.eql(u8, arg, "--granularity")) {
            const granularity_str = arg_iter.next() orelse return error.ExpectedGranularity;
            granularity = std.fmt.parseInt(u32, granularity_str, 0) catch return error.InvalidGranularity;
        } else if (std.mem.eql(u8, arg, "--family")) {
            const id_str = arg_iter.next() orelse return error.ExpectedFamilyID;
            family_id = std.fmt.parseInt(u32, id_str, 0) catch return error.InvalidFamilyID;
            expected_source = true;
        } else {
            const file_contents = try std.Io.Dir.cwd().readFileAlloc(init.io, arg, arena, .unlimited);
            try sources.append(init.gpa, .{
                .block_size = block_size,
                .family_id = family_id,
                .base_address = base_address,
                .data = file_contents,
            });
            expected_source = false;
            base_address = 0;
        }
    }

    if (sources.items.len == 0) {
        return error.ExpectedBinFile;
    }

    if (expected_source) {
        log.err("`--base-addr`, `--block-size` and `--family` must be specified before the binary file(s) they affect", .{});
        return error.InvalidUsage;
    }

    var out_file = try std.Io.Dir.cwd().createFile(init.io, output_path, .{});
    defer out_file.close(init.io);
    var buf: [16384]u8 = undefined;
    var file_writer = out_file.writer(init.io, &buf);
    var writer = &file_writer.interface;

    for (sources.items) |source| {
        const num_blocks = (std.mem.alignForward(usize, source.data.len, granularity) + source.block_size - 1) / source.block_size;

        var flags: u32 = 0;
        if (source.family_id) |_| flags |= 0x2000;

        var address = source.base_address;
        for (0..num_blocks) |block_num| {
            const offset = block_num * block_size;
            var data: []const u8 = "";
            if (offset < source.data.len) {
                data = source.data[block_num * block_size ..];
                if (data.len > block_size) {
                    data = data[0..block_size];
                }
            }

            try writer.writeInt(u32, 0x0A324655, .little); // UF2 magic number
            try writer.writeInt(u32, 0x9E5D5157, .little); // UF2 magic number
            try writer.writeInt(u32, flags, .little);
            try writer.writeInt(u32, address, .little);
            try writer.writeInt(u32, block_size, .little);
            try writer.writeInt(u32, @intCast(block_num), .little);
            try writer.writeInt(u32, @intCast(num_blocks), .little);
            try writer.writeInt(u32, source.family_id orelse @intCast(source.data.len), .little);
            try writer.writeAll(data);
            if (data.len < 476) {
                try writer.splatByteAll(0, 476 - data.len);
            }
            try writer.writeInt(u32, 0x0AB16F30, .little); // UF2 magic number

            address += block_size;
        }
    }

    try writer.flush();
}

const log = std.log.scoped(.bin_to_uf2);

const std = @import("std");
