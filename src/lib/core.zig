const vk = @import("vulkan");
const sdl = @import("sdl");
const mx = @import("../root.zig");
const std = @import("std");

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
    renderables: std.ArrayList(mx.render.Renderable) = .empty,
    imgui: mx.imgui.Imgui = .{},
    sampler: mx.texture.Sampler = .{},
    camera: mx.camera.Camera = .{},
    event: mx.event.Event = .{},
    delta_time: f32 = 0.0,
    last_ticks: u64 = 0,
    // Wayland non segnala mai OUT_OF_DATE: il resize va preso dagli eventi SDL.
    resized: bool = false,
    world: mx.ecs.World = undefined,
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
        try self.device.init(self.allocator, self.instance);
        std.debug.print("{any}", .{self.device.logical_device});
        try self.presentation.init(self.instance, self.window, self.device, self.allocator);
        try self.queue.init(self.device, self.presentation);
        for (&self.frame_data) |*frame| {
            try frame.init(self.device, self.queue.family);
        }
        var it = self.shaders.valueIterator();
        while (it.next()) |shader| try shader.init(self.allocator, self.io, self.device);
        try self.sampler.init(self.device);
        try self.imgui.init(self.instance, self.window, self.device, self.queue, self.presentation.swapchain, self.presentation.surface.format.format);
        self.world.init(self.allocator);
    }

    pub fn deinit(self: *Core) void {
        self.device.wait_idle();
        self.imgui.deinit();
        self.sampler.deinit(self.device);
        for (&self.frame_data) |*frame| frame.deinit(self.device);
        var it = self.shaders.valueIterator();
        while (it.next()) |shader| shader.deinit(self.device);
        self.shaders.deinit(self.allocator);
        self.renderables.deinit(self.allocator);
        self.presentation.deinit(self.instance, self.device, self.allocator);
        self.device.deinit();
        vk.vkDestroyInstance(self.instance, null);
        self.window.deinit();
        self.world.deinit();
        self.running = false;
    }

    pub fn poll(self: *Core) void {
        const now = sdl.SDL_GetTicksNS();
        if (self.last_ticks != 0) self.delta_time = @as(f32, @floatFromInt(now - self.last_ticks)) / 1e9;
        self.last_ticks = now;
        while (self.event.poll()) {
            _ = self.imgui.processEvent(&self.event.handle);
            self.camera.control(self.event);
            if (self.event.handle.type == sdl.SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED) self.resized = true;
            if (self.event.quit()) {
                self.running = false;
            }
        }
        self.camera.move(self.delta_time);
        self.imgui.newFrame();
    }

    pub fn update(self: *Core) !void {
        try self.draw();
    }
    pub fn draw(self: *Core) !void {
        const frame = &self.frame_data[self.current_frame];
        var res = vk.vkWaitForFences(self.device.logical_device, 1, &frame.draw_fence, vk.VK_TRUE, std.math.maxInt(u64));
        if (res != vk.VK_SUCCESS) {
            return error.CannotWaitForFence;
        }
        if (self.resized) {
            var w: c_int = 0;
            var h: c_int = 0;
            _ = sdl.SDL_GetWindowSizeInPixels(self.window.handle, &w, &h);
            if (w == 0 or h == 0) return; // minimizzata: extent 0 non valido
            try self.presentation.recreate(self.window, self.device, self.allocator);
            self.resized = false;
        }
        var image_idx: u32 = 0;
        res = vk.vkAcquireNextImageKHR(self.device.logical_device, self.presentation.swapchain.handle, std.math.maxInt(u64), frame.present_complete_semaphore, null, &image_idx);
        switch (res) {
            vk.VK_SUCCESS, vk.VK_SUBOPTIMAL_KHR => {},
            vk.VK_ERROR_OUT_OF_DATE_KHR => {
                // image_idx non valido e semaforo non segnalato: salta il frame.
                self.resized = true;
                return;
            },
            else => return error.CannotAcquireNextImage,
        }

        res = vk.vkResetFences(self.device.logical_device, 1, &frame.draw_fence);
        if (res != vk.VK_SUCCESS) {
            return error.CannotResetFence;
        }
        try frame.begin(image_idx, self.presentation.swapchain, self.device);
        for (self.renderables.items) |renderable| {
            const mesh = renderable.model.mesh orelse continue;
            for (renderable.shaders) |name| {
                frame.bind(self.shaders.get(name) orelse return error.ShaderNotFound, self.device);
            }
            if (renderable.push_constants.len > 0) {
                frame.pushConstants(self.shaders.get(renderable.shaders[0]).?, renderable.push_constants);
            }
            if (renderable.model.textures.len > 0) {
                frame.bindTextures(self.shaders.get(renderable.shaders[0]).?, renderable.model.textures, self.sampler);
            }
            frame.setCullMode(renderable.cull_mode);
            if (mesh.vertex_buffer) |vertices| frame.bindVertices(vertices, self.device);
            if (mesh.index_buffer) |indices| {
                frame.bindIndices(indices);
                frame.drawIndexed(mesh.index_count);
            } else {
                frame.draw(mesh.vertex_count);
            }
        }
        self.imgui.render(frame);
        try frame.end(image_idx, self.presentation.swapchain);
        try self.queue.submit(frame.command_buffer.handle, frame.present_complete_semaphore, self.presentation.swapchain.render_finished_semaphores[image_idx], frame.draw_fence);
        self.queue.present(self.presentation, image_idx, self.presentation.swapchain.render_finished_semaphores[image_idx]) catch |err| switch (err) {
            error.SwapchainOutOfDate => self.resized = true,
            else => return err,
        };
        self.current_frame = (self.current_frame + 1) % mx.command.frame_overlap;
    }
};
