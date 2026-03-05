const std = @import("std");
const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const time = stm32.time;

const uart = stm32.uart.UART.init(.USART1);
const gpio = stm32.gpio;
const TX = gpio.Pin.from_port(.B, 6);

const ADC = microzig.hal.adc.ADC;
const ADC_pin1 = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const ADC_pin2 = gpio.Pin.from_port(.A, 2); // Daisy GPIO28

// STM32H750 temperature conversion constants
const v25 = 0.76;
const avg_slope = 0.0025;

fn adc_to_temp(val: usize) f32 {
    const temp_v: f32 = (@as(f32, @floatFromInt(val)) / 65536.0) * 3.3;
    return ((v25 - temp_v) / avg_slope) + 25.0;
}

pub const microzig_options = microzig.Options{
    .logFn = stm32.uart.log,
};

pub fn main() !void {
    _ = try rcc.apply(.{});

    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.USART1);
    rcc.enable_clock(.ADC1);
    rcc.enable_clock(.ADC3);

    time.init_timer(.TIM3);

    const adc_internal = ADC.init(.ADC3);
    const adc_external = ADC.init(.ADC1);

    var adc_internal_out_buf: [2]u16 = undefined;
    var adc_external_out_buf: [2]u16 = undefined;

    TX.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    ADC_pin1.set_input_mode(.analog);
    ADC_pin2.set_input_mode(.analog);

    try uart.apply_runtime(.{
        .clock_speed = rcc.get_clock(.USART1),
    });

    stm32.uart.init_logger(&uart);

    try adc_internal.enable();
    try adc_external.enable();

    // Internal channels on STM32H750 are provided by ADC3.
    adc_internal.set_channel_sample_rate(18, .@"810.5");
    adc_internal.set_channel_sample_rate(19, .@"810.5");
    adc_internal.load_sequence(&.{ 18, 19 }); // CH18: CPU temp, CH19: Vref

    adc_external.set_channel_sample_rate(4, .@"16.5");
    adc_external.set_channel_sample_rate(14, .@"16.5");
    adc_external.load_sequence(&.{ 4, 14 }); // CH4: GPIO21, CH14: GPIO28

    std.log.info("start ADC scan", .{});
    while (true) {
        const internal_buf = try adc_internal.read_multiple_channels(&adc_internal_out_buf);
        const external_buf = try adc_external.read_multiple_channels(&adc_external_out_buf);
        const adc_buf = [_]u16{ internal_buf[0], internal_buf[1], external_buf[0], external_buf[1] };

        time.sleep_ms(100);
        std.log.info("\x1B[2J\x1B[H", .{}); // Clear screen and move cursor to 1,1
        std.log.info("CPU temp: {d:.1}C", .{adc_to_temp(adc_buf[0])});
        std.log.info("Vref: {d:0>5}", .{adc_buf[1]});
        std.log.info("CH4: {d:0>5}", .{adc_buf[2]});
        std.log.info("CH14 {d}", .{adc_buf[3]});
    }
}
