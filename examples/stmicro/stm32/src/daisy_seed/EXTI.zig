const microzig = @import("microzig");
const hal = microzig.hal;

const led = hal.gpio.Pin.from_port(.C, 7);
const input = hal.gpio.Pin.from_port(.B, 9);

pub const microzig_options: microzig.Options = .{
    .interrupts = .{
        .EXTI9_5 = .{ .c = EXTI_handler },
    },
};

fn EXTI_handler() callconv(.c) void {
    hal.exti.clear_pending(hal.exti.pending());
    led.toggle();
}

pub fn main() !void {
    hal.rcc.enable_clock(.GPIOB);
    hal.rcc.enable_clock(.GPIOC);

    led.set_output_mode(.general_purpose_push_pull, .max_50MHz);
    input.set_input_mode(.pull);
    input.set_pull(.up);

    hal.exti.apply_line(.{
        .line = 9,
        .port = .B,
        .trigger = .falling,
        .interrupt = true,
        .event = false,
    });

    microzig.interrupt.enable(.EXTI9_5);
    microzig.interrupt.enable_interrupts();

    while (true) {
        asm volatile ("wfi");
    }
}
