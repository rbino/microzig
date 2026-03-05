const microzig = @import("microzig");
const rcc = @import("rcc.zig");
const timer = @import("../common/timer_v1.zig");

const time = microzig.drivers.time;

var tim_ctx: ?timer.GPTimer = null;
var period: u32 = 0;

pub fn deinit() void {
    deinit_timer();
}

pub fn init_timer(comptime tim: timer.Instances) void {
    comptime {
        const tim_name = @tagName(tim);
        const tim_id = tim_name[3] - '0';
        if (tim_id > 5) @compileError("Only timer 2-5 are supported for now");
    }

    rcc.ensure_applied();

    const tim_peripheral = @field(rcc.Peripherals, @tagName(tim));
    const clk = rcc.get_clock(tim_peripheral);
    rcc.enable_clock(tim_peripheral);

    const gptim = timer.GPTimer.init(tim);
    gptim.timer_general_config(.{
        .prescaler = @intCast((clk / 1_000_000) - 1),
        .enable_update_interrupt = true,
        .counter_mode = .up,
    });

    gptim.configure_ccr(0, .{
        .ch_mode = .{ .compare = .{ .mode = .ActiveOnMatch } },
        .channel_interrupt_enable = true,
    });

    gptim.load_ccr(0, 0x8000);
    gptim.software_update();
    gptim.clear_interrupts();

    microzig.interrupt.enable_interrupts();
    microzig.interrupt.enable(@field(microzig.cpu.ExternalInterrupt, @tagName(tim)));
    gptim.start();

    tim_ctx = gptim;
    period = 0;
}

fn deinit_timer() void {
    const tim = tim_ctx orelse return;
    tim.stop();
    tim.clear_interrupts();
    tim.clear_configs();
    tim_ctx = null;
    period = 0;
}

fn timer_get_time_since_boot() time.Absolute {
    const tim = tim_ctx orelse return @enumFromInt(0);
    const p = microzig.cpu.atomic.load(u32, &period, .acquire);
    const counter = tim.get_counter();
    const ticks = (@as(u64, p) << 15) + @as(u64, counter ^ ((p & 1) << 15));
    return @enumFromInt(ticks);
}

pub fn TIM_handler() callconv(.c) void {
    const gptim = tim_ctx orelse return;
    const event = gptim.get_interrupt_flags();
    if (event.update or event.channel1) {
        _ = microzig.cpu.atomic.add(u32, &period, 1);
    }
    gptim.clear_interrupts();
}

pub fn get_time_since_boot() time.Absolute {
    return timer_get_time_since_boot();
}

pub fn sleep_ms(ms: u32) void {
    sleep_us(@as(u64, ms) * 1000);
}

pub fn sleep_us(us: u64) void {
    const deadline = time.make_timeout_us(get_time_since_boot(), us);
    while (!deadline.is_reached_by(get_time_since_boot())) {
        asm volatile ("nop");
    }
}
