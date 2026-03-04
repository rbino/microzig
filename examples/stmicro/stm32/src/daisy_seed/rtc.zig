const microzig = @import("microzig");

const hal = microzig.hal;
const rtc = hal.rtc;

const led = hal.gpio.Pin.from_port(.C, 7);

pub const microzig_options = microzig.Options{
    .interrupts = .{ .RTC_WKUP = .{ .c = rtc_handler } },
};

pub fn rtc_handler() callconv(.c) void {
    const events = rtc.read_events();
    if (events.second) {
        led.toggle();
    }
    rtc.clear_events(events);
}

pub fn main() !void {
    hal.rcc.enable_clock(.GPIOC);
    led.set_output_mode(.general_purpose_push_pull, .max_50MHz);

    rtc.enable(true);
    rtc.apply(.{ .prescaler = 32_000 });
    rtc.busy_sync();
    rtc.apply_interrupts(.{ .second_interrupt = true });

    microzig.interrupt.enable(.RTC_WKUP);
    microzig.interrupt.enable_interrupts();

    while (true) {
        asm volatile ("wfi");
    }
}
