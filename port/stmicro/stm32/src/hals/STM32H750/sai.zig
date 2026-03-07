const microzig = @import("microzig");
const enums = @import("./enums.zig");
const rcc = microzig.chip.peripherals.RCC;

const sai_v3 = microzig.chip.types.peripherals.sai_v3_4pdm;
const SAI_Peripheral = sai_v3.SAI;
const CH = sai_v3.CH;

pub const Instances = enums.SAI_Type;

pub const Channel = enum(u1) {
    A = 0,
    B = 1,
};

pub const Config = struct {
    mode: sai_v3.MODE = .MasterTx,
    data_size: sai_v3.DS = .Bit16,
    frame_length: u8 = 63,
    frame_sync_length: u7 = 31,
    frame_sync_offset: sai_v3.FSOFF = .BeforeFirst,
    frame_sync_polarity: sai_v3.FSPOL = .FallingEdge,
    first_bit_offset: u5 = 0,
    slot_size: sai_v3.SLOTSZ = .Bit32,
    // NBSLOT encodes slot_count - 1.
    slot_count: u4 = 1,
    slot_enable: sai_v3.SLOTEN = @enumFromInt(0x0003),
    clock_strobing: sai_v3.CKSTR = .FallingEdge,
    sync_mode: sai_v3.SYNCEN = .Asynchronous,
    fifo_threshold: sai_v3.FTH = .Empty,
    output_drive: sai_v3.OUTDRIV = .Immediately,
    no_divider: sai_v3.NODIV = .MasterClock,
    // With PER=HSI(64MHz), divider 5 targets ~50kHz (closest to 48kHz without PLL3).
    master_clock_divider: u6 = 5,
};

pub const SAI = struct {
    instance: Instances,
    regs: *volatile SAI_Peripheral,
    channel: Channel,

    pub fn init(comptime sai_inst: Instances, comptime channel: Channel) SAI {
        return .{
            .instance = sai_inst,
            .regs = enums.get_regs(SAI_Peripheral, sai_inst),
            .channel = channel,
        };
    }

    fn audio_block(self: *const SAI) *volatile CH {
        return &self.regs.CH[@intFromEnum(self.channel)];
    }

    fn apply_ckstr(mode: sai_v3.MODE, requested: sai_v3.CKSTR) sai_v3.CKSTR {
        const is_tx = mode == .MasterTx or mode == .SlaveTx;
        if (!is_tx) return requested;

        return switch (requested) {
            .RisingEdge => .FallingEdge,
            .FallingEdge => .RisingEdge,
        };
    }

    pub fn apply(self: *const SAI, config: Config) void {
        const block = self.audio_block();

        // Ensure SAI kernel clock is present on H750 even without PLL3 setup.
        if (self.channel == .A) {
            rcc.CR.modify(.{ .HSION = 1 });
            while (rcc.CR.read().HSIRDY == 0) {
                asm volatile ("nop");
            }
            rcc.D1CCIPR.modify(.{ .PERSEL = .HSI });
            switch (self.instance) {
                .SAI1 => rcc.D2CCIP1R.modify(.{ .SAI1SEL = .PER }),
                .SAI2, .SAI3 => rcc.D2CCIP1R.modify(.{ .SAI23SEL = .PER }),
                .SAI4 => rcc.D3CCIPR.modify(.{ .SAI4ASEL = .PER }),
            }
        }

        block.CR1.raw = 0;
        block.CR2.raw = 0;
        block.FRCR.raw = 0;
        block.SLOTR.raw = 0;

        block.CR1.modify(.{
            .MODE = config.mode,
            .PRTCFG = .Free,
            .DS = config.data_size,
            .LSBFIRST = .MsbFirst,
            .CKSTR = apply_ckstr(config.mode, config.clock_strobing),
            .SYNCEN = config.sync_mode,
            .MONO = .Stereo,
            .OUTDRIV = config.output_drive,
            .NODIV = config.no_divider,
            .MCKDIV = config.master_clock_divider,
        });

        block.CR2.modify(.{
            .FTH = config.fifo_threshold,
            .TRIS = 0,
            .MUTE = 0,
            .COMP = .NoCompanding,
        });
        block.CR2.modify(.{ .FFLUSH = 1 });

        block.FRCR.modify(.{
            .FRL = config.frame_length,
            .FSALL = config.frame_sync_length,
            .FSDEF = 1,
            .FSPOL = config.frame_sync_polarity,
            .FSOFF = config.frame_sync_offset,
        });

        const nbs: u4 = if (config.slot_count == 0) 0 else config.slot_count - 1;

        block.SLOTR.modify(.{
            .FBOFF = config.first_bit_offset,
            .SLOTSZ = config.slot_size,
            .NBSLOT = nbs,
            .SLOTEN = config.slot_enable,
        });

        block.CLRFR.modify(.{
            .COVRUDR = 1,
            .CMUTEDET = 1,
            .CWCKCFG = 1,
            .CCNRDY = 1,
            .CAFSDET = 1,
            .CLFSDET = 1,
        });

        block.CR1.modify(.{ .SAIEN = 1 });
    }

    pub fn deinit(self: *const SAI) void {
        const block = self.audio_block();
        block.CR1.modify(.{ .SAIEN = 0 });
        while (block.CR1.read().SAIEN == 1) {
            asm volatile ("nop");
        }
    }

    pub fn write_word_blocking(self: *const SAI, word: u32) void {
        const block = self.audio_block();
        while (block.SR.read().FLVL == .Full) {
            asm volatile ("nop");
        }
        block.DR.write(.{ .DATA = word });
    }

    pub fn write_stereo_i16_blocking(self: *const SAI, left: i16, right: i16) void {
        self.write_word_blocking(@as(u16, @bitCast(left)));
        self.write_word_blocking(@as(u16, @bitCast(right)));
    }

    pub fn write_stereo_i24_blocking(self: *const SAI, left: i32, right: i32) void {
        self.write_word_blocking(@as(u32, @bitCast(left)));
        self.write_word_blocking(@as(u32, @bitCast(right)));
    }

    pub fn read_word_nonblocking(self: *const SAI) ?u32 {
        const block = self.audio_block();
        if (block.SR.read().FLVL == .Empty) return null;
        return block.DR.read().DATA;
    }

    pub fn write_interleaved_i16_blocking(self: *const SAI, data: []const i16) void {
        var i: usize = 0;
        while (i + 1 < data.len) : (i += 2) {
            self.write_stereo_i16_blocking(data[i], data[i + 1]);
        }
    }

    pub fn write_mono_i16_blocking(self: *const SAI, data: []const i16) void {
        for (data) |sample| {
            self.write_stereo_i16_blocking(sample, sample);
        }
    }
};
