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
