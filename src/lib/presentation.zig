const vk = @import("vulkan");
const sdl = @import("sdl");
const std = @import("std");
const ig = @import("imgui");
const Window = @import("./window.zig").Window;
const Device = @import("./device.zig").Device;
const frame_overlap = @import("./command.zig").frame_overlap;

pub const Surface = struct {
    handle: vk.VkSurfaceKHR = null,
    capabilities: vk.VkSurfaceCapabilitiesKHR = undefined,
    present_mode: vk.VkPresentModeKHR = vk.VK_PRESENT_MODE_FIFO_KHR,
    format: vk.VkSurfaceFormatKHR = undefined,
    fn init(self: *Surface, instance: vk.VkInstance, device: Device, window: Window, allocator: std.mem.Allocator) !void {
        if (!sdl.SDL_Vulkan_CreateSurface(window.handle, instance, null, &self.handle)) {
            return error.SurfaceCreationFailed;
        }
        var res: vk.VkResult = vk.VK_SUCCESS;
        res = vk.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(device.physical_device, self.handle, &self.capabilities);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceCapabilities;
        }

        var count: u32 = 0;
        res = vk.vkGetPhysicalDeviceSurfaceFormatsKHR(device.physical_device, self.handle, &count, null);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceFormats;
        }
        const formats = try allocator.alloc(vk.VkSurfaceFormatKHR, count);
        defer allocator.free(formats);

        res = vk.vkGetPhysicalDeviceSurfaceFormatsKHR(device.physical_device, self.handle, &count, formats.ptr);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceFormats;
        }
        self.format = formats[0];

        res = vk.vkGetPhysicalDeviceSurfacePresentModesKHR(device.physical_device, self.handle, &count, null);
        if (res != vk.VK_SUCCESS) {
            return error.CannotGetSurfacePresentModes;
        }
        const modes = try allocator.alloc(vk.VkPresentModeKHR, count);
        defer allocator.free(modes);
        res = vk.vkGetPhysicalDeviceSurfacePresentModesKHR(device.physical_device, self.handle, &count, modes.ptr);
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
        sdl.SDL_Vulkan_DestroySurface(instance, self.handle, null);
    }
};

pub const Swapchain = struct {
    extents: vk.VkExtent2D = undefined,
    min_image_count: u32 = 0,
    images: []vk.VkImage = &.{},
    handle: vk.VkSwapchainKHR = null,
    image_views: []vk.VkImageView = &.{},
    render_finished_semaphores: []vk.VkSemaphore = &.{},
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
            _ = sdl.SDL_GetWindowSizeInPixels(window.handle, &w, &h);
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
            .surface = surface.handle,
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

        var res = vk.vkCreateSwapchainKHR(device.logical_device, &creation_info, null, &self.handle);
        if (res != vk.VK_SUCCESS) {
            return error.FailedToCreateSwapchain;
        }

        var count: u32 = 0;
        res = vk.vkGetSwapchainImagesKHR(device.logical_device, self.handle, &count, null);
        if (res != vk.VK_SUCCESS) {
            return error.FailedToGetSwapchainImages;
        }
        self.images = try allocator.alloc(vk.VkImage, count);
        errdefer {
            allocator.free(self.images);
            self.images = &.{};
        }
        res = vk.vkGetSwapchainImagesKHR(device.logical_device, self.handle, &count, self.images.ptr);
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

        const semaphore_info: vk.VkSemaphoreCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO,
        };
        self.render_finished_semaphores = try allocator.alloc(vk.VkSemaphore, self.images.len);
        var created_semaphores: usize = 0;
        errdefer {
            for (self.render_finished_semaphores[0..created_semaphores]) |s| vk.vkDestroySemaphore(device.logical_device, s, null);
            allocator.free(self.render_finished_semaphores);
            self.render_finished_semaphores = &.{};
        }
        for (self.render_finished_semaphores) |*s| {
            if (vk.vkCreateSemaphore(device.logical_device, &semaphore_info, null, s) != vk.VK_SUCCESS) {
                return error.FailedToCreateSemaphore;
            }
            created_semaphores += 1;
        }
    }
    pub fn deinit(self: *Swapchain, device: Device, allocator: std.mem.Allocator) void {
        for (self.render_finished_semaphores) |s| vk.vkDestroySemaphore(device.logical_device, s, null);
        allocator.free(self.render_finished_semaphores);
        for (self.image_views) |v| vk.vkDestroyImageView(device.logical_device, v, null);
        allocator.free(self.image_views);
        allocator.free(self.images);
        vk.vkDestroySwapchainKHR(device.logical_device, self.handle, null);
    }
};

pub const Image = struct {
    handle: vk.VkImage = null,
    memory: vk.VkDeviceMemory = null,
    view: vk.VkImageView = null,
    fn init(self: *Image, device: Device, format: vk.VkFormat, usage: vk.VkImageUsageFlags, aspect: vk.VkImageAspectFlags, extent: vk.VkExtent2D) !void {
        const image_info: vk.VkImageCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = vk.VK_IMAGE_TYPE_2D,
            .format = format,
            .extent = .{ .width = extent.width, .height = extent.height, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = vk.VK_SAMPLE_COUNT_1_BIT,
            .tiling = vk.VK_IMAGE_TILING_OPTIMAL,
            .usage = usage,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED,
        };
        if (vk.vkCreateImage(device.logical_device, &image_info, null, &self.handle) != vk.VK_SUCCESS) {
            return error.FailedToCreateImage;
        }
        errdefer vk.vkDestroyImage(device.logical_device, self.handle, null);

        var requirements: vk.VkMemoryRequirements = undefined;
        vk.vkGetImageMemoryRequirements(device.logical_device, self.handle, &requirements);
        const alloc_info: vk.VkMemoryAllocateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = requirements.size,
            .memoryTypeIndex = try device.find_memory_type(requirements.memoryTypeBits, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT),
        };
        if (vk.vkAllocateMemory(device.logical_device, &alloc_info, null, &self.memory) != vk.VK_SUCCESS) {
            return error.FailedToAllocateImageMemory;
        }
        errdefer vk.vkFreeMemory(device.logical_device, self.memory, null);
        if (vk.vkBindImageMemory(device.logical_device, self.handle, self.memory, 0) != vk.VK_SUCCESS) {
            return error.FailedToBindImageMemory;
        }

        const view_info: vk.VkImageViewCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = self.handle,
            .viewType = vk.VK_IMAGE_VIEW_TYPE_2D,
            .format = format,
            .subresourceRange = .{
                .aspectMask = aspect,
                .levelCount = 1,
                .layerCount = 1,
            },
        };
        if (vk.vkCreateImageView(device.logical_device, &view_info, null, &self.view) != vk.VK_SUCCESS) {
            return error.FailedToCreateImageView;
        }
    }
    fn deinit(self: *Image, device: Device) void {
        vk.vkDestroyImageView(device.logical_device, self.view, null);
        vk.vkDestroyImage(device.logical_device, self.handle, null);
        vk.vkFreeMemory(device.logical_device, self.memory, null);
        self.* = .{};
    }
};

pub const RenderTarget = struct {
    extent: vk.VkExtent2D = .{ .width = 0, .height = 0 },
    color_format: vk.VkFormat = vk.VK_FORMAT_R16G16B16A16_SFLOAT,
    colors: [frame_overlap]Image = @splat(.{}),
    // Descriptor ImGui dei colors, registrati in viewport(): ImGui parte dopo la Presentation.
    textures: [frame_overlap]vk.VkDescriptorSet = @splat(null),
    dirty: bool = false,
    // true: l'extent segue la finestra Viewport; false: resta quello scelto nel pannello, scalato nella Viewport.
    fit: bool = true,
    pub const Frame = struct {
        extent: vk.VkExtent2D,
        color: Image,
    };
    pub fn init(self: *RenderTarget, device: Device) !void {
        var created: usize = 0;
        errdefer {
            for (self.colors[0..created]) |*color| {
                color.deinit(device);
            }
        }
        for (&self.colors) |*color| {
            try color.init(device, self.color_format, vk.VK_IMAGE_USAGE_STORAGE_BIT | vk.VK_IMAGE_USAGE_SAMPLED_BIT, vk.VK_IMAGE_ASPECT_COLOR_BIT, self.extent);
            created += 1;
        }
        self.dirty = false;
    }
    pub fn deinit(self: *RenderTarget, device: Device) void {
        for (&self.colors) |*color| {
            color.deinit(device);
        }
    }
    pub fn frame(self: RenderTarget, index: u32) Frame {
        return .{ .extent = self.extent, .color = self.colors[index] };
    }
    pub fn panel(self: *RenderTarget) void {
        _ = ig.igBegin("Render target", null, ig.ImGuiWindowFlags_AlwaysAutoResize);
        _ = ig.igCheckbox("fit viewport", &self.fit);
        ig.igBeginDisabled(self.fit);
        var size = [2]c_int{ @intCast(self.extent.width), @intCast(self.extent.height) };
        if (ig.igDragInt2("resolution", &size, 1, 16, 3840, "%d", ig.ImGuiSliderFlags_AlwaysClamp)) {
            self.extent = .{ .width = @intCast(size[0]), .height = @intCast(size[1]) };
            self.dirty = true;
        }
        ig.igEndDisabled();
        ig.igEnd();
    }
    // Finestra "Viewport": mostra colors[index] e ne adatta l'extent allo spazio disponibile.
    pub fn viewport(self: *RenderTarget, index: u32) void {
        ig.igPushStyleVar_Vec2(ig.ImGuiStyleVar_WindowPadding, .{ .x = 0, .y = 0 });
        defer ig.igEnd();
        const open = ig.igBegin("Viewport", null, 0);
        ig.igPopStyleVar(1);
        if (!open) {
            return;
        }
        const avail = ig.igGetContentRegionAvail();
        const extent: vk.VkExtent2D = .{ .width = @intFromFloat(@max(avail.x, 1)), .height = @intFromFloat(@max(avail.y, 1)) };
        if (self.fit and (extent.width != self.extent.width or extent.height != self.extent.height)) {
            self.extent = extent;
            self.dirty = true;
        }
        if (self.textures[index] == null) {
            self.textures[index] = ig.ImGui_ImplVulkan_AddTexture(self.colors[index].view, vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
        }
        ig.igImage(.{ ._TexData = null, ._TexID = @intFromPtr(self.textures[index].?) }, avail, .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 });
        // La scena sotto il mouse non è "UI": la camera deve ricevere click e rotella.
        if (ig.igIsItemHovered(0)) {
            ig.igSetNextFrameWantCaptureMouse(false);
        }
    }
    // Solo a runtime: allo shutdown il pool di ImGui è già distrutto con i suoi descriptor.
    fn releaseTextures(self: *RenderTarget) void {
        for (&self.textures) |*texture| {
            if (texture.*) |set| {
                ig.ImGui_ImplVulkan_RemoveTexture(set);
            }
            texture.* = null;
        }
    }
};
pub const GBuffer = struct {
    pub const albedo_format = vk.VK_FORMAT_R8G8B8A8_SRGB;
    pub const light_format = vk.VK_FORMAT_R8_UNORM;
    pub const normal_format = vk.VK_FORMAT_R8G8B8A8_UNORM;
    pub const depth_format = vk.VK_FORMAT_D32_SFLOAT;
    extent: vk.VkExtent2D = .{ .width = 0, .height = 0 },
    albedo: Image = .{},
    light: Image = .{},
    normal: Image = .{},
    depth: Image = .{},
    pub fn init(self: *GBuffer, device: Device) !void {
        const color_usage = vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vk.VK_IMAGE_USAGE_SAMPLED_BIT;
        try self.albedo.init(device, albedo_format, color_usage, vk.VK_IMAGE_ASPECT_COLOR_BIT, self.extent);
        errdefer self.albedo.deinit(device);
        try self.light.init(device, light_format, color_usage, vk.VK_IMAGE_ASPECT_COLOR_BIT, self.extent);
        errdefer self.light.deinit(device);
        try self.normal.init(device, normal_format, color_usage, vk.VK_IMAGE_ASPECT_COLOR_BIT, self.extent);
        errdefer self.normal.deinit(device);
        try self.depth.init(device, depth_format, vk.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | vk.VK_IMAGE_USAGE_SAMPLED_BIT, vk.VK_IMAGE_ASPECT_DEPTH_BIT, self.extent);
    }
    pub fn deinit(self: *GBuffer, device: Device) void {
        self.depth.deinit(device);
        self.normal.deinit(device);
        self.light.deinit(device);
        self.albedo.deinit(device);
    }
    pub fn colors(self: GBuffer) [3]vk.VkImage {
        return .{ self.albedo.handle, self.light.handle, self.normal.handle };
    }
    pub fn views(self: GBuffer) [4]vk.VkImageView {
        return .{ self.albedo.view, self.light.view, self.normal.view, self.depth.view };
    }
};

pub const Presentation = struct {
    surface: Surface = undefined,
    swapchain: Swapchain = .{},
    render_target: RenderTarget = .{},
    gbuffers: [frame_overlap]GBuffer = @splat(.{}),
    pub fn init(self: *Presentation, instance: vk.VkInstance, window: Window, device: Device, allocator: std.mem.Allocator) !void {
        try self.surface.init(instance, device, window, allocator);
        try self.swapchain.init(device, self.surface.capabilities, window, self.surface, allocator);
        self.render_target.extent = self.swapchain.extents;
        try self.render_target.init(device);
        try self.initGBuffers(device);
    }
    fn initGBuffers(self: *Presentation, device: Device) !void {
        var created: usize = 0;
        errdefer {
            for (self.gbuffers[0..created]) |*gbuffer| {
                gbuffer.deinit(device);
            }
        }
        for (&self.gbuffers) |*gbuffer| {
            gbuffer.extent = self.render_target.extent;
            try gbuffer.init(device);
            created += 1;
        }
    }
    pub fn recreateTargets(self: *Presentation, device: Device) !void {
        device.wait_idle();
        for (&self.gbuffers) |*gbuffer| {
            gbuffer.deinit(device);
        }
        self.render_target.releaseTextures();
        self.render_target.deinit(device);
        try self.render_target.init(device);
        try self.initGBuffers(device);
    }
    pub fn recreate(self: *Presentation, window: Window, device: Device, allocator: std.mem.Allocator) !void {
        device.wait_idle();
        if (vk.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(device.physical_device, self.surface.handle, &self.surface.capabilities) != vk.VK_SUCCESS) {
            return error.CannotGetSurfaceCapabilities;
        }
        self.swapchain.deinit(device, allocator);
        self.swapchain = .{};
        try self.swapchain.init(device, self.surface.capabilities, window, self.surface, allocator);
    }
    pub fn deinit(self: *Presentation, instance: vk.VkInstance, device: Device, allocator: std.mem.Allocator) void {
        for (&self.gbuffers) |*gbuffer| {
            gbuffer.deinit(device);
        }
        self.render_target.deinit(device);
        self.swapchain.deinit(device, allocator);
        self.surface.deinit(instance);
    }
};
