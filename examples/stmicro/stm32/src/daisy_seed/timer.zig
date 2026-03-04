const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const GPTimer = stm32.timer.GPTimer;
const time = stm32.time;

const ch1 = gpio.Pin.from_port(.A, 6);
const ch2 = gpio.Pin.from_port(.A, 7);
const ch3 = gpio.Pin.from_port(.B, 0);
const ch4 = gpio.Pin.from_port(.B, 1);

const pwm = GPTimer.init(.TIM3).into_pwm_mode();

pub fn main() !void {
    _ = try rcc.apply(.{});

    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.TIM4);
    time.init_timer(.TIM4);

    for (&[_]gpio.Pin{ ch1, ch2, ch3, ch4 }) |pin| {
        pin.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    }

    pwm.configure(.{
        .prescaler = 7,
        .auto_reload = 1000,
        .counter_mode = .{ .up = {} },
    });

    pwm.configure_channel(0, .{ .fast_mode = true });
    pwm.configure_channel(1, .{ .fast_mode = true, .polarity = .low });
    pwm.configure_channel(2, .{ .fast_mode = true, .invert = true });
    pwm.configure_channel(3, .{ .fast_mode = true, .polarity = .low, .invert = true });

    for (0..4) |channel| {
        pwm.set_channel(@intCast(channel), true);
    }

    while (true) {
        for (0..1000) |i| {
            pwm.set_duty(0, @intCast(i));
            pwm.set_duty(1, @intCast(i));
            pwm.set_duty(2, @intCast(i));
            pwm.set_duty(3, @intCast(i));
            pwm.force_update();
            time.sleep_ms(10);
        }
    }
}
