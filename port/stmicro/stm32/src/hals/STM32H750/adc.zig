const microzig = @import("microzig");
const enums = @import("./enums.zig");
const time = @import("time.zig");

const ADC_Perihperal = microzig.chip.types.peripherals.adc_v4.ADC;
const ADC_Common = microzig.chip.types.peripherals.adccommon_v4.ADC_COMMON;
const Instance = enums.ADC_Type;

pub const SampleRate = enum(u3) {
    @"1.5" = 0,
    @"2.5" = 1,
    @"8.5" = 2,
    @"16.5" = 3,
    @"32.5" = 4,
    @"64.5" = 5,
    @"387.5" = 6,
    @"810.5" = 7,
};

pub const ReadError = error{
    InvalidChannel,
    ADCNotEnabled,
};

pub var STAB_TIME: u32 = 1000;
pub var STAB_VREFE_TIME: u32 = 1000;

fn sample_to_hw(rate: SampleRate) microzig.chip.types.peripherals.adc_v4.SAMPLE_TIME {
    return switch (rate) {
        .@"1.5" => .Cycles1_5,
        .@"2.5" => .Cycles2_5,
        .@"8.5" => .Cycles8_5,
        .@"16.5" => .Cycles16_5,
        .@"32.5" => .Cycles32_5,
        .@"64.5" => .Cycles64_5,
        .@"387.5" => .Cycles387_5,
        .@"810.5" => .Cycles810_5,
    };
}

pub const ADC = struct {
    regs: *volatile ADC_Perihperal,
    common: *volatile ADC_Common,

    pub fn enable(self: *const ADC) void {
        const regs = self.regs;

        regs.CR.modify(.{ .DEEPPWD = 0 });
        regs.CR.modify(.{ .ADVREGEN = 1 });
        time.sleep_us(STAB_TIME);

        if (regs.CR.read().ADEN == 1) {
            regs.CR.modify(.{ .ADDIS = 1 });
            while (regs.CR.read().ADEN == 1) {
                asm volatile ("nop");
            }
        }

        regs.CR.modify(.{
            .ADCALDIF = .SingleEnded,
            .ADCAL = 1,
        });
        while (regs.CR.read().ADCAL == 1) {
            asm volatile ("nop");
        }

        self.common.CCR.modify(.{
            .VREFEN = 1,
            .VSENSEEN = 1,
        });
        time.sleep_us(STAB_VREFE_TIME);

        regs.ISR.modify(.{ .ADRDY = 1, .EOC = 1, .EOS = 1, .OVR = 1 });
        regs.CR.modify(.{ .ADEN = 1 });
        while (regs.ISR.read().ADRDY == 0) {
            asm volatile ("nop");
        }
    }

    pub fn disable(self: *const ADC) void {
        const regs = self.regs;
        if (regs.CR.read().ADSTART == 1) {
            regs.CR.modify(.{ .ADSTP = .Stop });
            while (regs.CR.read().ADSTART == 1) {
                asm volatile ("nop");
            }
        }
        if (regs.CR.read().ADEN == 1) {
            regs.CR.modify(.{ .ADDIS = 1 });
            while (regs.CR.read().ADEN == 1) {
                asm volatile ("nop");
            }
        }
        regs.CR.modify(.{ .ADVREGEN = 0, .DEEPPWD = 1 });
    }

    pub fn set_channel_sample_rate(self: *const ADC, channel: u5, sample_rate: SampleRate) void {
        if (channel > 19) return;

        const regs = self.regs;
        const reg_idx: usize = if (channel < 10) 0 else 1;
        const smp_idx: u5 = @intCast(channel % 10);
        const shift: u5 = @intCast(smp_idx * 3);
        const mask: u32 = @as(u32, 0b111) << shift;
        const hw = @as(u32, @intFromEnum(sample_to_hw(sample_rate))) << shift;
        const smpr = &regs.SMPR[reg_idx];

        smpr.write_raw((smpr.raw & ~mask) | hw);
        regs.PCSEL.raw |= (@as(u32, 1) << channel);
    }

    pub fn set_multiple_channels_sample_rate(self: *const ADC, sample_rates: []const SampleRate) void {
        const len = @min(sample_rates.len, 20);
        for (0..len, sample_rates) |i, rate| {
            self.set_channel_sample_rate(@intCast(i), rate);
        }
    }

    pub fn read_single_channel(self: *const ADC, channel: u5) ReadError!u16 {
        if (channel > 19) return ReadError.InvalidChannel;

        const regs = self.regs;
        if (regs.CR.read().ADEN == 0) return ReadError.ADCNotEnabled;

        regs.PCSEL.raw |= (@as(u32, 1) << channel);
        regs.SQR1.modify(.{ .L = 0, .@"SQ[0]" = channel });
        regs.ISR.modify(.{ .EOC = 1, .EOS = 1, .OVR = 1 });
        regs.CR.modify(.{ .ADSTART = 1 });

        while (regs.ISR.read().EOC == 0) {
            asm volatile ("nop");
        }

        return @truncate(regs.DR.read().RDATA);
    }

    pub fn load_sequence(self: *const ADC, sequence: []const u5) void {
        const regs = self.regs;
        if (sequence.len == 0) return;

        const len = @min(16, sequence.len);
        const to_load = sequence[0..len];

        regs.SQR1.raw = 0;
        regs.SQR2.raw = 0;
        regs.SQR3.raw = 0;
        regs.SQR4.raw = 0;

        for (to_load, 0..len) |sq, index| {
            if (sq > 19) continue;

            if (index < 4) {
                const shift: u5 = @intCast(6 + (index * 6));
                regs.SQR1.raw |= (@as(u32, sq) << shift);
            } else if (index < 9) {
                const shift: u5 = @intCast((index - 4) * 6);
                regs.SQR2.raw |= (@as(u32, sq) << shift);
            } else if (index < 14) {
                const shift: u5 = @intCast((index - 9) * 6);
                regs.SQR3.raw |= (@as(u32, sq) << shift);
            } else {
                const shift: u5 = @intCast((index - 14) * 6);
                regs.SQR4.raw |= (@as(u32, sq) << shift);
            }

            regs.PCSEL.raw |= (@as(u32, 1) << sq);
        }

        regs.SQR1.modify(.{ .L = @as(u4, @intCast(len - 1)) });
    }

    pub fn read_multiple_channels(self: *const ADC, recv: []u16) ReadError![]const u16 {
        const regs = self.regs;
        if (regs.CR.read().ADEN == 0) return ReadError.ADCNotEnabled;

        const seq_len = regs.SQR1.read().L + 1;
        const len = @min(recv.len, seq_len);
        const to_read = recv[0..len];

        regs.ISR.modify(.{ .EOC = 1, .EOS = 1, .OVR = 1 });
        regs.CFGR.modify(.{ .CONT = 0, .DISCEN = 0 });
        regs.CR.modify(.{ .ADSTART = 1 });

        for (to_read) |*data| {
            while (regs.ISR.read().EOC == 0) {
                asm volatile ("nop");
            }
            data.* = @truncate(regs.DR.read().RDATA);
        }

        while (regs.ISR.read().EOS == 0) {
            asm volatile ("nop");
        }
        regs.ISR.modify(.{ .EOC = 1, .EOS = 1 });

        return to_read;
    }

    pub fn init(comptime adc: Instance) ADC {
        const common = comptime switch (adc) {
            .ADC1, .ADC2 => microzig.chip.peripherals.ADC12_COMMON,
            .ADC3 => microzig.chip.peripherals.ADC3_COMMON,
            else => microzig.chip.peripherals.ADC12_COMMON,
        };

        return .{
            .regs = enums.get_regs(ADC_Perihperal, adc),
            .common = common,
        };
    }
};
