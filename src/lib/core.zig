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
    sync: mx.Sync = undefined,
    presentation: mx.Presentation = .{},
    pipelines: []mx.Pipeline = &.{},
    frame_data: [mx.frame_overlap]mx.FrameData = @splat(.{}),
    queue: mx.Queue = undefined,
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
    }

    pub fn deinit(self: *Core) void {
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

    pub fn update(self: *Core) void {
        _ = self;
    }
};
