const Device = @import("./device.zig").Device;
const vk = @import("vulkan");
pub const Queue = struct {
    vk_queue: vk.VkQueue,
    family: u32,
    pub fn init(self: *Queue, device: Device) void {
        vk.vkGetDeviceQueue(device.logical_device, self.family, 0, &self.vk_queue);
    }
};
