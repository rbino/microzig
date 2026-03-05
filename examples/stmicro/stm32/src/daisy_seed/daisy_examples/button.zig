const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;

const led = gpio.Pin.from_port(.C, 7); // Daisy onboard LED
const button = gpio.Pin.from_port(.A, 2); // Daisy GPIO28

pub fn main() !void {
    _ = try rcc.apply(.{});

    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOC);

    time.init_timer(.TIM3);

    led.set_output_mode(.general_purpose_push_pull, .max_50MHz);
    button.set_input_mode(.pull);
    button.set_pull(.up);

    var stable: u1 = 1;
    var candidate: u1 = 1;
    var debounce_count: u8 = 0;

    while (true) {
        const sample: u1 = @truncate(button.read());

        if (sample != candidate) {
            candidate = sample;
            debounce_count = 0;
        } else if (sample != stable) {
            debounce_count +%= 1;
            if (debounce_count >= 5) {
                stable = sample;
            }
        }

        led.put(if (stable == 0) 1 else 0);
        time.sleep_ms(1);
    }
}
