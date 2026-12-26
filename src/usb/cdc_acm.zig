/// Note this file is focused on basic CDC ACM interfaces for UART emulation.
/// It will not help much with creating a CDC networking device.
///
/// Standard CDC-ACM headers:
///
/// Interface_Association: class.control_interface, 2 interfaces
/// Interface: class.control_interface, 1 endpoint
/// Header_Descriptor
/// Call_Management_Descriptor
/// Abstract_Control_Management_Descriptor
/// Union_Descriptor
/// Endpoint: control endpoint, in, interrupt, 10-16ms polling
/// Interface: class.data_interface, 2 endpoints
/// Endpoint: data endpoint, in, bulk
/// Endpoint: data endpoint, out, bulk
pub const class = struct {
    pub const control_interface: classes.Info = .{
        .class = Class.cdc,
        .subclass = @fromBackingInt(@intCast(2)), // abstract control model
        .protocol = @fromBackingInt(@intCast(1)), // AT commands (V.250)
    };
    pub const data_interface: classes.Info = .{
        .class = Class.cdc_data,
        .subclass = .zero,
        .protocol = .zero, //@fromBackingInt(0x32), // Transparent
    };
};

pub const Header_Descriptor = packed struct(u40) {
    _len: u8 = @bitSizeOf(@This()) / 8,
    _kind: descriptor.Kind = interface_descriptor,
    _subkind: Descriptor_Subkind = .header,
    cdc_version: descriptor.Version = .{ .major = 1, .minor = 2 },

    pub fn asBytes(self: *const @This()) []const u8 {
        return descriptor.asBytes(self);
    }
};

pub const Call_Management_Descriptor = packed struct(u40) {
    _len: u8 = @bitSizeOf(@This()) / 8,
    _kind: descriptor.Kind = interface_descriptor,
    _subkind: Descriptor_Subkind = .call_management,
    device_handles_call_management: bool = false,
    can_transfer_call_management_over_data_interface: bool = true,
    _reserved: u6 = 0,
    data_interface_index: u8, // zero-based index of the data interface within this configuration

    pub fn asBytes(self: *const @This()) []const u8 {
        return descriptor.asBytes(self);
    }
};

pub const Abstract_Control_Management_Descriptor = packed struct(u32) {
    _len: u8 = @bitSizeOf(@This()) / 8,
    _kind: descriptor.Kind = interface_descriptor,
    _subkind: Descriptor_Subkind = .abstract_control_management,
    supports_feature_requests: bool = false,
    supports_line_requests: bool = true,
    supports_send_break_request: bool = false,
    supports_network_connection_notification: bool = false,
    _reserved: u4 = 0,

    pub fn asBytes(self: *const @This()) []const u8 {
        return descriptor.asBytes(self);
    }
};

pub const Union_Descriptor = packed struct(u40) {
    _len: u8 = @bitSizeOf(@This()) / 8,
    _kind: descriptor.Kind = interface_descriptor,
    _subkind: Descriptor_Subkind = .@"union",
    control_interface_index: u8, // zero-based index of the control interface within this configuration
    data_interface_index: u8, // zero-based index of the data interface within this configuration

    pub fn asBytes(self: *const @This()) []const u8 {
        return descriptor.asBytes(self);
    }
};

const interface_descriptor: descriptor.Kind = @fromBackingInt(@intCast(0x24));

pub const Descriptor_Subkind = enum(u8) {
    header = 0,
    call_management = 1,
    abstract_control_management = 2,
    @"union" = 6,
};

pub const Line_Coding = packed struct(u56) {
    baud_rate: u32,
    stop_bits: enum(u8) {
        one = 0,
        one_and_half = 1,
        two = 2,
    },
    parity: enum(u8) {
        none = 0,
        odd = 1,
        even = 2,
        mark = 3,
        space = 4,
    },
    data_bits: enum(u8) {
        five = 5,
        six = 6,
        seven = 7,
        eight = 8,
        sixteen = 16,
    },
};

pub const Control_Line_State = packed struct(u16) {
    dtr: bool,
    rts: bool,
    _reserved: u14 = 0,
};

pub const Serial_State = packed struct(u16) {
    dcd: bool = false,
    dsr: bool = false,
    break_detected: bool = false,
    ri: bool = false,
    framing_error: bool = false,
    parity_error: bool = false,
    overrun: bool = false,
    _reserved: u9 = 0,
};

pub const requests = struct {
    pub const send_encapsulated_command = request(0); // required
    pub const get_encapsulated_response = request(1); // required
    pub const set_comm_feature = request(2);
    pub const get_comm_feature = request(3);
    pub const clear_comm_feature = request(4);
    pub const set_line_coding = request(0x20);
    pub const get_line_coding = request(0x21);
    pub const set_control_line_state = request(0x22);
    pub const send_break = request(0x23);

    fn request(comptime num: comptime_int) usb.Setup_Request_Kind {
        return @fromBackingInt(@intCast(num));
    }
};

pub const notifications = struct {
    // These are sent on the communications interface's in endpoint

    pub fn network_connection(interface_index: u8, connected: bool) usb.Setup_Packet {
        var payload: u32 = interface_index;
        payload <<= 16;
        payload |= @intFromBool(connected);
        return .{
            .target = .interface,
            .kind = .class,
            .direction = .in,
            .request = @fromBackingInt(@intCast(0)),
            .payload = payload,
            .data_len = 0,
        };
    }
    pub fn response_available(interface_index: u8) usb.Setup_Packet {
        var payload: u32 = interface_index;
        payload <<= 16;
        return .{
            .target = .interface,
            .kind = .class,
            .direction = .in,
            .request = @fromBackingInt(@intCast(1)),
            .payload = payload,
            .data_len = 0,
        };
    }

    pub fn serial_state(interface_index: u8, state: Serial_State) Serial_State_Notification {
        var payload: u32 = interface_index;
        payload <<= 16;
        return .{
            .setup = .{
                .target = .interface,
                .kind = .class,
                .direction = .in,
                .request = @fromBackingInt(@intCast(0x20)),
                .payload = payload,
                .data_len = 2,
            },
            .state = state,
        };
    }
    pub const Serial_State_Notification = packed struct(u80) {
        setup: usb.Setup_Packet,
        state: Serial_State,
    };
};

pub const UART_Config = struct {
    communications_interface_index: u8,
    max_out_packet_size: u8,
    max_in_packet_size: u8,
    ignore_encapsulated_commands: bool,
    blocking_io_timeout_frames: u11 = 100,
};
pub fn UART(comptime USB_Config: type, comptime config: UART_Config) type {
    return struct {
        const Self = @This();
        pub const Data_Type = u8;

        pub const Read_Error = error{WouldBlock};
        pub const Write_Error = error{ Disconnected, WouldBlock };

        usb: *usb.USB(USB_Config),
        reader: std.Io.Reader,
        read_error: ?Read_Error,
        writer: std.Io.Writer,
        write_error: ?Write_Error,
        out_buf: [config.max_out_packet_size]u8,
        out_buf_begin: u8,
        out_buf_end: u8,
        in_buf: [config.max_in_packet_size]u8,
        in_buf_begin: u8,
        in_buf_end: u8,
        encapsulated_buf: []u8,
        encapsulated: union(enum) {
            none,
            command: []const u8,
            response: []const u8,
        },
        control_line_state: Control_Line_State,
        line_coding: Line_Coding,
        serial_state: Serial_State,
        last_io_activity_frame: u11,

        pub fn init(usb_ptr: *usb.USB(USB_Config), reader_buf: []u8, writer_buf: []u8, encapsulated_buf: []u8) Self {
            return .{
                .usb = usb_ptr,
                .reader = .{
                    .vtable = &reader_vtable_blocking,
                    .buffer = reader_buf,
                    .seek = 0,
                    .end = 0,
                },
                .read_error = null,
                .writer = .{
                    .vtable = &writer_vtable_blocking,
                    .buffer = writer_buf,
                    .end = 0,
                },
                .write_error = null,
                .out_buf = undefined,
                .out_buf_begin = 0,
                .out_buf_end = 0,
                .in_buf = undefined,
                .in_buf_begin = 0,
                .in_buf_end = 0,
                .encapsulated_buf = encapsulated_buf,
                .encapsulated = .none,
                .control_line_state = .{
                    .dtr = false,
                    .rts = false,
                },
                .line_coding = .{
                    .baud_rate = 0,
                    .stop_bits = .one,
                    .parity = .none,
                    .data_bits = .eight,
                },
                .serial_state = .{
                    ._reserved = 1,
                },
                .last_io_activity_frame = usb_ptr.frame_number,
            };
        }

        pub fn set_reader_mode(self: *Self, mode: microbe.IO_Overflow_Mode) microbe.IO_Overflow_Mode {
            const prev: microbe.IO_Overflow_Mode = if (self.reader.vtable == &reader_vtable_blocking) .block else if (self.reader.vtable == &reader_vtable_nonblocking) .truncate else .err;
            self.reader.vtable = switch (mode) {
                .block => &reader_vtable_blocking,
                .err => &reader_vtable_erroring,
                .truncate => &reader_vtable_nonblocking,
            };
            return prev;
        }

        pub fn set_writer_mode(self: *Self, mode: microbe.IO_Overflow_Mode) microbe.IO_Overflow_Mode {
            const prev: microbe.IO_Overflow_Mode = if (self.writer.vtable == &writer_vtable_blocking) .block else if (self.writer.vtable == &writer_vtable_nonblocking) .truncate else .err;
            self.writer.vtable = switch (mode) {
                .block => &writer_vtable_blocking,
                .err => &writer_vtable_erroring,
                .truncate => &writer_vtable_nonblocking,
            };
            return prev;
        }

        pub fn set_dcd(self: *Self, dcd: bool) void {
            if (dcd != self.serial_state.dcd) {
                self.serial_state.dcd = dcd;
                self.serial_state._reserved = 1;
            }
        }
        pub fn set_dsr(self: *Self, dsr: bool) void {
            if (dsr != self.serial_state.dsr) {
                self.serial_state.dsr = dsr;
                self.serial_state._reserved = 1;
            }
        }
        pub fn set_ri(self: *Self, ri: bool) void {
            if (ri != self.serial_state.ri) {
                self.serial_state.ri = ri;
                self.serial_state._reserved = 1;
            }
        }

        pub fn notify_break_detected(self: *Self) void {
            self.serial_state.break_detected = true;
            self.serial_state._reserved = 1;
        }
        pub fn notify_framing_error(self: *Self) void {
            self.serial_state.framing_error = true;
            self.serial_state._reserved = 1;
        }
        pub fn notify_parity_error(self: *Self) void {
            self.serial_state.parity_error = true;
            self.serial_state._reserved = 1;
        }
        pub fn notify_overrun(self: *Self) void {
            self.serial_state.overrun = true;
            self.serial_state._reserved = 1;
        }

        pub fn ready_for_out_packet(self: *Self) bool {
            self.last_io_activity_frame = self.usb.frame_number;
            return self.out_buf_begin == self.out_buf_end;
        }

        pub fn ready_for_in_packet(self: *Self) bool {
            self.last_io_activity_frame = self.usb.frame_number;
            return self.in_buf_begin != self.in_buf_end;
        }

        pub fn notification_pending(self: *Self) bool {
            return self.encapsulated == .response or self.serial_state._reserved != 0;
        }

        // Call this from your main loop to ensure reader/writer buffers are filled/drained as quickly as possible
        // Ideally call just before main `usb.update();`
        pub fn update(self: *Self) void {
            if (self.writer.end > 0 and self.in_buf_end - self.in_buf_begin < self.in_buf.len) {
                self.rebase_in_buf();
                const bytes = self.append_in_buf(self.writer.buffered());
                const end = self.writer.end;
                if (bytes < end) {
                    @memmove(self.writer.buffer[0 .. end - bytes], self.writer.buffer[bytes..end]);
                    self.writer.end = end - bytes;
                } else {
                    self.writer.end = 0;
                }
            }
            if (self.reader.end < self.reader.buffer.len and self.out_buf_end > self.out_buf_begin) {
                const reader_bytes_available = self.reader.buffer.len - self.reader.end;
                const out_bytes_available = self.out_buf_end - self.out_buf_begin;
                const bytes = @min(reader_bytes_available, out_bytes_available);
                @memcpy(self.reader.buffer[self.reader.end..][0..bytes], self.out_buf[self.out_buf_begin..][0..bytes]);
                self.out_buf_begin += bytes;
                self.reader.end += bytes;
            }
            if (self.check_io_timeout()) {
                self.last_io_activity_frame = self.usb.frame_number -% config.blocking_io_timeout_frames;
            }
        }

        fn check_io_timeout(self: *const Self) bool {
            return self.usb.frame_number -% self.last_io_activity_frame > config.blocking_io_timeout_frames;
        }

        /// Note this implementation ignores all the optional requests.
        /// The response available notification can be sent when the received_encapsulated_command field is set (then unset it)
        pub fn handle_setup(self: *Self, setup: usb.Setup_Packet) bool {
            if (setup.kind != .class or setup.target != .interface) return false;

            const payload: packed struct(u32) {
                _reserved: u16,
                interface: u16,
            } = @bitCast(setup.payload);
            if (payload.interface != config.communications_interface_index) return false;

            switch (setup.request) {
                requests.send_encapsulated_command => if (setup.direction == .out) {
                    log.info("send_gencapsulated_command", .{});
                    self.usb.setup_transfer_out(setup.data_len);
                    return true;
                },
                requests.get_encapsulated_response => if (setup.direction == .in) {
                    log.info("get_gencapsulated_response", .{});
                    switch (self.encapsulated) {
                        .response => |buf| self.usb.setup_transfer_in_data(buf),
                        .none, .command => self.usb.setup_transfer_in(0), // host is misbehaving
                    }
                    self.encapsulated = .none;
                    return true;
                },
                requests.set_line_coding => if (setup.direction == .out) {
                    log.info("set_line_coding", .{});
                    self.usb.setup_transfer_out(setup.data_len);
                    return true;
                },
                requests.get_line_coding => if (setup.direction == .in) {
                    log.info("get_line_coding", .{});
                    self.usb.setup_transfer_in_data(microbe.bytes(&self.line_coding));
                    return true;
                },
                requests.set_control_line_state => if (setup.direction == .out) {
                    log.info("set_control_line_state", .{});
                    self.usb.setup_transfer_in(0);
                    const value: u16 = @truncate(setup.payload);
                    self.control_line_state = @bitCast(value);
                    return true;
                },
                else => {},
            }
            return false;
        }

        pub fn handle_setup_out_buffer(self: *Self, setup: usb.Setup_Packet, offset: u16, data: []const volatile u8, final_buffer: bool) bool {
            if (setup.kind != .class) return false;
            switch (setup.request) {
                requests.send_encapsulated_command => {
                    const buf = self.encapsulated_buf[0..@min(self.encapsulated_buf.len, offset + data.len)];
                    @memcpy(buf[@min(buf.len, offset)..], data.ptr);
                    if (final_buffer) {
                        if (config.ignore_encapsulated_commands) {
                            self.encapsulated = .{ .response = "" };
                        } else {
                            self.encapsulated = .{ .command = self.encapsulated_buf[0..@min(self.encapsulated_buf.len, setup.data_len)] };
                        }
                        log.debug("received encapsulated command: {X}", .{buf});
                    }
                    return true;
                },
                requests.set_line_coding => {
                    if (offset == 0 and data.len == microbe.size_bytes_exact(Line_Coding) and final_buffer == true) {
                        @memcpy(microbe.bytes(&self.line_coding).ptr, @volatileCast(data));
                        log.debug("line coding updated: {any}", .{self.line_coding});
                    }
                    return true;
                },
                else => return false,
            }
        }

        pub fn handle_out_buffer(self: *Self, data: []const volatile u8) void {
            std.debug.assert(self.out_buf_begin == self.out_buf_end);
            std.debug.assert(data.len <= config.max_out_packet_size);
            @memcpy(self.out_buf[0..data.len], data);
            self.out_buf_begin = 0;
            self.out_buf_end = @intCast(data.len);
        }

        pub fn get_in_buffer(self: *Self, max_bytes: u16) []const u8 {
            const bytes = @min(max_bytes, self.in_buf_end - self.in_buf_begin);
            const buf = self.in_buf[self.in_buf_begin..][0..bytes];
            self.in_buf_begin += bytes;
            return buf;
        }

        pub fn fill_notification_buffer(self: *Self, data: []u8) u16 {
            if (self.serial_state._reserved != 0) {
                self.serial_state._reserved = 0;
                const result = usb.cdc_acm.notifications.serial_state(config.communications_interface_index, self.serial_state);
                std.debug.assert(data.len >= @sizeOf(@TypeOf(result)));
                @memcpy(data.ptr, microbe.bytes(&result));
                self.serial_state.break_detected = false;
                self.serial_state.framing_error = false;
                self.serial_state.parity_error = false;
                self.serial_state.overrun = false;
                return microbe.size_bytes_exact(@TypeOf(result));
            } else if (self.encapsulated == .response) {
                const result = usb.cdc_acm.notifications.response_available(config.communications_interface_index);
                std.debug.assert(data.len >= @sizeOf(@TypeOf(result)));
                @memcpy(data.ptr, microbe.bytes(&result));
                return microbe.size_bytes_exact(@TypeOf(result));
            }
            return 0;
        }

        const reader_vtable_blocking: std.Io.Reader.VTable = .{
            .stream = &stream_blocking,
        };
        fn stream_blocking(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("reader", r));

            while (self.out_buf_begin == self.out_buf_end) {
                if (self.usb.state == .disconnected or self.check_io_timeout()) {
                    return error.EndOfStream;
                }
                self.usb.update();
            }

            const buf = limit.slice(self.out_buf[self.out_buf_begin..self.out_buf_end]);
            const bytes_written = try w.write(buf);
            self.out_buf_begin = @intCast(self.out_buf_begin + bytes_written);
            return bytes_written;
        }

        const reader_vtable_erroring: std.Io.Reader.VTable = .{
            .stream = &stream_erroring,
        };
        fn stream_erroring(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("reader", r));

            while (self.out_buf_begin == self.out_buf_end) {
                self.read_err = error.WouldBlock;
                return error.ReadFailed;
            }

            const buf = limit.slice(self.out_buf[self.out_buf_begin..self.out_buf_end]);
            const bytes_written = try w.write(buf);
            self.out_buf_begin = @intCast(self.out_buf_begin + bytes_written);
            return bytes_written;
        }

        const reader_vtable_nonblocking: std.Io.Reader.VTable = .{
            .stream = &stream_nonblocking,
        };
        fn stream_nonblocking(r: *std.Io.Reader, w: *std.Io.Writer, limit: std.Io.Limit) std.Io.Reader.StreamError!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("reader", r));

            if (self.in_buf_begin == self.in_buf_end) {
                return error.EndOfStream;
            }

            const buf = limit.slice(self.out_buf[self.out_buf_begin..self.out_buf_end]);
            const bytes_written = try w.write(buf);
            self.out_buf_begin = @intCast(self.out_buf_begin + bytes_written);
            return bytes_written;
        }

        const writer_vtable_blocking: std.Io.Writer.VTable = .{
            .drain = &drain_blocking,
        };
        fn drain_blocking(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("writer", w));

            var buffered = w.buffered();
            defer {
                @memmove(w.buffer[0..buffered.len], buffered);
                w.end = buffered.len;
            }
            while (buffered.len > 0) {
                while (self.in_buf_end == self.in_buf.len and self.in_buf_begin != self.in_buf_end) {
                    if (self.usb.state == .disconnected or self.check_io_timeout()) {
                        self.write_error = error.Disconnected;
                        return error.WriteFailed;
                    }
                    self.usb.update();
                }
                self.rebase_in_buf();
                buffered = buffered[self.append_in_buf(buffered)..];
            }

            if (data.len == 1 and (data[0].len == 0 or splat == 0)) return 0;

            while (self.in_buf_end == self.in_buf.len and self.in_buf_begin != self.in_buf_end) {
                if (self.usb.state == .disconnected or self.check_io_timeout()) {
                    self.write_error = error.Disconnected;
                    return error.WriteFailed;
                }
                self.usb.update();
            }
            self.rebase_in_buf();

            var bytes_written: usize = 0;
            for (data[0 .. data.len - 1]) |buf| {
                const bytes = self.append_in_buf(buf);
                if (bytes == 0) return bytes_written;
                bytes_written += bytes;
            }

            const splat_data = data[data.len - 1];
            if (splat_data.len > 0) {
                for (0..splat) |_| {
                    const bytes = self.append_in_buf(splat_data);
                    if (bytes == 0) return bytes_written;
                    bytes_written += bytes;
                }
            }

            return bytes_written;
        }

        const writer_vtable_erroring: std.Io.Writer.VTable = .{
            .drain = &drain_erroring,
        };
        fn drain_erroring(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("writer", w));

            var buffered = w.buffered();
            defer {
                @memmove(w.buffer[0..buffered.len], buffered);
                w.end = buffered.len;
            }
            if (buffered.len > 0) {
                if (self.in_buf_end == self.in_buf.len and self.in_buf_begin != self.in_buf_end) {
                    self.write_error = error.WouldBlock;
                    return error.WriteFailed;
                }
                self.rebase_in_buf();
                buffered = buffered[self.append_in_buf(buffered)..];
                if (buffered.len > 0) {
                    self.write_error = error.WouldBlock;
                    return error.WriteFailed;
                }
            }

            if (data.len == 1 and (data[0].len == 0 or splat == 0)) return 0;

            if (self.in_buf_end == self.in_buf.len and self.in_buf_begin != self.in_buf_end) {
                self.write_error = error.WouldBlock;
                return error.WriteFailed;
            }
            self.rebase_in_buf();

            var bytes_written: usize = 0;
            for (data[0 .. data.len - 1]) |buf| {
                const bytes = self.append_in_buf(buf);
                if (bytes == 0) return bytes_written;
                bytes_written += bytes;
            }

            const splat_data = data[data.len - 1];
            if (splat_data.len > 0) {
                for (0..splat) |_| {
                    const bytes = self.append_in_buf(splat_data);
                    if (bytes == 0) return bytes_written;
                    bytes_written += bytes;
                }
            }

            return bytes_written;
        }

        const writer_vtable_nonblocking: std.Io.Writer.VTable = .{
            .drain = &drain_nonblocking,
        };
        fn drain_nonblocking(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
            const self: *@This() = @alignCast(@fieldParentPtr("writer", w));

            if (w.end > 0) {
                self.rebase_in_buf();
                self.append_in_buf_or_discard(w.buffered());
                w.end = 0;
            }

            if (data.len == 1 and (data[0].len == 0 or splat == 0)) return 0;

            self.rebase_in_buf();

            var bytes_written: usize = 0;
            for (data[0 .. data.len - 1]) |buf| {
                self.append_in_buf_or_discard(buf);
                bytes_written += buf.len;
            }

            const splat_data = data[data.len - 1];
            if (splat_data.len > 0) {
                for (0..splat) |_| {
                    self.append_in_buf_or_discard(splat_data);
                    bytes_written += splat_data.len;
                }
            }

            return bytes_written;
        }

        fn rebase_in_buf(self: *@This()) void {
            if (self.in_buf_begin == self.in_buf_end) {
                self.in_buf_begin = 0;
                self.in_buf_end = 0;
            } else if (self.in_buf_begin > 0) {
                const bytes = self.in_buf_end - self.in_buf_begin;
                @memmove(self.in_buf[0..bytes], self.in_buf[self.in_buf_begin..self.in_buf_end]);
                self.in_buf_begin = 0;
                self.in_buf_end = bytes;
            }
        }

        fn append_in_buf(self: *@This(), buf: []const u8) usize {
            const in = self.in_buf[self.in_buf_end..];
            const bytes = @min(in.len, buf.len);
            @memcpy(in[0..bytes], buf[0..bytes]);
            self.in_buf_end += @intCast(bytes);
            return bytes;
        }

        fn append_in_buf_or_discard(self: *@This(), buf: []const u8) void {
            const in = self.in_buf[self.in_buf_end..];
            const bytes = @min(in.len, buf.len);
            @memcpy(in[0..bytes], buf[0..bytes]);
            self.in_buf_end += @intCast(bytes);
        }
    };
}

const log = std.log.scoped(.cdc_acm);

const Class = classes.Class;
const Subclass = classes.Subclass;
const Protocol = classes.Protocol;
const classes = @import("classes.zig");
const descriptor = @import("descriptor.zig");
const usb = @import("../usb.zig");
const microbe = @import("../microbe.zig");
const std = @import("std");
