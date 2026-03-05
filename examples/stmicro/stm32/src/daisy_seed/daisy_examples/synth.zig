const std = @import("std");

pub fn mtof(note: f32) f32 {
    return 440.0 * std.math.pow(f32, 2.0, (note - 69.0) / 12.0);
}

pub const Oscillator = struct {
    sample_rate: f32,
    phase: f32 = 0.0,
    freq: f32 = 100.0,
    amp: f32 = 1.0,

    pub fn init(sample_rate: f32) Oscillator {
        return .{ .sample_rate = sample_rate };
    }

    pub fn set_freq(self: *Oscillator, freq: f32) void {
        self.freq = freq;
    }

    pub fn set_amp(self: *Oscillator, amp: f32) void {
        self.amp = amp;
    }

    pub fn process(self: *Oscillator) f32 {
        const sample = std.math.sin(self.phase * (2.0 * std.math.pi)) * self.amp;
        self.phase += self.freq / self.sample_rate;
        if (self.phase >= 1.0) self.phase -= 1.0;
        return sample;
    }
};

pub const AdEnv = struct {
    sample_rate: f32,
    attack_s: f32,
    decay_s: f32,
    min: f32 = 0.0,
    max: f32 = 1.0,
    value: f32 = 0.0,
    state: enum { idle, attack, decay } = .idle,

    pub fn init(sample_rate: f32, attack_s: f32, decay_s: f32) AdEnv {
        return .{
            .sample_rate = sample_rate,
            .attack_s = attack_s,
            .decay_s = decay_s,
        };
    }

    pub fn trigger(self: *AdEnv) void {
        self.state = .attack;
    }

    pub fn process(self: *AdEnv) f32 {
        switch (self.state) {
            .idle => {
                self.value = self.min;
            },
            .attack => {
                const attack_step = (self.max - self.min) / @max(self.attack_s * self.sample_rate, 1.0);
                self.value += attack_step;
                if (self.value >= self.max) {
                    self.value = self.max;
                    self.state = .decay;
                }
            },
            .decay => {
                const decay_step = (self.max - self.min) / @max(self.decay_s * self.sample_rate, 1.0);
                self.value -= decay_step;
                if (self.value <= self.min) {
                    self.value = self.min;
                    self.state = .idle;
                }
            },
        }
        return self.value;
    }
};

pub const NoteOnEvent = struct {
    channel: u4,
    note: u7,
    velocity: u7,
};

pub const MidiParser = struct {
    running_status: ?u8 = null,
    data: [2]u8 = .{ 0, 0 },
    idx: u2 = 0,

    pub fn push(self: *MidiParser, byte: u8) ?NoteOnEvent {
        if ((byte & 0x80) != 0) {
            self.running_status = byte;
            self.idx = 0;
            return null;
        }

        const status = self.running_status orelse return null;
        self.data[self.idx] = byte;
        self.idx += 1;
        if (self.idx < 2) return null;
        self.idx = 0;

        const msg = status & 0xF0;
        if (msg == 0x90) {
            return .{
                .channel = @intCast(status & 0x0F),
                .note = @intCast(self.data[0] & 0x7F),
                .velocity = @intCast(self.data[1] & 0x7F),
            };
        }

        if (msg == 0x80) {
            return .{
                .channel = @intCast(status & 0x0F),
                .note = @intCast(self.data[0] & 0x7F),
                .velocity = 0,
            };
        }

        return null;
    }
};
