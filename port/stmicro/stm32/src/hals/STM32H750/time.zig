const microzig = @import("microzig");
const timer = @import("../common/timer_v1.zig");
const rcc = @import("rcc.zig");

const time = microzig.drivers.time;

var dwt_initialized: bool = false;
var start_cycle: u32 = 0;

const DEMCR = @as(*volatile u32, @ptrFromInt(0xE000_EDFC));
const DWT_CTRL = @as(*volatile u32, @ptrFromInt(0xE000_1000));
const DWT_CYCCNT = @as(*volatile u32, @ptrFromInt(0xE000_1004));

fn init_dwt() void {
    if (dwt_initialized) return;
    DEMCR.* |= (@as(u32, 1) << 24);
    DWT_CYCCNT.* = 0;
    DWT_CTRL.* |= 1;
    start_cycle = DWT_CYCCNT.*;
    dwt_initialized = true;
}

pub fn deinit() void {}

pub fn init_timer(comptime tim: timer.Instances) void {
    rcc.enable_clock(@field(rcc.Peripherals, @tagName(tim)));
    init_dwt();
}

pub fn get_time_since_boot() time.Absolute {
    init_dwt();
    const cycles = DWT_CYCCNT.* - start_cycle;
    const us = (@as(u64, cycles) * 1_000_000) / @as(u64, rcc.get_sys_clk());
    return @enumFromInt(us);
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
