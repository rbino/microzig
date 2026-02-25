# Plan: Add DFU Format Support to MicroZig

## Status: COMPLETED ✓

## Overview

Add support for generating DFU (Device Firmware Upgrade) files to MicroZig's build system, supporting both:
1. **Standard DFU 1.1** - Simple format with just binary data + suffix
2. **DfuSe** - STMicroelectronics extended format with address information (default)

## DFU File Formats

### Standard DFU 1.1 Format
```
┌─────────────────────────────────┐
│     Raw Binary Data             │
│  (single contiguous region)     │
├─────────────────────────────────┤
│     DFU Suffix (16 bytes)       │
│  - bcdDevice: 0xFFFF (default)  │
│  - idProduct: configurable      │
│  - idVendor: configurable       │
│  - bcdDFU: 0x0100               │
│  - ucDfuSignature: "UFD"        │
│  - bLength: 16                  │
│  - dwCRC (4 bytes)              │
└─────────────────────────────────┘
```

### DfuSe Format (STMicroelectronics) - Default
```
┌─────────────────────────────────┐
│     DfuSe Prefix (11 bytes)     │
│  - szSignature: "DfuSe"         │
│  - bVersion: 0x01               │
│  - DFUImageSize (4 bytes)       │
│  - bTargets: 1                  │
├─────────────────────────────────┤
│   Target Prefix (274 bytes)     │
│  - szSignature: "Target"        │
│  - szTargetName (255 bytes)     │  <- empty/zeros
│  - dwTargetSize (4 bytes)       │
│  - dwNbElements (4 bytes)       │
├─────────────────────────────────┤
│      Image Elements             │
│  For each contiguous region:    │
│  - dwElementAddress (4 bytes)   │
│  - dwElementSize (4 bytes)      │
│  - Data (Size bytes)            │
├─────────────────────────────────┤
│     DFU Suffix (16 bytes)       │
│  - bcdDevice: 0xFFFF (default)  │
│  - idProduct: configurable      │
│  - idVendor: configurable       │
│  - bcdDFU: 0x011A               │
│  - ucDfuSignature: "UFD"        │
│  - bLength: 16                  │
│  - dwCRC (4 bytes)              │
└─────────────────────────────────┘
```

**Key Difference**: `bcdDFU` field distinguishes formats:
- Standard DFU: `0x0100` (version 1.0)
- DfuSe: `0x011A` (version 1.1a)

## Implementation Plan

### 1. Create `tools/dfu/src/dfu.zig` - DFU Format Library

```zig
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

    pub fn init(allocator: Allocator) Archive;
    pub fn deinit(self: *Archive) void;

    /// Add ELF file segments to the archive
    /// Reads PT_LOAD segments with non-zero p_filesz
    pub fn add_elf(self: *Archive, reader: *std.fs.File.Reader) !void;

    /// Write DFU file to writer
    /// For standard format: returns error if segments are non-contiguous
    pub fn write_to(self: *Archive, writer: *std.Io.Writer, opts: Options) !void;
};
```

**Implementation details:**
- Use `std.elf.Header.read()` and `header.iterateProgramHeaders()` to parse ELF
- Use `std.hash.crc.Crc32` for CRC-32 calculation (same as Crc32IsoHdlc)
- For DfuSe: merge contiguous segments, track element count
- For standard DFU: verify single contiguous region, else return `error.NonContiguousSegments`
- CRC is calculated over entire file except the final 4-byte CRC field

### 2. Create `tools/dfu/src/elf2dfu.zig` - CLI Tool

```
elf2dfu [options] --elf-path <path> --output-path <path>

Options:
  --format <standard|dfuse>  DFU format (default: dfuse)
  --vendor-id <vid>          USB Vendor ID in hex (default: 0x0483)
  --product-id <pid>         USB Product ID in hex (default: 0xDF11)
  --device-id <did>          Device version in hex (default: 0xFFFF)
  --elf-path <path>          Path to input ELF file (required)
  --output-path <path>       Path to output DFU file (required)
  --help                     Show this message
```

### 3. Update `tools/dfu/build.zig`

```zig
const std = @import("std");
const Dependency = std.Build.Dependency;

pub const Options = @import("src/dfu.zig").Options;
pub const Format = @import("src/dfu.zig").Format;

pub fn from_elf(dep: *Dependency, elf_file: std.Build.LazyPath, opts: Options) std.Build.LazyPath {
    const b = dep.builder;
    const elf2dfu = dep.artifact("elf2dfu");
    const run = b.addRunArtifact(elf2dfu);

    run.addArgs(&.{ "--format", @tagName(opts.format) });
    run.addArgs(&.{ "--vendor-id", b.fmt("0x{x:0>4}", .{opts.vendor_id}) });
    run.addArgs(&.{ "--product-id", b.fmt("0x{x:0>4}", .{opts.product_id}) });
    run.addArgs(&.{ "--device-id", b.fmt("0x{x:0>4}", .{opts.device_id}) });
    run.addArg("--elf-path");
    run.addFileArg(elf_file);
    run.addArg("--output-path");
    return run.addOutputFileArg("output.dfu");
}

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const target = b.standardTargetOptions(.{});

    const dfu_mod = b.addModule("dfu", .{
        .root_source_file = b.path("src/dfu.zig"),
    });

    const elf2dfu = b.addExecutable(.{
        .name = "elf2dfu",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/elf2dfu.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "dfu", .module = dfu_mod },
            },
        }),
    });
    b.installArtifact(elf2dfu);

    const main_tests = b.addTest(.{
        .root_module = dfu_mod,
    });
    const run_tests = b.addRunArtifact(main_tests);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_tests.step);
}
```

### 4. Update `tools/dfu/build.zig.zon`

```zig
.{
    .name = .mz_tools_dfu,
    .fingerprint = 0xa357f37ca0d3ff72,
    .version = "0.0.0",
    .paths = .{
        "build.zig",
        "build.zig.zon",
        "src",
    },
}
```

### 5. Update `build-internals/build.zig`

Add at top:
```zig
const dfu = @import("dfu");
pub const DfuOptions = dfu.Options;
pub const DfuFormat = dfu.Format;
```

Update `BinaryFormat` union (line ~219):
```zig
/// A [Device Firmware Upgrade](https://www.usb.org/sites/default/files/DFU_1.1.pdf) file.
dfu: dfu.Options,
```

### 6. Update Root `build.zig` (Line ~681)

Replace:
```zig
.dfu => @panic("DFU is not implemented yet. See https://github.com/ZigEmbeddedGroup/microzig/issues/145 for more details!"),
```

With:
```zig
.dfu => |options| @import("tools/dfu").from_elf(
    fw.mb.dep.builder.dependency("tools/dfu", .{
        .optimize = .ReleaseSafe,
    }),
    elf_file,
    options,
),
```

## Files to Create/Modify

| File | Action | Description |
|------|--------|-------------|
| `tools/dfu/src/dfu.zig` | Create | DFU format library (standard + DfuSe) |
| `tools/dfu/src/elf2dfu.zig` | Create | CLI tool |
| `tools/dfu/build.zig` | Replace | Build config with `from_elf` function |
| `tools/dfu/build.zig.zon` | Modify | Update name to `mz_tools_dfu`, remove minimum_zig_version |
| `build-internals/build.zig` | Modify | Add dfu import, expose Options/Format |
| `build.zig` (root) | Modify | Replace `.dfu` panic with implementation |

## Testing Strategy

### Phase 1: Test the tool directly (solve one layer at a time)

1. Build the DaisySeed example to get the ELF:
   ```bash
   cd examples/stmicro/stm32
   zig build -Dexample=Daisy
   ```

2. Build the elf2dfu tool:
   ```bash
   cd tools/dfu
   zig build
   ```

3. Manually invoke the tool on the ELF:
   ```bash
   ./zig-out/bin/elf2dfu \
     ../../examples/stmicro/stm32/zig-out/firmware/DaisySeed_Blinky.elf \
     test_output.dfu
   ```

4. Compare with reference:
   ```bash
   # Check file sizes match (should be 30645 bytes)
   stat --format="%s" test_output.dfu
   stat --format="%s" ../../../references/DaisySeed_Blinky.dfu

   # Binary comparison
   diff test_output.dfu ../../../references/DaisySeed_Blinky.dfu

   # Or hex dump comparison
   xxd test_output.dfu > test.hex
   xxd ../../../references/DaisySeed_Blinky.dfu > ref.hex
   diff test.hex ref.hex
   ```

### Phase 2: Test build system integration

Once Phase 1 works, test the full integration:

1. Temporarily modify `examples/stmicro/stm32/build.zig` to request DFU format:
   ```zig
   mb.install_firmware(fw, .{
       .format = .{ .dfu = .{} },  // Use default DfuSe options
   });
   ```

2. Build and verify both .elf and .dfu are generated:
   ```bash
   cd examples/stmicro/stm32
   zig build -Dexample=Daisy
   ls zig-out/firmware/
   # Should show: DaisySeed_Blinky.elf, DaisySeed_Blinky.dfu
   ```

3. Compare the generated DFU with reference
