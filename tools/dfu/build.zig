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
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/dfu.zig"),
            .target = target,
        }),
    });
    const run_tests = b.addRunArtifact(main_tests);
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_tests.step);
}
