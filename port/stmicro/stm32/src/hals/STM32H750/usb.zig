const microzig = @import("microzig");
const time = @import("./time.zig");

const OTG = microzig.chip.types.peripherals.otg_v1.OTG;
const RCC = microzig.chip.peripherals.RCC;

const req_get_status: u8 = 0x00;
const req_set_address: u8 = 0x05;
const req_get_descriptor: u8 = 0x06;
const req_get_configuration: u8 = 0x08;
const req_set_configuration: u8 = 0x09;
const req_get_interface: u8 = 0x0A;
const req_set_interface: u8 = 0x0B;

const desc_device: u8 = 0x01;
const desc_configuration: u8 = 0x02;
const desc_string: u8 = 0x03;
const desc_device_qualifier: u8 = 0x06;

const ep0_mps: usize = 64;
const ep1_mps: usize = 64;

const SetupPacket = packed struct {
    bm_request_type: u8,
    b_request: u8,
    w_value: u16,
    w_index: u16,
    w_length: u16,
};

const dev_desc = [_]u8{ 0x12, desc_device, 0x00, 0x02, 0x00, 0x00, 0x00, 0x40, 0x55, 0xF0, 0x02, 0x98, 0x00, 0x01, 0x01, 0x02, 0x03, 0x01 };
const devq_desc = [_]u8{ 0x0A, desc_device_qualifier, 0x00, 0x02, 0x00, 0x00, 0x00, 0x40, 0x01, 0x00 };
const cfg_desc = [_]u8{
    0x09, 0x02, 0x65, 0x00, 0x02, 0x01, 0x00, 0x80, 0x32,
    0x09, 0x04, 0x00, 0x00, 0x00, 0x01, 0x01, 0x00, 0x00,
    0x09, 0x24, 0x01, 0x00, 0x01, 0x09, 0x00, 0x01, 0x01,
    0x09, 0x04, 0x01, 0x00, 0x02, 0x01, 0x03, 0x00, 0x00,
    0x07, 0x24, 0x01, 0x00, 0x01, 0x41, 0x00, 0x06, 0x24,
    0x02, 0x01, 0x01, 0x00, 0x06, 0x24, 0x02, 0x02, 0x02,
    0x00, 0x09, 0x24, 0x03, 0x01, 0x03, 0x01, 0x02, 0x01,
    0x00, 0x09, 0x24, 0x03, 0x02, 0x04, 0x01, 0x01, 0x01,
    0x00, 0x09, 0x05, 0x01, 0x02, 0x40, 0x00, 0x00, 0x00,
    0x00, 0x05, 0x25, 0x01, 0x01, 0x01, 0x09, 0x05, 0x81,
    0x02, 0x40, 0x00, 0x00, 0x00, 0x00, 0x05, 0x25, 0x01,
    0x01, 0x03,
};

pub const MidiPacket = [4]u8;

var irq_instance: ?*UsbMidi = null;

pub fn otg_fs_irq_handler() callconv(.c) void {
    if (irq_instance) |instance| instance.poll();
}

pub fn otg_fs_ep1_out_irq_handler() callconv(.c) void {
    if (irq_instance) |instance| instance.poll();
}

pub fn otg_fs_ep1_in_irq_handler() callconv(.c) void {
    if (irq_instance) |instance| instance.poll();
}

pub const UsbMidi = struct {
    regs: *volatile OTG = microzig.chip.peripherals.USB_OTG_FS,
    configured: bool = false,
    pending_address: ?u7 = null,
    midi_fifo: [16]MidiPacket = undefined,
    midi_head: usize = 0,
    midi_tail: usize = 0,
    midi_count: usize = 0,
    str_buf: [64]u8 = undefined,

    pub fn init() UsbMidi {
        var self = UsbMidi{};
        self.init_core();
        self.init_device();
        return self;
    }

    pub fn poll(self: *UsbMidi) void {
        if (self.regs.GINTSTS.read().USBRST == 1) {
            self.regs.GINTSTS.modify(.{ .USBRST = 1 });
            self.init_device();
        }
        if (self.regs.GINTSTS.read().ENUMDNE == 1) {
            self.regs.GINTSTS.modify(.{ .ENUMDNE = 1 });
        }

        while (self.regs.GINTSTS.read().RXFLVL == 1) {
            self.handle_rx_status();
        }

        self.handle_in_ep0_complete();
        self.handle_out_ep1_complete();
    }

    pub fn read_packet(self: *UsbMidi) ?MidiPacket {
        if (self.midi_count == 0) return null;
        const pkt = self.midi_fifo[self.midi_tail];
        self.midi_tail = (self.midi_tail + 1) % self.midi_fifo.len;
        self.midi_count -= 1;
        return pkt;
    }

    pub fn is_configured(self: *const UsbMidi) bool {
        return self.configured;
    }

    pub fn activate_irq(self: *UsbMidi) void {
        irq_instance = self;
        microzig.interrupt.enable(.OTG_FS);
        microzig.interrupt.enable(.OTG_FS_EP1_OUT);
        microzig.interrupt.enable(.OTG_FS_EP1_IN);
    }

    pub fn deactivate_irq(self: *UsbMidi) void {
        if (irq_instance == self) {
            irq_instance = null;
        }
    }

    fn init_core(self: *UsbMidi) void {
        self.regs.GAHBCFG.modify(.{ .GINT = 0 });
        self.regs.GUSBCFG.modify(.{ .PHYSEL = 1, .TRDT = 9 });

        RCC.CR.modify(.{ .HSI48ON = 1 });
        while (RCC.CR.read().HSI48RDY == 0) asm volatile ("nop");
        RCC.D2CCIP2R.modify(.{ .USBSEL = .HSI48 });

        while (self.regs.GRSTCTL.read().AHBIDL == 0) asm volatile ("nop");
        self.regs.GRSTCTL.modify(.{ .CSRST = 1 });
        while (self.regs.GRSTCTL.read().CSRST == 1) asm volatile ("nop");

        self.regs.GUSBCFG.modify(.{ .FDMOD = 1 });
        time.sleep_us(1000);

        self.regs.GCCFG_V1.modify(.{ .PWRDWN = 1, .NOVBUSSENS = 1, .VBUSASEN = 0, .VBUSBSEN = 0 });
        self.regs.DCFG.modify(.{ .DSPD = .FULL_SPEED_INTERNAL, .DAD = 0 });

        self.regs.GRXFSIZ.modify(.{ .RXFD = 128 });
        self.regs.DIEPTXF0.modify(.{ .SA = 128, .FD = 64 });
        self.regs.DIEPTXF[0].modify(.{ .SA = 192, .FD = 64 });

        self.regs.GRSTCTL.modify(.{ .RXFFLSH = 1 });
        while (self.regs.GRSTCTL.read().RXFFLSH == 1) asm volatile ("nop");
        self.regs.GRSTCTL.modify(.{ .TXFNUM = 0x10, .TXFFLSH = 1 });
        while (self.regs.GRSTCTL.read().TXFFLSH == 1) asm volatile ("nop");

        self.regs.DIEPMSK.modify(.{ .XFRCM = 1, .EPDM = 1, .TOM = 1 });
        self.regs.DOEPMSK.modify(.{ .XFRCM = 1, .EPDM = 1, .STUPM = 1, .OTEPDM = 1 });
        self.regs.DAINTMSK.modify(.{ .IEPM = 0x0003, .OEPM = 0x0003 });

        self.regs.GINTMSK.modify(.{ .USBRST = 1, .ENUMDNEM = 1, .RXFLVLM = 1, .IEPINT = 1, .OEPINT = 1 });
        self.regs.GAHBCFG.modify(.{ .GINT = 1 });
        self.regs.DCTL.modify(.{ .SDIS = 0 });
    }

    fn init_device(self: *UsbMidi) void {
        self.pending_address = null;
        self.configured = false;
        self.midi_head = 0;
        self.midi_tail = 0;
        self.midi_count = 0;

        self.regs.DCFG.modify(.{ .DAD = 0 });

        @field(self.regs, "DIEPCTL[0]").modify(.{ .MPSIZ = ep0_mps, .USBAEP = 1, .EPTYP = .CONTROL, .TXFNUM = 0, .SNAK = 1 });
        @field(self.regs, "DOEPCTL[0]").modify(.{ .MPSIZ = ep0_mps, .USBAEP = 1, .EPTYP = .CONTROL, .SNAK = 1 });

        @field(self.regs, "DIEPCTL[1]").modify(.{ .MPSIZ = ep1_mps, .USBAEP = 1, .EPTYP = .BULK, .TXFNUM = 1, .SNAK = 1 });
        @field(self.regs, "DOEPCTL[1]").modify(.{ .MPSIZ = ep1_mps, .USBAEP = 1, .EPTYP = .BULK, .SNAK = 1 });

        self.arm_ep0_setup();
        self.arm_ep1_out();
    }

    fn arm_ep0_setup(self: *UsbMidi) void {
        @field(self.regs, "DOEPTSIZ[0]").modify(.{ .XFRSIZ = 24, .PKTCNT = 1, .RXDPID_STUPCNT = 3 });
        @field(self.regs, "DOEPCTL[0]").modify(.{ .CNAK = 1, .EPENA = 1 });
    }

    fn arm_ep0_status_out(self: *UsbMidi) void {
        @field(self.regs, "DOEPTSIZ[0]").modify(.{ .XFRSIZ = 0, .PKTCNT = 1, .RXDPID_STUPCNT = 0 });
        @field(self.regs, "DOEPCTL[0]").modify(.{ .CNAK = 1, .EPENA = 1 });
    }

    fn arm_ep1_out(self: *UsbMidi) void {
        @field(self.regs, "DOEPTSIZ[1]").modify(.{ .XFRSIZ = ep1_mps, .PKTCNT = 1, .RXDPID_STUPCNT = 0 });
        @field(self.regs, "DOEPCTL[1]").modify(.{ .CNAK = 1, .EPENA = 1 });
    }

    fn handle_in_ep0_complete(self: *UsbMidi) void {
        const diepint0 = @field(self.regs, "DIEPINT[0]").read();
        if (diepint0.XFRC == 1) {
            @field(self.regs, "DIEPINT[0]").modify(.{ .XFRC = 1 });
            if (self.pending_address) |addr| {
                self.regs.DCFG.modify(.{ .DAD = addr });
                self.pending_address = null;
            }
        }
    }

    fn handle_out_ep1_complete(self: *UsbMidi) void {
        const doepint1 = @field(self.regs, "DOEPINT[1]").read();
        if (doepint1.XFRC == 1) {
            @field(self.regs, "DOEPINT[1]").modify(.{ .XFRC = 1 });
            self.arm_ep1_out();
        }
    }

    fn handle_rx_status(self: *UsbMidi) void {
        const st = self.regs.GRXSTSP.read();
        const ep = st.EPNUM;
        const byte_count: usize = st.BCNT;

        switch (st.PKTSTSD) {
            .SETUP_DATA_RX => {
                var setup_raw: [8]u8 = [_]u8{0} ** 8;
                self.read_fifo0(setup_raw[0..@min(byte_count, setup_raw.len)]);
                if (ep == 0 and byte_count == 8) self.handle_setup(parse_setup(setup_raw));
            },
            .OUT_DATA_RX => {
                var data: [64]u8 = [_]u8{0} ** 64;
                const len = @min(byte_count, data.len);
                self.read_fifo0(data[0..len]);
                if (ep == 0 and len == 0) {
                    self.arm_ep0_setup();
                } else if (ep == 1 and self.configured) {
                    self.enqueue_midi_packets(data[0..len]);
                }
            },
            .OUT_DATA_DONE => {
                if (ep == 1) self.arm_ep1_out();
            },
            .SETUP_DATA_DONE => self.arm_ep0_setup(),
            else => {},
        }
    }

    fn parse_setup(raw: [8]u8) SetupPacket {
        return .{
            .bm_request_type = raw[0],
            .b_request = raw[1],
            .w_value = @as(u16, raw[2]) | (@as(u16, raw[3]) << 8),
            .w_index = @as(u16, raw[4]) | (@as(u16, raw[5]) << 8),
            .w_length = @as(u16, raw[6]) | (@as(u16, raw[7]) << 8),
        };
    }

    fn handle_setup(self: *UsbMidi, setup: SetupPacket) void {
        _ = setup.w_index;
        @field(self.regs, "DIEPCTL[0]").modify(.{ .STALL = 0, .CNAK = 1 });
        @field(self.regs, "DOEPCTL[0]").modify(.{ .STALL = 0, .CNAK = 1 });
        const req_type = (setup.bm_request_type >> 5) & 0x03;

        if (req_type == 0x00) {
            switch (setup.b_request) {
                req_get_descriptor => self.handle_get_descriptor(setup),
                req_set_address => {
                    self.pending_address = @truncate(setup.w_value & 0x7F);
                    self.send_ep0(&.{});
                },
                req_set_configuration => {
                    self.configured = (setup.w_value & 0xFF) != 0;
                    self.send_ep0(&.{});
                },
                req_get_configuration => self.send_ep0(&.{if (self.configured) 1 else 0}),
                req_get_status => self.send_ep0(&.{ 0, 0 }),
                req_get_interface => self.send_ep0(&.{0}),
                req_set_interface => self.send_ep0(&.{}),
                else => self.stall_ep0(),
            }
            return;
        }

        self.stall_ep0();
    }

    fn handle_get_descriptor(self: *UsbMidi, setup: SetupPacket) void {
        const dtype: u8 = @truncate(setup.w_value >> 8);
        const dindex: u8 = @truncate(setup.w_value & 0xFF);
        const requested_len: usize = setup.w_length;

        const payload: []const u8 = switch (dtype) {
            desc_device => &dev_desc,
            desc_configuration => &cfg_desc,
            desc_device_qualifier => &devq_desc,
            desc_string => self.get_string_descriptor(dindex),
            else => &.{},
        };

        self.send_ep0(payload[0..@min(payload.len, requested_len)]);
    }

    fn get_string_descriptor(self: *UsbMidi, idx: u8) []const u8 {
        if (idx == 0) return &[_]u8{ 0x04, 0x03, 0x09, 0x04 };
        const text: []const u8 = switch (idx) {
            1 => "MicroZig",
            2 => "Daisy USB MIDI",
            3 => "0001",
            else => "",
        };
        const count = @min(text.len, (self.str_buf.len - 2) / 2);
        self.str_buf[0] = @intCast(2 + count * 2);
        self.str_buf[1] = 0x03;
        for (text[0..count], 0..) |c, i| {
            self.str_buf[2 + i * 2] = c;
            self.str_buf[3 + i * 2] = 0;
        }
        return self.str_buf[0..self.str_buf[0]];
    }

    fn send_ep0(self: *UsbMidi, data: []const u8) void {
        const packet_count: u10 = if (data.len == 0) 1 else @intCast((data.len + ep0_mps - 1) / ep0_mps);
        @field(self.regs, "DIEPTSIZ[0]").modify(.{ .XFRSIZ = @as(u19, @intCast(data.len)), .PKTCNT = packet_count, .MCNT = 0 });
        @field(self.regs, "DIEPCTL[0]").modify(.{ .CNAK = 1, .EPENA = 1 });
        self.write_fifo0(data);
        if (data.len != 0) self.arm_ep0_status_out();
    }

    fn stall_ep0(self: *UsbMidi) void {
        @field(self.regs, "DIEPCTL[0]").modify(.{ .STALL = 1 });
        @field(self.regs, "DOEPCTL[0]").modify(.{ .STALL = 1 });
    }

    fn write_fifo0(self: *UsbMidi, data: []const u8) void {
        const fifo0 = @as(*volatile u32, @ptrFromInt(@intFromPtr(self.regs) + 0x1000));
        var i: usize = 0;
        while (i < data.len) : (i += 4) {
            var w: u32 = 0;
            var b: usize = 0;
            while (b < 4 and (i + b) < data.len) : (b += 1) w |= @as(u32, data[i + b]) << @as(u5, @intCast(8 * b));
            fifo0.* = w;
        }
    }

    fn read_fifo0(self: *UsbMidi, out: []u8) void {
        const fifo0 = @as(*volatile u32, @ptrFromInt(@intFromPtr(self.regs) + 0x1000));
        var i: usize = 0;
        while (i < out.len) : (i += 4) {
            const w = fifo0.*;
            var b: usize = 0;
            while (b < 4 and (i + b) < out.len) : (b += 1) out[i + b] = @truncate(w >> @as(u5, @intCast(8 * b)));
        }
    }

    fn enqueue_midi_packets(self: *UsbMidi, data: []const u8) void {
        var i: usize = 0;
        while (i + 3 < data.len) : (i += 4) {
            if ((data[i] & 0x0F) == 0) continue;
            if (self.midi_count == self.midi_fifo.len) continue;
            self.midi_fifo[self.midi_head] = .{ data[i], data[i + 1], data[i + 2], data[i + 3] };
            self.midi_head = (self.midi_head + 1) % self.midi_fifo.len;
            self.midi_count += 1;
        }
    }
};
