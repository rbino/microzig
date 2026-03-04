const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;

pub fn main() !void {
    _ = try rcc.apply(.{
        .HSE_VALUE = 16_000_000.0,
        .SYSCLKSource = .RCC_SYSCLKSOURCE_PLLCLK,
        .PLLSource = .RCC_PLLSOURCE_HSE,
        .DIVM1 = 4,
        .DIVN1 = 200,
        .DIVP1 = .@"2",
        .DIVQ1 = 5,
        .DIVR1 = 2,
        .D1CPRE = .RCC_SYSCLK_DIV1,
        .HPRE = .RCC_HCLK_DIV2,
        .D1PPRE = .RCC_APB3_DIV2,
        .D2PPRE1 = .RCC_APB1_DIV2,
        .D2PPRE2 = .RCC_APB2_DIV2,
        .D3PPRE = .RCC_APB4_DIV2,
        .flags = .{
            .HSEOscillator = true,
        },
    });
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.TIM3);
    time.init_timer(.TIM3);

    const led = gpio.Pin.from_port(.C, 7);
    led.set_output_mode(.general_purpose_push_pull, .max_50MHz);

    while (true) {
        time.sleep_ms(100);
        led.toggle();
    }
}
