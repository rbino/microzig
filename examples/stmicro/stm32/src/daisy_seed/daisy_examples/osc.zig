const std = @import("std");
const microzig = @import("microzig");
const synth = @import("synth.zig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const SAI = stm32.sai.SAI;

const adc = stm32.adc.ADC.init(.ADC1);
const sai = SAI.init(.SAI1, .A);

const knob = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const button = gpio.Pin.from_port(.A, 2); // Daisy GPIO28
const codec_reset = gpio.Pin.from_port(.B, 11);
const audio_mclk = gpio.Pin.from_port(.E, 2);
const audio_fs = gpio.Pin.from_port(.E, 4);
const audio_sck = gpio.Pin.from_port(.E, 5);
const audio_sd = gpio.Pin.from_port(.E, 6);

const sample_rate: f32 = 48_000.0;
const block_frames: usize = 32;
pub fn main() !void {
    _ = try rcc.apply(.{});
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.GPIOE);
    rcc.enable_clock(.ADC1);
    rcc.enable_clock(.SAI1);

    knob.set_input_mode(.analog);
    button.set_input_mode(.pull);
    button.set_pull(.up);
    codec_reset.set_output_mode(.general_purpose_push_pull, .max_50MHz);
    codec_reset.put(0);
    for (0..10_000) |_| asm volatile ("nop");
    codec_reset.put(1);

    audio_mclk.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_fs.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_sck.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_sd.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    sai.apply(.{});

    try adc.enable();
    adc.set_channel_sample_rate(4, .@"64.5");

    var osc = synth.Oscillator.init(sample_rate);
    var env = synth.AdEnv.init(sample_rate, 0.01, 0.4);
    env.min = 0.0;
    env.max = 1.0;

    var stable: u1 = 1;
    var candidate: u1 = 1;
    var debounce_count: u8 = 0;
    var control_div: u7 = 0;

    while (true) {
        if (control_div == 0) {
            const value = try adc.read_single_channel(4);
            const midi = (@as(f32, @floatFromInt(value)) / 65535.0) * 127.0;
            osc.set_freq(synth.mtof(midi));

            const sample_button: u1 = @truncate(button.read());
            if (sample_button != candidate) {
                candidate = sample_button;
                debounce_count = 0;
            } else if (sample_button != stable) {
                debounce_count +%= 1;
                if (debounce_count >= 5) {
                    const previous = stable;
                    stable = sample_button;
                    if (previous == 1 and stable == 0) {
                        env.trigger();
                    }
                }
            }
        }

        control_div +%= 1;

        var block: [block_frames]i16 = undefined;
        for (&block) |*dst| {
            const sample = osc.process() * env.process();
            dst.* = @intFromFloat(std.math.clamp(sample * 32767.0, -32767.0, 32767.0));
        }
        sai.write_mono_i16_blocking(&block);
    }
}
