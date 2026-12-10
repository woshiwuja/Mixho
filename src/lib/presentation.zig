const vk = @import("vulkan");
const sdl = @import("sdl");
const std = @import("std");
const Window = @import("../lib/window.zig").Window;
const Device = @import("../lib/device.zig").Device;
pub const Surface = struct {
    surface: vk.VkSurfaceKHR = null,
    capabilities: vk.VkSurfaceCapabilitiesKHR = undefined,
    present_mode: vk.VkPresentModeKHR = vk.VK_PRESENT_MODE_FIFO_KHR,
    format: vk.VkSurfaceFormatKHR = undefined,
    fn init(self: *Surface, instance: vk.VkInstance, device: Device, window: Window, allocator: std.mem.Allocator) !void {
        if (!sdl.SDL_Vulkan_CreateSurface(window.sdl_window, instance, null, &self.surface)) {
            return error.SurfaceCreationFailed;
        }
        var res: vk.VkResult = vk.VK_SUCCESS;
        res = vk.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(device.physical_device, self.surface, &self.capabilities);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceCapabilities;
        }

        var count: u32 = 0;
        res = vk.vkGetPhysicalDeviceSurfaceFormatsKHR(device.physical_device, self.surface, &count, null);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceFormats;
        }
        const formats = try allocator.alloc(vk.VkSurfaceFormatKHR, count);
        defer allocator.free(formats);

        res = vk.vkGetPhysicalDeviceSurfaceFormatsKHR(device.physical_device, self.surface, &count, formats.ptr);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceFormats;
        }
        self.format = formats[0];

        res = vk.vkGetPhysicalDeviceSurfacePresentModesKHR(device.physical_device, self.surface, &count, null);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfacePresentModes;
        }
        const modes = try allocator.alloc(vk.VkPresentModeKHR, count);
        defer allocator.free(modes);
        res = vk.vkGetPhysicalDeviceSurfacePresentModesKHR(device.physical_device, self.surface, &count, modes.ptr);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfacePresentModes;
        }
        for (modes) |m| {
            if (m == vk.VK_PRESENT_MODE_MAILBOX_KHR) {
                self.present_mode = m;
            }
        }
    }
    pub fn deinit(self: *Surface, instance: vk.VkInstance) void {
        sdl.SDL_Vulkan_DestroySurface(instance, self.surface, null);
    }
};

pub const Swapchain = struct {
    extents: vk.VkExtent2D = undefined,
    min_image_count: u32 = 0,
    images: []vk.VkImage = &.{},
    vk_swapchain: vk.VkSwapchainKHR = null,
    image_views: []vk.VkImageView = &.{},
    fn init(
        self: *Swapchain,
        device: Device,
        surface_capabilities: vk.VkSurfaceCapabilitiesKHR,
        window: Window,
        surface: Surface,
        allocator: std.mem.Allocator,
    ) !void {
        var w: c_int = 0;
        var h: c_int = 0;

        if (surface_capabilities.currentExtent.width != std.math.maxInt(u32)) {
            self.extents = surface_capabilities.currentExtent;
        } else {
            _ = sdl.SDL_GetWindowSizeInPixels(window.sdl_window, &w, &h);
            self.extents = .{ .width = @intCast(w), .height = @intCast(h) };
        }

        const min_image_count = @max(3, surface_capabilities.minImageCount);
        if ((0 < surface_capabilities.maxImageCount) and (surface_capabilities.maxImageCount < min_image_count)) {
            self.min_image_count = surface_capabilities.maxImageCount;
        } else {
            self.min_image_count = min_image_count;
        }

        const creation_info: vk.VkSwapchainCreateInfoKHR = .{
            .sType = vk.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
            .surface = surface.surface,
            .minImageCount = self.min_image_count,
            .imageFormat = surface.format.format,
            .imageColorSpace = surface.format.colorSpace,
            .imageExtent = self.extents,
            .imageArrayLayers = 1,
            .imageUsage = vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
            .imageSharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .preTransform = surface.capabilities.currentTransform,
            .compositeAlpha = vk.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,
            .presentMode = surface.present_mode,
            .clipped = 1,
        };

        var res = vk.vkCreateSwapchainKHR(device.logical_device, &creation_info, null, &self.vk_swapchain);
        if (res != vk.VK_SUCCESS) {
            return error.FailedToCreateSwapchain;
        }

        var count: u32 = 0;
        res = vk.vkGetSwapchainImagesKHR(device.logical_device, self.vk_swapchain, &count, null);
        if (res != vk.VK_SUCCESS) {
            return error.FailedToGetSwapchainImages;
        }
        self.images = try allocator.alloc(vk.VkImage, count);
        errdefer {
            allocator.free(self.images);
            self.images = &.{};
        }
        res = vk.vkGetSwapchainImagesKHR(device.logical_device, self.vk_swapchain, &count, self.images.ptr);
        if (res != vk.VK_SUCCESS) {
            return error.FailedToGetImages;
        }

        std.debug.assert(self.image_views.len == 0);
        var image_view_creation_info: vk.VkImageViewCreateInfo = .{
            .viewType = vk.VK_IMAGE_VIEW_TYPE_2D,
            .format = surface.format.format,
            .subresourceRange = .{
                .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT,
                .levelCount = 1,
                .layerCount = 1,
            },
            .components = .{
                .a = vk.VK_COMPONENT_SWIZZLE_IDENTITY,
                .b = vk.VK_COMPONENT_SWIZZLE_IDENTITY,
                .g = vk.VK_COMPONENT_SWIZZLE_IDENTITY,
                .r = vk.VK_COMPONENT_SWIZZLE_IDENTITY,
            },
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
        };
        self.image_views = try allocator.alloc(vk.VkImageView, self.images.len);
        var created: usize = 0;
        errdefer {
            for (self.image_views[0..created]) |v| vk.vkDestroyImageView(device.logical_device, v, null);
            allocator.free(self.image_views);
            self.image_views = &.{};
        }
        for (self.images, self.image_views) |image, *view| {
            image_view_creation_info.image = image;
            if (vk.vkCreateImageView(device.logical_device, &image_view_creation_info, null, view) != vk.VK_SUCCESS) {
                return error.FailedToCreateImageView;
            }
            created += 1;
        }
    }
    pub fn deinit(self: *Swapchain, device: Device, allocator: std.mem.Allocator) void {
        for (self.image_views) |v| vk.vkDestroyImageView(device.logical_device, v, null);
        allocator.free(self.image_views);
        allocator.free(self.images);
        vk.vkDestroySwapchainKHR(device.logical_device, self.vk_swapchain, null);
    }
};

pub const Presentation = struct {
    surface: Surface = undefined,
    swapchain: Swapchain = .{},
    pub fn init(self: *Presentation, instance: vk.VkInstance, window: Window, device: Device, allocator: std.mem.Allocator) !void {
        try self.surface.init(instance, device, window, allocator);
        try self.swapchain.init(device, self.surface.capabilities, window, self.surface, allocator);
    }
    pub fn deinit(self: *Presentation, instance: vk.VkInstance, device: Device, allocator: std.mem.Allocator) void {
        self.swapchain.deinit(device, allocator);
        self.surface.deinit(instance);
    }
};
