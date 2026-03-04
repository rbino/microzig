const microzig = @import("microzig");
const enums = @import("./enums.zig");
const time = @import("time.zig");
const mdf = microzig.drivers;

const Duration = mdf.time.Duration;
const Deadline = mdf.time.Deadline;
const I2C_Peripheral = microzig.chip.types.peripherals.i2c_v2.I2C;

pub const Mode = enum {
    standard,
    fast,
};

pub const AddressMode = enum {
    @"7bits",
    @"10bits",
};

pub const Address = struct {
    mode: AddressMode = .@"7bits",
    addr: u10,

    pub fn new(addr: u7) Address {
        return .{ .mode = .@"7bits", .addr = addr };
    }

    pub fn new_10bits(addr: u10) Address {
        return .{ .mode = .@"10bits", .addr = addr };
    }
};

pub const Config = struct {
    pclk: usize,
    speed: usize,
    mode: Mode,
};

pub const ConfigError = error{};
pub const Error = error{ Timeout, NoAcknowledge, UnknownAbort, UnrecoverableError };
pub const Instances = enums.I2C_Type;

pub const I2C = struct {
    regs: *volatile I2C_Peripheral,

    pub fn init(comptime instance: Instances) I2C {
        return .{ .regs = enums.get_regs(I2C_Peripheral, instance) };
    }

    pub fn apply(i2c: *const I2C, config: Config) void {
        const regs = i2c.regs;
        const pclk_hz = if (config.pclk == 0) 64_000_000 else config.pclk;
        const speed_hz = if (config.speed == 0) 100_000 else config.speed;

        regs.CR1.modify(.{ .PE = 0 });

        const ratio = pclk_hz / speed_hz;
        const presc: u4 = @intCast(@min((ratio / 384), 15));
        const scll: u8 = @intCast(@min((ratio / (@as(usize, presc) + 1)) / 2, 255));
        const sclh: u8 = scll;

        regs.TIMINGR.modify(.{
            .PRESC = presc,
            .SCLDEL = 4,
            .SDADEL = 2,
            .SCLL = scll,
            .SCLH = sclh,
        });

        regs.ICR.raw = 0xFFFF_FFFF;
        regs.CR1.modify(.{ .PE = 1 });
    }

    fn wait_flag(i2c: *const I2C, mask: u32, timeout: ?Duration) Error!void {
        const deadline = Deadline.init_relative(time.get_time_since_boot(), timeout);
        while ((i2c.regs.ISR.raw & mask) == 0) {
            if (deadline.is_reached_by(time.get_time_since_boot())) return error.Timeout;
            const isr = i2c.regs.ISR.raw;
            if ((isr & (@as(u32, 1) << 4)) != 0) return error.NoAcknowledge;
            if ((isr & (@as(u32, 1) << 8)) != 0) return error.UnknownAbort;
        }
    }

    pub fn clear_errors(i2c: *const I2C) void {
        i2c.regs.ICR.raw = 0xFFFF_FFFF;
    }

    pub fn write_blocking(i2c: *const I2C, address: Address, data: []const u8, timeout: ?Duration) Error!void {
        const regs = i2c.regs;

        regs.ICR.raw = 0xFFFF_FFFF;
        regs.CR2.modify(.{
            .SADD = address.addr << 1,
            .NBYTES = @as(u8, @intCast(data.len)),
            .DIR = .Write,
            .AUTOEND = .Automatic,
            .START = 1,
        });

        for (data) |byte| {
            try i2c.wait_flag(@as(u32, 1) << 1, timeout); // TXIS
            regs.TXDR.modify(.{ .TXDATA = byte });
        }

        try i2c.wait_flag(@as(u32, 1) << 5, timeout); // STOPF
        regs.ICR.modify(.{ .STOPCF = 1 });
    }

    pub fn read_blocking(i2c: *const I2C, address: Address, data: []u8, timeout: ?Duration) Error!void {
        const regs = i2c.regs;

        regs.ICR.raw = 0xFFFF_FFFF;
        regs.CR2.modify(.{
            .SADD = address.addr << 1,
            .NBYTES = @as(u8, @intCast(data.len)),
            .DIR = .Read,
            .AUTOEND = .Automatic,
            .START = 1,
        });

        for (data) |*byte| {
            try i2c.wait_flag(@as(u32, 1) << 2, timeout); // RXNE
            byte.* = regs.RXDR.read().RXDATA;
        }

        try i2c.wait_flag(@as(u32, 1) << 5, timeout); // STOPF
        regs.ICR.modify(.{ .STOPCF = 1 });
    }
};
