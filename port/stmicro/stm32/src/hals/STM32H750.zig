pub const pins = @import("./STM32H750/pins.zig");
pub const rcc = @import("./STM32H750/rcc.zig");
pub const gpio = @import("./STM32H750/gpio.zig");
pub const exti = @import("./STM32H750/exti.zig");
pub const uart = @import("./STM32H750/uart.zig");
pub const i2c = @import("./STM32H750/i2c.zig");
pub const spi = @import("./STM32H750/spi.zig");
pub const drivers = @import("./STM32H750/drivers.zig");
pub const sai = @import("./STM32H750/sai.zig");
pub const adc = @import("./STM32H750/adc.zig");
pub const usb = @import("./STM32H750/usb.zig");
pub const rtc = @import("./STM32H750/rtc.zig");
pub const timer = @import("./common/timer_v1.zig");
pub const time = @import("./STM32H750/time.zig");
const util = @import("./common/util.zig");

pub const default_interrupts = util.load_timer_interrupt(time.TIM_handler);

pub const HAL_Options = struct {
    rcc_clock_config: rcc.Config = .{},
};
