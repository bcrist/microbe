/// Tick period may vary, but it should be between 1us and 1ms (1kHz to 1MHz).
/// This means rollovers will happen no more frequently than once every 70 minutes,
/// but at least once every 50 days.
///
/// As a rule of thumb, avoid comparing Ticks that might be more than 15-20 minutes
/// apart, because the relative ordering between two ticks may be inaccurate after
/// around 35 minutes.
///
/// For most devices this is driven by an interrupt and may be disabled in at least
/// some low power/sleep modes.
pub const Tick = enum(i32) {
    _,

    pub inline fn now() Tick {
        return chip.timing.current_tick();
    }

    pub inline fn ticks_since(self: Tick, t0: Tick) i64 {
        return @backingInt(self) -% @backingInt(t0);
    }

    pub inline fn is_after(self: Tick, other: Tick) bool {
        return self.ticks_since(other) > 0;
    }

    pub inline fn is_before(self: Tick, other: Tick) bool {
        return self.ticks_since(other) < 0;
    }

    pub inline fn plus(self: Tick, comptime time: anytype) Tick {
        const extra = comptime parse_duration(i32, time, frequency());
        return @fromBackingInt(@intCast(@backingInt(self) +% extra));
    }

    pub inline fn delay(comptime time: anytype) void {
        chip.timing.block_until_tick(now().plus(time));
    }

    pub inline fn frequency() microbe.Frequency {
        return chip.timing.get_tick_frequency();
    }
};

/// Microtick period may vary, but it should be faster than the Tick period.
///
/// For most devices this is driven by an interrupt and may be disabled in at least
/// some low power/sleep modes.
pub const Microtick = enum(i64) {
    _,

    pub inline fn now() Microtick {
        return chip.timing.current_microtick();
    }

    pub inline fn ticks_since(self: Microtick, t0: Microtick) i64 {
        return @backingInt(self) -% @backingInt(t0);
    }

    pub inline fn is_after(self: Microtick, other: Microtick) bool {
        return self.ticks_since(other) > 0;
    }

    pub inline fn is_before(self: Microtick, other: Microtick) bool {
        return self.ticks_since(other) < 0;
    }

    pub inline fn plus(self: Microtick, comptime time: anytype) Microtick {
        const extra = comptime parse_duration(i64, time, frequency());
        return @fromBackingInt(@intCast(@backingInt(self) +% extra));
    }

    pub inline fn delay(comptime time: anytype) void {
        chip.timing.block_until_microtick(now().plus(time));
    }

    pub inline fn frequency() microbe.Frequency {
        return chip.timing.get_microtick_frequency();
    }
};

fn parse_duration(comptime T: type, comptime time: anytype, comptime tick_frequency: microbe.Frequency) T {
    var extra: T = 0;
    inline for (@typeInfo(@TypeOf(time)).@"struct".field_names) |field_name| {
        const v: comptime_int = @field(time, field_name);
        extra +%= if (std.mem.eql(u8, field_name, "minutes"))
            v * 60 * tick_frequency.hz()
        else if (std.mem.eql(u8, field_name, "seconds"))
            v * tick_frequency.hz()
        else if (std.mem.eql(u8, field_name, "ms") or std.mem.eql(u8, field_name, "milliseconds") or std.mem.eql(u8, field_name, "millis"))
            @divFloor((v * tick_frequency.hz() + 500), 1000)
        else if (std.mem.eql(u8, field_name, "us") or std.mem.eql(u8, field_name, "microseconds") or std.mem.eql(u8, field_name, "micros"))
            @divFloor((v * tick_frequency.hz() + 500000), 1000000)
        else if (std.mem.eql(u8, field_name, "ticks"))
            v
        else
            @compileError("Unrecognized field!");
    }
    return @max(1, extra);
}

const chip = @import("chip");
const microbe = @import("microbe.zig");
const std = @import("std");
