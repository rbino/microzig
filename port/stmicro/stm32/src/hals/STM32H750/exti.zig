const microzig = @import("microzig");
const gpio = @import("gpio.zig");

const EXTI = microzig.chip.peripherals.EXTI;
const SYSCFG = microzig.chip.peripherals.SYSCFG;

pub const TriggerEdge = enum {
    None,
    rising,
    falling,
    both,
};

pub const pendingLine = packed struct(u32) {
    line_0: u1 = 0,
    line_1: u1 = 0,
    line_2: u1 = 0,
    line_3: u1 = 0,
    line_4: u1 = 0,
    line_5: u1 = 0,
    line_6: u1 = 0,
    line_7: u1 = 0,
    line_8: u1 = 0,
    line_9: u1 = 0,
    line_10: u1 = 0,
    line_11: u1 = 0,
    line_12: u1 = 0,
    line_13: u1 = 0,
    line_14: u1 = 0,
    line_15: u1 = 0,
    line_16: u1 = 0,
    line_17: u1 = 0,
    line_18: u1 = 0,
    line_19: u1 = 0,
    rest: u12 = 0,
};

pub const Config = struct {
    line: u5,
    port: ?gpio.Port,
    trigger: TriggerEdge = .None,
    interrupt: bool = false,
    event: bool = false,
};

pub fn apply_line(config: Config) void {
    const line = config.line;
    if (line <= 15) {
        set_line(@intCast(line), config.port orelse @panic("line <= 15 requires a port"));
    }
    set_line_edge(line, config.trigger);
    set_event(line, config.event);
    set_interrupt(line, config.interrupt);
}

pub fn set_line(line: u4, port: gpio.Port) void {
    const reg_idx: usize = line / 4;
    const shift = (@as(u5, line) % 4) * 4;
    const port_sel: u32 = @intFromEnum(port);

    SYSCFG.EXTICR[reg_idx].raw &= ~(@as(u32, 0xF) << shift);
    SYSCFG.EXTICR[reg_idx].raw |= port_sel << shift;
}

pub fn set_line_edge(line: u5, edge: TriggerEdge) void {
    const bit = @as(u32, 1) << line;
    switch (edge) {
        .None => {
            EXTI.RTSR.raw &= ~bit;
            EXTI.FTSR.raw &= ~bit;
        },
        .rising => {
            EXTI.RTSR.raw |= bit;
            EXTI.FTSR.raw &= ~bit;
        },
        .falling => {
            EXTI.RTSR.raw &= ~bit;
            EXTI.FTSR.raw |= bit;
        },
        .both => {
            EXTI.RTSR.raw |= bit;
            EXTI.FTSR.raw |= bit;
        },
    }
}

pub fn set_event(line: u5, enable: bool) void {
    const bit = @as(u32, 1) << line;
    if (enable) EXTI.EMR.raw |= bit else EXTI.EMR.raw &= ~bit;
}

pub fn set_interrupt(line: u5, enable: bool) void {
    const bit = @as(u32, 1) << line;
    if (enable) EXTI.IMR.raw |= bit else EXTI.IMR.raw &= ~bit;
}

pub inline fn software_trigger(line: u5) void {
    EXTI.SWIER.raw |= (@as(u32, 1) << line);
}

pub inline fn pending() pendingLine {
    return @bitCast(EXTI.PR.raw);
}

pub inline fn clear_pending(pendings: pendingLine) void {
    EXTI.PR.raw = @bitCast(pendings);
}
