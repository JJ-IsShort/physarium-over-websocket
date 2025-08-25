const std = @import("std");
const physarium = @import("physarium");
const tracy = @import("tracy");
const sdl3 = @import("sdl3");

fn sdl3_error(
    err: ?[]const u8,
) void {
    if (err) |val| {
        std.debug.print("******* [Error! {s}] *******\n", .{val});
    } else {
        std.debug.print("******* [Unknown Error!] *******\n", .{});
    }
}

fn sdl3_debug(
    user_data: ?*anyopaque,
    category: ?sdl3.log.Category,
    priority: ?sdl3.log.Priority,
    message: [:0]const u8,
) void {
    _ = user_data;
    const category_str: ?[]const u8 = if (category) |val| switch (val) {
        sdl3.log.Category.application => "Application",
        sdl3.log.Category.errors => "Errors",
        sdl3.log.Category.assert => "Assert",
        sdl3.log.Category.system => "System",
        sdl3.log.Category.audio => "Audio",
        sdl3.log.Category.video => "Video",
        sdl3.log.Category.render => "Render",
        sdl3.log.Category.input => "Input",
        sdl3.log.Category.testing => "Testing",
        sdl3.log.Category.gpu => "Gpu",
        else => null,
    } else null;
    const priority_str: [:0]const u8 = if (priority) |val| switch (val) {
        .trace => "Trace",
        .verbose => "Verbose",
        .debug => "Debug",
        .info => "Info",
        .warn => "Warn",
        .err => "Error",
        .critical => "Critical",
    } else "Unknown";
    if (category_str) |val| {
        std.debug.print("[{s}:{s}] {s}\n", .{ val, priority_str, message });
    } else {
        std.debug.print("[Unknown category:{s}] {s}\n", .{ priority_str, message });
    }
}

pub const Point = packed struct {
    const Position = packed struct {
        x: f32 = 0,
        y: f32 = 0,
    };

    position: Position = .{},
    heading: f32 = 0,

    const GeneratorFunctions = struct {
        pub fn all_random(random: std.Random, _: u32) !Point {
            return .{
                .position = .{ .x = random.float(f32), .y = random.float(f32) }, //
                .heading = (random.float(f32) - 0.5) * std.math.pi * 2,
            };
        }

        pub fn circle(comptime inwards: bool, comptime even: bool, comptime radius: f32, comptime point_count: u32) fn (random: std.Random, index: u32) anyerror!Point {
            return struct {
                pub fn gen(random: std.Random, index: u32) !Point {
                    const angle_around = if (even) @as(f32, @floatFromInt(index)) / @as(f32, @floatFromInt(point_count)) else random.float(f32);
                    const rotation = (angle_around - 0.5) * std.math.pi * 2;
                    const heading = if (inwards) std.math.wrap(rotation - std.math.pi, std.math.pi) else rotation;
                    return .{
                        .position = .{ .x = @cos(rotation) * radius * (800 / 800) + 0.5, .y = @sin(rotation) * radius + 0.5 },
                        .heading = heading,
                    };
                }
            }.gen;
        }
    };
};

// Fun patterns:
// .{ .sample_dist = 0.1, .sample_angle = 1.5707964, .turn_rate = 9.424778, .move_dist = 0.3, .sample_dist_mod = -0.1, .sample_angle_mod = 0, .turn_rate_mod = 3.1415927, .move_dist_mod = -0.15, .density_scale = 32, .pheromone_decay_rate = -50 }

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    const allocator = gpa.allocator();
    defer {
        const deinit_status = gpa.deinit();
        //fail test; can't try in defer as defer is executed after we return
        if (deinit_status == .leak) {
            std.log.err("memory leak", .{});
        }
    }

    tracy.setThreadName("Main");
    defer tracy.message("Graceful main thread exit", .{});

    // Setup logging.
    sdl3.errors.error_callback = &sdl3_error;
    sdl3.log.setAllPriorities(.info);
    sdl3.log.setLogOutputFunction(anyopaque, &sdl3_debug, null);

    const init_flags = sdl3.InitFlags{ .video = true, .events = true };
    sdl3.init(init_flags) catch {
        std.debug.print("SDL error during init: {s}\n", .{sdl3.errors.get().?});
        return;
    };
    defer sdl3.quit(init_flags);

    // Initial window setup.
    const window = try sdl3.video.Window.init("Physarium", 800, 800, .{ .vulkan = true });
    defer window.deinit();

    const gpu = sdl3.gpu.Device.init(.{ .spirv = true }, true, "vulkan") catch {
        std.debug.print("SDL error during device init: {s}\n", .{sdl3.errors.get().?});
        return;
    };
    try gpu.claimWindow(window);
    defer gpu.deinit();

    // Useful for limiting the FPS and getting the delta time.
    var fps_capper = sdl3.extras.FramerateCapper(f32){ .mode = .{ .limited = 60 } };

    const points_count = 1250000; //@as(comptime_int, @intFromFloat(@trunc(65535 * 2.0)));
    const points_buffer = try create_points(allocator, gpu, 7902534, points_count, Point, //
        Point.GeneratorFunctions.circle(false, false, 0.05, points_count));
    defer gpu.releaseBuffer(points_buffer);
    const step_pipeline = gpu.createComputePipeline(.{
        .code = @embedFile("step.spv.comp"), //
        .entry_point = "main",
        .format = .{ .spirv = true },
        .num_readwrite_storage_textures = 1,
        .num_readwrite_storage_buffers = 1,
        .num_uniform_buffers = 2,
        .thread_count_x = 64,
        .thread_count_y = 1,
        .thread_count_z = 1,
    }) catch {
        std.debug.print("SDL error during compute pipeline creation: {s}\n", .{sdl3.errors.get().?});
        return;
    };
    defer gpu.releaseComputePipeline(step_pipeline);

    const density_texture = try gpu.createTexture(.{
        .format = .r32_uint, //
        .height = 800,
        .width = 800,
        .usage = .{
            .compute_storage_simultaneous_read_write = true, //
        },
        .layer_count_or_depth = 1,
        .num_levels = 1,
    });
    defer gpu.releaseTexture(density_texture);
    const agent_render_pipeline = gpu.createComputePipeline(.{
        .code = @embedFile("agent_render.spv.comp"), //
        .entry_point = "main",
        .format = .{ .spirv = true },
        .num_readwrite_storage_buffers = 1,
        .num_readwrite_storage_textures = 1,
        .num_uniform_buffers = 2,
        .thread_count_x = 64,
        .thread_count_y = 1,
        .thread_count_z = 1,
    }) catch {
        std.debug.print("SDL error during compute pipeline creation: {s}\n", .{sdl3.errors.get().?});
        return;
    };
    defer gpu.releaseComputePipeline(agent_render_pipeline);

    const display_texture = try gpu.createTexture(.{
        .format = .r16g16b16a16_float, //
        .height = 800,
        .width = 800,
        .usage = .{
            .compute_storage_simultaneous_read_write = true, //
            .sampler = true,
        },
        .layer_count_or_depth = 1,
        .num_levels = 1,
    });
    defer gpu.releaseTexture(display_texture);

    const pheromone_map = try gpu.createTexture(.{
        .format = .r16_float, //
        .height = 800,
        .width = 800,
        .usage = .{
            .compute_storage_write = true, //
            //.sampler = true,
        },
        .layer_count_or_depth = 1,
        .num_levels = 1,
    });
    defer gpu.releaseTexture(pheromone_map);
    const pheromone_pipeline = gpu.createComputePipeline(.{
        .code = @embedFile("pheromone.spv.comp"), //
        .entry_point = "main",
        .format = .{ .spirv = true },
        .num_readwrite_storage_buffers = 0,
        .num_readwrite_storage_textures = 3,
        .num_uniform_buffers = 2,
        .thread_count_x = 20,
        .thread_count_y = 20,
        .thread_count_z = 1,
    }) catch {
        std.debug.print("SDL error during compute pipeline creation: {s}\n", .{sdl3.errors.get().?});
        return;
    };
    defer gpu.releaseComputePipeline(pheromone_pipeline);

    try physarium.start_cli(allocator, &physarium.simulation_parameters);

    while (true) {
        tracy.frameMark();
        const zone = tracy.beginZone(@src(), .{ .name = "Frame" });
        defer zone.end();
        // Delay to limit the FPS, returned delta time not needed.
        const frame_delay_zone = tracy.beginZone(@src(), .{ .name = "Frame delay" });
        const dt = fps_capper.delay();
        frame_delay_zone.end();

        // Update logic.
        const cmd_buffer = try gpu.acquireCommandBuffer();
        {
            const pass_zone = tracy.beginZone(@src(), .{ .name = "Agent step compute" });
            defer pass_zone.end();
            const compute_pass = cmd_buffer.beginComputePass(&[_]sdl3.gpu.StorageTextureReadWriteBinding{
                sdl3.gpu.StorageTextureReadWriteBinding{ .texture = pheromone_map, .mip_level = 0, .layer = 0, .cycle = false }, //
                // sdl3.gpu.storagetexturereadwritebinding{ .texture = density_texture, .mip_level = 0, .layer = 0, .cycle = false }, //
            }, &[1]sdl3.gpu.StorageBufferReadWriteBinding{ //
                sdl3.gpu.StorageBufferReadWriteBinding{ .buffer = points_buffer, .cycle = false }, //
            });
            compute_pass.bindPipeline(step_pipeline);
            cmd_buffer.pushComputeUniformData(0, std.mem.asBytes(&(struct { dt: f32, agent_count: u32 }{ .dt = dt, .agent_count = points_count })));
            physarium.params_mutex.lock();
            cmd_buffer.pushComputeUniformData(1, std.mem.asBytes(&physarium.simulation_parameters));
            physarium.params_mutex.unlock();
            compute_pass.dispatch(@min(points_count, 65535) / 64 + 1, @max(points_count / 65535 + 1, 1), 1);
            compute_pass.end();
        }
        {
            const pass_zone = tracy.beginZone(@src(), .{ .name = "Agent render compute" });
            defer pass_zone.end();
            const compute_pass = cmd_buffer.beginComputePass(&[_]sdl3.gpu.StorageTextureReadWriteBinding{
                sdl3.gpu.StorageTextureReadWriteBinding{ .texture = density_texture, .mip_level = 0, .layer = 0, .cycle = false }, //
            }, &[1]sdl3.gpu.StorageBufferReadWriteBinding{ //
                sdl3.gpu.StorageBufferReadWriteBinding{ .buffer = points_buffer, .cycle = false }, //
            });
            compute_pass.bindPipeline(agent_render_pipeline);
            cmd_buffer.pushComputeUniformData(0, std.mem.asBytes(&(struct { agent_count: u32 }{ .agent_count = points_count })));
            compute_pass.dispatch(@min(points_count, 65535) / 64 + 1, @max(points_count / 65535 + 1, 1), 1);
            compute_pass.end();
        }
        {
            const pass_zone = tracy.beginZone(@src(), .{ .name = "Pheromone pass" });
            defer pass_zone.end();
            const pheromone_pass = cmd_buffer.beginComputePass(&[_]sdl3.gpu.StorageTextureReadWriteBinding{
                .{
                    .texture = pheromone_map,
                    .mip_level = 0,
                    .layer = 0,
                    .cycle = false,
                }, //
                .{
                    .texture = density_texture,
                    .mip_level = 0,
                    .layer = 0,
                    .cycle = false,
                },
                .{
                    .texture = display_texture,
                    .mip_level = 0,
                    .layer = 0,
                    .cycle = false,
                },
            }, &[_]sdl3.gpu.StorageBufferReadWriteBinding{});
            pheromone_pass.bindPipeline(pheromone_pipeline);
            cmd_buffer.pushComputeUniformData(0, std.mem.asBytes(&(struct { dt: f32 }{ .dt = dt })));
            physarium.params_mutex.lock();
            cmd_buffer.pushComputeUniformData(1, std.mem.asBytes(&physarium.simulation_parameters));
            physarium.params_mutex.unlock();
            pheromone_pass.dispatch(80 / 2, 80 / 2, 1);
            pheromone_pass.end();
        }

        const swapchain_wait_zone = tracy.beginZone(@src(), .{ .name = "Swapchain wait delay" });
        const swapchain_texture = try cmd_buffer.waitAndAcquireSwapchainTexture(window);
        swapchain_wait_zone.end();

        if (swapchain_texture.texture) |texture| {
            {
                const pass_zone = tracy.beginZone(@src(), .{ .name = "Swapchain blit" });
                defer pass_zone.end();
                cmd_buffer.blitTexture(.{
                    .load_op = .do_not_care, //
                    .destination = .{
                        .texture = texture, //
                        .region = .{ .w = 800, .h = 800, .x = 0, .y = 0 },
                        .mip_level = 0,
                        .layer_or_depth_plane = 0,
                    },
                    .source = .{
                        .texture = display_texture, //
                        .region = .{ .w = 800, .h = 800, .x = 0, .y = 0 },
                        .mip_level = 0,
                        .layer_or_depth_plane = 0,
                    },
                    .clear_color = .{ .a = 1 },
                    .cycle = false,
                    .filter = .nearest,
                    .flip_mode = .{},
                });
            }
        }

        try cmd_buffer.submit();

        // Event logic.
        if (sdl3.events.poll()) |event|
            switch (event) {
                .quit => break,
                .terminating => break,
                else => {},
            };
    }
    try physarium.end_cli();
}

pub fn create_points(allocator: std.mem.Allocator, gpu: sdl3.gpu.Device, seed: u64, count: u32, comptime points_type: type, comptime generate_data: fn (random: std.Random, index: u32) anyerror!points_type) !sdl3.gpu.Buffer {
    const points_zone = tracy.beginZone(@src(), .{ .name = "Agent creation" });
    defer points_zone.end();
    var random = std.Random.Sfc64.init(seed);
    const random_interface = random.random();

    var points_data = try allocator.alloc(points_type, count);
    defer allocator.free(points_data);
    for (0..count) |i| {
        points_data[i] = try generate_data(random_interface, @intCast(i));
    }

    const vertex_buffer = try gpu.createBuffer(.{
        .usage = .{ .compute_storage_write = true, .compute_storage_read = true, .vertex = true },
        .size = count * @sizeOf(points_type),
    });
    errdefer gpu.releaseBuffer(vertex_buffer);

    const transfer_buffer = try gpu.createTransferBuffer(.{
        .usage = .upload,
        .size = count * @sizeOf(points_type),
    });
    defer gpu.releaseTransferBuffer(transfer_buffer);
    const transfer_buffer_mapped = @as(
        [*]u8,
        @alignCast(@ptrCast(try gpu.mapTransferBuffer(transfer_buffer, false))),
    );
    @memcpy(transfer_buffer_mapped, std.mem.sliceAsBytes(points_data));
    gpu.unmapTransferBuffer(transfer_buffer);

    const upload_cmd_buf = try gpu.acquireCommandBuffer();
    const copy_pass = upload_cmd_buf.beginCopyPass();
    copy_pass.uploadToBuffer(.{
        .transfer_buffer = transfer_buffer,
        .offset = 0,
    }, .{
        .buffer = vertex_buffer,
        .offset = 0,
        .size = count * @sizeOf(points_type),
    }, false);
    copy_pass.end();
    try upload_cmd_buf.submit();

    return vertex_buffer;
}
