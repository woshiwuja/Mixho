const Device = @import("./device.zig").Device;
const Presentation = @import("./presentation.zig").Presentation;
const vk = @import("vulkan");
pub const Queue = struct {
    handle: vk.VkQueue = null,
    family: u32 = 0,
    pub fn init(self: *Queue, device: Device, presentation: Presentation) !void {
        self.family = device.graphics_family;
        var present_support: vk.VkBool32 = vk.VK_FALSE;
        if (vk.vkGetPhysicalDeviceSurfaceSupportKHR(device.physical_device, self.family, presentation.surface.handle, &present_support) != vk.VK_SUCCESS) {
            return error.CannotQueryPresentSupport;
        }
        if (present_support != vk.VK_TRUE) {
            return error.GraphicsQueueCannotPresent;
        }
        vk.vkGetDeviceQueue(device.logical_device, self.family, 0, &self.handle);
    }

    pub fn submitOnce(self: Queue, device: Device, context: anytype, comptime record: fn (@TypeOf(context), vk.VkCommandBuffer) void) !void {
        const pool_info: vk.VkCommandPoolCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .flags = vk.VK_COMMAND_POOL_CREATE_TRANSIENT_BIT,
            .queueFamilyIndex = self.family,
        };
        var pool: vk.VkCommandPool = null;
        if (vk.vkCreateCommandPool(device.logical_device, &pool_info, null, &pool) != vk.VK_SUCCESS) {
            return error.CannotCreateCommandPool;
        }
        defer vk.vkDestroyCommandPool(device.logical_device, pool, null);

        const buffer_info: vk.VkCommandBufferAllocateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = pool,
            .level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = 1,
        };
        var cmd: vk.VkCommandBuffer = null;
        if (vk.vkAllocateCommandBuffers(device.logical_device, &buffer_info, &cmd) != vk.VK_SUCCESS) {
            return error.CannotAllocateBuffer;
        }
        const begin_info: vk.VkCommandBufferBeginInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
            .flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
        };
        if (vk.vkBeginCommandBuffer(cmd, &begin_info) != vk.VK_SUCCESS) {
            return error.CannotBeginCommandBuffer;
        }
        record(context, cmd);
        if (vk.vkEndCommandBuffer(cmd) != vk.VK_SUCCESS) {
            return error.CannotEndCommandBuffer;
        }
        const submit_info: vk.VkSubmitInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .commandBufferCount = 1,
            .pCommandBuffers = &cmd,
        };
        if (vk.vkQueueSubmit(self.handle, 1, &submit_info, null) != vk.VK_SUCCESS) {
            return error.CannotSubmit;
        }
        if (vk.vkQueueWaitIdle(self.handle) != vk.VK_SUCCESS) {
            return error.CannotWaitQueue;
        }
    }

    pub fn submit(self: *Queue, cmd: vk.VkCommandBuffer, wait: vk.VkSemaphore, signal: vk.VkSemaphore, fence: vk.VkFence) !void {
        const wait_stage: vk.VkPipelineStageFlags = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
        const info: vk.VkSubmitInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &wait,
            .pWaitDstStageMask = &wait_stage,
            .commandBufferCount = 1,
            .pCommandBuffers = &cmd,
            .signalSemaphoreCount = 1,
            .pSignalSemaphores = &signal,
        };
        if (vk.vkQueueSubmit(self.handle, 1, &info, fence) != vk.VK_SUCCESS) {
            return error.CannotSubmit;
        }
    }

    pub fn present(self: *Queue, presentation: Presentation, image_idx: u32, wait: vk.VkSemaphore) !void {
        const info: vk.VkPresentInfoKHR = .{
            .sType = vk.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
            .waitSemaphoreCount = 1,
            .pWaitSemaphores = &wait,
            .swapchainCount = 1,
            .pSwapchains = &presentation.swapchain.handle,
            .pImageIndices = &image_idx,
        };
        switch (vk.vkQueuePresentKHR(self.handle, &info)) {
            vk.VK_SUCCESS, vk.VK_SUBOPTIMAL_KHR => {},
            vk.VK_ERROR_OUT_OF_DATE_KHR => return error.SwapchainOutOfDate,
            else => return error.CannotPresent,
        }
    }
};
