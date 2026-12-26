pub const Frequency = enum(u32) {
    dc = 0,
    rtc_crystal = 32_768, // RTCs are almost universally driven by a 32.768kHz crystal
    _,

    pub fn init_hz(frequency_hz: u32) Frequency {
        return @fromBackingInt(@intCast(frequency_hz));
    }

    pub fn init_khz(frequency_khz: u32) Frequency {
        return @fromBackingInt(@intCast(frequency_khz * 1000));
    }

    pub fn init_mhz(frequency_mhz: u32) Frequency {
        return @fromBackingInt(@intCast(frequency_mhz * 1000_000));
    }

    pub fn hz(self: Frequency) u32 {
        return @backingInt(self);
    }

    pub fn hz_comptime(comptime self: Frequency) comptime_int {
        return @backingInt(self);
    }

    pub fn khz(self: Frequency) u32 {
        return self.in_hz() / 1000;
    }

    pub fn mhz(self: Frequency) u32 {
        return self.in_hz() / 1000_000;
    }

    pub fn divide(self: Frequency, comptime divisor: comptime_int) Frequency {
        return .init_hz(@divTrunc(self.hz() + @divTrunc(divisor, 2), divisor));
    }

    pub fn multiply(self: Frequency, comptime multiplier: comptime_int) Frequency {
        return .init_hz(self.hz() * multiplier);
    }

    pub fn mul_div(comptime self: Frequency, comptime multiplier: comptime_int, comptime divisor: comptime_int) Frequency {
        const self_hz: comptime_int = self.hz();
        return .init_hz(@divTrunc(self_hz * multiplier + @divTrunc(divisor, 2), divisor));
    }

    pub fn mul_div_freq(comptime self: Frequency, comptime multiplier: comptime_int, comptime divisor: Frequency) comptime_int {
        const self_hz: comptime_int = self.hz();
        const divisor_hz: comptime_int = divisor.hz();
        return @divTrunc(self_hz * multiplier + @divTrunc(divisor_hz, 2), divisor_hz);
    }

    pub fn divisor_ratio(self: Frequency, comptime output_frequency: Frequency) u32 {
        return self.divide(output_frequency.hz()).hz();
    }

    pub fn period_ns(comptime self: Frequency) comptime_int {
        if (self == .dc) return 0;
        const self_hz: comptime_int = self.hz();
        return @divTrunc(1_000_000_000 + @divTrunc(self_hz, 2), self_hz);
    }

    pub fn check(comptime actual: Frequency, comptime name: []const u8, comptime min: Frequency, comptime max: Frequency) void {
        comptime {
            if (actual.hz() < min.hz()) {
                actual.invalid(name, ">=", min);
            } else if (actual.hz() > max.hz()) {
                actual.invalid(name, "<=", max);
            }
        }
    }

    pub fn check_runtime(actual: Frequency, min: Frequency, max: Frequency) bool {
        return actual.hz() >= min.hz() and actual.hz() <= max.hz();
    }

    pub fn invalid(comptime actual: Frequency, comptime name: []const u8, comptime dir: []const u8, comptime limit: Frequency) void {
        comptime {
            @compileError(std.fmt.comptimePrint("Invalid {s} frequency: {d}; must be {s} {d}", .{
                name, actual,
                dir,  limit,
            }));
        }
    }

    pub fn formatNumber(frequency: Frequency, options: std.fmt.Number, writer: *std.Io.Writer) !void {
        std.debug.assert(options.mode == .decimal);
        var buf: [32]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);

        const freq_hz = frequency.hz();

        if (freq_hz >= 1_000_000) {
            var freq_mhz = freq_hz / 1_000_000;
            var rem = freq_hz % 1_000_000;

            if (options.precision) |digits| {
                switch (digits) {
                    0 => {
                        if (rem >= 500_000) freq_mhz += 1;
                        rem = 0;
                    },
                    1 => {
                        var keep = rem / 100_000;
                        if ((rem % 100_000) >= 50_000) keep += 1;
                        rem = keep * 100_000;
                    },
                    2 => {
                        var keep = rem / 10_000;
                        if ((rem % 10_000) >= 5_000) keep += 1;
                        rem = keep * 10_000;
                    },
                    3 => {
                        var keep = rem / 1_000;
                        if ((rem % 1_000) >= 500) keep += 1;
                        rem = keep * 1_000;
                    },
                    4 => {
                        var keep = rem / 100;
                        if ((rem % 100) >= 50) keep += 1;
                        rem = keep * 100;
                    },
                    5 => {
                        var keep = rem / 10;
                        if ((rem % 10) >= 5) keep += 1;
                        rem = keep * 10;
                    },
                    else => {},
                }
            }

            try w.print("{}", .{freq_mhz});
            const dp = w.end;
            try w.print(".{:0>6}", .{rem});

            if (options.precision) |digits| {
                if (digits > 6) {
                    try w.splatByte('0', digits - 6);
                } else if (digits < 6) {
                    w.end = dp + digits + 1;
                }
            } else {
                while (w.end > dp + 1 and w.buffer[w.end - 1] == '0') {
                    w.end -= 1;
                }
                if (w.end == dp + 1) w.end -= 1;
            }

            try w.writeAll("MHz");
        } else if (freq_hz >= 1_000) {
            var freq_khz = freq_hz / 1_000;
            var rem = freq_hz % 1_000;

            if (options.precision) |digits| {
                switch (digits) {
                    0 => {
                        if (rem >= 500) freq_khz += 1;
                        rem = 0;
                    },
                    1 => {
                        var keep = rem / 100;
                        if ((rem % 100) >= 50) keep += 1;
                        rem = keep * 100;
                    },
                    2 => {
                        var keep = rem / 10;
                        if ((rem % 10) >= 5) keep += 1;
                        rem = keep * 10;
                    },
                    else => {},
                }
            }

            try w.print("{}", .{freq_khz});
            const dp = w.end;
            try w.print(".{:0>3}", .{rem});

            if (options.precision) |digits| {
                if (digits > 3) {
                    try w.splatByte('0', digits - 3);
                } else if (digits < 3) {
                    w.end = dp + digits + 1;
                }
            } else {
                while (w.end > dp + 1 and w.buffer[w.end - 1] == '0') {
                    w.end -= 1;
                }
                if (w.end == dp + 1) w.end -= 1;
            }

            try w.writeAll("kHz");
        } else {
            try w.print("{}Hz", .{freq_hz});
        }

        try writer.alignBufferOptions(w.buffered(), .{
            .width = options.width,
            .alignment = options.alignment,
            .fill = options.fill,
        });
    }
};

const std = @import("std");
