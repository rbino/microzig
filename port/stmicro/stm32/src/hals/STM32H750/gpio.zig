const microzig = @import("microzig");

pub const peripherals = microzig.chip.peripherals;

const gpio_v2 = microzig.chip.types.peripherals.gpio_v2;
const MODER = gpio_v2.MODER;
const PUPDR = gpio_v2.PUPDR;
const OSPEEDR = gpio_v2.OSPEEDR;
const OT = gpio_v2.OT;

pub const Port = enum {
    A,
    B,
    C,
    D,
    E,
    F,
    G,
    H,
    I,
};

pub const Function = enum {};

pub const Mode = union(enum) {
    input: InputMode,
    output: OutputMode,
};

pub const InputMode = enum(u2) {
    analog,
    floating,
    pull,
    reserved,
};

pub const OutputMode = enum(u2) {
    general_purpose_push_pull,
    general_purpose_open_drain,
    alternate_function_push_pull,
    alternate_function_open_drain,
};

pub const Speed = enum(u2) {
    reserved,
    max_10MHz,
    max_2MHz,
    max_50MHz,
};

pub const Pull = enum {
    up,
    down,
};

pub const IrqLevel = enum(u2) {
    low,
    high,
    fall,
    rise,
};

pub const IrqCallback = fn (gpio: u32, events: u32) callconv(.c) void;

pub const Enabled = enum {
    disabled,
    enabled,
};

pub const Pin = enum(usize) {
    _,

    pub fn from_port(port: Port, pin: u4) Pin {
        const value: usize = pin + (@as(usize, 16) * @intFromEnum(port));
        return @enumFromInt(value);
    }

    pub fn num(pin: usize) Pin {
        return @enumFromInt(pin);
    }

    fn mask(pin: Pin) u32 {
        return @as(u32, 1) << @as(u5, @intCast(@intFromEnum(pin) % 16));
    }

    fn mask_2bit(pin: Pin) u32 {
        const idx: u5 = @intCast(@intFromEnum(pin) % 16);
        return @as(u32, 0b11) << (idx << 1);
    }

    pub fn get_port(pin: Pin) *volatile gpio_v2.GPIO {
        return switch (@divFloor(@intFromEnum(pin), 16)) {
            0 => microzig.chip.peripherals.GPIOA,
            1 => microzig.chip.peripherals.GPIOB,
            2 => microzig.chip.peripherals.GPIOC,
            3 => microzig.chip.peripherals.GPIOD,
            4 => microzig.chip.peripherals.GPIOE,
            5 => microzig.chip.peripherals.GPIOF,
            6 => microzig.chip.peripherals.GPIOG,
            7 => microzig.chip.peripherals.GPIOH,
            8 => microzig.chip.peripherals.GPIOI,
            else => @panic("Invalid GPIO port"),
        };
    }

    fn set_moder(pin: Pin, mode: MODER) void {
        const port = pin.get_port();
        const idx: u5 = @intCast(@intFromEnum(pin) % 16);
        port.MODER.write_raw((port.MODER.raw & ~pin.mask_2bit()) | (@as(u32, @intFromEnum(mode)) << (idx << 1)));
    }

    fn set_pupd(pin: Pin, pupd: PUPDR) void {
        const port = pin.get_port();
        const idx: u5 = @intCast(@intFromEnum(pin) % 16);
        port.PUPDR.write_raw((port.PUPDR.raw & ~pin.mask_2bit()) | (@as(u32, @intFromEnum(pupd)) << (idx << 1)));
    }

    fn set_otype(pin: Pin, otype: OT) void {
        const port = pin.get_port();
        const idx: u5 = @intCast(@intFromEnum(pin) % 16);
        port.OTYPER.write_raw((port.OTYPER.raw & ~pin.mask()) | (@as(u32, @intFromEnum(otype)) << idx));
    }

    fn set_speed(pin: Pin, speed: OSPEEDR) void {
        const port = pin.get_port();
        const idx: u5 = @intCast(@intFromEnum(pin) % 16);
        port.OSPEEDR.write_raw((port.OSPEEDR.raw & ~pin.mask_2bit()) | (@as(u32, @intFromEnum(speed)) << (idx << 1)));
    }

    fn set_af(pin: Pin, af: u4) void {
        const port = pin.get_port();
        const idx: u5 = @intCast(@intFromEnum(pin) % 16);
        const shift = (idx % 8) << 2;
        const afr_mask: u32 = @as(u32, 0b1111) << shift;
        const reg = if (idx > 7) &port.AFR[1] else &port.AFR[0];
        reg.write_raw((reg.raw & ~afr_mask) | (@as(u32, af) << shift));
    }

    fn guess_af(pin: Pin) ?u4 {
        return switch (@intFromEnum(pin)) {
            9, 22 => 7, // PA9/PB6 USART1_TX
            10, 23 => 7, // PA10/PB7 USART1_RX
            24 => 4, // PB8 I2C1_SCL
            25 => 4, // PB9 I2C1_SDA
            27 => 4, // PB11 I2C2_SDA
            116 => 4, // PH4 I2C2_SCL
            29 => 5, // PB13 SPI2_SCK
            30 => 5, // PB14 SPI2_MISO
            31 => 5, // PB15 SPI2_MOSI
            20 => 5, // PB4 SPI1_MISO
            21 => 5, // PB5 SPI1_MOSI
            106 => 5, // PG10 SPI1_NSS
            107 => 5, // PG11 SPI1_SCK
            66, 67, 68, 69, 70 => 6, // PE2..PE6 SAI1 (MCLK_A, SD_B, FS_A, SCK_A, SD_A)
            11, 12 => 10, // PA11/PA12 USB_OTG_FS DM/DP
            6, 7, 16, 17 => 2, // PA6/PA7/PB0/PB1 TIM3_CH1..CH4
            else => null,
        };
    }

    pub fn set_input_mode(pin: Pin, mode: InputMode) void {
        switch (mode) {
            .analog => {
                pin.set_moder(.Analog);
                pin.set_pupd(.Floating);
            },
            .floating => {
                pin.set_moder(.Input);
                pin.set_pupd(.Floating);
            },
            .pull => {
                pin.set_moder(.Input);
            },
            .reserved => {
                pin.set_moder(.Input);
                pin.set_pupd(.Floating);
            },
        }
    }

    pub inline fn set_mode(pin: Pin, mode: Mode) void {
        switch (mode) {
            .input => |input_mode| pin.set_input_mode(input_mode),
            .output => |output_mode| pin.set_output_mode(output_mode, .max_2MHz),
        }
    }

    pub fn set_output_mode(pin: Pin, mode: OutputMode, speed: Speed) void {
        const mapped_speed: OSPEEDR = switch (speed) {
            .max_10MHz => .LowSpeed,
            .max_2MHz => .LowSpeed,
            .max_50MHz => .VeryHighSpeed,
            .reserved => .LowSpeed,
        };

        switch (mode) {
            .general_purpose_push_pull => {
                pin.set_moder(.Output);
                pin.set_otype(.PushPull);
            },
            .general_purpose_open_drain => {
                pin.set_moder(.Output);
                pin.set_otype(.OpenDrain);
            },
            .alternate_function_push_pull => {
                pin.set_moder(.Alternate);
                pin.set_otype(.PushPull);
                if (pin.guess_af()) |af| pin.set_af(af);
            },
            .alternate_function_open_drain => {
                pin.set_moder(.Alternate);
                pin.set_otype(.OpenDrain);
                if (pin.guess_af()) |af| pin.set_af(af);
            },
        }
        pin.set_speed(mapped_speed);
    }

    pub fn set_pull(pin: Pin, pull: Pull) void {
        pin.set_pupd(switch (pull) {
            .up => .PullUp,
            .down => .PullDown,
        });
    }

    pub fn read(pin: Pin) u1 {
        return if ((pin.get_port().IDR.raw & pin.mask()) != 0) 1 else 0;
    }

    pub fn put(pin: Pin, value: u1) void {
        var port = pin.get_port();
        switch (value) {
            0 => port.BSRR.raw = @intCast(pin.mask() << 16),
            1 => port.BSRR.raw = pin.mask(),
        }
    }

    pub fn toggle(pin: Pin) void {
        var port = pin.get_port();
        port.ODR.raw ^= pin.mask();
    }
};
