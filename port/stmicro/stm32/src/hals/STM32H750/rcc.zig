const microzig = @import("microzig");
const enums = @import("../common/enums.zig");
const util = @import("../common/util.zig");

pub const Config = struct {};
pub const ClockInitError = error{};

//expose only configurations structs
pub const Peripherals = enums.Peripherals;
const RCC = microzig.chip.peripherals.RCC;
const HPRE = microzig.chip.types.peripherals.rcc_h7rm0433.HPRE;
const PPRE = microzig.chip.types.peripherals.rcc_h7rm0433.PPRE;
const TIMPRE = microzig.chip.types.peripherals.rcc_h7rm0433.TIMPRE;

const sys_clk_hz: u32 = 64_000_000;

pub fn apply(comptime _: Config) ClockInitError!void {
    // Keep the boot clock tree. This is enough for current Daisy examples.
}

pub inline fn get_sys_clk() u32 {
    return sys_clk_hz;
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
    const d1 = RCC.D1CFGR.read();
    const d2 = RCC.D2CFGR.read();
    const d3 = RCC.D3CFGR.read();

    const hclk = sys_clk_hz / hpre_div(d1.HPRE);
    const pclk1 = hclk / ppre_div(d2.D2PPRE1);
    const pclk2 = hclk / ppre_div(d2.D2PPRE2);
    const pclk4 = hclk / ppre_div(d3.D3PPRE);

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
        return timer_kernel_from_pclk(pclk1, d2.D2PPRE1);
    }

    if (comptime util.match_name(peri_name, &.{
        "TIM1",
        "TIM8",
        "TIM15",
        "TIM16",
        "TIM17",
    })) {
        return timer_kernel_from_pclk(pclk2, d2.D2PPRE2);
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
        "SPI2",
        "SPI3",
    })) {
        return pclk1;
    }

    if (comptime util.match_name(peri_name, &.{
        "USART1",
        "USART6",
        "SPI1",
        "SPI4",
        "SPI5",
    })) {
        return pclk2;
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
        return hclk;
    }

    if (comptime util.match_name(peri_name, &.{
        "RTC",
    })) {
        return 32_000;
    }

    return sys_clk_hz;
}

pub fn set_clock(comptime peri: Peripherals, state: u1) void {
    const peri_name = @tagName(peri);
    if (util.match_name(peri_name, &.{"RTC"})) {
        RCC.BDCR.modify(.{ .RTCEN = state });
        return;
    }

    const field = comptime if (util.match_name(peri_name, &.{
        "ADC1",
        "ADC2",
    })) "ADC12EN" else if (util.match_name(peri_name, &.{
        "ADC3",
        "ADC4",
    })) "ADC34EN" else if (util.match_name(peri_name, &.{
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
