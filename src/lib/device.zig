const std = @import("std");
const vk = @import("vulkan");

const extensions = [_][*:0]const u8{
    vk.VK_KHR_SWAPCHAIN_EXTENSION_NAME,
    vk.VK_EXT_SHADER_OBJECT_EXTENSION_NAME,
};

pub const Ext = struct {
    vkCreateShadersEXT: vk.PFN_vkCreateShadersEXT = null,
    vkDestroyShaderEXT: vk.PFN_vkDestroyShaderEXT = null,
    vkCmdBindShadersEXT: vk.PFN_vkCmdBindShadersEXT = null,
    vkCmdSetPolygonModeEXT: vk.PFN_vkCmdSetPolygonModeEXT = null,
    vkCmdSetRasterizationSamplesEXT: vk.PFN_vkCmdSetRasterizationSamplesEXT = null,
    vkCmdSetSampleMaskEXT: vk.PFN_vkCmdSetSampleMaskEXT = null,
    vkCmdSetAlphaToCoverageEnableEXT: vk.PFN_vkCmdSetAlphaToCoverageEnableEXT = null,
    vkCmdSetColorBlendEnableEXT: vk.PFN_vkCmdSetColorBlendEnableEXT = null,
    vkCmdSetColorWriteMaskEXT: vk.PFN_vkCmdSetColorWriteMaskEXT = null,
    vkCmdSetVertexInputEXT: vk.PFN_vkCmdSetVertexInputEXT = null,
};

pub const Device = struct {
    physical_device: vk.VkPhysicalDevice = null,
    properties: vk.VkPhysicalDeviceProperties = undefined,
    driver: vk.VkPhysicalDeviceDriverProperties = undefined,
    logical_device: vk.VkDevice = null,
    graphics_family: u32 = 0,
    ext: Ext = .{},
    pub fn init(
        self: *Device,
        allocator: std.mem.Allocator,
        instance: vk.VkInstance,
        gpu: ?u32,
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

        for (enumerated_devices, 0..) |d, i| {
            var props: vk.VkPhysicalDeviceProperties = undefined;
            vk.vkGetPhysicalDeviceProperties(d, &props);
            std.log.info("gpu {}: {s}", .{ i, std.mem.sliceTo(&props.deviceName, 0) });
        }
        if (gpu) |index| {
            if (index >= enumerated_devices.len) {
                std.log.err("--gpu={}: total {}", .{ index, enumerated_devices.len });
                return error.NoSuitableDevice;
            }
            if (!try has_extensions(allocator, enumerated_devices[index])) {
                std.log.err("--gpu={}: unsupported", .{index});
                return error.NoSuitableDevice;
            }
            self.physical_device = enumerated_devices[index];
        } else {
            for (enumerated_devices) |d| {
                var props: vk.VkPhysicalDeviceProperties = undefined;
                vk.vkGetPhysicalDeviceProperties(d, &props);
                if (props.deviceType == vk.VK_PHYSICAL_DEVICE_TYPE_CPU) {
                    continue;
                }
                if (try has_extensions(allocator, d)) {
                    self.physical_device = d;
                    break;
                }
            } else return error.NoSuitableDevice;
        }
        self.driver = .{ .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DRIVER_PROPERTIES };
        var properties2: vk.VkPhysicalDeviceProperties2 = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,
            .pNext = &self.driver,
        };
        vk.vkGetPhysicalDeviceProperties2(self.physical_device, &properties2);
        self.properties = properties2.properties;
        self.driver.pNext = null;
        std.log.info("in use {s}", .{std.mem.sliceTo(&self.properties.deviceName, 0)});

        const priority: f32 = 1.0;
        self.graphics_family = try self.find_graphics_family();
        const queue_info: vk.VkDeviceQueueCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
            .queueFamilyIndex = self.graphics_family,
            .queueCount = 1,
            .pQueuePriorities = &priority,
        };
        var shader_object_features: vk.VkPhysicalDeviceShaderObjectFeaturesEXT = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_OBJECT_FEATURES_EXT,
        };
        var features14: vk.VkPhysicalDeviceVulkan14Features = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_4_FEATURES,
            .pNext = &shader_object_features,
        };
        var features13: vk.VkPhysicalDeviceVulkan13Features = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
            .pNext = &features14,
        };
        var features11: vk.VkPhysicalDeviceVulkan11Features = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
            .pNext = &features13,
        };
        var features2: vk.VkPhysicalDeviceFeatures2 = .{
            .sType = vk.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
            .pNext = &features11,
        };
        vk.vkGetPhysicalDeviceFeatures2(self.physical_device, &features2);
        if (features13.dynamicRendering != vk.VK_TRUE or features13.synchronization2 != vk.VK_TRUE) {
            return error.MissingVulkan13Features;
        }
        if (shader_object_features.shaderObject != vk.VK_TRUE) {
            return error.MissingShaderObjectFeature;
        }
        if (features11.shaderDrawParameters != vk.VK_TRUE) {
            return error.MissingShaderDrawParameters;
        }
        if (features14.pushDescriptor != vk.VK_TRUE) {
            return error.MissingPushDescriptor;
        }
        features13.robustImageAccess = vk.VK_FALSE;
        shader_object_features.pNext = null;
        const device_creation_info: vk.VkDeviceCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
            .pNext = &features11,
            .queueCreateInfoCount = 1,
            .pQueueCreateInfos = &queue_info,
            .enabledExtensionCount = extensions.len,
            .ppEnabledExtensionNames = &extensions,
        };

        if (vk.vkCreateDevice(self.physical_device, &device_creation_info, null, &self.logical_device) != vk.VK_SUCCESS) {
            return error.DeviceCreationFailed;
        }
        inline for (comptime std.meta.fieldNames(Ext)) |name| {
            @field(self.ext, name) = @ptrCast(vk.vkGetDeviceProcAddr(self.logical_device, name) orelse return error.MissingDeviceFunction);
        }
    }
    pub fn deinit(self: *Device) void {
        vk.vkDestroyDevice(self.logical_device, null);
    }
    pub fn find_graphics_family(self: *Device) !u32 {
        var properties: [16]vk.VkQueueFamilyProperties = undefined;
        var count: u32 = properties.len;
        vk.vkGetPhysicalDeviceQueueFamilyProperties(self.physical_device, &count, &properties);
        for (properties[0..count], 0..) |p, i| {
            if (p.queueFlags & vk.VK_QUEUE_GRAPHICS_BIT != 0) return @intCast(i);
        }
        return error.NoGraphicsFamily;
    }
    pub fn find_memory_type(self: Device, type_bits: u32, properties: vk.VkMemoryPropertyFlags) !u32 {
        var memory: vk.VkPhysicalDeviceMemoryProperties = undefined;
        vk.vkGetPhysicalDeviceMemoryProperties(self.physical_device, &memory);
        for (memory.memoryTypes[0..memory.memoryTypeCount], 0..) |t, i| {
            if (type_bits & (@as(u32, 1) << @intCast(i)) != 0 and t.propertyFlags & properties == properties) return @intCast(i);
        }
        return error.NoSuitableMemoryType;
    }
    pub fn wait_idle(self: Device) void {
        _ = vk.vkDeviceWaitIdle(self.logical_device);
    }
};

fn has_extensions(allocator: std.mem.Allocator, dev: vk.VkPhysicalDevice) !bool {
    var count: u32 = 0;
    if (vk.vkEnumerateDeviceExtensionProperties(dev, null, &count, null) != vk.VK_SUCCESS) {
        return error.CannotEnumerateExtensions;
    }
    const available = try allocator.alloc(vk.VkExtensionProperties, count);
    defer allocator.free(available);
    if (vk.vkEnumerateDeviceExtensionProperties(dev, null, &count, available.ptr) != vk.VK_SUCCESS) {
        return error.CannotEnumerateExtensions;
    }
    outer: for (extensions) |wanted| {
        for (available[0..count]) |ext| {
            const name: [*:0]const u8 = @ptrCast(&ext.extensionName);
            if (std.mem.orderZ(u8, name, wanted) == .eq) continue :outer;
        }
        return false;
    }
    return true;
}
