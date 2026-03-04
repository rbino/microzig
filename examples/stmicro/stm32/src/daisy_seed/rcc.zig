const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;

const uart = stm32.uart.UART.init(.USART1);
const TX = gpio.Pin.from_port(.B, 6);

pub const microzig_options = microzig.Options{
    .logFn = stm32.uart.log,
};

pub fn main() !void {
    _ = try rcc.apply(.{});
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.USART1);

    TX.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    try uart.apply_runtime(.{
        .clock_speed = rcc.get_clock(.USART1),
    });

    stm32.uart.init_logger(&uart);
    try uart.writer().print("sys freq: {d}\n", .{rcc.get_sys_clk()});

    while (true) {}
}
