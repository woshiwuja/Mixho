const vk = @import("vulkan");
const sdl = @import("sdl");
const mx = @import("../root.zig");
const std = @import("std");
pub const Core = struct {
    info: vk.VkApplicationInfo = undefined,
    window: mx.Window,
    instance: vk.VkInstance = null,
    device: mx.Device = .{},
    allocator: std.mem.Allocator,
    io: std.Io,
    presentation: mx.Presentation = .{},
    pipelines: []mx.Pipeline = &.{},
    frame_data: [mx.frame_overlap]mx.FrameData = @splat(.{}),
    current_frame: u32 = 0,
    queue: mx.Queue = .{},
    running: bool = false,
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
        for (self.pipelines) |*pipeline| {
            try pipeline.init(self.allocator, self.io, self.device, self.presentation.surface.format.format);
        }
    }

    pub fn deinit(self: *Core) void {
        self.device.wait_idle();
        for (&self.frame_data) |*frame| frame.deinit(self.device);
        for (self.pipelines) |*pipeline| pipeline.deinit(self.device);
        self.presentation.deinit(self.instance, self.device, self.allocator);
        self.device.deinit();
        vk.vkDestroyInstance(self.instance, null);
        self.window.deinit();
        self.running = false;
    }

    pub fn poll(self: *Core) void {
        var current_event: sdl.SDL_Event = undefined;
        while (sdl.SDL_PollEvent(&current_event)) {
            if (current_event.type == sdl.SDL_EVENT_QUIT) {
                self.running = false;
            }
        }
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
        //auto [result, imageIndex] = swapChain.acquireNextImage(UINT64_MAX, *presentCompleteSemaphore, nullptr);
        var image_idx: u32 = 0;
        res = vk.vkAcquireNextImageKHR(self.device.logical_device, self.presentation.swapchain.handle, std.math.maxInt(u64), frame.present_complete_semaphore, null, &image_idx);
        switch (res) {
            vk.VK_SUCCESS, vk.VK_SUBOPTIMAL_KHR => {},
            vk.VK_ERROR_OUT_OF_DATE_KHR => try self.presentation.recreate(self.window, self.device, self.allocator),
            else => return error.CannotAcquireNextImage,
        }

        res = vk.vkResetFences(self.device.logical_device, 1, &frame.draw_fence);
        if (res != vk.VK_SUCCESS) {
            return error.CannotResetFence;
        }
        try frame.begin(image_idx, self.presentation.swapchain);
        frame.bind(self.pipelines[0]);
        frame.draw();
        try frame.end(image_idx, self.presentation.swapchain);
        try self.queue.submit(frame.command_buffer, frame.present_complete_semaphore, self.presentation.swapchain.render_finished_semaphores[image_idx], frame.draw_fence);
        try self.queue.present(self.presentation, image_idx, self.presentation.swapchain.render_finished_semaphores[image_idx]);
        self.current_frame = (self.current_frame + 1) % mx.frame_overlap;
    }
};
