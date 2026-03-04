const std = @import("std");
const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;
const Duration = microzig.drivers.time.Duration;

const i2c = stm32.i2c;

const uart = stm32.uart.UART.init(.USART1);
const TX = gpio.Pin.from_port(.B, 6);

const i2c1 = i2c.I2C.init(.I2C1);
const SCL = gpio.Pin.from_port(.B, 8);
const SDA = gpio.Pin.from_port(.B, 9);
const ADDR = i2c.Address.new(0x27);
const config = i2c.Config{
    .pclk = 64_000_000,
    .speed = 100_000,
    .mode = .standard,
};

pub const microzig_options = microzig.Options{
    .logFn = stm32.uart.log,
};

pub fn main() !void {
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.USART1);
    rcc.enable_clock(.I2C1);
    rcc.enable_clock(.TIM3);
    time.init_timer(.TIM3);

    TX.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    SCL.set_input_mode(.pull);
    SDA.set_input_mode(.pull);
    SCL.set_pull(.up);
    SDA.set_pull(.up);

    SCL.set_output_mode(.alternate_function_open_drain, .max_50MHz);
    SDA.set_output_mode(.alternate_function_open_drain, .max_50MHz);

    i2c1.apply(config);

    try uart.apply_runtime(.{
        .clock_speed = rcc.get_clock(.USART1),
    });

    stm32.uart.init_logger(&uart);

    var to_read: [1]u8 = undefined;
    std.log.info("start I2C master", .{});
    while (true) {
        for (0..0x20) |val| {
            std.log.info("sending {d}", .{val});
            i2c1.write_blocking(ADDR, &.{@intCast(val)}, Duration.from_ms(1000)) catch |err| {
                std.log.err("failed to send data | error {any}", .{err});
                i2c1.clear_errors();
                continue;
            };

            i2c1.read_blocking(ADDR, &to_read, Duration.from_ms(1000)) catch |err| {
                std.log.err("failed to read data | error {any}", .{err});
                i2c1.clear_errors();
                continue;
            };

            std.log.info("data received: {}", .{to_read[0]});
            time.sleep_ms(200);
        }
    }
}
