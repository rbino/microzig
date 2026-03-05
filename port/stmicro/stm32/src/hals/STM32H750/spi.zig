const std = @import("std");
const microzig = @import("microzig");
const enums = @import("./enums.zig");

const spi_v3 = microzig.chip.types.peripherals.spi_v3;
const SPI_Peripheral = spi_v3.SPI;

const ChipSelect = enum {
    NSS,
    GPIO,
};

const Config = struct {
    phase: spi_v3.CPHA = .FirstEdge,
    polarity: spi_v3.CPOL = .IdleLow,
    chip_select: ChipSelect = .NSS,
    frame_format: spi_v3.LSBFIRST = .MSBFirst,
    data_size: u5 = 7,
    prescaler: spi_v3.MBR = .Div2,
};

pub const Instances = enums.SPI_Type;

pub const SPI = struct {
    spi: *volatile SPI_Peripheral,

    pub fn init(comptime spi_inst: Instances) SPI {
        return .{ .spi = enums.get_regs(SPI_Peripheral, spi_inst) };
    }

    pub fn apply(self: *const SPI, config: Config) void {
        self.spi.CR1.raw = 0;
        self.spi.CFG1.raw = 0;
        self.spi.CFG2.raw = 0;

        self.spi.CFG1.modify(.{
            .DSIZE = config.data_size,
            .MBR = config.prescaler,
        });

        self.spi.CFG2.modify(.{
            .MASTER = .Master,
            .CPOL = config.polarity,
            .CPHA = config.phase,
            .LSBFIRST = config.frame_format,
            .SSOE = 1,
        });

        self.spi.CR1.modify(.{
            .SPE = 1,
        });

        switch (config.chip_select) {
            .GPIO => {
                self.spi.CFG2.modify(.{ .SSM = 1, .SSOE = 0 });
                self.spi.CR1.modify(.{ .SSI = 1 });
            },
            .NSS => {
                self.spi.CFG2.modify(.{ .SSM = 0, .SSOE = 1 });
                self.spi.CR1.modify(.{ .SSI = 0 });
            },
        }
    }

    fn check_tx(self: *const SPI) bool {
        return self.spi.SR.read().TXP == 1;
    }

    fn check_rx(self: *const SPI) bool {
        return self.spi.SR.read().RXP == 1;
    }

    fn busy_wait(self: *const SPI) void {
        while (self.spi.SR.read().EOT == 0) {}
    }

    pub fn write_blocking(self: *const SPI, data: []const u8) void {
        self.spi.CR1.modify(.{ .CSTART = 1 });
        for (data) |byte| {
            while (!self.check_tx()) {}
            self.spi.TXDR8 = byte;
        }

        while (self.check_rx()) {
            std.mem.doNotOptimizeAway(self.spi.RXDR8);
        }
        self.busy_wait();
        self.spi.IFCR.modify(.{ .EOTC = 1 });
    }

    pub fn write_u16be_blocking(self: *const SPI, data: []const u16) void {
        self.spi.CR1.modify(.{ .CSTART = 1 });
        for (data) |word| {
            while (!self.check_tx()) {}
            self.spi.TXDR8 = @intCast(word >> 8);
            while (!self.check_tx()) {}
            self.spi.TXDR8 = @truncate(word);
        }

        while (self.check_rx()) {
            std.mem.doNotOptimizeAway(self.spi.RXDR8);
        }
        self.busy_wait();
        self.spi.IFCR.modify(.{ .EOTC = 1 });
    }

    pub fn read_blocking(self: *const SPI, data: []u8) void {
        self.spi.CR1.modify(.{ .CSTART = 1 });
        for (data) |*byte| {
            while (!self.check_tx()) {}
            self.spi.TXDR8 = 0;
            while (!self.check_rx()) {}
            byte.* = self.spi.RXDR8;
        }
        self.busy_wait();
        self.spi.IFCR.modify(.{ .EOTC = 1 });
    }

    pub fn transceive_blocking(self: *const SPI, out: []const u8, in: []u8) void {
        if (out.len == 0) {
            self.read_blocking(in);
            return;
        }
        if (in.len == 0) {
            self.write_blocking(out);
            return;
        }

        self.spi.CR1.modify(.{ .CSTART = 1 });
        var i: usize = 0;
        const n = @max(out.len, in.len);

        while (i < n) : (i += 1) {
            while (!self.check_tx()) {}
            self.spi.TXDR8 = if (i < out.len) out[i] else 0;

            while (!self.check_rx()) {}
            const value = self.spi.RXDR8;
            if (i < in.len) {
                in[i] = value;
            }
        }

        self.busy_wait();
        self.spi.IFCR.modify(.{ .EOTC = 1 });
        while (self.check_rx()) {
            std.mem.doNotOptimizeAway(self.spi.RXDR8);
        }
    }
};
