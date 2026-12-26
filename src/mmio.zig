pub const Access_Type = enum { rw, r, w };

pub fn MMIO(comptime T: type, comptime access: Access_Type) type {
    const size = @bitSizeOf(T);

    if ((size % 8) != 0) {
        @compileError("size must be divisible by 8!");
    }

    if (!std.math.isPowerOfTwo(size / 8)) {
        @compileError("size must encode a power of two number of bytes!");
    }

    return switch (access) {
        .rw => if (@typeInfo(@TypeOf(T)) == .int) MMIO_RW_Int(T) else MMIO_RW(T),
        .r => MMIO_R(T),
        .w => MMIO_W(T),
    };
}

fn MMIO_RW(comptime T: type) type {
    return extern struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        rt: extern struct {
            const RT_Self = @This();

            raw: Raw_Type,

            pub inline fn read(self: *volatile RT_Self) Type {
                return from_int(self.raw);
            }

            pub inline fn write(self: *volatile RT_Self, val: Type) void {
                self.raw = to_int(val);
            }

            pub inline fn rmw(self: *volatile RT_Self) RMW_Unsynchronized_RT(T) {
                return .init(&self.raw);
            }

            pub inline fn rmw_exclusive(self: *volatile RT_Self) RMW_Exclusive_RT(T) {
                return .init(&self.raw);
            }

            pub inline fn modify(self: *volatile RT_Self, comptime fields: anytype) void {
                comptime var bits_to_set = from_int(@as(Raw_Type, 0));
                comptime var bits_to_clear = from_int(~@as(Raw_Type, 0));
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(bits_to_set, field_name) = @field(fields, field_name);
                    @field(bits_to_clear, field_name) = @field(fields, field_name);
                }
                var val = self.raw;
                val |= comptime to_int(bits_to_set);
                val &= comptime to_int(bits_to_clear);
                self.raw = val;
            }

            pub inline fn modify_rt(self: *volatile RT_Self, fields: anytype) void {
                var val = self.read();
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(val, field_name) = @field(fields, field_name);
                }
                self.write(val);
            }

            pub inline fn modify_exclusive(self: *volatile RT_Self, comptime fields: anytype) void {
                comptime var bits_to_set = from_int(@as(Raw_Type, 0));
                comptime var bits_to_clear = from_int(~@as(Raw_Type, 0));
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(bits_to_set, field_name) = @field(fields, field_name);
                    @field(bits_to_clear, field_name) = @field(fields, field_name);
                }
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= comptime to_int(bits_to_set);
                    raw &= comptime to_int(bits_to_clear);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn modify_exclusive_rt(self: *volatile RT_Self, fields: anytype) void {
                var r = self.rmw_exclusive();
                while (true) {
                    inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                        @field(r.value, field_name) = @field(fields, field_name);
                    }
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn toggle_bits(self: *volatile RT_Self, comptime fields: anytype) void {
                const bits_to_toggle = comptime get_bit_mask(fields);
                var val = self.raw;
                val ^= bits_to_toggle;
                self.raw = val;
            }

            pub inline fn toggle_bits_exclusive(self: *volatile RT_Self, comptime fields: anytype) void {
                const bits_to_toggle = comptime get_bit_mask(fields);
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw ^= bits_to_toggle;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn clear_bits(self: *volatile RT_Self, comptime fields: anytype) void {
                const bits_to_clear = comptime get_bit_mask(fields);
                var val = self.raw;
                val &= ~bits_to_clear;
                self.raw = val;
            }

            pub inline fn clear_bits_exclusive(self: *volatile RT_Self, comptime fields: anytype) void {
                const bits_to_clear = comptime get_bit_mask(fields);
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw &= ~bits_to_clear;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn set_bits(self: *volatile RT_Self, comptime fields: anytype) void {
                const bits_to_set = comptime get_bit_mask(fields);
                var val = self.raw;
                val |= bits_to_set;
                self.raw = val;
            }

            pub inline fn set_bits_exclusive(self: *volatile RT_Self, comptime fields: anytype) void {
                const bits_to_set = comptime get_bit_mask(fields);
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= bits_to_set;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        },

        pub inline fn read(comptime self: *volatile Self) Type {
            return from_int(self.rt.raw);
        }

        pub inline fn write(comptime self: *volatile Self, val: Type) void {
            self.rt.raw = to_int(val);
        }

        pub inline fn rmw(comptime self: *volatile Self) RMW_Unsynchronized(T, &self.rt.raw) {
            return .init();
        }

        pub inline fn rmw_exclusive(comptime self: *volatile Self) RMW_Exclusive(T, &self.rt.raw) {
            return .init();
        }

        pub inline fn modify(comptime self: *volatile Self, comptime fields: anytype) void {
            comptime var fields_to_set = from_int(@as(Raw_Type, 0));
            comptime var fields_to_clear = from_int(~@as(Raw_Type, 0));
            inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                @field(fields_to_set, field_name) = @field(fields, field_name);
                @field(fields_to_clear, field_name) = @field(fields, field_name);
            }
            const bits_to_set = comptime to_int(fields_to_set);
            const bits_to_clear = comptime ~to_int(fields_to_clear);

            if (bits_to_clear == 0) {
                if (bits_to_set == 0) return;

                if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                    chip.atomic_set_register_bits(&self.rt.raw, bits_to_set);
                } else {
                    var val = self.rt.raw;
                    val |= bits_to_set;
                    self.rt.raw = val;
                }
            } else if (bits_to_set == 0) {
                if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                    chip.atomic_clear_register_bits(&self.rt.raw, bits_to_clear);
                } else {
                    var val = self.rt.raw;
                    val &= ~bits_to_clear;
                    self.rt.raw = val;
                }
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                chip.atomic_set_clear_register_bits(&self.rt.raw, bits_to_set, bits_to_clear);
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits) and chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, bits_to_set);
                chip.atomic_clear_register_bits(&self.rt.raw, bits_to_clear);
            } else {
                var val = self.rt.raw;
                val |= bits_to_set;
                val &= ~bits_to_clear;
                self.rt.raw = val;
            }
        }

        pub inline fn modify_rt(comptime self: *volatile Self, fields: anytype) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                var fields_to_set = from_int(@as(Raw_Type, 0));
                var fields_to_clear = from_int(~@as(Raw_Type, 0));
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(fields_to_set, field_name) = @field(fields, field_name);
                    @field(fields_to_clear, field_name) = @field(fields, field_name);
                }
                const bits_to_set = to_int(fields_to_set);
                const bits_to_clear = ~to_int(fields_to_clear);
                chip.atomic_set_clear_register_bits(&self.rt.raw, bits_to_set, bits_to_clear);
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits) and chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                var fields_to_set = from_int(@as(Raw_Type, 0));
                var fields_to_clear = from_int(~@as(Raw_Type, 0));
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(fields_to_set, field_name) = @field(fields, field_name);
                    @field(fields_to_clear, field_name) = @field(fields, field_name);
                }
                const bits_to_set = to_int(fields_to_set);
                const bits_to_clear = ~to_int(fields_to_clear);
                chip.atomic_set_register_bits(&self.rt.raw, bits_to_set);
                chip.atomic_clear_register_bits(&self.rt.raw, bits_to_clear);
            } else {
                var val = self.read();
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(val, field_name) = @field(fields, field_name);
                }
                self.write(val);
            }
        }

        pub inline fn modify_exclusive(comptime self: *volatile Self, comptime fields: anytype) void {
            comptime var fields_to_set = from_int(@as(Raw_Type, 0));
            comptime var fields_to_clear = from_int(~@as(Raw_Type, 0));
            inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                @field(fields_to_set, field_name) = @field(fields, field_name);
                @field(fields_to_clear, field_name) = @field(fields, field_name);
            }
            const bits_to_set = comptime to_int(fields_to_set);
            const bits_to_clear = comptime ~to_int(fields_to_clear);

            if (bits_to_clear == 0) {
                if (bits_to_set == 0) return;

                if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                    chip.atomic_set_register_bits(&self.rt.raw, bits_to_set);
                } else {
                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw |= bits_to_set;
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                }
            } else if (bits_to_set == 0) {
                if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                    chip.atomic_clear_register_bits(&self.rt.raw, bits_to_clear);
                } else {
                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw &= ~bits_to_clear;
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                }
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                chip.atomic_set_clear_register_bits(&self.rt.raw, bits_to_set, bits_to_clear);
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= bits_to_set;
                    raw &= ~bits_to_clear;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn modify_exclusive_rt(comptime self: *volatile Self, fields: anytype) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                var fields_to_set = from_int(@as(Raw_Type, 0));
                var fields_to_clear = from_int(~@as(Raw_Type, 0));
                inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                    @field(fields_to_set, field_name) = @field(fields, field_name);
                    @field(fields_to_clear, field_name) = @field(fields, field_name);
                }
                const bits_to_set = to_int(fields_to_set);
                const bits_to_clear = ~to_int(fields_to_clear);
                chip.atomic_set_clear_register_bits(&self.rt.raw, bits_to_set, bits_to_clear);
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    inline for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                        @field(r.value, field_name) = @field(fields, field_name);
                    }
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn toggle_bits(comptime self: *volatile Self, comptime fields: anytype) void {
            const bits_to_toggle = comptime get_bit_mask(fields);
            if (comptime chip.register_has_atomic(&self.rt.raw, .toggle_bits)) {
                chip.atomic_toggle_register_bits(&self.rt.raw, bits_to_toggle);
            } else {
                var val = self.rt.raw;
                val ^= bits_to_toggle;
                self.rt.raw = val;
            }
        }

        pub inline fn toggle_bits_exclusive(comptime self: *volatile Self, comptime fields: anytype) void {
            const bits_to_toggle = comptime get_bit_mask(fields);
            if (comptime chip.register_has_atomic(&self.rt.raw, .toggle_bits)) {
                chip.atomic_toggle_register_bits(&self.rt.raw, bits_to_toggle);
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw ^= bits_to_toggle;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn clear_bits(comptime self: *volatile Self, comptime fields: anytype) void {
            const bits_to_clear = comptime get_bit_mask(fields);
            if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_clear_register_bits(&self.rt.raw, bits_to_clear);
            } else {
                var val = self.rt.raw;
                val &= ~bits_to_clear;
                self.rt.raw = val;
            }
        }

        pub inline fn clear_bits_exclusive(comptime self: *volatile Self, comptime fields: anytype) void {
            const bits_to_clear = comptime get_bit_mask(fields);
            if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_clear_register_bits(&self.rt.raw, bits_to_clear);
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw &= ~bits_to_clear;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn set_bits(comptime self: *volatile Self, comptime fields: anytype) void {
            const bits_to_set = comptime get_bit_mask(fields);
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, bits_to_set);
            } else {
                var val = self.rt.raw;
                val |= bits_to_set;
                self.rt.raw = val;
            }
        }

        pub inline fn set_bits_exclusive(comptime self: *volatile Self, comptime fields: anytype) void {
            const bits_to_set = comptime get_bit_mask(fields);
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, bits_to_set);
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= bits_to_set;
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub fn get_bit_mask(comptime fields: anytype) Raw_Type {
            return comptime bits: {
                var ones = from_int(@as(Raw_Type, 0));
                if (@TypeOf(fields) == Type) {
                    ones = fields;
                } else switch (@typeInfo(@TypeOf(fields))) {
                    .@"struct" => |info| {
                        if (info.is_tuple) {
                            for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                                const Field_Type = @TypeOf(@field(ones, field_name));
                                const Raw_Field_Type = @Int(.unsigned, @bitSizeOf(Field_Type));
                                @field(ones, field_name) = microbe.from_int(Field_Type, ~@as(Raw_Field_Type, 0));
                            }
                        } else {
                            for (@typeInfo(@TypeOf(fields)).@"struct".field_names) |field_name| {
                                @field(ones, field_name) = @field(fields, field_name);
                            }
                        }
                    },
                    .enum_literal => {
                        const field = @tagName(fields);
                        const Field_Type = @TypeOf(@field(ones, field));
                        const Raw_Field_Type = @Int(.unsigned, @bitSizeOf(Field_Type));
                        @field(ones, field) = microbe.from_int(Field_Type, ~@as(Raw_Field_Type, 0));
                    },
                    else => @compileError("Expected enum literal or struct"),
                }
                break :bits to_int(ones);
            };
        }

        inline fn to_int(val: Type) Raw_Type {
            return microbe.to_int(Raw_Type, val);
        }

        inline fn from_int(raw: Raw_Type) Type {
            return microbe.from_int(Type, raw);
        }
    };
}

fn MMIO_RW_Int(comptime T: type) type {
    return extern struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        rt: extern struct {
            const RT_Self = @This();

            raw: Raw_Type,

            pub inline fn read(self: *volatile RT_Self) Type {
                return from_int(self.raw);
            }

            pub inline fn write(self: *volatile RT_Self, val: Type) void {
                self.raw = to_int(val);
            }

            pub inline fn rmw(self: *volatile RT_Self) RMW_Unsynchronized_RT(T) {
                return .init(&self.raw);
            }

            pub inline fn rmw_exclusive(self: *volatile RT_Self) RMW_Exclusive_RT(T) {
                return .init(&self.raw);
            }

            pub inline fn modify(self: *volatile Self, comptime bits_to_set: T, comptime bits_to_clear: T) void {
                if (bits_to_clear == 0) {
                    if (bits_to_set == 0) return;

                    var val = self.raw;
                    val |= comptime to_int(bits_to_set);
                    self.raw = val;
                } else if (bits_to_set == 0) {
                    var val = self.raw;
                    val &= comptime ~to_int(bits_to_clear);
                    self.raw = val;
                } else {
                    var val = self.raw;
                    val |= comptime to_int(bits_to_set);
                    val &= comptime ~to_int(bits_to_clear);
                    self.raw = val;
                }
            }

            pub inline fn modify_rt(self: *volatile Self, bits_to_set: T, bits_to_clear: T) void {
                var val = self.raw;
                val |= to_int(bits_to_set);
                val &= ~to_int(bits_to_clear);
                self.raw = val;
            }

            pub inline fn modify_exclusive(self: *volatile Self, comptime bits_to_set: T, comptime bits_to_clear: T) void {
                if (bits_to_clear == 0) {
                    if (bits_to_set == 0) return;

                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw |= to_int(bits_to_set);
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                } else if (bits_to_set == 0) {
                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw &= ~to_int(bits_to_clear);
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                } else {
                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw |= to_int(bits_to_set);
                        raw &= ~to_int(bits_to_clear);
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                }
            }

            pub inline fn modify_exclusive_rt(self: *volatile Self, bits_to_set: T, bits_to_clear: T) void {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= to_int(bits_to_set);
                    raw &= ~to_int(bits_to_clear);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn toggle_bits(self: *volatile Self, bits_to_toggle: T) void {
                var val = self.rt.raw;
                val ^= to_int(bits_to_toggle);
                self.rt.raw = val;
            }

            pub inline fn toggle_bits_exclusive(self: *volatile Self, bits_to_toggle: T) void {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw ^= to_int(bits_to_toggle);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn clear_bits(self: *volatile Self, bits_to_clear: T) void {
                var val = self.rt.raw;
                val &= ~to_int(bits_to_clear);
                self.rt.raw = val;
            }

            pub inline fn clear_bits_exclusive(self: *volatile Self, bits_to_clear: T) void {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw &= ~to_int(bits_to_clear);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }

            pub inline fn set_bits(self: *volatile Self, bits_to_set: T) void {
                var val = self.rt.raw;
                val |= to_int(bits_to_set);
                self.rt.raw = val;
            }

            pub inline fn set_bits_exclusive(self: *volatile Self, bits_to_set: T) void {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= to_int(bits_to_set);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        },

        pub inline fn read(comptime self: *volatile Self) Type {
            return from_int(self.rt.raw);
        }

        pub inline fn write(comptime self: *volatile Self, val: Type) void {
            self.rt.raw = to_int(val);
        }

        pub inline fn rmw(comptime self: *volatile Self) RMW_Unsynchronized(T, &self.rt.raw) {
            return .init();
        }

        pub inline fn rmw_exclusive(comptime self: *volatile Self) RMW_Exclusive(T, &self.rt.raw) {
            return .init();
        }

        pub inline fn modify(comptime self: *volatile Self, comptime bits_to_set: T, comptime bits_to_clear: T) void {
            if (bits_to_clear == 0) {
                if (bits_to_set == 0) return;

                if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                    chip.atomic_set_register_bits(&self.rt.raw, comptime to_int(bits_to_set));
                } else {
                    var val = self.rt.raw;
                    val |= comptime to_int(bits_to_set);
                    self.rt.raw = val;
                }
            } else if (bits_to_set == 0) {
                if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                    chip.atomic_clear_register_bits(&self.rt.raw, comptime to_int(bits_to_clear));
                } else {
                    var val = self.rt.raw;
                    val &= comptime ~to_int(bits_to_clear);
                    self.rt.raw = val;
                }
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                chip.atomic_set_clear_register_bits(&self.rt.raw, bits_to_set, comptime to_int(bits_to_clear));
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits) and chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, comptime to_int(bits_to_set));
                chip.atomic_clear_register_bits(&self.rt.raw, comptime to_int(bits_to_clear));
            } else {
                var val = self.rt.raw;
                val |= comptime to_int(bits_to_set);
                val &= comptime ~to_int(bits_to_clear);
                self.rt.raw = val;
            }
        }

        pub inline fn modify_rt(comptime self: *volatile Self, bits_to_set: T, bits_to_clear: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                chip.atomic_set_clear_register_bits(&self.rt.raw, to_int(bits_to_set), to_int(bits_to_clear));
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits) and chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, to_int(bits_to_set));
                chip.atomic_clear_register_bits(&self.rt.raw, to_int(bits_to_clear));
            } else {
                var val = self.rt.raw;
                val |= to_int(bits_to_set);
                val &= ~to_int(bits_to_clear);
                self.rt.raw = val;
            }
        }

        pub inline fn modify_exclusive(comptime self: *volatile Self, comptime bits_to_set: T, comptime bits_to_clear: T) void {
            if (bits_to_clear == 0) {
                if (bits_to_set == 0) return;

                if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                    chip.atomic_set_register_bits(&self.rt.raw, to_int(bits_to_set));
                } else {
                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw |= to_int(bits_to_set);
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                }
            } else if (bits_to_set == 0) {
                if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                    chip.atomic_clear_register_bits(&self.rt.raw, to_int(bits_to_clear));
                } else {
                    var r = self.rmw_exclusive();
                    while (true) {
                        var raw = r.to_raw();
                        raw &= ~to_int(bits_to_clear);
                        r.update_from_raw(raw);
                        if (r.write()) return;
                        r.read();
                    }
                }
            } else if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                chip.atomic_set_clear_register_bits(&self.rt.raw, to_int(bits_to_set), to_int(bits_to_clear));
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= to_int(bits_to_set);
                    raw &= ~to_int(bits_to_clear);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn modify_exclusive_rt(comptime self: *volatile Self, bits_to_set: T, bits_to_clear: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_clear_bits)) {
                chip.atomic_set_clear_register_bits(&self.rt.raw, to_int(bits_to_set), to_int(bits_to_clear));
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= to_int(bits_to_set);
                    raw &= ~to_int(bits_to_clear);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn toggle_bits(comptime self: *volatile Self, bits_to_toggle: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .toggle_bits)) {
                chip.atomic_toggle_register_bits(&self.rt.raw, to_int(bits_to_toggle));
            } else {
                var val = self.rt.raw;
                val ^= to_int(bits_to_toggle);
                self.rt.raw = val;
            }
        }

        pub inline fn toggle_bits_exclusive(comptime self: *volatile Self, bits_to_toggle: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .toggle_bits)) {
                chip.atomic_toggle_register_bits(&self.rt.raw, to_int(bits_to_toggle));
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw ^= to_int(bits_to_toggle);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn clear_bits(comptime self: *volatile Self, bits_to_clear: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_clear_register_bits(&self.rt.raw, to_int(bits_to_clear));
            } else {
                var val = self.rt.raw;
                val &= ~to_int(bits_to_clear);
                self.rt.raw = val;
            }
        }

        pub inline fn clear_bits_exclusive(comptime self: *volatile Self, bits_to_clear: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.atomic_clear_register_bits(&self.rt.raw, to_int(bits_to_clear));
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw &= ~to_int(bits_to_clear);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        pub inline fn set_bits(comptime self: *volatile Self, bits_to_set: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, to_int(bits_to_set));
            } else {
                var val = self.rt.raw;
                val |= to_int(bits_to_set);
                self.rt.raw = val;
            }
        }

        pub inline fn set_bits_exclusive(comptime self: *volatile Self, bits_to_set: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, to_int(bits_to_set));
            } else {
                var r = self.rmw_exclusive();
                while (true) {
                    var raw = r.to_raw();
                    raw |= to_int(bits_to_set);
                    r.update_from_raw(raw);
                    if (r.write()) return;
                    r.read();
                }
            }
        }

        inline fn to_int(val: Type) Raw_Type {
            return microbe.to_int(Raw_Type, val);
        }

        inline fn from_int(raw: Raw_Type) Type {
            return microbe.from_int(Type, raw);
        }
    };
}

fn MMIO_R(comptime T: type) type {
    return extern struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        rt: extern struct {
            const RT_Self = @This();

            raw: Raw_Type,

            pub inline fn read(self: *volatile RT_Self) Type {
                return from_int(self.raw);
            }
        },

        pub inline fn read(self: *volatile Self) Type {
            return from_int(self.rt.raw);
        }

        inline fn from_int(raw: Raw_Type) Type {
            return microbe.from_int(Type, raw);
        }
    };
}

fn MMIO_W(comptime T: type) type {
    return extern struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        rt: extern struct {
            const RT_Self = @This();

            raw: Raw_Type,

            pub inline fn write(self: *volatile RT_Self, val: Type) void {
                self.raw = to_int(val);
            }
        },

        pub inline fn write(comptime self: *volatile Self, val: Type) void {
            self.rt.raw = to_int(val);
        }

        pub inline fn clear_bits(comptime self: *volatile Self, bits_to_clear: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.clear_register_bits(&self.rt.raw, to_int(bits_to_clear));
            } else {
                var val = self.rt.raw;
                val &= ~to_int(bits_to_clear);
                self.rt.raw = val;
            }
        }

        pub inline fn clear_bits_exclusive(comptime self: *volatile Self, bits_to_clear: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .clear_bits)) {
                chip.clear_register_bits(&self.rt.raw, to_int(bits_to_clear));
            } else @compileError("unsupported");
        }

        pub inline fn set_bits(comptime self: *volatile Self, bits_to_set: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, to_int(bits_to_set));
            } else {
                var val = self.rt.raw;
                val |= to_int(bits_to_set);
                self.rt.raw = val;
            }
        }

        pub inline fn set_bits_exclusive(comptime self: *volatile Self, bits_to_set: T) void {
            if (comptime chip.register_has_atomic(&self.rt.raw, .set_bits)) {
                chip.atomic_set_register_bits(&self.rt.raw, to_int(bits_to_set));
            } else @compileError("unsupported");
        }

        inline fn to_int(val: Type) Raw_Type {
            return microbe.to_int(Raw_Type, val);
        }
    };
}

pub fn RMW_Unsynchronized(comptime T: type, comptime ptr: *volatile @Int(.unsigned, @bitSizeOf(T))) type {
    return struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        value: T,

        pub inline fn init() @This() {
            return .{ .value = microbe.from_int(T, ptr.*) };
        }

        pub inline fn read(self: *@This()) void {
            self.value = microbe.from_int(T, ptr.*);
        }

        pub inline fn write(self: @This()) void {
            ptr.* = microbe.to_int(Raw_Type, self.value);
        }

        inline fn to_raw(self: @This()) Raw_Type {
            return microbe.to_int(Raw_Type, self.value);
        }

        inline fn update_from_raw(self: *@This(), raw: Raw_Type) void {
            self.value = microbe.from_int(Type, raw);
        }
    };
}

pub fn RMW_Unsynchronized_RT(comptime T: type) type {
    return struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        value: T,
        ptr: *volatile Raw_Type,

        pub inline fn init(ptr: *volatile Raw_Type) @This() {
            return .{
                .value = microbe.from_int(T, ptr.*),
                .ptr = ptr,
            };
        }

        pub inline fn read(self: *@This()) void {
            self.value = microbe.from_int(T, self.ptr.*);
        }

        pub inline fn write(self: @This()) void {
            self.ptr.* = microbe.to_int(Raw_Type, self.value);
        }

        inline fn to_raw(self: @This()) Raw_Type {
            return microbe.to_int(Raw_Type, self.value);
        }

        inline fn update_from_raw(self: *@This(), raw: Raw_Type) void {
            self.value = microbe.from_int(Type, raw);
        }
    };
}

pub fn RMW_Exclusive(comptime T: type, comptime ptr: *volatile @Int(.unsigned, @bitSizeOf(T))) type {
    if (comptime !chip.register_has_atomic(ptr, .exclusive)) @compileError("Register does not support exclusive read/write");
    return struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        value: T,

        pub inline fn init() @This() {
            return .{ .value = microbe.from_int(T, chip.atomic_read_register_exclusive(ptr)) };
        }

        pub inline fn read(self: *@This()) void {
            self.value = microbe.from_int(T, chip.atomic_read_register_exclusive(ptr));
        }

        pub inline fn write(self: @This()) bool {
            return chip.atomic_write_register_exclusive(ptr, microbe.to_int(Raw_Type, self.value));
        }

        inline fn to_raw(self: @This()) Raw_Type {
            return microbe.to_int(Raw_Type, self.value);
        }

        inline fn update_from_raw(self: *@This(), raw: Raw_Type) void {
            self.value = microbe.from_int(Type, raw);
        }
    };
}

pub fn RMW_Exclusive_RT(comptime T: type) type {
    return struct {
        const Self = @This();

        pub const Type = T;
        pub const Raw_Type = @Int(.unsigned, @bitSizeOf(T));

        value: T,
        ptr: *volatile Raw_Type,

        pub inline fn init(ptr: *volatile Raw_Type) @This() {
            std.debug.assert(chip.register_has_atomic(ptr, .exclusive));
            return .{
                .value = microbe.from_int(T, chip.atomic_read_register_exclusive_rt(ptr)),
                .ptr = ptr,
            };
        }

        pub inline fn read(self: *@This()) void {
            self.value = microbe.from_int(T, chip.atomic_read_register_exclusive_rt(self.ptr));
        }

        pub inline fn write(self: @This()) bool {
            return chip.atomic_write_register_exclusive_rt(self.ptr, microbe.to_int(Raw_Type, self.value));
        }

        inline fn to_raw(self: @This()) Raw_Type {
            return microbe.to_int(Raw_Type, self.value);
        }

        inline fn update_from_raw(self: *@This(), raw: Raw_Type) void {
            self.value = microbe.from_int(Type, raw);
        }
    };
}

const chip = @import("chip");
const microbe = @import("microbe.zig");
const std = @import("std");
