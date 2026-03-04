const std = @import("std");
const microzig = @import("microzig");
const enums = @import("./enums.zig");
const time = @import("time.zig");

const mdf = microzig.drivers;
const Duration = mdf.time.Duration;
const Deadline = mdf.time.Deadline;
const USART_Peripheral = microzig.chip.types.peripherals.usart_v4.USART;
const HW_STOP = microzig.chip.types.peripherals.usart_v4.STOP;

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

        regs.BRR.modify(.{ .BRR = @as(u16, @intCast(div)) });

        switch (config.parity) {
            .none => regs.CR1.modify(.{ .PCE = 0 }),
            .even => regs.CR1.modify(.{ .PCE = 1, .PS = .Even }),
            .odd => regs.CR1.modify(.{ .PCE = 1, .PS = .Odd }),
        }

        regs.CR2.modify(.{ .STOP = @as(HW_STOP, @enumFromInt(@intFromEnum(config.stop_bits))) });

        switch (config.flow_control) {
            .none => regs.CR3.modify(.{ .CTSE = 0, .RTSE = 0 }),
            .CTS => regs.CR3.modify(.{ .CTSE = 1, .RTSE = 0 }),
            .RTS => regs.CR3.modify(.{ .CTSE = 0, .RTSE = 1 }),
            .CTS_RTS => regs.CR3.modify(.{ .CTSE = 1, .RTSE = 1 }),
        }

        regs.CR1.modify(.{ .UE = 1, .RE = 1, .TE = 1 });
    }

    pub inline fn is_writeable(uart: *const UART) bool {
        return uart.regs.ISR.read().TXE == 1;
    }

    pub inline fn is_readable(uart: *const UART) bool {
        return uart.regs.ISR.read().RXNE == 1;
    }

    pub fn writev_blocking(uart: *const UART, payloads: []const []const u8, timeout: ?Duration) TransmitError!usize {
        const deadline = Deadline.init_relative(time.get_time_since_boot(), timeout);
        var n: usize = 0;

        for (payloads) |payload| {
            for (payload) |b| {
                while (!uart.is_writeable()) {
                    if (deadline.is_reached_by(time.get_time_since_boot())) return error.Timeout;
                }
                uart.regs.TDR.modify(.{ .DR = b });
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

                const isr = uart.regs.ISR.read();
                if (isr.ORE == 1) return error.OverrunError;
                if (isr.NE == 1) return error.NoiseError;
                if (isr.FE == 1) return error.FramingError;
                if (isr.PE == 1) return error.ParityError;

                b.* = @intCast(uart.regs.RDR.read().DR);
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

    pub inline fn clear_errors(uart: *const UART) void {
        const regs = uart.regs;
        regs.ICR.modify(.{ .PE = 1, .FE = 1, .NE = 1, .ORE = 1 });
    }

    pub fn get_errors(uart: *const UART) ErrorStates {
        const isr = uart.regs.ISR.read();
        return .{
            .overrun_error = isr.ORE == 1,
            .noise_error = isr.NE == 1,
            .framing_error = isr.FE == 1,
            .parity_error = isr.PE == 1,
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
