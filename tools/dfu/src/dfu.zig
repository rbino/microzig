const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Format = enum {
    /// Standard DFU 1.1 format (simple binary + suffix)
    standard,
    /// STMicroelectronics DfuSe format with address information
    dfuse,
};

pub const Options = struct {
    /// DFU format to use (default: dfuse)
    format: Format = .dfuse,

    /// USB Vendor ID (default: STMicroelectronics)
    vendor_id: u16 = 0x0483,

    /// USB Product ID (default: DFU device)
    product_id: u16 = 0xDF11,

    /// Device version (0xFFFF = ignore, or BCD firmware version)
    device_id: u16 = 0xFFFF,
};

pub const Segment = struct {
    address: u32,
    data: []u8,
};

pub const Archive = struct {
    allocator: Allocator,
    segments: std.ArrayList(Segment),

    pub fn init(allocator: Allocator) Archive {
        return .{
            .allocator = allocator,
            .segments = .empty,
        };
    }

    pub fn deinit(self: *Archive) void {
        for (self.segments.items) |seg| {
            self.allocator.free(seg.data);
        }
        self.segments.deinit(self.allocator);
    }

    pub fn add_elf(self: *Archive, reader: *std.fs.File.Reader) !void {
        const header = try std.elf.Header.read(&reader.interface);

        var it = header.iterateProgramHeaders(reader);
        while (try it.next()) |prog_hdr| {
            if (prog_hdr.p_type != std.elf.PT_LOAD) continue;
            if (prog_hdr.p_filesz == 0) continue;

            const address: u32 = @intCast(prog_hdr.p_paddr);
            const size: u32 = @intCast(prog_hdr.p_filesz);

            const data = try self.allocator.alloc(u8, size);
            errdefer self.allocator.free(data);

            try reader.seekTo(prog_hdr.p_offset);
            try reader.interface.readSliceAll(data);

            try self.segments.append(self.allocator, .{
                .address = address,
                .data = data,
            });
        }

        if (self.segments.items.len == 0)
            return error.NoLoadableSegments;

        sort_segments(self.segments.items);
    }

    fn sort_segments(segments: []Segment) void {
        std.sort.heap(Segment, segments, {}, struct {
            fn lessThan(_: void, lhs: Segment, rhs: Segment) bool {
                return lhs.address < rhs.address;
            }
        }.lessThan);
    }

    pub fn write_to(self: *Archive, writer: *std.Io.Writer, opts: Options) !void {
        var crc = std.hash.crc.Crc32.init();

        switch (opts.format) {
            .dfuse => try self.write_dfuse(writer, opts, &crc),
            .standard => try self.write_standard(writer, opts, &crc),
        }

        try writer.flush();
    }

    fn write_dfuse(self: *Archive, writer: *std.Io.Writer, opts: Options, crc: *std.hash.crc.Crc32) !void {
        const elements = try self.count_elements();
        const target_size = self.calculate_target_size();
        const dfu_image_size: u32 = 11 + 274 + target_size;

        var prefix: [11]u8 = undefined;
        prefix[0..5].* = "DfuSe".*;
        prefix[5] = 0x01;
        std.mem.writeInt(u32, prefix[6..10], dfu_image_size, .little);
        prefix[10] = 1;

        crc.update(&prefix);
        try writer.writeAll(&prefix);

        var target_prefix: [274]u8 = @splat(0);
        target_prefix[0..6].* = "Target".*;
        std.mem.writeInt(u32, target_prefix[266..270], target_size, .little);
        std.mem.writeInt(u32, target_prefix[270..274], elements, .little);

        crc.update(&target_prefix);
        try writer.writeAll(&target_prefix);

        try self.write_elements(writer, crc);

        try write_suffix(writer, opts, 0x011A, crc);
    }

    fn write_standard(self: *Archive, writer: *std.Io.Writer, opts: Options, crc: *std.hash.crc.Crc32) !void {
        if (self.segments.items.len > 1) {
            var expected_addr = self.segments.items[0].address + @as(u32, @intCast(self.segments.items[0].data.len));
            for (self.segments.items[1..]) |seg| {
                if (seg.address != expected_addr) {
                    return error.NonContiguousSegments;
                }
                expected_addr += @intCast(seg.data.len);
            }
        }

        for (self.segments.items) |seg| {
            crc.update(seg.data);
            try writer.writeAll(seg.data);
        }

        try write_suffix(writer, opts, 0x0100, crc);
    }

    fn count_elements(self: *Archive) !u32 {
        if (self.segments.items.len == 0) return 0;

        var count: u32 = 1;
        var current_end = self.segments.items[0].address + @as(u32, @intCast(self.segments.items[0].data.len));

        for (self.segments.items[1..]) |seg| {
            if (seg.address > current_end) {
                count += 1;
            }
            current_end = @max(current_end, seg.address + @as(u32, @intCast(seg.data.len)));
        }

        return count;
    }

    fn calculate_target_size(self: *Archive) u32 {
        var size: u32 = 0;
        var i: usize = 0;

        while (i < self.segments.items.len) {
            const start_addr = self.segments.items[i].address;
            var end_addr = start_addr + @as(u32, @intCast(self.segments.items[i].data.len));
            i += 1;

            while (i < self.segments.items.len and self.segments.items[i].address <= end_addr) {
                end_addr = @max(end_addr, self.segments.items[i].address + @as(u32, @intCast(self.segments.items[i].data.len)));
                i += 1;
            }

            size += 8 + (end_addr - start_addr);
        }

        return size;
    }

    fn write_elements(self: *Archive, writer: *std.Io.Writer, crc: *std.hash.crc.Crc32) !void {
        var i: usize = 0;

        while (i < self.segments.items.len) {
            const start_addr = self.segments.items[i].address;
            var end_addr = start_addr + @as(u32, @intCast(self.segments.items[i].data.len));
            const element_start = i;

            i += 1;
            while (i < self.segments.items.len and self.segments.items[i].address <= end_addr) {
                end_addr = @max(end_addr, self.segments.items[i].address + @as(u32, @intCast(self.segments.items[i].data.len)));
                i += 1;
            }

            const element_size = end_addr - start_addr;

            var elem_header: [8]u8 = undefined;
            std.mem.writeInt(u32, elem_header[0..4], start_addr, .little);
            std.mem.writeInt(u32, elem_header[4..8], element_size, .little);

            crc.update(&elem_header);
            try writer.writeAll(&elem_header);

            var current_addr = start_addr;
            var seg_idx = element_start;
            while (seg_idx < i) : (seg_idx += 1) {
                const seg = self.segments.items[seg_idx];

                if (seg.address > current_addr) {
                    const gap_size = seg.address - current_addr;
                    var zeros: [256]u8 = @splat(0);
                    var remaining = gap_size;
                    while (remaining > 0) {
                        const to_write = @min(remaining, zeros.len);
                        crc.update(zeros[0..to_write]);
                        try writer.writeAll(zeros[0..to_write]);
                        remaining -= to_write;
                    }
                    current_addr = seg.address;
                }

                crc.update(seg.data);
                try writer.writeAll(seg.data);
                current_addr += @intCast(seg.data.len);
            }
        }
    }

    fn write_suffix(writer: *std.Io.Writer, opts: Options, bcd_dfu: u16, crc: *std.hash.crc.Crc32) !void {
        var suffix: [16]u8 = undefined;

        std.mem.writeInt(u16, suffix[0..2], opts.device_id, .little);
        std.mem.writeInt(u16, suffix[2..4], opts.product_id, .little);
        std.mem.writeInt(u16, suffix[4..6], opts.vendor_id, .little);
        std.mem.writeInt(u16, suffix[6..8], bcd_dfu, .little);
        suffix[8..11].* = "UFD".*;
        suffix[11] = 16;

        crc.update(suffix[0..12]);

        const final_crc = crc.final() ^ 0xFFFFFFFF;
        std.mem.writeInt(u32, suffix[12..16], final_crc, .little);

        try writer.writeAll(&suffix);
    }
};
