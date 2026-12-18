const vk = @import("vulkan");
const sdl = @import("sdl");
const mx = @import("../root.zig");
const std = @import("std");
const ig = @import("imgui");

pub const Core = struct {
    info: vk.VkApplicationInfo = undefined,
    window: mx.window.Window,
    instance: vk.VkInstance = null,
    device: mx.device.Device = .{},
    allocator: std.mem.Allocator,
    io: std.Io,
    presentation: mx.presentation.Presentation = .{},
    frame_data: [mx.command.frame_overlap]mx.command.FrameData = @splat(.{}),
    current_frame: u32 = 0,
    queue: mx.queue.Queue = .{},
    running: bool = false,
    shaders: std.StringHashMapUnmanaged(mx.shader.Shader) = .empty,
    imgui: mx.imgui.Imgui = .{},
    sampler: mx.texture.Sampler = .{},
    event: mx.event.Event = .{},
    delta_time: f32 = 0.0,
    last_ticks: u64 = 0,
    frame_times: [120]f32 = @splat(0),
    frame_index: usize = 0,
    resized: bool = false,
    world: mx.ecs.World = undefined,
    physics: mx.physics.Physics = .{},
    gpu: ?u32 = null,
    pub fn init(self: *Core) !void {
        try self.window.init();
        self.info = .{
            .sType = vk.VK_STRUCTURE_TYPE_APPLICATION_INFO,
            .apiVersion = vk.VK_API_VERSION_1_4,
            .pEngineName = "Mixho",
            .engineVersion = vk.VK_MAKE_VERSION(1, 0, 0),
            .applicationVersion = vk.VK_MAKE_VERSION(1, 0, 0),
        };

        var ext_count: u32 = 0;
        const exts = sdl.SDL_Vulkan_GetInstanceExtensions(&ext_count) orelse return error.SdlVulkanExtensions;
        const creation_info: vk.VkInstanceCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
            .pApplicationInfo = &self.info,
            .enabledExtensionCount = ext_count,
            .ppEnabledExtensionNames = exts,
            .enabledLayerCount = 0,
            .ppEnabledLayerNames = null,
        };

        if (vk.vkCreateInstance(&creation_info, null, &self.instance) != vk.VK_SUCCESS) {
            return error.VulkanInstanceCreationFailed;
        }
        self.running = true;
        try self.device.init(self.allocator, self.instance, self.gpu);
        std.debug.print("{any}", .{self.device.logical_device});
        try self.presentation.init(self.instance, self.window, self.device, self.allocator);
        try self.queue.init(self.device, self.presentation);
        for (&self.frame_data) |*frame| {
            try frame.init(self.device, self.queue.family);
        }
        try self.initShaders();
        try self.sampler.init(self.device);
        try self.imgui.init(self.instance, self.window, self.device, self.queue, self.presentation.swapchain, self.presentation.surface.format.format);
        self.world.init(self.allocator);
        self.world.ctx = self;
        try self.physics.init(&self.world);
        _ = try self.world.addSystem(.preupdate, mx.model.loadSystem, mx.model.LoadQuery);
        _ = try self.world.addSystem(.update, mx.camera.moveSystem, mx.camera.query);
        _ = try self.world.addSystem(.render, mx.render.system, mx.render.RenderQuery);
        _ = try self.world.addSystem(.postprocess, mx.render.postProcessSystem, mx.render.PostProcessQuery);
    }

    pub fn statsPanel(self: *Core) void {
        var total: f32 = 0;
        var worst: f32 = 0;
        for (self.frame_times) |t| {
            total += t;
            worst = @max(worst, t);
        }
        const average = total / @as(f32, @floatFromInt(self.frame_times.len));
        const props = self.device.properties;
        const driver = self.device.driver;
        const target = self.presentation.render_target.extent;
        const window = self.presentation.swapchain.extents;
        _ = ig.igBegin("Stats", null, ig.ImGuiWindowFlags_AlwaysAutoResize);
        ig.igText("%s", &props.deviceName);
        ig.igText("%s %s", &driver.driverName, &driver.driverInfo);
        ig.igText("Vulkan %u.%u.%u", vk.VK_API_VERSION_MAJOR(props.apiVersion), vk.VK_API_VERSION_MINOR(props.apiVersion), vk.VK_API_VERSION_PATCH(props.apiVersion));
        ig.igSeparator();
        ig.igText("fps: %.1f", if (average > 0) 1000.0 / average else 0.0);
        ig.igText("frame: %.3f ms (media %.3f, peggiore %.3f)", self.delta_time * 1000, average, worst);
        ig.igPlotLines_FloatPtr("##frame", &self.frame_times, self.frame_times.len, @intCast(self.frame_index), "ms", 0, @max(worst, 1), .{ .x = 0, .y = 60 }, @sizeOf(f32));
        ig.igSeparator();
        ig.igText("render target: %u x %u", target.width, target.height);
        ig.igText("finestra: %u x %u", window.width, window.height);
        ig.igEnd();
    }

    fn initShaders(self: *Core) !void {
        var it = self.shaders.valueIterator();
        while (it.next()) |shader| {
            if (shader.handle != null) {
                continue;
            }
            if (shader.group.len == 0) {
                try shader.init(self.allocator, self.io, self.device);
                continue;
            }
            var group: std.ArrayList(*mx.shader.Shader) = .empty;
            defer group.deinit(self.allocator);
            var members = self.shaders.valueIterator();
            while (members.next()) |member| {
                if (std.mem.eql(u8, member.group, shader.group)) {
                    try group.append(self.allocator, member);
                }
            }
            try mx.shader.Shader.initGroup(group.items, self.allocator, self.io, self.device);
        }
    }

    pub fn deinit(self: *Core) void {
        self.device.wait_idle();
        self.imgui.deinit();
        var models = self.world.iter(mx.ecs.Q.with(mx.model.Model).desc());
        while (models.next()) |e| {
            self.world.get(mx.model.Model, e).?.deinit(self.device);
        }
        self.sampler.deinit(self.device);
        for (&self.frame_data) |*frame| {
            frame.deinit(self.device);
        }
        var it = self.shaders.valueIterator();
        while (it.next()) |shader| {
            shader.deinit(self.device);
        }
        self.shaders.deinit(self.allocator);
        self.presentation.deinit(self.instance, self.device, self.allocator);
        self.device.deinit();
        vk.vkDestroyInstance(self.instance, null);
        self.window.deinit();
        self.world.deinit();
        self.physics.deinit();
        self.running = false;
    }

    pub fn poll(self: *Core) void {
        const now = sdl.SDL_GetTicksNS();
        if (self.last_ticks != 0) {
            self.delta_time = @as(f32, @floatFromInt(now - self.last_ticks)) / 1e9;
            self.frame_times[self.frame_index] = self.delta_time * 1000;
            self.frame_index = (self.frame_index + 1) % self.frame_times.len;
        }
        self.last_ticks = now;
        while (self.event.poll()) {
            _ = self.imgui.processEvent(&self.event.handle);
            var cameras = self.world.iter(mx.camera.query.desc());
            while (cameras.next()) |e| {
                self.world.get(mx.camera.Camera, e).?.control(self.event);
            }
            if (self.event.handle.type == sdl.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED) {
                self.resized = true;
            }
            if (self.event.quit()) {
                self.running = false;
            }
        }
        self.imgui.newFrame();
    }

    pub fn update(self: *Core) !void {
        // Prima della UI: la Viewport del frame registra i descriptor dei target nuovi, non di quelli distrutti.
        if (self.presentation.render_target.dirty) {
            try self.presentation.recreateTargets(self.device);
        }
        try self.world.progress();
        try self.world.runPhase(.ui);
        try self.draw();
    }

    pub fn draw(self: *Core) !void {
        const frame = &self.frame_data[self.current_frame];
        try self.wait_fence(frame.draw_fence, 1, std.math.maxInt(u64));
        if (self.resized) {
            self.handle_resize() catch |err| switch (err) {
                error.WindowMinimized => return,
                else => return err,
            };
        }
        var image_idx: u32 = 0;
        self.acquire_images(&image_idx, frame) catch |err| switch (err) {
            error.ImageOutOfDate => return,
            else => return err,
        };
        try self.reset_fence(&frame.draw_fence, 1);
        const gbuffer = self.presentation.gbuffers[self.current_frame];
        const target = self.presentation.render_target.frame(self.current_frame);
        try frame.begin(gbuffer, self.device);
        try self.world.runPhase(.render);
        frame.composite(gbuffer, target);
        try self.world.runPhase(.postprocess);
        frame.beginUi(target, image_idx, self.presentation.swapchain);
        self.imgui.render(frame);
        try frame.end(image_idx, self.presentation.swapchain);
        try self.queue.submit(frame.command_buffer.handle, frame.present_complete_semaphore, self.presentation.swapchain.render_finished_semaphores[image_idx], frame.draw_fence);
        self.queue.present(self.presentation, image_idx, self.presentation.swapchain.render_finished_semaphores[image_idx]) catch |err| switch (err) {
            error.SwapchainOutOfDate => self.resized = true,
            else => return err,
        };
        self.current_frame = (self.current_frame + 1) % mx.command.frame_overlap;
    }

    fn handle_resize(self: *Core) !void {
        var w: c_int = 0;
        var h: c_int = 0;
        _ = sdl.SDL_GetWindowSizeInPixels(self.window.handle, &w, &h);
        if (w == 0 or h == 0) {
            return error.WindowMinimized;
        }
        try self.presentation.recreate(self.window, self.device, self.allocator);
        self.resized = false;
    }

    fn acquire_images(self: *Core, image_idx: *u32, frame: *mx.command.FrameData) !void {
        const res = vk.vkAcquireNextImageKHR(self.device.logical_device, self.presentation.swapchain.handle, std.math.maxInt(u64), frame.present_complete_semaphore, null, image_idx);
        switch (res) {
            vk.VK_SUCCESS, vk.VK_SUBOPTIMAL_KHR => {},
            vk.VK_ERROR_OUT_OF_DATE_KHR => {
                self.resized = true;
                return error.ImageOutOfDate;
            },
            else => return error.CannotAcquireNextImage,
        }
    }

    fn wait_fence(self: *Core, fence: vk.VkFence, count: u32, timeout: u64) !void {
        const res = vk.vkWaitForFences(self.device.logical_device, count, &fence, vk.VK_TRUE, timeout);
        if (res != vk.VK_SUCCESS) {
            return error.CannotWaitForFence;
        }
    }

    fn reset_fence(self: *Core, fence: *vk.VkFence, count: u32) !void {
        const res = vk.vkResetFences(self.device.logical_device, count, fence);
        if (res != vk.VK_SUCCESS) {
            return error.CannotResetFence;
        }
    }
};
