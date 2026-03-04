const std = @import("std");
const microzig = @import("microzig");
const enums = @import("./enums.zig");
const time = @import("time.zig");

const mdf = microzig.drivers;
const Duration = mdf.time.Duration;
const Deadline = mdf.time.Deadline;
const USART_Peripheral = microzig.chip.types.peripherals.usart_v4.USART;

pub const WordBits = enum {
    eight,
};

pub const StopBits = enum(u2) {
    one = 0,
    half = 1,
    two = 2,
    one_and_half = 3,
};

pub const Parity = enum {
    none,
    even,
    odd,
};

pub const FlowControl = enum {
    none,
    CTS,
    RTS,
    CTS_RTS,
};

pub const Config = struct {
    clock_speed: u32,
    baud_rate: u32 = 115200,
    word_bits: WordBits = .eight,
    stop_bits: StopBits = .one,
    parity: Parity = .none,
    flow_control: FlowControl = .none,
};

pub const ConfigError = error{
    UnsupportedBaudRate,
};

pub const TransmitError = error{Timeout};
pub const ReceiveError = error{ Timeout, OverrunError, NoiseError, ParityError, FramingError };

pub const ErrorStates = packed struct(u4) {
    overrun_error: bool = false,
    noise_error: bool = false,
    parity_error: bool = false,
    framing_error: bool = false,
};

pub const Instances = enums.UART_Type;

pub const UART = struct {
    pub const Writer = std.io.GenericWriter(*const UART, TransmitError, generic_writer_fn);
    pub const Reader = std.io.GenericReader(*const UART, ReceiveError, generic_reader_fn);

    regs: *volatile USART_Peripheral,

    pub fn init(comptime uart: Instances) UART {
        return .{ .regs = enums.get_regs(USART_Peripheral, uart) };
    }

    fn comptime_fail_or_error(msg: []const u8, fmt_args: anytype, err: ConfigError) ConfigError {
        if (@inComptime()) {
            @compileError(std.fmt.comptimePrint(msg, fmt_args));
        }
        return err;
    }

    fn validate_baudrate(baud_rate: u32, peri_freq: u32) ConfigError!void {
        const val: f32 = @as(f32, @floatFromInt(peri_freq)) / @as(f32, @floatFromInt(baud_rate));
        if (val > 65535) {
            return comptime_fail_or_error(
                "Baud {d} is too low for Clock {d}",
                .{ baud_rate, peri_freq },
                ConfigError.UnsupportedBaudRate,
            );
        } else if (val < 1.0) {
            return comptime_fail_or_error(
                "Baud {d} is too high for Clock {d}",
                .{ baud_rate, peri_freq },
                ConfigError.UnsupportedBaudRate,
            );
        }
    }

    pub fn apply(comptime uart: *const UART, comptime config: Config) void {
        comptime validate_baudrate(config.baud_rate, config.clock_speed) catch unreachable;
        uart.apply_internal(config);
    }

    pub fn apply_runtime(uart: *const UART, config: Config) !void {
        try validate_baudrate(config.baud_rate, config.clock_speed);
        uart.apply_internal(config);
    }

    fn apply_internal(uart: *const UART, config: Config) void {
        const regs = uart.regs;

        const div = config.clock_speed / config.baud_rate;

        regs.CR1.raw = 0;
        regs.CR2.raw = 0;
        regs.CR3.raw = 0;

        regs.BRR.raw = div;

        switch (config.parity) {
            .none => {},
            .even => regs.CR1.raw |= @as(u32, 1) << 10,
            .odd => regs.CR1.raw |= (@as(u32, 1) << 10) | (@as(u32, 1) << 9),
        }

        regs.CR2.raw |= (@as(u32, @intFromEnum(config.stop_bits)) << 12);

        switch (config.flow_control) {
            .none => {},
            .CTS => regs.CR3.raw |= (@as(u32, 1) << 9),
            .RTS => regs.CR3.raw |= (@as(u32, 1) << 8),
            .CTS_RTS => regs.CR3.raw |= (@as(u32, 1) << 8) | (@as(u32, 1) << 9),
        }

        regs.CR1.raw |= (@as(u32, 1) << 0) | (@as(u32, 1) << 2) | (@as(u32, 1) << 3);
    }

    inline fn is_writeable(uart: *const UART) bool {
        return (uart.regs.ISR.raw & (@as(u32, 1) << 7)) != 0;
    }

    inline fn is_readable(uart: *const UART) bool {
        return (uart.regs.ISR.raw & (@as(u32, 1) << 5)) != 0;
    }

    pub fn writev_blocking(uart: *const UART, payloads: []const []const u8, timeout: ?Duration) TransmitError!usize {
        const deadline = Deadline.init_relative(time.get_time_since_boot(), timeout);
        var n: usize = 0;

        for (payloads) |payload| {
            for (payload) |b| {
                while (!uart.is_writeable()) {
                    if (deadline.is_reached_by(time.get_time_since_boot())) return error.Timeout;
                }
                uart.regs.TDR.raw = b;
                n += 1;
            }
        }
        return n;
    }

    pub fn readv_blocking(uart: *const UART, buffers: []const []u8, timeout: ?Duration) ReceiveError!usize {
        const deadline = Deadline.init_relative(time.get_time_since_boot(), timeout);
        var n: usize = 0;

        for (buffers) |buffer| {
            for (buffer) |*b| {
                while (!uart.is_readable()) {
                    if (deadline.is_reached_by(time.get_time_since_boot())) return n;
                }

                const isr = uart.regs.ISR.raw;
                if ((isr & (@as(u32, 1) << 3)) != 0) return error.OverrunError;
                if ((isr & (@as(u32, 1) << 2)) != 0) return error.NoiseError;
                if ((isr & (@as(u32, 1) << 1)) != 0) return error.FramingError;
                if ((isr & (@as(u32, 1) << 0)) != 0) return error.ParityError;

                b.* = @intCast(uart.regs.RDR.raw & 0xFF);
                n += 1;
            }
        }

        return n;
    }

    pub fn write_blocking(uart: *const UART, data: []const u8, timeout: ?Duration) TransmitError!usize {
        return uart.writev_blocking(&.{data}, timeout);
    }

    pub fn read_blocking(uart: *const UART, data: []u8, timeout: ?Duration) ReceiveError!usize {
        return uart.readv_blocking(&.{data}, timeout);
    }

    pub fn writer(uart: *const UART) Writer {
        return .{ .context = uart };
    }

    pub fn reader(uart: *const UART) Reader {
        return .{ .context = uart };
    }

    pub fn clear_errors(uart: *const UART) void {
        const regs = uart.regs;
        regs.ICR.raw = (@as(u32, 1) << 0) | (@as(u32, 1) << 1) | (@as(u32, 1) << 2) | (@as(u32, 1) << 3);
    }

    pub fn get_errors(uart: *const UART) ErrorStates {
        const isr = uart.regs.ISR.raw;
        return .{
            .overrun_error = (isr & (@as(u32, 1) << 3)) != 0,
            .noise_error = (isr & (@as(u32, 1) << 2)) != 0,
            .framing_error = (isr & (@as(u32, 1) << 1)) != 0,
            .parity_error = (isr & (@as(u32, 1) << 0)) != 0,
        };
    }

    fn generic_writer_fn(uart: *const UART, buffer: []const u8) TransmitError!usize {
        return uart.write_blocking(buffer, null);
    }

    fn generic_reader_fn(uart: *const UART, buffer: []u8) ReceiveError!usize {
        return uart.read_blocking(buffer, null);
    }
};

var uart_logger: ?UART.Writer = null;

pub fn init_logger(uart: *const UART) void {
    uart_logger = uart.writer();
    if (uart_logger) |logger| {
        logger.writeAll("\r\n================ STARTING NEW LOGGER ================\r\n") catch {};
    }
}

pub fn deinit_logger() void {
    uart_logger = null;
}

pub fn log(comptime level: std.log.Level, comptime scope: @TypeOf(.EnumLiteral), comptime format: []const u8, args: anytype) void {
    const prefix = comptime level.asText() ++ switch (scope) {
        .default => ": ",
        else => " (" ++ @tagName(scope) ++ "): ",
    };

    if (uart_logger) |uart| {
        uart.print(prefix ++ format ++ "\r\n", args) catch {};
    }
}
