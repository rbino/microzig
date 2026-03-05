const microzig = @import("microzig");
const enums = @import("./enums.zig");
const rcc = @import("./rcc.zig");

const ADC_Perihperal = microzig.chip.types.peripherals.adc_v4.ADC;
const ADC_Common = microzig.chip.types.peripherals.adccommon_v4.ADC_COMMON;
const ADC_BOOST = microzig.chip.types.peripherals.adc_v4.BOOST;
const ADC_CKMODE = microzig.chip.types.peripherals.adccommon_v4.CKMODE;
const ADC_PRESC = microzig.chip.types.peripherals.adccommon_v4.PRESC;
const RCC = microzig.chip.peripherals.RCC;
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
    Timeout,
};

pub const EnableError = error{
    DisableTimeout,
    RegulatorTimeout,
    CalibrationTimeout,
    ReadyTimeout,
};

pub var STAB_TIME: u32 = 1000;
pub var STAB_VREFE_TIME: u32 = 1000;
pub var ENABLE_TIMEOUT_SPINS: u32 = 20_000_000;
pub var CONVERSION_TIMEOUT_SPINS: u32 = 20_000_000;
pub var CALIBRATION_TIMEOUT_SPINS: u32 = 600_000_000;

const ISR_ADRDY: u32 = 1 << 0;
const ISR_EOC: u32 = 1 << 2;
const ISR_EOS: u32 = 1 << 3;
const ISR_OVR: u32 = 1 << 4;
const ISR_CLEAR_REGULAR: u32 = ISR_EOC | ISR_EOS | ISR_OVR;

fn spin_delay_us(us: u32) void {
    const sysclk = rcc.get_sys_clk();
    const base = if (sysclk == 0) 64_000_000 else sysclk;
    const loops_per_us = @max(@divFloor(base, 8_000_000), 1);
    var left: u64 = @as(u64, us) * loops_per_us;
    while (left != 0) : (left -= 1) {
        asm volatile ("nop");
    }
}

fn boost_for_clock(adc_clk_hz: u32) ADC_BOOST {
    if (adc_clk_hz <= 6_250_000) return .LT6_25;
    if (adc_clk_hz <= 12_500_000) return .LT12_5;
    if (adc_clk_hz <= 25_000_000) return .LT25;
    return .LT50;
}

fn wait_calibration_done(regs: *volatile ADC_Perihperal) EnableError!void {
    var calib_spins = CALIBRATION_TIMEOUT_SPINS;
    while (regs.CR.read().ADCAL == 1 and calib_spins != 0) : (calib_spins -= 1) {
        asm volatile ("nop");
    }
    if (calib_spins == 0) return error.CalibrationTimeout;
}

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

    pub fn enable(self: *const ADC) EnableError!void {
        const regs = self.regs;

        // Always use a deterministic asynchronous ADC kernel clock on H750.
        // This avoids sync clock-domain assumptions and mirrors STM32 HAL usage.
        RCC.CR.modify(.{ .HSION = 1 });
        while (RCC.CR.read().HSIRDY == 0) {
            asm volatile ("nop");
        }

        RCC.D1CCIPR.modify(.{ .PERSEL = .HSI });
        RCC.D3CCIPR.modify(.{ .ADCSEL = .PER });

        const ckmode: ADC_CKMODE = .Asynchronous;
        const presc: ADC_PRESC = .Div2;
        const adc_clk_hz: u32 = 32_000_000;

        // HAL/libDaisy-style order: select ADC kernel clocking before calibration.
        self.common.CCR.modify(.{
            .CKMODE = ckmode,
            .PRESC = presc,
        });

        regs.CR.modify(.{ .BOOST = boost_for_clock(adc_clk_hz) });

        regs.CR.modify(.{ .DEEPPWD = 0 });
        regs.CR.modify(.{ .ADVREGEN = 1 });
        var ldo_spins = ENABLE_TIMEOUT_SPINS;
        while (regs.ISR.read().LDORDY == 0 and ldo_spins != 0) : (ldo_spins -= 1) {
            asm volatile ("nop");
        }
        if (ldo_spins == 0) {
            spin_delay_us(STAB_TIME);
            if (regs.ISR.read().LDORDY == 0) return error.RegulatorTimeout;
        }

        if (regs.CR.read().ADEN == 1) {
            regs.CR.modify(.{ .ADDIS = 1 });
            var disable_spins = ENABLE_TIMEOUT_SPINS;
            while (regs.CR.read().ADEN == 1 and disable_spins != 0) : (disable_spins -= 1) {
                asm volatile ("nop");
            }
            if (disable_spins == 0) return error.DisableTimeout;
        }

        if (regs.CR.read().ADSTART == 1) {
            regs.CR.modify(.{ .ADSTP = .Stop });
            var stop_spins = ENABLE_TIMEOUT_SPINS;
            while (regs.CR.read().ADSTART == 1 and stop_spins != 0) : (stop_spins -= 1) {
                asm volatile ("nop");
            }
            if (stop_spins == 0) return error.DisableTimeout;
        }

        regs.DIFSEL.raw = 0;
        regs.CFGR.modify(.{
            .DMNGT = .DR,
            .EXTEN = .Disabled,
            .EXTSEL = 0,
            .CONT = 0,
            .AUTDLY = 0,
            .DISCEN = 0,
            .JAUTO = 0,
            .OVRMOD = .Preserve,
        });
        regs.CFGR2.modify(.{ .ROVSE = 0, .JOVSE = 0, .LSHIFT = 0 });

        // Run H7-style single-ended calibration in two steps:
        // 1) linearity calibration, 2) offset calibration (loads CALFACT).
        regs.CR.modify(.{
            .ADCALLIN = 1,
            .ADCALDIF = .SingleEnded,
            .ADCAL = 1,
        });
        try wait_calibration_done(regs);

        regs.CR.modify(.{
            .ADCALLIN = 0,
            .ADCALDIF = .SingleEnded,
            .ADCAL = 1,
        });
        try wait_calibration_done(regs);

        // Internal channels are enabled after calibration like libDaisy/HAL flow.
        self.common.CCR.modify(.{
            .VREFEN = 1,
            .VSENSEEN = 1,
        });
        spin_delay_us(STAB_VREFE_TIME);

        regs.ISR.write_raw(ISR_ADRDY | ISR_CLEAR_REGULAR);
        regs.CR.modify(.{ .ADEN = 1 });
        var ready_spins = ENABLE_TIMEOUT_SPINS;
        while (regs.ISR.read().ADRDY == 0 and ready_spins != 0) : (ready_spins -= 1) {
            if (regs.CR.read().ADEN == 0) {
                regs.CR.modify(.{ .ADEN = 1 });
            }
            asm volatile ("nop");
        }
        if (ready_spins == 0) return error.ReadyTimeout;
    }

    pub fn disable(self: *const ADC) void {
        const regs = self.regs;
        if (regs.CR.read().ADSTART == 1) {
            regs.CR.modify(.{ .ADSTP = .Stop });
            var stop_spins = ENABLE_TIMEOUT_SPINS;
            while (regs.CR.read().ADSTART == 1 and stop_spins != 0) : (stop_spins -= 1) {
                asm volatile ("nop");
            }
        }
        if (regs.CR.read().ADEN == 1) {
            regs.CR.modify(.{ .ADDIS = 1 });
            var disable_spins = ENABLE_TIMEOUT_SPINS;
            while (regs.CR.read().ADEN == 1 and disable_spins != 0) : (disable_spins -= 1) {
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
        regs.DIFSEL.raw &= ~(@as(u32, 1) << channel);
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
        regs.ISR.write_raw(ISR_CLEAR_REGULAR);
        regs.CR.modify(.{ .ADSTART = 1 });

        var eoc_spins = CONVERSION_TIMEOUT_SPINS;
        while (regs.ISR.read().EOC == 0 and eoc_spins != 0) : (eoc_spins -= 1) {
            asm volatile ("nop");
        }
        if (eoc_spins == 0) return ReadError.Timeout;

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

        regs.ISR.write_raw(ISR_CLEAR_REGULAR);
        regs.CFGR.modify(.{ .CONT = 0, .DISCEN = 0 });
        regs.CR.modify(.{ .ADSTART = 1 });

        for (to_read) |*data| {
            var eoc_spins = CONVERSION_TIMEOUT_SPINS;
            while (regs.ISR.read().EOC == 0 and eoc_spins != 0) : (eoc_spins -= 1) {
                asm volatile ("nop");
            }
            if (eoc_spins == 0) return ReadError.Timeout;
            data.* = @truncate(regs.DR.read().RDATA);
        }

        var eos_spins = CONVERSION_TIMEOUT_SPINS;
        while (regs.ISR.read().EOS == 0 and eos_spins != 0) : (eos_spins -= 1) {
            asm volatile ("nop");
        }
        if (eos_spins == 0) return ReadError.Timeout;
        regs.ISR.write_raw(ISR_EOC | ISR_EOS);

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
