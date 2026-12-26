//! CDIF => Compact Debug Information Format
//! Encodes information for runtime stack tracing:
//!     - function names
//!     - source file names (with or without line/column info)
//!     - limited unwind info (return address location)
//!
//! Any combination of the above can be included or excluded,
//! e.g. when using `-fno-omit-frame-pointer`, you won't need unwind info.
//!
//! Strings are stored in a prefix tree, which minimizes overhead for
//! short strings (most strings have a 2-byte header) while allowing
//! for many strings to share the same data when they start with the same
//! substring (e.g. file paths)

pub const Header = extern struct {
    string_base: [*]const u8,
    eval_base: [*]const u8,
    regions: [*]const Region,
    n_regions: u32,

    pub fn get_string(self: *const Header, offset: u32) *const String_Header {
        return @ptrCast(self.string_base + offset);
    }

    pub fn find_region(self: *const Header, addr: u32) ?*const Region {
        var slice = self.regions[0..self.n_regions];
        return &slice[std.sort.binarySearch(Region, slice, addr, region_cmp) orelse return null];
    }
    fn region_cmp(addr: u32, region: Region) std.math.Order {
        if (addr < region.first_addr) return .lt;
        if (addr > region.last_addr) return .gt;
        return .eq;
    }

    pub fn eval(self: *const Header, addr: u32) Eval_Result {
        const region = self.find_region(addr) orelse return .init_invalid(self);
        return region.eval(self.string_base, self.eval_base, addr);
    }
};

pub const String_Header = extern struct {
    prefix: u8,
    data_len: u8,

    pub fn prefix_header(self: *const String_Header) ?*const String_Header {
        if (self.prefix == 0) return null;
        const raw: [*]const u8 = @ptrCast(self);
        return @ptrCast(raw - 2 - self.prefix);
    }

    pub fn payload(self: *const String_Header) [*]const u8 {
        const raw: [*]const u8 = @ptrCast(self);
        return raw + 2;
    }

    pub fn slice(self: *const String_Header) []const u8 {
        var s: []const u8 = undefined;
        s.ptr = self.payload();
        s.len = self.data_len;
        return s;
    }

    pub fn full_len(self: *const String_Header) usize {
        var result: usize = 0;
        var str = self;
        while (true) {
            result += str.data_len;
            str = str.prefix_header() orelse return result;
        }
    }

    pub fn compose(self: *const String_Header, arena: std.mem.Allocator) std.mem.Allocator.Error![]const u8 {
        if (self.prefix == 0) {
            return self.slice();
        } else {
            const buf = try arena.alloc(u8, self.full_len());
            var remaining_buf = buf;
            var str = self;
            while (true) {
                const s = str.slice();
                @memcpy(remaining_buf[remaining_buf.len - s.len ..], s);
                remaining_buf.len -= s.len;
                str = str.prefix_header() orelse return buf;
            }
            return buf;
        }
    }

    pub fn write(self: *const String_Header, w: *std.Io.Writer) std.Io.Writer.Error!void {
        if (self.prefix_header()) |prefix| {
            try prefix.write(w);
        }
        try w.writeAll(self.slice());
    }

    pub fn fmt(self: *const String_Header) std.fmt.Alt(*const String_Header, write) {
        return .{ .data = self };
    }
};

pub const Eval_Result = struct {
    func_name: *const String_Header,
    file_name: *const String_Header,
    line: u32,
    column: u32,
    ret_addr: Return_Address_Location,

    pub fn init_invalid(h: *const Header) Eval_Result {
        return .{
            .func_name = h.get_string(0),
            .file_name = h.get_string(0),
            .line = 0,
            .column = 0,
            .ret_addr = .none,
        };
    }
};

pub const Return_Address_Location = union(enum) {
    none, // not unwindable
    default_register, // e.g. LR on arm
    sp_rel: u32, // stored in memory at SP + offset (or SP - offset if arch uses upward-growing stack)
};

pub const Region = extern struct {
    first_addr: u32,
    last_addr: u32,
    eval_offset: u32,
    eval_len: u32,

    pub fn eval(region: *const Region, string_base: [*]const u8, eval_base: [*]const u8, addr: u32) Eval_Result {
        var ip: [*]const u8 = eval_base + region.eval_offset;
        const end: [*]const u8 = ip + region.eval_len;
        var pc = region.first_addr;
        var prev: Eval_Source_Location_State = .unknown;
        var loc: Eval_Source_Location_State = .unknown;
        var ra: Return_Address_Location = .none;

        while (@intFromPtr(ip) < @intFromPtr(end)) {
            const insn: Eval_Instruction = @fromBackingInt(ip[0]);
            ip += 1;
            switch (insn) {
                .inc_pc_u16 => {
                    pc +%= read_u16(&ip);
                    if (pc > addr) break;
                },

                .func_u16 => {
                    prev = loc;
                    loc.func = read_u16(&ip);
                },
                .func_u32 => {
                    prev = loc;
                    loc.func = read_u32(&ip);
                },

                .file_func_u16_u16 => {
                    prev = loc;
                    loc.file = read_u16(&ip);
                    loc.func = read_u16(&ip);
                    loc.line = 0;
                    loc.column = 0;
                },
                .file_func_u16_u32 => {
                    prev = loc;
                    loc.file = read_u16(&ip);
                    loc.func = read_u32(&ip);
                    loc.line = 0;
                    loc.column = 0;
                },
                .file_func_u32_u16 => {
                    prev = loc;
                    loc.file = read_u32(&ip);
                    loc.func = read_u16(&ip);
                    loc.line = 0;
                    loc.column = 0;
                },
                .file_func_u32_u32 => {
                    prev = loc;
                    loc.file = read_u32(&ip);
                    loc.func = read_u32(&ip);
                    loc.line = 0;
                    loc.column = 0;
                },

                .prev_file_func => {
                    const temp = loc;
                    loc = prev;
                    prev = temp;
                },

                .inc_line_col_1_i8 => {
                    loc.line +%= 1;
                    loc.column +%= read_i8_sx_u32(&ip);
                },
                .inc_line_col_1_i16 => {
                    loc.line +%= read_i16_sx_u32(&ip);
                },
                .inc_line_col_1_i24 => {
                    loc.line +%= 1;
                    loc.column +%= read_i24_sx_u32(&ip);
                },
                .inc_line_col_1_i32 => {
                    loc.line +%= 1;
                    loc.column +%= read_u32(&ip);
                },

                .inc_line_col_i8_i8 => {
                    loc.line +%= read_i8_sx_u32(&ip);
                    loc.column +%= read_i8_sx_u32(&ip);
                },
                .inc_line_col_i16_i8 => {
                    loc.line +%= read_i16_sx_u32(&ip);
                    loc.column +%= read_i8_sx_u32(&ip);
                },
                .inc_line_col_i24_i8 => {
                    loc.line +%= read_i24_sx_u32(&ip);
                    loc.column +%= read_i8_sx_u32(&ip);
                },
                .inc_line_col_i32_i8 => {
                    loc.line +%= read_u32(&ip);
                    loc.column +%= read_i8_sx_u32(&ip);
                },

                .inc_line_col_i8_i16 => {
                    loc.line +%= read_i8_sx_u32(&ip);
                    loc.column +%= read_i16_sx_u32(&ip);
                },
                .inc_line_col_i16_i16 => {
                    loc.line +%= read_i16_sx_u32(&ip);
                    loc.column +%= read_i16_sx_u32(&ip);
                },
                .inc_line_col_i24_i16 => {
                    loc.line +%= read_i24_sx_u32(&ip);
                    loc.column +%= read_i16_sx_u32(&ip);
                },
                .inc_line_col_i32_i16 => {
                    loc.line +%= read_u32(&ip);
                    loc.column +%= read_i16_sx_u32(&ip);
                },

                .inc_line_col_i8_i24 => {
                    loc.line +%= read_i8_sx_u32(&ip);
                    loc.column +%= read_i24_sx_u32(&ip);
                },
                .inc_line_col_i16_i24 => {
                    loc.line +%= read_i16_sx_u32(&ip);
                    loc.column +%= read_i24_sx_u32(&ip);
                },
                .inc_line_col_i24_i24 => {
                    loc.line +%= read_i24_sx_u32(&ip);
                    loc.column +%= read_i24_sx_u32(&ip);
                },
                .inc_line_col_i32_i24 => {
                    loc.line +%= read_u32(&ip);
                    loc.column +%= read_i24_sx_u32(&ip);
                },

                .inc_line_col_i8_i32 => {
                    loc.line +%= read_i8_sx_u32(&ip);
                    loc.column +%= read_u32(&ip);
                },
                .inc_line_col_i16_i32 => {
                    loc.line +%= read_i16_sx_u32(&ip);
                    loc.column +%= read_u32(&ip);
                },
                .inc_line_col_i24_i32 => {
                    loc.line +%= read_i24_sx_u32(&ip);
                    loc.column +%= read_u32(&ip);
                },
                .inc_line_col_i32_i32 => {
                    loc.line +%= read_u32(&ip);
                    loc.column +%= read_u32(&ip);
                },

                .ra_sp_rel_u8 => ra = .{ .sp_rel = read_u8(&ip) },
                .ra_sp_rel_u16 => ra = .{ .sp_rel = read_u16(&ip) },
                .ra_sp_rel_u24 => ra = .{ .sp_rel = read_u24(&ip) },
                .ra_sp_rel_u32 => ra = .{ .sp_rel = read_u32(&ip) },
                .ra_reg => ra = .default_register,
                .ra_none => ra = .none,

                .end => break,

                _ => {
                    pc +%= @backingInt(insn);
                    if (pc > addr) break;
                },
            }
        }

        return .{
            .func_name = @ptrCast(string_base + loc.func),
            .file_name = @ptrCast(string_base + loc.file),
            .line = loc.line,
            .column = loc.column,
            .ret_addr = ra,
        };
    }

    fn read_i8_sx_u32(ip: *[*]const u8) u32 {
        const val: i32 = read_i8(ip);
        return @bitCast(val);
    }
    fn read_i8(ip: *[*]const u8) i8 {
        return @bitCast(read_u8(ip));
    }
    fn read_u8(ip: *[*]const u8) u8 {
        defer ip.* += 1;
        return ip.*[0];
    }

    fn read_i16_sx_u32(ip: *[*]const u8) u32 {
        const val: i32 = read_i16(ip);
        return @bitCast(val);
    }
    fn read_i16(ip: *[*]const u8) i16 {
        return @bitCast(read_u16(ip));
    }
    fn read_u16(ip: *[*]const u8) u16 {
        const ptr = ip.*;
        const val: u16 = ptr[0] | (@as(u16, ptr[1]) << 8);
        ip.* = ptr + 2;
        return val;
    }

    fn read_i24_sx_u32(ip: *[*]const u8) u32 {
        const val: i32 = read_i24(ip);
        return @bitCast(val);
    }
    fn read_i24(ip: *[*]const u8) i24 {
        return @bitCast(read_u24(ip));
    }
    fn read_u24(ip: *[*]const u8) u24 {
        const ptr = ip.*;
        const val: u24 = ptr[0] | (@as(u24, ptr[1]) << 8) | (@as(u24, ptr[2]) << 16);
        ip.* = ptr + 3;
        return val;
    }

    // fn read_i32(ip: *[*]const u8) i32 {
    //     return @bitCast(read_u32(ip));
    // }
    fn read_u32(ip: *[*]const u8) u32 {
        const ptr = ip.*;
        const val: u32 = ptr[0] | (@as(u32, ptr[1]) << 8) | (@as(u32, ptr[2]) << 16) | (@as(u32, ptr[3]) << 24);
        ip.* = ptr + 4;
        return val;
    }
};

pub const Eval_Source_Location_State = struct {
    file: u32,
    func: u32,
    line: u32,
    column: u32,

    pub const unknown: Eval_Source_Location_State = .{
        .file = 0,
        .func = 0,
        .line = 0,
        .column = 0,
    };
};

pub const Eval_Instruction = enum(u8) {
    inc_pc_u16 = 0,

    func_u16 = 222,
    func_u32 = 223,

    file_func_u16_u16 = 224,
    file_func_u16_u32 = 225,
    file_func_u32_u16 = 226,
    file_func_u32_u32 = 227,

    inc_line_col_1_i8 = 228,
    inc_line_col_1_i16 = 229,
    inc_line_col_1_i24 = 230,
    inc_line_col_1_i32 = 231,

    inc_line_col_i8_i8 = 232,
    inc_line_col_i16_i8 = 233,
    inc_line_col_i24_i8 = 234,
    inc_line_col_i32_i8 = 235,

    inc_line_col_i8_i16 = 236,
    inc_line_col_i16_i16 = 237,
    inc_line_col_i24_i16 = 238,
    inc_line_col_i32_i16 = 239,

    inc_line_col_i8_i24 = 240,
    inc_line_col_i16_i24 = 241,
    inc_line_col_i24_i24 = 242,
    inc_line_col_i32_i24 = 243,

    inc_line_col_i8_i32 = 244,
    inc_line_col_i16_i32 = 245,
    inc_line_col_i24_i32 = 246,
    inc_line_col_i32_i32 = 247,

    ra_sp_rel_u8 = 248,
    ra_sp_rel_u16 = 249,
    ra_sp_rel_u24 = 250,
    ra_sp_rel_u32 = 251,
    ra_reg = 252,
    ra_none = 253,

    prev_file_func = 254,

    end = 255,
    _,

    pub fn len(self: Eval_Instruction) u8 {
        return switch (self) {
            .inc_pc_u16 => 3,
            .func_u16 => 3,
            .func_u32 => 5,
            .file_func_u16_u16 => 5,
            .file_func_u16_u32 => 7,
            .file_func_u32_u16 => 7,
            .file_func_u32_u32 => 9,
            .inc_line_col_1_i8 => 2,
            .inc_line_col_1_i16 => 3,
            .inc_line_col_1_i24 => 4,
            .inc_line_col_1_i32 => 5,
            .inc_line_col_i8_i8 => 3,
            .inc_line_col_i16_i8 => 4,
            .inc_line_col_i24_i8 => 5,
            .inc_line_col_i32_i8 => 6,
            .inc_line_col_i8_i16 => 4,
            .inc_line_col_i16_i16 => 5,
            .inc_line_col_i24_i16 => 6,
            .inc_line_col_i32_i16 => 7,
            .inc_line_col_i8_i24 => 5,
            .inc_line_col_i16_i24 => 6,
            .inc_line_col_i24_i24 => 7,
            .inc_line_col_i32_i24 => 8,
            .inc_line_col_i8_i32 => 6,
            .inc_line_col_i16_i32 => 7,
            .inc_line_col_i24_i32 => 8,
            .inc_line_col_i32_i32 => 9,
            .ra_sp_rel_u8 => 2,
            .ra_sp_rel_u16 => 3,
            .ra_sp_rel_u24 => 4,
            .ra_sp_rel_u32 => 5,
            .ra_reg => 1,
            .ra_none => 1,
            .prev_file_func => 1,
            .end => 1,
            _ => 1,
        };
    }

    pub const Function = enum {
        func_name,
        file_name,
        line_col,
        ra,
        pc,
    };
    pub fn function(self: Eval_Instruction) Function {
        return switch (self) {
            .inc_pc_u16 => .pc,
            .func_u16 => .func_name,
            .func_u32 => .func_name,
            .file_func_u16_u16 => .file_name,
            .file_func_u16_u32 => .file_name,
            .file_func_u32_u16 => .file_name,
            .file_func_u32_u32 => .file_name,
            .inc_line_col_1_i8 => .line_col,
            .inc_line_col_1_i16 => .line_col,
            .inc_line_col_1_i24 => .line_col,
            .inc_line_col_1_i32 => .line_col,
            .inc_line_col_i8_i8 => .line_col,
            .inc_line_col_i16_i8 => .line_col,
            .inc_line_col_i24_i8 => .line_col,
            .inc_line_col_i32_i8 => .line_col,
            .inc_line_col_i8_i16 => .line_col,
            .inc_line_col_i16_i16 => .line_col,
            .inc_line_col_i24_i16 => .line_col,
            .inc_line_col_i32_i16 => .line_col,
            .inc_line_col_i8_i24 => .line_col,
            .inc_line_col_i16_i24 => .line_col,
            .inc_line_col_i24_i24 => .line_col,
            .inc_line_col_i32_i24 => .line_col,
            .inc_line_col_i8_i32 => .line_col,
            .inc_line_col_i16_i32 => .line_col,
            .inc_line_col_i24_i32 => .line_col,
            .inc_line_col_i32_i32 => .line_col,
            .ra_sp_rel_u8 => .ra,
            .ra_sp_rel_u16 => .ra,
            .ra_sp_rel_u24 => .ra,
            .ra_sp_rel_u32 => .ra,
            .ra_reg => .ra,
            .ra_none => .ra,
            .prev_file_func => .func_name,
            .end => .pc,
            _ => .pc,
        };
    }
};

const std = @import("std");
