const microzig = @import("microzig");
const enums = @import("../common/enums.zig");
const util = @import("../common/util.zig");

//expose only configurations structs
pub const Peripherals = enums.Peripherals;
const RCC = microzig.chip.peripherals.RCC;

pub fn set_clock(comptime peri: Peripherals, state: u1) void {
    const peri_name = @tagName(peri);
    if (util.match_name(peri_name, &.{"RTC"})) {
        @panic("RTC not implemented yet");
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
    })) "AHB2ENR" else @panic("Unsported peripheral clock");

    @field(RCC, rcc_register_name).modify_one(field, state);
}

pub fn enable_clock(comptime peri: Peripherals) void {
    set_clock(peri, 1);
}

pub fn disable_clock(comptime peri: Peripherals) void {
    set_clock(peri, 0);
}
