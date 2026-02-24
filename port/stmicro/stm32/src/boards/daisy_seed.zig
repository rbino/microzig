const std = @import("std");

pub const microzig = @import("microzig");

pub const hal = microzig.hal;

pub const leds_config = (hal.pins.GlobalConfiguration{
    .GPIOC = .{
        .PIN7 = .{ .name = "LED_USER", .mode = .{ .output = .{ .resistor = .Floating, .o_type = .PushPull } } },
    },
});
