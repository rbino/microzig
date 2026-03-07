const std = @import("std");
const microzig = @import("microzig");
const synth = @import("synth.zig");
const drivers = microzig.drivers;

const stm32 = microzig.hal;
const rcc = stm32.rcc;
const gpio = stm32.gpio;
const time = stm32.time;
const SAI = stm32.sai.SAI;
const I2C = stm32.i2c.I2C;
const UART = stm32.uart.UART;

const sai_a = SAI.init(.SAI1, .A);
const sai_b = SAI.init(.SAI1, .B);
const i2c2 = I2C.init(.I2C2);
const uart1 = UART.init(.USART1);
const uart_tx = gpio.Pin.from_port(.B, 6);

pub const microzig_options = microzig.Options{
    .logFn = stm32.uart.log,
};

pub const std_options: std.Options = .{
    .log_level = .debug,
};

const wm_scl = gpio.Pin.from_port(.H, 4);
const wm_sda = gpio.Pin.from_port(.B, 11);
const gate = gpio.Pin.from_port(.A, 2); // Daisy GPIO28 (seed::D28)

const audio_mclk = gpio.Pin.from_port(.E, 2);
const audio_fs = gpio.Pin.from_port(.E, 4);
const audio_sck = gpio.Pin.from_port(.E, 5);
const audio_sa = gpio.Pin.from_port(.E, 6);
const audio_sb = gpio.Pin.from_port(.E, 3);

const sample_rate_hz: u32 = 48_000;
const sample_rate: f32 = @as(f32, @floatFromInt(sample_rate_hz));
const block_frames: usize = 32;

fn compute_mck_divider(sai_kernel_hz: u32, fs_hz: u32) u6 {
    const denom = fs_hz * 256;
    const rounded = (sai_kernel_hz + (denom / 2)) / denom;
    const clamped = @min(@as(u32, 63), @max(@as(u32, 1), rounded));
    return @intCast(clamped);
}

fn wm8731_write(address: stm32.i2c.Address, reg: u8, value: u16) !void {
    const byte1: u8 = ((reg << 1) & 0xFE) | @as(u8, @intCast((value >> 8) & 0x01));
    const byte2: u8 = @intCast(value & 0xFF);
    const payload = [_]u8{ byte1, byte2 };
    try i2c2.write_blocking(address, &payload, null);
    time.sleep_ms(2);
}

fn init_wm8731_at(address: stm32.i2c.Address) bool {
    wm8731_write(address, 0x0F, 0x000) catch return false; // reset
    wm8731_write(address, 0x00, 0x017) catch return false; // left line in
    wm8731_write(address, 0x01, 0x017) catch return false; // right line in
    wm8731_write(address, 0x02, 0x079) catch return false; // left hp out ~0dB
    wm8731_write(address, 0x03, 0x079) catch return false; // right hp out ~0dB
    wm8731_write(address, 0x04, 0x012) catch return false; // analog routing
    wm8731_write(address, 0x05, 0x000) catch return false; // digital routing
    wm8731_write(address, 0x06, 0x062) catch return false; // power management
    wm8731_write(address, 0x07, 0x009) catch return false; // 24-bit, left-justified, codec slave
    wm8731_write(address, 0x08, 0x000) catch return false; // sample-rate control disabled
    wm8731_write(address, 0x09, 0x000) catch return false; // active off
    wm8731_write(address, 0x09, 0x001) catch return false; // active on
    return true;
}

fn try_init_wm8731() bool {
    wm_scl.set_output_mode(.alternate_function_open_drain, .max_50MHz);
    wm_sda.set_output_mode(.alternate_function_open_drain, .max_50MHz);

    const pclk = rcc.get_clock(.I2C2);
    const addresses = [_]stm32.i2c.Address{
        stm32.i2c.Address.new(0x1A),
        stm32.i2c.Address.new(0x1B),
    };
    const attempts = [_]stm32.i2c.Config{
        .{ .pclk = pclk, .speed = 400_000, .mode = .fast },
        .{ .pclk = pclk, .speed = 100_000, .mode = .standard },
    };

    for (attempts) |cfg| {
        i2c2.apply_runtime(cfg) catch {
            std.log.warn("wm8731 i2c cfg failed pclk={d} speed={d}", .{ cfg.pclk, cfg.speed });
            continue;
        };

        std.log.info("wm8731 probe speed={d}", .{cfg.speed});
        for (addresses) |address| {
            std.log.info("wm8731 probe addr=0x{x:0>2}", .{address.addr});
            if (init_wm8731_at(address)) {
                std.log.info("wm8731 init ok addr=0x{x:0>2}", .{address.addr});
                return true;
            }
        }
    }

    std.log.err("wm8731 init failed for all attempts", .{});
    return false;
}

pub fn main() !void {
    // Bring up UART logger before clock-tree reconfiguration so we can see failures.
    rcc.enable_clock(.GPIOB);
    rcc.enable_clock(.USART1);
    uart_tx.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    try uart1.apply_runtime(.{ .clock_speed = rcc.get_clock(.USART1) });
    stm32.uart.init_logger(&uart1);
    std.log.info("osc early boot usart1={d}", .{rcc.get_clock(.USART1)});

    const clocks = rcc.apply(.{
        .HSE_VALUE = 16_000_000.0,
        .SYSCLKSource = .RCC_SYSCLKSOURCE_PLLCLK,
        .PLLSource = .RCC_PLLSOURCE_HSE,
        .DIVM1 = 4,
        .DIVN1 = 200,
        .DIVP1 = .@"2",
        .DIVQ1 = 5,
        .DIVR1 = 2,
        .D1CPRE = .RCC_SYSCLK_DIV1,
        .HPRE = .RCC_HCLK_DIV2,
        .D1PPRE = .RCC_APB3_DIV2,
        .D2PPRE1 = .RCC_APB1_DIV2,
        .D2PPRE2 = .RCC_APB2_DIV2,
        .D3PPRE = .RCC_APB4_DIV2,
        .DIVM3 = 6,
        .DIVN3 = 295,
        .DIVP3 = 16,
        .PLL3FRACN = 0,
        .DIVQ3 = 4,
        .DIVR3 = 32,
        .SAI1CLockSelection = .RCC_SAI1CLKSOURCE_PLL3,
        .SAI23CLockSelection = .RCC_SAI23CLKSOURCE_PLL3,
        .I2C123CLockSelection = .RCC_I2C123CLKSOURCE_D2PCLK1,
        .RNGCLockSelection = .RCC_RNGCLKSOURCE_HSI48,
        .USBCLockSelection = .RCC_USBCLKSOURCE_HSI48,
        .ADCCLockSelection = .RCC_ADCCLKSOURCE_PLL3,
        .flags = .{
            .HSEOscillator = true,
            .SAI1_SAIAUsed_ForRCC = true,
            .SAI1_SAIBUsed_ForRCC = true,
            .I2C2Used_ForRCC = true,
            .USE_ADC1 = true,
            .ADC1UsedAsynchronousCLK_ForRCC = true,
        },
        .extra = .{
            .PWR_Regulator_Voltage_Scale = .PWR_REGULATOR_VOLTAGE_SCALE0,
            .FLatency = .FLASH_LATENCY_2,
            .PLL1_VCO_SEL = .RCC_PLL1VCOWIDE,
            .PLL3_VCO_SEL = .RCC_PLL3VCOWIDE,
        },
    }) catch |err| {
        std.log.err("rcc.apply failed: {s}", .{@errorName(err)});
        while (true) {
            time.sleep_ms(1000);
        }
    };

    // Re-apply UART baud against the new USART clock after RCC changes.
    try uart1.apply_runtime(.{ .clock_speed = rcc.get_clock(.USART1) });
    std.log.info("osc post-rcc usart1={d} sys={d} sai1={d}", .{
        rcc.get_clock(.USART1),
        @as(u32, @intFromFloat(clocks.SysCLKOutput)),
        @as(u32, @intFromFloat(clocks.SAI1output)),
    });

    const sai_kernel_hz: u32 = @intFromFloat(clocks.SAI1output);
    const sai_mck_divider = compute_mck_divider(sai_kernel_hz, sample_rate_hz);

    rcc.enable_clock(.TIM3);
    rcc.enable_clock(.GPIOA);
    rcc.enable_clock(.GPIOE);
    rcc.enable_clock(.GPIOH);
    rcc.enable_clock(.SAI1);
    rcc.enable_clock(.I2C2);

    time.init_timer(.TIM3);

    std.log.info("osc boot sys={d} sai1={d} i2c2={d} usart1={d} mckdiv={d}", .{
        @as(u32, @intFromFloat(clocks.SysCLKOutput)),
        sai_kernel_hz,
        rcc.get_clock(.I2C2),
        rcc.get_clock(.USART1),
        sai_mck_divider,
    });

    audio_mclk.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_fs.set_output_mode(.alternate_function_push_pull, .max_50MHz);
    audio_sck.set_output_mode(.alternate_function_push_pull, .max_50MHz);

    const use_block_b = try_init_wm8731();
    std.log.info("codec path use_block_b={}", .{use_block_b});
    if (use_block_b) {
        audio_sa.set_output_mode(.alternate_function_push_pull, .max_50MHz);
        audio_sb.set_output_mode(.alternate_function_push_pull, .max_50MHz);

        sai_a.apply(.{
            .mode = .MasterRx,
            .sync_mode = .Asynchronous,
            .clock_strobing = .RisingEdge,
            .data_size = .Bit24,
            .frame_length = 63,
            .frame_sync_length = 31,
            .frame_sync_offset = .OnFirst,
            .frame_sync_polarity = .RisingEdge,
            .slot_size = .Bit32,
            .slot_count = 2,
            .slot_enable = @enumFromInt(0x0003),
            .output_drive = .OnStart,
            .no_divider = .MasterClock,
            .master_clock_divider = sai_mck_divider,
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
            .output_drive = .OnStart,
            .no_divider = .MasterClock,
            .master_clock_divider = sai_mck_divider,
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

    // The timer is only needed for startup delays; keep IRQ load out of the audio loop.
    time.deinit();

    var osc = synth.Oscillator.init(sample_rate);
    var env = synth.AdEnv.init(sample_rate, 0.01, 0.4);
    env.min = 0.0;
    env.max = 1.0;

    const Button = drivers.input.Debounced_Button(.{
        .active_state = .low,
        .filter_depth = 8,
        .Digital_IO = stm32.drivers.GPIO_Device,
    });
    const gate_io = stm32.drivers.GPIO_Device.init(gate);
    var button = try Button.init(gate_io);

    osc.set_freq(440);

    while (true) {
        if ((try button.poll()) == .pressed) {
            env.trigger();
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
