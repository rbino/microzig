const microzig = @import("microzig");
const gpio = @import("./gpio.zig");

const drivers = microzig.drivers.base;
const Digital_IO = drivers.Digital_IO;

pub const GPIO_Device = struct {
    pub const SetDirError = Digital_IO.SetDirError;
    pub const SetBiasError = Digital_IO.SetBiasError;
    pub const WriteError = Digital_IO.WriteError;
    pub const ReadError = Digital_IO.ReadError;

    pub const State = Digital_IO.State;
    pub const Direction = Digital_IO.Direction;

    pin: gpio.Pin,

    pub fn init(pin: gpio.Pin) GPIO_Device {
        return .{ .pin = pin };
    }

    pub fn digital_io(dio: *GPIO_Device) Digital_IO {
        return .{
            .ptr = dio,
            .vtable = &vtable,
        };
    }

    pub fn set_direction(dio: GPIO_Device, dir: Direction) SetDirError!void {
        switch (dir) {
            .input => dio.pin.set_input_mode(.pull),
            .output => dio.pin.set_output_mode(.general_purpose_push_pull, .max_2MHz),
        }
    }

    pub fn set_bias(dio: GPIO_Device, maybe_bias: ?State) SetBiasError!void {
        if (maybe_bias) |bias| {
            dio.pin.set_pull(switch (bias) {
                .low => .down,
                .high => .up,
            });
        } else {
            dio.pin.set_input_mode(.floating);
        }
    }

    pub fn write(dio: GPIO_Device, state: State) WriteError!void {
        dio.pin.put(state.value());
    }

    pub fn read(dio: GPIO_Device) ReadError!State {
        return @enumFromInt(dio.pin.read());
    }

    const vtable = Digital_IO.VTable{
        .set_direction_fn = set_direction_fn,
        .set_bias_fn = set_bias_fn,
        .write_fn = write_fn,
        .read_fn = read_fn,
    };

    fn set_direction_fn(io: *anyopaque, dir: Direction) SetDirError!void {
        const gd: *GPIO_Device = @ptrCast(@alignCast(io));
        try gd.set_direction(dir);
    }

    fn set_bias_fn(io: *anyopaque, bias: ?State) SetBiasError!void {
        const gd: *GPIO_Device = @ptrCast(@alignCast(io));
        try gd.set_bias(bias);
    }

    fn write_fn(io: *anyopaque, state: State) WriteError!void {
        const gd: *GPIO_Device = @ptrCast(@alignCast(io));
        try gd.write(state);
    }

    fn read_fn(io: *anyopaque) ReadError!State {
        const gd: *GPIO_Device = @ptrCast(@alignCast(io));
        return try gd.read();
    }
};
