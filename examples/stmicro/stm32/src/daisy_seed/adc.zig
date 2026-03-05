const std = @import("std");
const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const time = stm32.time;
const gpio = stm32.gpio;

const uart = stm32.uart.UART.init(.USART1);
const TX = gpio.Pin.from_port(.B, 6);

const ADC = stm32.adc.ADC;
const ADC_pin1 = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const ADC_pin2 = gpio.Pin.from_port(.A, 2); // Daisy GPIO28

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

    time.init_timer(.TIM3);
    const adc = ADC.init(.ADC1);
    var adc_out_buf: [10]u16 = undefined;

    TX.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    ADC_pin1.set_input_mode(.analog);
    ADC_pin2.set_input_mode(.analog);

    try uart.apply_runtime(.{
        .clock_speed = rcc.get_clock(.USART1),
        .baud_rate = 115_200,
    });
    stm32.uart.init_logger(&uart);
    try adc.enable();

    adc.set_channel_sample_rate(18, .@"810.5");
    adc.set_channel_sample_rate(19, .@"810.5");
    adc.set_channel_sample_rate(4, .@"16.5");
    adc.set_channel_sample_rate(2, .@"16.5");
    adc.load_sequence(&.{ 18, 19, 4, 2 });

    std.log.info("start ADC scan", .{});
    while (true) {
        const adc_buf: []const u16 = try adc.read_multiple_channels(&adc_out_buf);

        time.sleep_ms(100);
        std.log.info("\x1B[2J\x1B[H", .{});
        const rough_temp = adc_to_temp(adc_buf[0]);
        if (rough_temp > -40.0 and rough_temp < 150.0) {
            std.log.info("CPU temp (rough): {d:.1}C", .{rough_temp});
        } else {
            std.log.info("CPU temp (rough): n/a (raw={d:0>5})", .{adc_buf[0]});
        }
        std.log.info("Vref(raw): {d:0>5}", .{adc_buf[1]});
        std.log.info("CH4: {d:0>5}", .{adc_buf[2]});
        std.log.info("CH2: {d:0>5}", .{adc_buf[3]});
    }
}
