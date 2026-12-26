pub const Config = struct {
    microtick: struct {
        frequency: Frequency,
    } = .{ .period_ns = .init_mhz(1) },

    tick: ?struct {
        frequency: Frequency,
    } = .{ .frequency = .init_hz(100) },
};

pub const Parsed_Config = Config;

pub fn get_config() Parsed_Config {
    return comptime if (@hasDecl(root, "clocks")) parse_config(root.clocks) else reset_config;
}

pub const reset_config = parse_config(.{});

pub fn parse_config(comptime config: Config) Parsed_Config {
    return config;
}

pub fn print_config(comptime config: Parsed_Config, writer: *std.Io.Writer) !void {
    try writer.writeAll("\nMicrotick\n");
    try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{config.microtick.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{config.microtick.frequency.period_ns()}));

    if (config.tick) |tick| {
        try writer.writeAll("\nTick\n");
        try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{tick.frequency}));
        try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{tick.frequency.period_ns()}));
    }
}

/// This contains all the steps that might potentially be necessary to change
/// from one Parsed_Config to another, or to set up the initial Parsed_Config.
/// It's generated at comptime so that the run() function optimizes to just the necessary operations.
const Config_Change = struct {
    pub inline fn run(comptime self: Config_Change) void {
        _ = self;
        @compileError("TODO");
    }
};

pub fn init() void {
    const ch = comptime change: {
        var cc = Config_Change{};
        const config = get_config();
        _ = &cc;
        _ = config;
        if (@compileError("TODO")) break :change cc;
    };
    ch.run();
}

pub fn apply_config(comptime config: anytype, comptime previous_config: anytype) void {
    const parsed = comptime if (@TypeOf(config) == Parsed_Config) config else parse_config(config);
    const previous_parsed = comptime if (@TypeOf(previous_config) == Parsed_Config) previous_config else parse_config(previous_config);
    apply_parsed_config(parsed, previous_parsed);
}

fn apply_parsed_config(comptime parsed: Parsed_Config, comptime old: Parsed_Config) void {
    _ = old;
    _ = parsed;
    comptime change: {
        var cc = Config_Change{};
        _ = &cc;
        if (@compileError("TODO")) break :change cc;
    }
    .run();
}

const Pad_ID = @import("../chip.zig").Pad_ID;
const Frequency = microbe.Frequency;
const microbe = @import("microbe");
const root = @import("root");
const std = @import("std");
