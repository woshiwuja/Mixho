const vk = @import("vulkan");
pub const Sync = struct { semaphore: vk.VkSemaphore, fence: vk.VkFence };
