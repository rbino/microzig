const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;

const adc = stm32.adc.ADC.init(.ADC1);

const knob = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const led = gpio.Pin.from_port(.A, 2); // Daisy GPIO28

pub fn main() !void {
    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.ADC1);

    time.init_timer(.TIM3);

    knob.set_input_mode(.analog);
    led.set_output_mode(.general_purpose_push_pull, .max_50MHz);

    adc.enable();
    adc.set_channel_sample_rate(4, .@"64.5");

    var pwm_phase: u8 = 0;
    while (true) {
        const value = try adc.read_single_channel(4);
        const duty: u8 = @intCast(value >> 8);

        led.put(if (pwm_phase < duty) 1 else 0);
        pwm_phase +%= 1;

        time.sleep_us(20);
    }
}
