const std = @import("std");
const vk = @import("vulkan");

pub const Device = struct {
    physical_device: vk.VkPhysicalDevice = null,
    logical_device: vk.VkDevice = null,
    pub fn init(
        self: *Device,
        allocator: std.mem.Allocator,
        instance: vk.VkInstance,
    ) !void {
        var count: u32 = 0;
        if (vk.vkEnumeratePhysicalDevices(instance, &count, null) != vk.VK_SUCCESS or count == 0) {
            return error.NoVulkanDevice;
        }
        const enumerated_devices = try allocator.alloc(vk.VkPhysicalDevice, count);
        defer allocator.free(enumerated_devices);
        if (vk.vkEnumeratePhysicalDevices(instance, &count, enumerated_devices.ptr) != vk.VK_SUCCESS) {
            return error.NoVulkanDevice;
        }

        self.physical_device = enumerated_devices[0];

        const priority: f32 = 1.0;
        const queue_info: vk.VkDeviceQueueCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = 0,
            .queueCount = 1,
            .pQueuePriorities = &priority,
        };
        const device_creation_info: vk.VkDeviceCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &queue_info,
            .enabledExtensionCount = 1,
            .ppEnabledExtensionNames = &[_][*c]const u8{vk.VK_KHR_SWAPCHAIN_EXTENSION_NAME},
        };

        if (vk.vkCreateDevice(self.physical_device, &device_creation_info, null, &self.logical_device) != vk.VK_SUCCESS) {
            return error.DeviceCreationFailed;
        }
    }
    pub fn deinit(self: *Device) void {
        vk.vkDestroyDevice(self.logical_device, null);
    }
};
