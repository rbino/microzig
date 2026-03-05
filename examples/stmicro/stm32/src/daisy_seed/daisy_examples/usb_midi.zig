const std = @import("std");
const microzig = @import("microzig");
const synth = @import("synth.zig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const SAI = stm32.sai.SAI;
const UsbMidi = stm32.usb.UsbMidi;

pub const microzig_options: microzig.Options = .{
    .interrupts = .{
        .OTG_FS = .{ .c = stm32.usb.otg_fs_irq_handler },
        .OTG_FS_EP1_OUT = .{ .c = stm32.usb.otg_fs_ep1_out_irq_handler },
        .OTG_FS_EP1_IN = .{ .c = stm32.usb.otg_fs_ep1_in_irq_handler },
    },
};

const sai = SAI.init(.SAI1, .A);

const usb_dm = gpio.Pin.from_port(.A, 11);
const usb_dp = gpio.Pin.from_port(.A, 12);
const codec_reset = gpio.Pin.from_port(.B, 11);
const audio_mclk = gpio.Pin.from_port(.E, 2);
const audio_fs = gpio.Pin.from_port(.E, 4);
const audio_sck = gpio.Pin.from_port(.E, 5);
const audio_sd = gpio.Pin.from_port(.E, 6);

const sample_rate: f32 = 48_000.0;
const block_frames: usize = 32;

fn code_index_size(cin: u4) u2 {
    return switch (cin) {
        0x2, 0xC, 0xD => 2,
        0x5, 0xF => 1,
        else => 3,
    };
}

pub fn main() !void {
    _ = try rcc.apply(.{});
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.GPIOE);
    rcc.enable_clock(.SAI1);
    rcc.enable_clock(.USB_OTG_FS);

    usb_dm.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    usb_dp.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    codec_reset.set_output_mode(.general_purpose_push_pull, .max_50MHz);
    codec_reset.put(0);
    for (0..10_000) |_| asm volatile ("nop");
    codec_reset.put(1);

    audio_mclk.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_fs.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_sck.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_sd.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    sai.apply(.{});
    var usb = UsbMidi.init();
    usb.activate_irq();

    var osc = synth.Oscillator.init(sample_rate);
    osc.set_freq(100.0);

    var parser = synth.MidiParser{};

    while (true) {
        usb.poll();
        while (usb.read_packet()) |pkt| {
            const cin: u4 = @truncate(pkt[0]);
            const payload_len = code_index_size(cin);
            var i: usize = 0;
            while (i < payload_len) : (i += 1) {
                if (parser.push(pkt[1 + i])) |event| {
                    if (event.velocity == 0) {
                        osc.set_amp(0.0);
                    } else {
                        osc.set_amp(1.0);
                        osc.set_freq(synth.mtof(@floatFromInt(event.note)));
                    }
                }
            }
        }

        var block: [block_frames]i16 = undefined;
        for (&block) |*dst| {
            const sample = osc.process();
            dst.* = @intFromFloat(std.math.clamp(sample * 32767.0, -32767.0, 32767.0));
        }
        sai.write_mono_i16_blocking(&block);
    }
}
