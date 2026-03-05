const std = @import("std");
const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;

const adc = stm32.adc.ADC.init(.ADC1);

const knob = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const led_ext = gpio.Pin.from_port(.A, 2); // Daisy GPIO28 (libDaisy Knob example LED)
const led_user = gpio.Pin.from_port(.C, 7); // Daisy onboard LED

pub fn main() !void {
    _ = try rcc.apply(.{});

    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.ADC1);

    time.init_timer(.TIM3);

    knob.set_input_mode(.analog);
    led_ext.set_output_mode(.general_purpose_push_pull, .max_50MHz);
    led_user.set_output_mode(.general_purpose_push_pull, .max_50MHz);

    try adc.enable();
    adc.set_channel_sample_rate(4, .@"64.5");

    var pwm: f32 = 0.0;
    var min_raw: u16 = std.math.maxInt(u16);
    var max_raw: u16 = 0;

    while (true) {
        const value = try adc.read_single_channel(4);

        if (value < min_raw) min_raw = value;
        if (value > max_raw) max_raw = value;

        const span_u16: u16 = @max(max_raw - min_raw, 1);
        const value_u16 = value - min_raw;
        const norm: f32 = @as(f32, @floatFromInt(value_u16)) / @as(f32, @floatFromInt(span_u16));

        // libDaisy Led::Set() applies cubic gamma correction.
        const bright = norm * norm * norm;

        pwm += 120.0 / 1000.0;
        if (pwm > 1.0) pwm -= 1.0;

        const on: u1 = @intFromBool(bright > pwm);

        led_ext.put(on);
        led_user.put(on);
        time.sleep_ms(1);
    }
}
