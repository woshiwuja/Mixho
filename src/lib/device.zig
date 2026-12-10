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
        const graphics_family = try find_graphics_family(self.physical_device);
        const queue_info: vk.VkDeviceQueueCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = graphics_family,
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

fn find_graphics_family(dev: vk.VkPhysicalDevice) !u32 {
    var properties: [16]vk.VkQueueFamilyProperties = undefined;
    var count: u32 = properties.len;
    vk.vkGetPhysicalDeviceQueueFamilyProperties(dev, &count, &properties);
    for (properties[0..count], 0..) |p, i| {
        if (p.queueFlags & vk.VK_QUEUE_GRAPHICS_BIT != 0) return @intCast(i);
    }
    return error.NoGraphicsFamily;
}
