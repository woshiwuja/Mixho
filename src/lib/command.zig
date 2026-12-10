const vk = @import("vulkan");
pub const frame_overlap: u32 = 2;
pub const FrameData = struct {
    command_pool: vk.VkCommandPool = null,
    command_buffer: vk.VkCommandBuffer = null,
};
