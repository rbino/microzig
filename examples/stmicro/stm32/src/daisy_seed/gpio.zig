const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;

pub fn main() !void {
    _ = try rcc.apply(.{});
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
