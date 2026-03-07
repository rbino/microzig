const std = @import("std");
const microzig = @import("microzig");
const synth = @import("synth.zig");

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;
const SAI = stm32.sai.SAI;
const I2C = stm32.i2c.I2C;

const adc = stm32.adc.ADC.init(.ADC1);
const sai_a = SAI.init(.SAI1, .A);
const sai_b = SAI.init(.SAI1, .B);
const i2c2 = I2C.init(.I2C2);

const knob = gpio.Pin.from_port(.C, 4); // Daisy GPIO21
const gate = gpio.Pin.from_port(.A, 2); // Daisy GPIO28

const wm_scl = gpio.Pin.from_port(.H, 4);
const wm_sda = gpio.Pin.from_port(.B, 11);

const audio_mclk = gpio.Pin.from_port(.E, 2);
const audio_fs = gpio.Pin.from_port(.E, 4);
const audio_sck = gpio.Pin.from_port(.E, 5);
const audio_sa = gpio.Pin.from_port(.E, 6);
const audio_sb = gpio.Pin.from_port(.E, 3);

const sample_rate: f32 = 48_000.0;
const block_frames: usize = 512;

fn wm8731_write(reg: u8, value: u16) !void {
    const address = stm32.i2c.Address.new(0x1A);
    const byte1: u8 = ((reg << 1) & 0xFE) | @as(u8, @intCast((value >> 8) & 0x01));
    const byte2: u8 = @intCast(value & 0xFF);
    const payload = [_]u8{ byte1, byte2 };
    try i2c2.write_blocking(address, &payload, null);
    time.sleep_ms(2);
}

fn try_init_wm8731() bool {
    wm_scl.set_output_mode(.alternate_function_open_drain, .max_50MHz);
    wm_sda.set_output_mode(.alternate_function_open_drain, .max_50MHz);

    i2c2.apply_runtime(.{
        .pclk = rcc.get_clock(.I2C2),
        .speed = 400_000,
        .mode = .fast,
    }) catch return false;

    wm8731_write(0x0F, 0x000) catch return false; // reset
    wm8731_write(0x00, 0x017) catch return false; // left line in
    wm8731_write(0x01, 0x017) catch return false; // right line in
    wm8731_write(0x02, 0x079) catch return false; // left hp out ~0dB
    wm8731_write(0x03, 0x079) catch return false; // right hp out ~0dB
    wm8731_write(0x04, 0x012) catch return false; // analog routing
    wm8731_write(0x05, 0x000) catch return false; // digital routing
    wm8731_write(0x06, 0x062) catch return false; // power management
    wm8731_write(0x07, 0x009) catch return false; // 24-bit, left-justified, codec slave
    wm8731_write(0x08, 0x000) catch return false; // sample-rate control disabled
    wm8731_write(0x09, 0x000) catch return false; // active off
    wm8731_write(0x09, 0x001) catch return false; // active on
    return true;
}

pub fn main() !void {
    _ = try rcc.apply(.{});

    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.GPIOC);
    rcc.enable_clock(.GPIOE);
    rcc.enable_clock(.GPIOH);
    rcc.enable_clock(.ADC1);
    rcc.enable_clock(.SAI1);
    rcc.enable_clock(.I2C2);

    time.init_timer(.TIM3);

    knob.set_input_mode(.analog);
    gate.set_input_mode(.pull);
    gate.set_pull(.up);

    audio_mclk.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_fs.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_sck.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    const use_block_b = try_init_wm8731();
    if (use_block_b) {
        audio_sa.set_output_mode(.alternate_function_push_pull, .max_50MHz);
        audio_sb.set_output_mode(.alternate_function_push_pull, .max_50MHz);

        sai_a.apply(.{
            .mode = .MasterRx,
            .sync_mode = .Asynchronous,
            .clock_strobing = .FallingEdge,
            .data_size = .Bit24,
            .frame_length = 63,
            .frame_sync_length = 31,
            .frame_sync_offset = .OnFirst,
            .frame_sync_polarity = .RisingEdge,
            .slot_size = .Bit32,
            .slot_count = 2,
            .slot_enable = @enumFromInt(0x0003),
            .no_divider = .MasterClock,
            .master_clock_divider = 5,
        });
        sai_b.apply(.{
            .mode = .SlaveTx,
            .sync_mode = .Internal,
            .clock_strobing = .FallingEdge,
            .data_size = .Bit24,
            .frame_length = 63,
            .frame_sync_length = 31,
            .frame_sync_offset = .OnFirst,
            .frame_sync_polarity = .RisingEdge,
            .slot_size = .Bit32,
            .slot_count = 2,
            .slot_enable = @enumFromInt(0x0003),
            .no_divider = .MasterClock,
            .master_clock_divider = 5,
        });
    } else {
        wm_sda.set_output_mode(.general_purpose_push_pull, .max_50MHz);
        wm_sda.put(1);
        time.sleep_ms(1);
        wm_sda.put(0);
        time.sleep_ms(1);
        wm_sda.put(1);

        audio_sa.set_output_mode(.alternate_function_push_pull, .max_50MHz);
        sai_a.apply(.{});
    }

    try adc.enable();
    adc.set_channel_sample_rate(4, .@"64.5");
    adc.load_sequence(&.{4});

    // The timer is only needed for startup delays; keep IRQ load out of the audio loop.
    time.deinit();

    // var knob_buf: [1]u16 = .{0};

    var osc = synth.Oscillator.init(sample_rate);
    var env = synth.AdEnv.init(sample_rate, 0.01, 0.4);
    env.min = 0.0;
    env.max = 0.5;

    var stable: u1 = 1;
    var candidate: u1 = 1;
    var debounce_count: u8 = 0;

    osc.set_freq(880);

    while (true) {
        // const value = (try adc.read_multiple_channels(&knob_buf))[0];
        // const midi = 48.0 + (@as(f32, @floatFromInt(value)) / 65535.0) * 72.0;
        // osc.set_freq(synth.mtof(midi));

        const sample_gate: u1 = @truncate(gate.read());
        if (sample_gate != candidate) {
            candidate = sample_gate;
            debounce_count = 0;
        } else if (sample_gate != stable) {
            debounce_count +%= 1;
            if (debounce_count >= 5) {
                const previous = stable;
                stable = sample_gate;
                if (previous == 1 and stable == 0) {
                    env.trigger();
                }
            }
        }

        for (0..block_frames) |_| {
            const sample = osc.process() * env.process();
            const out_i24: i32 = @intFromFloat(std.math.clamp(sample * 8_388_607.0, -8_388_607.0, 8_388_607.0));
            if (use_block_b) {
                sai_b.write_stereo_i24_blocking(out_i24, out_i24);
                _ = sai_a.read_word_nonblocking();
                _ = sai_a.read_word_nonblocking();
            } else {
                const out_i16: i16 = @intCast(out_i24 >> 8);
                sai_a.write_stereo_i16_blocking(out_i16, out_i16);
            }
        }
    }
}
