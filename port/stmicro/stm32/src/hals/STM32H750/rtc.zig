const microzig = @import("microzig");
const RCC = microzig.chip.peripherals.RCC;
const PWR = microzig.chip.peripherals.PWR;
const RTC = microzig.chip.peripherals.RTC;
const EXTI = microzig.chip.peripherals.EXTI;

pub const Config = struct {
    prescaler: u32 = 32_000,
    alarm: u32 = 0,
    counter_start_value: u32 = 0,
};

pub const InterruptConfig = struct {
    second_interrupt: bool = false,
    alarm_interrupt: bool = false,
    overflow_interrupt: bool = false,
};

pub const Events = packed struct(u3) {
    overflow: bool = false,
    alarm: bool = false,
    second: bool = false,
};

fn enable_access() void {
    RCC.APB4ENR.modify(.{ .RTCAPBEN = 1 });
    PWR.CR1.modify(.{ .DBP = 1 });
}

fn disable_write_protection() void {
    RTC.WPR.modify(.{ .KEY = 0xCA });
    RTC.WPR.modify(.{ .KEY = 0x53 });
}

fn enable_write_protection() void {
    RTC.WPR.modify(.{ .KEY = 0xFF });
}

pub fn enable(on: bool) void {
    enable_access();
    if (on) {
        if (RCC.CSR.read().LSIRDY == 0) {
            RCC.CSR.modify(.{ .LSION = 1 });
            while (RCC.CSR.read().LSIRDY == 0) {
                asm volatile ("nop");
            }
        }
        if (RCC.BDCR.read().RTCSEL == .DISABLE) {
            RCC.BDCR.modify(.{ .RTCSEL = .LSI });
        }
        RCC.BDCR.modify(.{ .RTCEN = 1 });
    } else {
        RCC.BDCR.modify(.{ .RTCEN = 0 });
    }
}

pub fn is_running() bool {
    return RCC.BDCR.read().RTCEN == 1;
}

pub fn enter_config_mode() void {
    disable_write_protection();
    RTC.ISR.modify(.{ .INIT = 1 });
    while (RTC.ISR.read().INITF == 0) {
        asm volatile ("nop");
    }
}

pub fn exit_config_mode() void {
    RTC.ISR.modify(.{ .INIT = 0 });
    enable_write_protection();
}

pub fn apply(config: Config) void {
    const prediv_a: u7 = 127;
    const clk_hz = if (config.prescaler == 0) 32_000 else config.prescaler;
    const div = clk_hz / (@as(u32, prediv_a) + 1);
    const prediv_s_val = if (div == 0) 0 else div - 1;
    const prediv_s: u15 = @intCast(@min(prediv_s_val, 0x7FFF));

    _ = config.alarm;
    _ = config.counter_start_value;

    enter_config_mode();
    RTC.PRER.modify(.{
        .PREDIV_A = prediv_a,
        .PREDIV_S = prediv_s,
    });
    exit_config_mode();
}

pub fn apply_interrupts(config: InterruptConfig) void {
    _ = config.overflow_interrupt;

    disable_write_protection();

    if (config.alarm_interrupt) {
        RTC.CR.modify(.{ .@"ALRIE[0]" = 1 });
    } else {
        RTC.CR.modify(.{ .@"ALRIE[0]" = 0 });
    }

    RTC.CR.modify(.{ .WUTE = 0 });
    while (RTC.ISR.read().WUTWF == 0) {
        asm volatile ("nop");
    }

    if (config.second_interrupt) {
        RTC.WUTR.modify(.{ .WUT = 0 });
        RTC.CR.modify(.{
            .WUCKSEL = .ClockSpare,
            .WUTIE = 1,
            .WUTE = 1,
        });
        EXTI.RTSR.raw |= (@as(u32, 1) << 19);
        EXTI.IMR.raw |= (@as(u32, 1) << 19);
    } else {
        RTC.CR.modify(.{ .WUTIE = 0, .WUTE = 0 });
        EXTI.IMR.raw &= ~(@as(u32, 1) << 19);
    }

    enable_write_protection();
}

pub fn busy_sync() void {
    disable_write_protection();
    RTC.ISR.modify(.{ .RSF = 0 });
    while (RTC.ISR.read().RSF == 0) {
        asm volatile ("nop");
    }
    enable_write_protection();
}

pub fn read_events() Events {
    const isr = RTC.ISR.read();
    return .{
        .second = isr.WUTF == 1,
        .alarm = isr.@"ALRF[0]" == 1,
        .overflow = false,
    };
}

pub fn clear_events(events: Events) void {
    disable_write_protection();
    if (events.second) {
        RTC.ISR.modify(.{ .WUTF = 0 });
        EXTI.PR.raw = (@as(u32, 1) << 19);
    }
    if (events.alarm) {
        RTC.ISR.modify(.{ .@"ALRF[0]" = 0 });
    }
    enable_write_protection();
}
