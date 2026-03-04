const microzig = @import("microzig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;
const SPI = stm32.spi.SPI;

const spi = SPI.init(.SPI1);
const NSS = gpio.Pin.from_port(.G, 10);
const SCK = gpio.Pin.from_port(.G, 11);
const MISO = gpio.Pin.from_port(.B, 4);
const MOSI = gpio.Pin.from_port(.B, 5);

pub fn main() void {
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.GPIOG);
    rcc.enable_clock(.SPI1);
    rcc.enable_clock(.TIM3);
    time.init_timer(.TIM3);

    NSS.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    SCK.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    MISO.set_input_mode(.pull);
    MISO.set_pull(.up);
    MOSI.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    spi.apply(.{ .prescaler = .Div128 });

    const msg = "Hello Daisy SPI!";
    while (true) {
        spi.write_blocking(msg);
        time.sleep_ms(100);
    }
}
