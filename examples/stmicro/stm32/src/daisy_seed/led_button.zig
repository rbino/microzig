const std = @import("std");
const microzig = @import("microzig");
const hal = microzig.hal;
const board = microzig.board;

pub fn main() !void {
    const hello = "Hello World !";
    var lcd = board.Lcd.init();
    var step: usize = 0;

    while (true) {}
}
