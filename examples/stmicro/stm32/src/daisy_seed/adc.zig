const std = @import("std");
const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const time = stm32.time;
const gpio = stm32.gpio;
const peripherals = microzig.chip.peripherals;

const uart = stm32.uart.UART.init(.USART1);
const TX = gpio.Pin.from_port(.B, 6);

const ADC = stm32.adc.ADC;
const ADC_pin1 = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const ADC_pin2 = gpio.Pin.from_port(.A, 2); // Daisy GPIO28

const adc3_channel_internal_0: u5 = 18;
const adc3_channel_internal_1: u5 = 19;
const adc3_channel_probe_17: u5 = 17;
const adc1_channel_ch4: u5 = 4;
const adc1_channel_ch14: u5 = 14;

const vrefint_cal_addr: usize = 0x1FF1E860;

const ChannelStats = struct {
    min: u16 = std.math.maxInt(u16),
    max: u16 = 0,
    last: u16 = 0,
    seen: bool = false,
    changes: usize = 0,

    fn observe(self: *ChannelStats, sample: u16) void {
        if (!self.seen) {
            self.min = sample;
            self.max = sample;
            self.last = sample;
            self.seen = true;
            return;
        }

        if (sample < self.min) self.min = sample;
        if (sample > self.max) self.max = sample;
        if (sample != self.last) self.changes += 1;
        self.last = sample;
    }

    fn span(self: *const ChannelStats) u16 {
        if (!self.seen) return 0;
        return self.max - self.min;
    }
};

fn abs_diff(a: u16, b: u16) u16 {
    return if (a >= b) a - b else b - a;
}

fn near_midscale(value: u16) bool {
    return abs_diff(value, 32768) <= 32;
}

fn read_otp_u16(addr: usize) u16 {
    return @as(*const volatile u16, @ptrFromInt(addr)).*;
}

fn calc_vdda_mv(vref_raw_16b: u16, vrefint_cal_12b: u16) ?u32 {
    if (vrefint_cal_12b == 0 or vrefint_cal_12b == 0xFFFF) return null;
    const raw_12b: u32 = @max(@as(u32, vref_raw_16b) >> 4, 1);
    return (@as(u32, vrefint_cal_12b) * 3300) / raw_12b;
}

fn print_register_snapshot() void {
    const adc1 = peripherals.ADC1;
    const adc3 = peripherals.ADC3;
    const common12 = peripherals.ADC12_COMMON;
    const common3 = peripherals.ADC3_COMMON;
    const rcc_regs = peripherals.RCC;

    const adc1_cr = adc1.CR.read();
    const adc1_isr = adc1.ISR.read();
    const adc1_calfact = adc1.CALFACT.read();
    const adc3_cr = adc3.CR.read();
    const adc3_isr = adc3.ISR.read();
    const adc3_calfact = adc3.CALFACT.read();
    const ccr12 = common12.CCR.read();
    const ccr3 = common3.CCR.read();

    std.log.info("ADC1 CR=0x{x:0>8} ISR=0x{x:0>8} CFGR=0x{x:0>8} CFGR2=0x{x:0>8}", .{
        adc1.CR.raw,
        adc1.ISR.raw,
        adc1.CFGR.raw,
        adc1.CFGR2.raw,
    });
    std.log.info("ADC1 PCSEL=0x{x:0>8} SQR1=0x{x:0>8} DIFSEL=0x{x:0>8} CALFACT=0x{x:0>8}", .{
        adc1.PCSEL.raw,
        adc1.SQR1.raw,
        adc1.DIFSEL.raw,
        adc1.CALFACT.raw,
    });
    std.log.info("ADC3 CR=0x{x:0>8} ISR=0x{x:0>8} CFGR=0x{x:0>8} CFGR2=0x{x:0>8}", .{
        adc3.CR.raw,
        adc3.ISR.raw,
        adc3.CFGR.raw,
        adc3.CFGR2.raw,
    });
    std.log.info("ADC3 PCSEL=0x{x:0>8} SQR1=0x{x:0>8} DIFSEL=0x{x:0>8} CALFACT=0x{x:0>8}", .{
        adc3.PCSEL.raw,
        adc3.SQR1.raw,
        adc3.DIFSEL.raw,
        adc3.CALFACT.raw,
    });
    std.log.info("ADC12_CCR=0x{x:0>8} ADC3_CCR=0x{x:0>8} RCC.D3CCIPR=0x{x:0>8} RCC.D1CCIPR=0x{x:0>8}", .{
        common12.CCR.raw,
        common3.CCR.raw,
        rcc_regs.D3CCIPR.raw,
        rcc_regs.D1CCIPR.raw,
    });
    std.log.info("ADC1 flags ADEN={d} ADRDY={d} EOC={d} EOS={d} OVR={d} ADCALLIN={d} CALFACT_S={d}", .{
        adc1_cr.ADEN,
        adc1_isr.ADRDY,
        adc1_isr.EOC,
        adc1_isr.EOS,
        adc1_isr.OVR,
        adc1_cr.ADCALLIN,
        adc1_calfact.CALFACT_S,
    });
    std.log.info("ADC3 flags ADEN={d} ADRDY={d} EOC={d} EOS={d} OVR={d} ADCALLIN={d} CALFACT_S={d}", .{
        adc3_cr.ADEN,
        adc3_isr.ADRDY,
        adc3_isr.EOC,
        adc3_isr.EOS,
        adc3_isr.OVR,
        adc3_cr.ADCALLIN,
        adc3_calfact.CALFACT_S,
    });
    std.log.info("ADC12 clock CKMODE={d} PRESC={d} VREFEN={d} VSENSEEN={d} | ADC3 clock CKMODE={d} PRESC={d}", .{
        @intFromEnum(ccr12.CKMODE),
        @intFromEnum(ccr12.PRESC),
        ccr12.VREFEN,
        ccr12.VSENSEEN,
        @intFromEnum(ccr3.CKMODE),
        @intFromEnum(ccr3.PRESC),
    });
}

fn print_diagnosis(
    latest_multi: [4]u16,
    latest_single: [4]u16,
    internal0_stats: ChannelStats,
    internal1_stats: ChannelStats,
    ch4_stats: ChannelStats,
    ch14_stats: ChannelStats,
) void {
    const internal_stuck = near_midscale(latest_multi[0]) and
        near_midscale(latest_multi[1]) and
        internal0_stats.span() <= 4 and
        internal1_stats.span() <= 4;

    const external_stuck = near_midscale(latest_multi[2]) and
        near_midscale(latest_multi[3]) and
        ch4_stats.span() <= 8 and
        ch14_stats.span() <= 8;

    const sequence_mismatch = abs_diff(latest_multi[0], latest_single[0]) > 128 or
        abs_diff(latest_multi[1], latest_single[1]) > 128 or
        abs_diff(latest_multi[2], latest_single[2]) > 128 or
        abs_diff(latest_multi[3], latest_single[3]) > 128;

    if (internal_stuck and external_stuck) {
        std.log.info("Diagnosis: ADC1+ADC3 both stuck near midscale; likely core/config path (not wiring).", .{});
    } else if (!internal_stuck and external_stuck) {
        std.log.info("Diagnosis: ADC3 internal channels alive but ADC1 externals flat; suspect wiring/pin route.", .{});
    } else if (internal_stuck and !external_stuck) {
        std.log.info("Diagnosis: ADC1 externals move but ADC3 internals look wrong; check internal-channel setup.", .{});
    } else if (sequence_mismatch) {
        std.log.info("Diagnosis: single-read and sequence-read mismatch; suspect sequencer/read path.", .{});
    } else {
        std.log.info("Diagnosis: ADC path active. Move knob + force known levels to finish wiring isolation.", .{});
    }
}

pub const microzig_options = microzig.Options{
    .logFn = stm32.uart.log,
};

pub fn main() !void {
    _ = try rcc.apply(.{});

    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.USART1);
    rcc.enable_clock(.ADC1);
    rcc.enable_clock(.ADC3);

    time.init_timer(.TIM3);
    const adc1 = ADC.init(.ADC1);
    const adc3 = ADC.init(.ADC3);
    var adc1_out_buf: [2]u16 = undefined;
    var adc3_out_buf: [2]u16 = undefined;

    TX.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    ADC_pin1.set_input_mode(.analog);
    ADC_pin2.set_input_mode(.analog);

    try uart.apply_runtime(.{
        .clock_speed = rcc.get_clock(.USART1),
        .baud_rate = 115_200,
    });
    stm32.uart.init_logger(&uart);
    try adc1.enable();
    try adc3.enable();

    adc1.set_channel_sample_rate(adc1_channel_ch4, .@"16.5");
    adc1.set_channel_sample_rate(adc1_channel_ch14, .@"16.5");
    adc1.load_sequence(&.{ adc1_channel_ch4, adc1_channel_ch14 });

    adc3.set_channel_sample_rate(adc3_channel_internal_0, .@"810.5");
    adc3.set_channel_sample_rate(adc3_channel_internal_1, .@"810.5");
    adc3.load_sequence(&.{ adc3_channel_internal_0, adc3_channel_internal_1 });

    var internal0_stats = ChannelStats{};
    var internal1_stats = ChannelStats{};
    var ch4_stats = ChannelStats{};
    var ch14_stats = ChannelStats{};
    var latest_single: [4]u16 = .{0} ** 4;
    var latest_probe17: u16 = 0;
    var iteration: usize = 0;
    const vrefint_cal = read_otp_u16(vrefint_cal_addr);

    std.log.info("start ADC scan", .{});
    std.log.info("Move the knob during this test. Internal channels are sampled on ADC3.", .{});
    std.log.info("OTP VREFINT_CAL(0x{x:0>8})={d}", .{ vrefint_cal_addr, vrefint_cal });
    while (true) {
        const adc3_buf: []const u16 = try adc3.read_multiple_channels(&adc3_out_buf);
        const adc1_buf: []const u16 = try adc1.read_multiple_channels(&adc1_out_buf);

        if (adc3_buf.len < 2 or adc1_buf.len < 2) {
            std.log.info("ADC sequence shortened unexpectedly (adc3_len={d}, adc1_len={d}); restoring sequences", .{ adc3_buf.len, adc1_buf.len });
            adc1.load_sequence(&.{ adc1_channel_ch4, adc1_channel_ch14 });
            adc3.load_sequence(&.{ adc3_channel_internal_0, adc3_channel_internal_1 });
            print_register_snapshot();
            time.sleep_ms(100);
            continue;
        }

        const latest_multi: [4]u16 = .{ adc3_buf[0], adc3_buf[1], adc1_buf[0], adc1_buf[1] };

        internal0_stats.observe(latest_multi[0]);
        internal1_stats.observe(latest_multi[1]);
        ch4_stats.observe(latest_multi[2]);
        ch14_stats.observe(latest_multi[3]);

        if (@mod(iteration, 5) == 0) {
            latest_single = .{
                try adc3.read_single_channel(adc3_channel_internal_0),
                try adc3.read_single_channel(adc3_channel_internal_1),
                try adc1.read_single_channel(adc1_channel_ch4),
                try adc1.read_single_channel(adc1_channel_ch14),
            };
            latest_probe17 = try adc3.read_single_channel(adc3_channel_probe_17);

            // read_single_channel rewrites SQR1 to single-rank mode; restore scan sequences.
            adc1.load_sequence(&.{ adc1_channel_ch4, adc1_channel_ch14 });
            adc3.load_sequence(&.{ adc3_channel_internal_0, adc3_channel_internal_1 });
        }

        iteration += 1;

        // std.log.info("\x1B[2J\x1B[H", .{});
        std.log.info("multi  ADC3_CH18={d:0>5} ADC3_CH19={d:0>5} ADC1_CH4={d:0>5} ADC1_CH14={d:0>5}", .{
            latest_multi[0],
            latest_multi[1],
            latest_multi[2],
            latest_multi[3],
        });
        std.log.info("single ADC3_CH18={d:0>5} ADC3_CH19={d:0>5} ADC1_CH4={d:0>5} ADC1_CH14={d:0>5}", .{
            latest_single[0],
            latest_single[1],
            latest_single[2],
            latest_single[3],
        });
        std.log.info("probe  ADC3_CH17={d:0>5}", .{latest_probe17});
        std.log.info("span   CH18={d:0>5} CH19={d:0>5} CH4={d:0>5} CH14={d:0>5}", .{
            internal0_stats.span(),
            internal1_stats.span(),
            ch4_stats.span(),
            ch14_stats.span(),
        });

        const vdda_from_ch18 = calc_vdda_mv(latest_multi[0], vrefint_cal);
        const vdda_from_ch19 = calc_vdda_mv(latest_multi[1], vrefint_cal);
        if (vdda_from_ch18) |mv| {
            std.log.info("estVDDA from CH18 candidate: {d}mV", .{mv});
        } else {
            std.log.info("estVDDA from CH18 candidate: n/a", .{});
        }
        if (vdda_from_ch19) |mv| {
            std.log.info("estVDDA from CH19 candidate: {d}mV", .{mv});
        } else {
            std.log.info("estVDDA from CH19 candidate: n/a", .{});
        }

        print_diagnosis(
            latest_multi,
            latest_single,
            internal0_stats,
            internal1_stats,
            ch4_stats,
            ch14_stats,
        );

        if (@mod(iteration, 10) == 0) {
            print_register_snapshot();
        }

        time.sleep_ms(100);
    }
}
