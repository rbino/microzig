const std = @import("std");
const microzig = @import("microzig");
const enums = @import("./enums.zig");
const time = @import("time.zig");

const mdf = microzig.drivers;
const drivers = mdf.base;
const Duration = mdf.time.Duration;
const Deadline = mdf.time.Deadline;
const I2C_Peripheral = microzig.chip.types.peripherals.i2c_v2.I2C;
const ADDMODE = microzig.chip.types.peripherals.i2c_v2.ADDMODE;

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

    pub fn from_generic(addr: drivers.I2C_Device.Address) Address {
        return .{ .mode = .@"7bits", .addr = @intFromEnum(addr) };
    }

    pub fn new_10bits(addr: u10) Address {
        return .{ .mode = .@"10bits", .addr = addr };
    }
};

pub const Config = struct {
    pclk: usize,
    speed: usize,
    mode: Mode = .standard,
    enable_duty: bool = false,
    address_mode: AddressMode = .@"7bits",
};

pub const ConfigError = error{
    PCLKUnderflow,
    PCLKOverflow,
    SpeedOverflow,
    SpeedUnderflow,
};

pub const Error = drivers.I2C_Device.Error || error{
    ArbitrationLoss,
    BusError,
    BusTimeout,
    UnknownAbort,
    UnrecoverableError,
};

pub const Instances = enums.I2C_Type;

pub const I2C = struct {
    regs: *volatile I2C_Peripheral,

    pub fn init(comptime instance: Instances) I2C {
        return .{ .regs = enums.get_regs(I2C_Peripheral, instance) };
    }

    fn comptime_fail_or_error(msg: []const u8, fmt_args: anytype, err: ConfigError) ConfigError {
        if (@inComptime()) {
            @compileError(std.fmt.comptimePrint(msg, fmt_args));
        }
        return err;
    }

    fn validate_pclk(pclk: usize, mode: Mode) ConfigError!void {
        if (pclk > 200_000_000) {
            return comptime_fail_or_error("pclk too high for I2C: {d}", .{pclk}, error.PCLKOverflow);
        }

        switch (mode) {
            .standard => {
                if (pclk < 2_000_000) {
                    return comptime_fail_or_error("pclk too low for standard mode: {d}", .{pclk}, error.PCLKUnderflow);
                }
            },
            .fast => {
                if (pclk < 4_000_000) {
                    return comptime_fail_or_error("pclk too low for fast mode: {d}", .{pclk}, error.PCLKUnderflow);
                }
            },
        }
    }

    fn validate_speed(speed: usize, mode: Mode) ConfigError!void {
        if (speed == 0) {
            return comptime_fail_or_error("Invalid I2C speed (0)", .{}, error.SpeedUnderflow);
        }

        switch (mode) {
            .standard => {
                if (speed > 100_000) {
                    return comptime_fail_or_error("speed too high for standard mode: {d}", .{speed}, error.SpeedOverflow);
                }
            },
            .fast => {
                if (speed > 400_000) {
                    return comptime_fail_or_error("speed too high for fast mode: {d}", .{speed}, error.SpeedOverflow);
                }
            },
        }
    }

    pub fn apply(i2c: *const I2C, comptime config: Config) void {
        comptime validate_pclk(config.pclk, config.mode) catch unreachable;
        comptime validate_speed(config.speed, config.mode) catch unreachable;
        i2c.apply_internal(config);
    }

    pub fn runtime_apply(i2c: *const I2C, config: Config) ConfigError!void {
        try validate_pclk(config.pclk, config.mode);
        try validate_speed(config.speed, config.mode);
        i2c.apply_internal(config);
    }

    pub fn apply_runtime(i2c: *const I2C, config: Config) ConfigError!void {
        return i2c.runtime_apply(config);
    }

    fn apply_internal(i2c: *const I2C, config: Config) void {
        const regs = i2c.regs;
        const pclk_hz = if (config.pclk == 0) 64_000_000 else config.pclk;
        const speed_hz = if (config.speed == 0) 100_000 else config.speed;

        _ = config.enable_duty;
        _ = config.address_mode;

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

        i2c.clear_errors();
        regs.CR1.modify(.{ .PE = 1 });
    }

    fn wait_flag(i2c: *const I2C, mask: u32, timeout: ?Duration) Error!void {
        const deadline = Deadline.init_relative(time.get_time_since_boot(), timeout);
        while ((i2c.regs.ISR.raw & mask) == 0) {
            if (deadline.is_reached_by(time.get_time_since_boot())) return error.Timeout;
            const isr = i2c.regs.ISR.raw;
            if ((isr & (@as(u32, 1) << 4)) != 0) return error.NoAcknowledge;
            if ((isr & (@as(u32, 1) << 8)) != 0) return error.BusError;
            if ((isr & (@as(u32, 1) << 9)) != 0) return error.ArbitrationLoss;
            if ((isr & (@as(u32, 1) << 12)) != 0) return error.BusTimeout;
            if ((isr & (@as(u32, 1) << 10)) != 0) return error.UnknownAbort;
        }
    }

    pub fn clear_errors(i2c: *const I2C) void {
        i2c.regs.ICR.modify(.{
            .ADDRCF = 1,
            .NACKCF = 1,
            .STOPCF = 1,
            .BERRCF = 1,
            .ARLOCF = 1,
            .OVRCF = 1,
            .PECCF = 1,
            .TIMOUTCF = 1,
            .ALERTCF = 1,
        });
    }

    fn set_address(address: Address) struct {
        sadd: u10,
        add10: u1,
    } {
        return switch (address.mode) {
            .@"7bits" => .{
                .sadd = @as(u10, address.addr) << 1,
                .add10 = 0,
            },
            .@"10bits" => .{
                .sadd = address.addr,
                .add10 = 1,
            },
        };
    }

    pub fn writev_blocking(i2c: *const I2C, address: Address, chunks: []const []const u8, timeout: ?Duration) Error!void {
        for (chunks) |chunk| {
            try i2c.write_blocking(address, chunk, timeout);
        }
    }

    pub fn readv_blocking(i2c: *const I2C, address: Address, chunks: []const []u8, timeout: ?Duration) Error!void {
        for (chunks) |chunk| {
            try i2c.read_blocking(address, chunk, timeout);
        }
    }

    pub fn write_blocking(i2c: *const I2C, address: Address, data: []const u8, timeout: ?Duration) Error!void {
        const regs = i2c.regs;
        const addr = set_address(address);

        i2c.clear_errors();
        regs.CR2.modify(.{
            .SADD = addr.sadd,
            .ADD10 = @as(ADDMODE, @enumFromInt(addr.add10)),
            .NBYTES = @as(u8, @intCast(data.len)),
            .DIR = .Write,
            .AUTOEND = .Automatic,
            .START = 1,
        });

        for (data) |byte| {
            try i2c.wait_flag(@as(u32, 1) << 1, timeout);
            regs.TXDR.modify(.{ .TXDATA = byte });
        }

        try i2c.wait_flag(@as(u32, 1) << 5, timeout);
        regs.ICR.modify(.{ .STOPCF = 1 });
    }

    pub fn read_blocking(i2c: *const I2C, address: Address, data: []u8, timeout: ?Duration) Error!void {
        const regs = i2c.regs;
        const addr = set_address(address);

        i2c.clear_errors();
        regs.CR2.modify(.{
            .SADD = addr.sadd,
            .ADD10 = @as(ADDMODE, @enumFromInt(addr.add10)),
            .NBYTES = @as(u8, @intCast(data.len)),
            .DIR = .Read,
            .AUTOEND = .Automatic,
            .START = 1,
        });

        for (data) |*byte| {
            try i2c.wait_flag(@as(u32, 1) << 2, timeout);
            byte.* = regs.RXDR.read().RXDATA;
        }

        try i2c.wait_flag(@as(u32, 1) << 5, timeout);
        regs.ICR.modify(.{ .STOPCF = 1 });
    }

    pub fn is_busy(i2c: *const I2C) bool {
        return i2c.regs.ISR.read().BUSY == 1;
    }
};
