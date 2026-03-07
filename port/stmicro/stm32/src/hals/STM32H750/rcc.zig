const std = @import("std");
const microzig = @import("microzig");
const enums = @import("../common/enums.zig");
const util = @import("../common/util.zig");
const clock_tree = @import("ClockTree").get_mcu_tree(microzig.config.chip_name);

pub const Config = clock_tree.Config;
pub const ClockInitError = error{UnsupportedClockConfig};

pub const ResetReason = enum {
    low_power,
    window_watchdog,
    independent_watchdog,
    POR_or_PDR,
    NRST,
    software,
    other,
};

pub const Bus = enum {
    AHB1,
    AHB2,
    AHB3,
    AHB4,
    APB1L,
    APB1H,
    APB2,
    APB3,
    APB4,
};

//expose only configurations structs
pub const Peripherals = enums.Peripherals;
const RCC = microzig.chip.peripherals.RCC;
const PWR = microzig.chip.peripherals.PWR;
const SYSCFG = microzig.chip.peripherals.SYSCFG;
const FLASH = microzig.chip.peripherals.FLASH;
const HPRE = microzig.chip.types.peripherals.rcc_h7rm0433.HPRE;
const PPRE = microzig.chip.types.peripherals.rcc_h7rm0433.PPRE;
const TIMPRE = microzig.chip.types.peripherals.rcc_h7rm0433.TIMPRE;
const SW = microzig.chip.types.peripherals.rcc_h7rm0433.SW;
const PLLSRC = microzig.chip.types.peripherals.rcc_h7rm0433.PLLSRC;
const HSIDIV = microzig.chip.types.peripherals.rcc_h7rm0433.HSIDIV;
const PLLM = microzig.chip.types.peripherals.rcc_h7rm0433.PLLM;
const PLLN = microzig.chip.types.peripherals.rcc_h7rm0433.PLLN;
const PLLDIV = microzig.chip.types.peripherals.rcc_h7rm0433.PLLDIV;
const PLLRGE = microzig.chip.types.peripherals.rcc_h7rm0433.PLLRGE;
const PLLVCOSEL = microzig.chip.types.peripherals.rcc_h7rm0433.PLLVCOSEL;
const SAISEL = microzig.chip.types.peripherals.rcc_h7rm0433.SAISEL;
const VOS = microzig.chip.types.peripherals.pwr_h7rm0433.VOS;

var current_clocks: clock_tree.Clock_Output = blk: {
    const out = clock_tree.get_clocks(microzig.options.hal.rcc_clock_config) catch unreachable;
    break :blk out.clock;
};
var clocks_applied: bool = false;

pub fn ensure_applied() void {
    if (!clocks_applied) {
        _ = apply(microzig.options.hal.rcc_clock_config) catch unreachable;
    }
}

fn enable_backup_domain_access() void {
    RCC.APB4ENR.modify(.{ .RTCAPBEN = 1 });
    PWR.CR1.modify(.{ .DBP = 1 });
}

fn to_u32(value: anytype, default: u32) u32 {
    return switch (@typeInfo(@TypeOf(value))) {
        .optional => if (value) |v| to_u32(v, default) else default,
        .float => blk: {
            const out: u32 = @intFromFloat(value);
            break :blk if (out == 0) default else out;
        },
        .@"enum" => blk: {
            const out: u32 = @intFromEnum(value);
            break :blk if (out == 0) default else out;
        },
        .int, .comptime_int => blk: {
            const out: u32 = @intCast(value);
            break :blk if (out == 0) default else out;
        },
        else => @compileError("Unsupported to_u32 input type"),
    };
}

fn list_get_u32(item: anytype) u32 {
    const value = item.get();
    return switch (@typeInfo(@TypeOf(value))) {
        .float => @intFromFloat(value),
        else => @intCast(value),
    };
}

fn hpre_from_div(div: u32) ClockInitError!HPRE {
    return switch (div) {
        1 => .Div1,
        2 => .Div2,
        4 => .Div4,
        8 => .Div8,
        16 => .Div16,
        64 => .Div64,
        128 => .Div128,
        256 => .Div256,
        512 => .Div512,
        else => error.UnsupportedClockConfig,
    };
}

fn ppre_from_div(div: u32) ClockInitError!PPRE {
    return switch (div) {
        1 => .Div1,
        2 => .Div2,
        4 => .Div4,
        8 => .Div8,
        16 => .Div16,
        else => error.UnsupportedClockConfig,
    };
}

fn hsidiv_from_div(div: u32) ClockInitError!HSIDIV {
    return switch (div) {
        1 => .Div1,
        2 => .Div2,
        4 => .Div4,
        8 => .Div8,
        else => error.UnsupportedClockConfig,
    };
}

fn sw_from_source_idx(idx: usize) ClockInitError!SW {
    return switch (idx) {
        0 => .HSI,
        1 => .CSI,
        2 => .HSE,
        3 => .PLL1_P,
        else => error.UnsupportedClockConfig,
    };
}

fn pllsrc_from_idx(idx: usize) ClockInitError!PLLSRC {
    return switch (idx) {
        0 => .HSI,
        1 => .CSI,
        2 => .HSE,
        else => error.UnsupportedClockConfig,
    };
}

fn pll_m_from_div(div: u32) ClockInitError!PLLM {
    if (div < 1 or div > 63) return error.UnsupportedClockConfig;
    return @enumFromInt(div);
}

fn pll_n_from_mul(mul: u32) ClockInitError!PLLN {
    if (mul < 4 or mul > 512) return error.UnsupportedClockConfig;
    return @enumFromInt(mul - 1);
}

fn pll_div_from_div(div: u32) ClockInitError!PLLDIV {
    if (div < 1 or div > 128) return error.UnsupportedClockConfig;
    return @enumFromInt(div - 1);
}

fn pll_rge_from_idx(idx: usize) ClockInitError!PLLRGE {
    return switch (idx) {
        0 => .Range1,
        1 => .Range2,
        2 => .Range4,
        3 => .Range8,
        else => error.UnsupportedClockConfig,
    };
}

fn pll_vcosel_from_idx(idx: usize) ClockInitError!PLLVCOSEL {
    return switch (idx) {
        0 => .MediumVCO,
        1 => .WideVCO,
        else => error.UnsupportedClockConfig,
    };
}

fn saisel_from_idx(idx: usize) ClockInitError!SAISEL {
    return switch (idx) {
        0 => .PLL1_Q,
        1 => .PLL2_P,
        2 => .PLL3_P,
        3 => .I2S_CKIN,
        4 => .PER,
        else => error.UnsupportedClockConfig,
    };
}

fn pwr_vos_from_clocktree(scale: anytype) ClockInitError!VOS {
    return switch (scale) {
        .PWR_REGULATOR_VOLTAGE_SCALE3 => .Scale3,
        .PWR_REGULATOR_VOLTAGE_SCALE2 => .Scale2,
        .PWR_REGULATOR_VOLTAGE_SCALE1 => .Scale1,
        .PWR_REGULATOR_VOLTAGE_SCALE0 => error.UnsupportedClockConfig,
    };
}

fn flash_latency_from_clocktree(latency: anytype) u3 {
    return switch (latency) {
        .FLASH_LATENCY_0 => 0,
        .FLASH_LATENCY_1 => 1,
        .FLASH_LATENCY_2 => 2,
        .FLASH_LATENCY_3 => 3,
        .FLASH_LATENCY_4 => 4,
    };
}

fn apply_internal(config: anytype) ClockInitError!void {
    if (config.PWR_Regulator_Voltage_Scale) |scale| {
        // On STM32H750, Scale0 uses Scale1 + SYSCFG overdrive (ODEN).
        RCC.APB4ENR.modify(.{ .SYSCFGEN = 1 });

        if (scale == .PWR_REGULATOR_VOLTAGE_SCALE0) {
            PWR.D3CR.modify(.{ .VOS = .Scale1 });
            while (PWR.D3CR.read().VOSRDY == 0) {
                asm volatile ("nop");
            }
            SYSCFG.PWRCR.modify(.{ .ODEN = 1 });
            while (PWR.D3CR.read().VOSRDY == 0) {
                asm volatile ("nop");
            }
        } else {
            SYSCFG.PWRCR.modify(.{ .ODEN = 0 });
            PWR.D3CR.modify(.{ .VOS = try pwr_vos_from_clocktree(scale) });
            while (PWR.D3CR.read().VOSRDY == 0) {
                asm volatile ("nop");
            }
        }
    }

    if (config.FLatency) |latency| {
        FLASH.ACR.modify(.{ .LATENCY = flash_latency_from_clocktree(latency) });
    }

    if (config.flags.EnableHSE) {
        RCC.CR.modify(.{ .HSEBYP = @intFromBool(config.flags.HSEByPass), .HSEON = 1 });
        while (RCC.CR.read().HSERDY == 0) {
            asm volatile ("nop");
        }
    }

    if (config.HSIDiv) |div| {
        RCC.CR.modify(.{ .HSIDIV = try hsidiv_from_div(list_get_u32(div)) });
    }
    RCC.CR.modify(.{ .HSION = 1 });
    while (RCC.CR.read().HSIRDY == 0) {
        asm volatile ("nop");
    }

    if (config.flags.PLLUsed) {
        RCC.CR.modify(.{ .@"PLLON[0]" = 0 });
        while (RCC.CR.read().@"PLLRDY[0]" != 0) {
            asm volatile ("nop");
        }

        if (config.PLLSource) |src| {
            RCC.PLLCKSELR.modify(.{ .PLLSRC = try pllsrc_from_idx(src.get()) });
        }
        if (config.DIVM1) |divm| {
            RCC.PLLCKSELR.modify(.{ .@"DIVM[0]" = try pll_m_from_div(@intFromFloat(divm)) });
        }
        if (config.DIVN1) |divn| {
            RCC.@"PLLDIVR[0]".modify_one("PLLN", try pll_n_from_mul(@intFromFloat(divn)));
        }
        if (config.DIVP1) |divp| {
            RCC.@"PLLDIVR[0]".modify_one("PLLP", try pll_div_from_div(list_get_u32(divp)));
        }
        if (config.DIVQ1) |divq| {
            RCC.@"PLLDIVR[0]".modify_one("PLLQ", try pll_div_from_div(@intFromFloat(divq)));
        }
        if (config.DIVR1) |divr| {
            RCC.@"PLLDIVR[0]".modify_one("PLLR", try pll_div_from_div(@intFromFloat(divr)));
        }

        if (@hasField(@TypeOf(config), "PLL1_VCI_Range")) {
            if (config.PLL1_VCI_Range) |vci| {
                RCC.PLLCFGR.modify(.{ .@"PLLRGE[0]" = try pll_rge_from_idx(to_u32(vci, 0)) });
            }
        }
        if (@hasField(@TypeOf(config), "PLL1_VCO_SEL")) {
            if (config.PLL1_VCO_SEL) |vco| {
                RCC.PLLCFGR.modify(.{ .@"PLLVCOSEL[0]" = try pll_vcosel_from_idx(to_u32(vco, 0)) });
            }
        }

        RCC.PLLCFGR.modify(.{
            .@"DIVPEN[0]" = @intFromBool(config.DIVP1 != null),
            .@"DIVQEN[0]" = @intFromBool(config.DIVQ1 != null),
            .@"DIVREN[0]" = @intFromBool(config.DIVR1 != null),
        });

        RCC.CR.modify(.{ .@"PLLON[0]" = 1 });
        while (RCC.CR.read().@"PLLRDY[0]" == 0) {
            asm volatile ("nop");
        }
    }

    if (@hasField(@TypeOf(config), "DIVM3") and @hasField(@TypeOf(config), "DIVN3")) {
        const cfg = config;
        if (cfg.DIVM3 != null and cfg.DIVN3 != null) {
            RCC.CR.modify(.{ .@"PLLON[2]" = 0 });
            while (RCC.CR.read().@"PLLRDY[2]" != 0) {
                asm volatile ("nop");
            }

            RCC.PLLCKSELR.modify(.{ .@"DIVM[2]" = try pll_m_from_div(to_u32(cfg.DIVM3.?, 1)) });
            RCC.@"PLLDIVR[2]".modify_one("PLLN", try pll_n_from_mul(@intFromFloat(cfg.DIVN3.?)));

            if (cfg.DIVP3) |divp| {
                RCC.@"PLLDIVR[2]".modify_one("PLLP", try pll_div_from_div(to_u32(divp, 1)));
            }
            if (cfg.DIVQ3) |divq| {
                RCC.@"PLLDIVR[2]".modify_one("PLLQ", try pll_div_from_div(to_u32(divq, 1)));
            }
            if (cfg.DIVR3) |divr| {
                RCC.@"PLLDIVR[2]".modify_one("PLLR", try pll_div_from_div(to_u32(divr, 1)));
            }

            if (@hasField(@TypeOf(cfg), "PLL3_VCI_Range")) {
                if (cfg.PLL3_VCI_Range) |vci| {
                    RCC.PLLCFGR.modify(.{ .@"PLLRGE[2]" = try pll_rge_from_idx(to_u32(vci, 0)) });
                }
            }
            if (@hasField(@TypeOf(cfg), "PLL3_VCO_SEL")) {
                if (cfg.PLL3_VCO_SEL) |vco| {
                    RCC.PLLCFGR.modify(.{ .@"PLLVCOSEL[2]" = try pll_vcosel_from_idx(to_u32(vco, 0)) });
                }
            }

            RCC.PLLCFGR.modify(.{
                .@"DIVPEN[2]" = @intFromBool(cfg.DIVP3 != null),
                .@"DIVQEN[2]" = @intFromBool(cfg.DIVQ3 != null),
                .@"DIVREN[2]" = @intFromBool(cfg.DIVR3 != null),
            });

            if (@hasField(@TypeOf(cfg), "PLL3FRACN")) {
                if (cfg.PLL3FRACN) |fracn| {
                    RCC.PLLCFGR.modify(.{ .@"PLLFRACEN[2]" = 0 });
                    RCC.@"PLLFRACR[2]".modify(.{ .FRACN = @as(u13, @intCast(to_u32(fracn, 0) & 0x1FFF)) });
                    RCC.PLLCFGR.modify(.{ .@"PLLFRACEN[2]" = 1 });
                }
            }

            RCC.CR.modify(.{ .@"PLLON[2]" = 1 });
            while (RCC.CR.read().@"PLLRDY[2]" == 0) {
                asm volatile ("nop");
            }
        }
    }

    if (config.HPRE) |hpre| {
        RCC.D1CFGR.modify(.{ .HPRE = try hpre_from_div(list_get_u32(hpre)) });
    }
    if (config.D1CPRE) |d1cpre| {
        RCC.D1CFGR.modify(.{ .D1CPRE = try hpre_from_div(list_get_u32(d1cpre)) });
    }
    if (config.D1PPRE) |d1ppre| {
        RCC.D1CFGR.modify(.{ .D1PPRE = try ppre_from_div(list_get_u32(d1ppre)) });
    }
    if (config.D2PPRE1) |d2ppre1| {
        RCC.D2CFGR.modify(.{ .D2PPRE1 = try ppre_from_div(list_get_u32(d2ppre1)) });
    }
    if (config.D2PPRE2) |d2ppre2| {
        RCC.D2CFGR.modify(.{ .D2PPRE2 = try ppre_from_div(list_get_u32(d2ppre2)) });
    }
    if (config.D3PPRE) |d3ppre| {
        RCC.D3CFGR.modify(.{ .D3PPRE = try ppre_from_div(list_get_u32(d3ppre)) });
    }

    if (config.SYSCLKSource) |source| {
        const sw = try sw_from_source_idx(source.get());
        RCC.CFGR.modify(.{ .SW = sw });
        while (RCC.CFGR.read().SWS != sw) {
            asm volatile ("nop");
        }
    }

    if (@hasField(@TypeOf(config), "SAI1CLockSelection")) {
        if (config.SAI1CLockSelection) |sel| {
            RCC.D2CCIP1R.modify(.{ .SAI1SEL = try saisel_from_idx(sel.get()) });
        }
    }

    if (@hasField(@TypeOf(config), "SAI23CLockSelection")) {
        if (config.SAI23CLockSelection) |sel| {
            RCC.D2CCIP1R.modify(.{ .SAI23SEL = try saisel_from_idx(sel.get()) });
        }
    }
}

pub fn apply(comptime config: Config) ClockInitError!clock_tree.Clock_Output {
    const out_data = comptime clock_tree.get_clocks(config) catch unreachable;
    try apply_internal(out_data.config);
    current_clocks = out_data.clock;
    clocks_applied = true;
    return out_data.clock;
}

pub inline fn get_sys_clk() u32 {
    return @intFromFloat(current_clocks.SysCLKOutput);
}

fn hpre_div(hpre: HPRE) u32 {
    return switch (hpre) {
        .Div1 => 1,
        .Div2 => 2,
        .Div4 => 4,
        .Div8 => 8,
        .Div16 => 16,
        .Div64 => 64,
        .Div128 => 128,
        .Div256 => 256,
        .Div512 => 512,
        else => 1,
    };
}

fn ppre_div(ppre: PPRE) u32 {
    return switch (ppre) {
        .Div1 => 1,
        .Div2 => 2,
        .Div4 => 4,
        .Div8 => 8,
        .Div16 => 16,
        else => 1,
    };
}

fn timer_mul() u32 {
    return switch (RCC.CFGR.read().TIMPRE) {
        .DefaultX2 => 2,
        .DefaultX4 => 4,
    };
}

fn timer_kernel_from_pclk(pclk: u32, ppre: PPRE) u32 {
    if (ppre == .Div1) return pclk;
    return pclk * timer_mul();
}

pub fn get_clock(comptime source: Peripherals) u32 {
    const peri_name = @tagName(source);
    const hclk: u32 = @intFromFloat(current_clocks.AHBOutput);
    const pclk1: u32 = @intFromFloat(current_clocks.APB1Output);
    const pclk2: u32 = @intFromFloat(current_clocks.APB2Output);
    const pclk4: u32 = @intFromFloat(current_clocks.APB4Output);

    if (comptime util.match_name(peri_name, &.{
        "TIM2",
        "TIM3",
        "TIM4",
        "TIM5",
        "TIM6",
        "TIM7",
        "TIM12",
        "TIM13",
        "TIM14",
    })) {
        return to_u32(current_clocks.Tim1Output, pclk1);
    }

    if (comptime util.match_name(peri_name, &.{
        "TIM1",
        "TIM8",
        "TIM15",
        "TIM16",
        "TIM17",
    })) {
        return to_u32(current_clocks.Tim2Output, pclk2);
    }

    if (comptime util.match_name(peri_name, &.{
        "USART2",
        "USART3",
        "UART4",
        "UART5",
        "UART7",
        "UART8",
        "I2C1",
        "I2C2",
        "I2C3",
        "SPI3",
    })) {
        return to_u32(current_clocks.I2C123output, pclk1);
    }

    if (comptime util.match_name(peri_name, &.{
        "SPI2",
    })) {
        return to_u32(current_clocks.SPI123output, pclk1);
    }

    if (comptime util.match_name(peri_name, &.{
        "USART1",
        "USART6",
        "SPI1",
    })) {
        return if (util.match_name(peri_name, &.{ "USART1", "USART6" }))
            to_u32(current_clocks.USART16output, pclk2)
        else
            to_u32(current_clocks.SPI123output, pclk2);
    }

    if (comptime util.match_name(peri_name, &.{
        "SPI4",
        "SPI5",
    })) {
        return to_u32(current_clocks.SPI45output, pclk2);
    }

    if (comptime util.match_name(peri_name, &.{
        "LPUART1",
        "I2C4",
        "SPI6",
        "LPTIM2",
        "LPTIM3",
        "LPTIM4",
        "LPTIM5",
        "RTCAPB",
        "SYSCFG",
    })) {
        if (comptime util.match_name(peri_name, &.{"LPUART1"})) return to_u32(current_clocks.LPUART1output, pclk4);
        if (comptime util.match_name(peri_name, &.{"I2C4"})) return to_u32(current_clocks.I2C4output, pclk4);
        if (comptime util.match_name(peri_name, &.{"SPI6"})) return to_u32(current_clocks.SPI6output, pclk4);
        if (comptime util.match_name(peri_name, &.{ "LPTIM2", "LPTIM3", "LPTIM4", "LPTIM5" })) return to_u32(current_clocks.LPTIM345output, pclk4);
        return pclk4;
    }

    if (comptime util.match_name(peri_name, &.{
        "GPIO",
        "DMA",
        "BDMA",
        "MDMA",
        "CRC",
        "ADC",
    })) {
        if (comptime util.match_name(peri_name, &.{"GPIO"})) return to_u32(current_clocks.AHB4Output, hclk);
        if (comptime util.match_name(peri_name, &.{ "DMA1", "DMA2" })) return to_u32(current_clocks.AHB12Output, hclk);
        if (comptime util.match_name(peri_name, &.{"ADC"})) return to_u32(current_clocks.ADCoutput, hclk);
        return hclk;
    }

    if (comptime util.match_name(peri_name, &.{
        "RTC",
    })) {
        return to_u32(current_clocks.RTCOutput, 32_000);
    }

    return get_sys_clk();
}

pub fn get_reset_reason() ResetReason {
    const rsr = RCC.RSR.read();
    const reason: ResetReason = blk: {
        if (rsr.PINRSTF == 1) break :blk .NRST;
        if (rsr.PORRSTF == 1 or rsr.BORRSTF == 1) break :blk .POR_or_PDR;
        if (rsr.SFTRSTF == 1) break :blk .software;
        if (rsr.IWDG1RSTF == 1) break :blk .independent_watchdog;
        if (rsr.WWDG1RSTF == 1) break :blk .window_watchdog;
        if (rsr.LPWRRSTF == 1) break :blk .low_power;
        break :blk .other;
    };

    RCC.RSR.modify(.{ .RMVF = 1 });
    return reason;
}

pub fn enable_rtc(on: bool) void {
    enable_backup_domain_access();
    if (on) {
        if (RCC.CSR.read().LSIRDY == 0) {
            RCC.CSR.modify(.{ .LSION = 1 });
            while (RCC.CSR.read().LSIRDY == 0) {
                asm volatile ("nop");
            }
        }
        if (RCC.BDCR.read().RTCSEL == .DISABLE) {
            RCC.BDCR.modify(.{ .RTCSEL = .LSI });
        }
    }
    RCC.BDCR.modify(.{ .RTCEN = @intFromBool(on) });
}

pub fn rtc_running() bool {
    return RCC.BDCR.read().RTCEN == 1;
}

pub fn reset_clock(comptime peri: Peripherals) void {
    const peri_name = @tagName(peri);
    const field = comptime if (util.match_name(peri_name, &.{
        "ADC1",
        "ADC2",
    })) "ADC12RST" else if (util.match_name(peri_name, &.{
        "ADC3",
        "ADC4",
    })) "ADC3RST" else if (util.match_name(peri_name, &.{
        "COMP1",
        "COMP2",
    })) "COMP12RST" else peri_name ++ "RST";

    const rcc_register_name = comptime if (util.match_name(peri_name, &.{
        "SDMMC1",
        "QSPI",
        "FMC",
        "JPGDEC",
        "DMA2D",
        "MDMA",
    })) "AHB3RSTR" else if (util.match_name(peri_name, &.{
        "USB",
        "ETH",
        "ADC1",
        "ADC2",
        "DMA2",
        "DMA1",
    })) "AHB1RSTR" else if (util.match_name(peri_name, &.{
        "SRAM",
        "SDMMC2",
        "RNG",
        "HASH",
        "CRYPT",
        "DCMI",
    })) "AHB2RSTR" else if (util.match_name(peri_name, &.{
        "BKPRAM",
        "HSEM",
        "ADC3",
        "BDMA",
        "CRC",
        "GPIO",
    })) "AHB4RSTR" else if (util.match_name(peri_name, &.{
        "WWDG",
        "LTDC",
    })) "APB3RSTR" else if (util.match_name(peri_name, &.{
        "UART",
        "CEC",
        "I2C1",
        "I2C2",
        "I2C3",
        "USART2",
        "USART3",
        "SPDIF",
        "SPI2",
        "SPI3",
        "LPTIM1",
        "TIM2",
        "TIM3",
        "TIM4",
        "TIM5",
        "TIM6",
        "TIM7",
        "TIM12",
        "TIM13",
        "TIM14",
    })) "APB1LRSTR" else if (util.match_name(peri_name, &.{
        "FDCAN",
        "MDIOS",
        "OPAMP",
        "SWP",
        "CRS",
    })) "APB1HRSTR" else if (util.match_name(peri_name, &.{
        "HRTIM",
        "DFSDM",
        "SAI1",
        "SAI2",
        "SAI3",
        "SPI1",
        "SPI4",
        "SPI5",
        "TIM1",
        "TIM8",
        "TIM15",
        "TIM16",
        "TIM17",
        "USART1",
        "USART6",
    })) "APB2RSTR" else if (util.match_name(peri_name, &.{
        "SAI4",
        "VREF",
        "COMP12",
        "LPTIM2",
        "LPTIM3",
        "LPTIM4",
        "LPTIM5",
        "I2C4",
        "SPI6",
        "LPUART1",
        "SYSCFG",
    })) "APB4RSTR" else @panic("Unsupported peripheral reset");

    @field(RCC, rcc_register_name).modify_one(field, 1);
    @field(RCC, rcc_register_name).raw = 0;
}

pub fn enable_all_clocks() void {
    RCC.AHB1ENR.raw = std.math.maxInt(u32);
    RCC.AHB2ENR.raw = std.math.maxInt(u32);
    RCC.AHB3ENR.raw = std.math.maxInt(u32);
    RCC.AHB4ENR.raw = std.math.maxInt(u32);
    RCC.APB1LENR.raw = std.math.maxInt(u32);
    RCC.APB1HENR.raw = std.math.maxInt(u32);
    RCC.APB2ENR.raw = std.math.maxInt(u32);
    RCC.APB3ENR.raw = std.math.maxInt(u32);
    RCC.APB4ENR.raw = std.math.maxInt(u32);
}

pub fn disable_all_clocks() void {
    RCC.AHB1ENR.raw = 0;
    RCC.AHB2ENR.raw = 0;
    RCC.AHB3ENR.raw = 0;
    RCC.AHB4ENR.raw = 0;
    RCC.APB1LENR.raw = 0;
    RCC.APB1HENR.raw = 0;
    RCC.APB2ENR.raw = 0;
    RCC.APB3ENR.raw = 0;
    RCC.APB4ENR.raw = 0;
}

pub fn reset_bus(bus: Bus) void {
    switch (bus) {
        .AHB1 => {
            RCC.AHB1RSTR.raw = std.math.maxInt(u32);
            RCC.AHB1RSTR.raw = 0;
        },
        .AHB2 => {
            RCC.AHB2RSTR.raw = std.math.maxInt(u32);
            RCC.AHB2RSTR.raw = 0;
        },
        .AHB3 => {
            RCC.AHB3RSTR.raw = std.math.maxInt(u32);
            RCC.AHB3RSTR.raw = 0;
        },
        .AHB4 => {
            RCC.AHB4RSTR.raw = std.math.maxInt(u32);
            RCC.AHB4RSTR.raw = 0;
        },
        .APB1L => {
            RCC.APB1LRSTR.raw = std.math.maxInt(u32);
            RCC.APB1LRSTR.raw = 0;
        },
        .APB1H => {
            RCC.APB1HRSTR.raw = std.math.maxInt(u32);
            RCC.APB1HRSTR.raw = 0;
        },
        .APB2 => {
            RCC.APB2RSTR.raw = std.math.maxInt(u32);
            RCC.APB2RSTR.raw = 0;
        },
        .APB3 => {
            RCC.APB3RSTR.raw = std.math.maxInt(u32);
            RCC.APB3RSTR.raw = 0;
        },
        .APB4 => {
            RCC.APB4RSTR.raw = std.math.maxInt(u32);
            RCC.APB4RSTR.raw = 0;
        },
    }
}

pub fn set_clock(comptime peri: Peripherals, state: u1) void {
    const peri_name = @tagName(peri);
    if (util.match_name(peri_name, &.{"RTC"})) {
        enable_rtc(state != 0);
        return;
    }

    const field = comptime if (util.match_name(peri_name, &.{
        "ADC1",
        "ADC2",
    })) "ADC12EN" else if (util.match_name(peri_name, &.{
        "ADC3",
    })) "ADC3EN" else if (util.match_name(peri_name, &.{
        "ADC4",
    })) "ADC4EN" else if (util.match_name(peri_name, &.{
        "COMP1",
        "COMP2",
    })) "COMP12EN" else peri_name ++ "EN";

    const rcc_register_name = comptime if (util.match_name(peri_name, &.{
        "SDMMC1",
        "QSPI",
        "FMC",
        "JPGDEC",
        "DMA2D",
        "MDMA",
    })) "AHB3ENR" else if (util.match_name(peri_name, &.{
        "USB",
        "ETH",
        "ADC1",
        "ADC2",
        "DMA2",
        "DMA1",
    })) "AHB1ENR" else if (util.match_name(peri_name, &.{
        "SRAM",
        "SDMMC2",
        "RNG",
        "HASH",
        "CRYPT",
        "DCMI",
    })) "AHB2ENR" else if (util.match_name(peri_name, &.{
        "BKPRAM",
        "HSEM",
        "ADC3",
        "BDMA",
        "CRC",
        "GPIO",
    })) "AHB4ENR" else if (util.match_name(peri_name, &.{
        "WWDG",
        "LTDC",
    })) "APB3ENR" else if (util.match_name(peri_name, &.{
        "UART",
        "CEC",
        "I2C1",
        "I2C2",
        "I2C3",
        "UART",
        "USART2",
        "USART3",
        "SPDIF",
        "SPI2",
        "SPI3",
        "LPTIM1",
        "TIM2",
        "TIM3",
        "TIM4",
        "TIM5",
        "TIM6",
        "TIM7",
        "TIM12",
        "TIM13",
        "TIM14",
    })) "APB1LENR" else if (util.match_name(peri_name, &.{
        "FDCAN",
        "MDIOS",
        "OPAMP",
        "SWP",
        "CRS",
    })) "APB1HENR" else if (util.match_name(peri_name, &.{
        "HRTIM",
        "DFSDM",
        "SAI1",
        "SAI2",
        "SAI3",
        "SPI1",
        "SPI4",
        "SPI5",
        "TIM1",
        "TIM8",
        "TIM15",
        "TIM16",
        "TIM17",
        "USART1",
        "USART6",
    })) "APB2ENR" else if (util.match_name(peri_name, &.{
        "SAI4",
        "RTCAPB",
        "VREF",
        "COMP12",
        "LPTIM2",
        "LPTIM3",
        "LPTIM4",
        "LPTIM5",
        "I2C4",
        "SPI6",
        "LPUART1",
        "SYSCFG",
    })) "APB4ENR" else @panic("Unsupported peripheral clock");

    @field(RCC, rcc_register_name).modify_one(field, state);
}

pub fn enable_clock(comptime peri: Peripherals) void {
    set_clock(peri, 1);
}

pub fn disable_clock(comptime peri: Peripherals) void {
    set_clock(peri, 0);
}

pub fn enable_dma(index: enums.DMA_Type) void {
    enable_clock(enums.to_peripheral(index));
}
