const vk = @import("vulkan");
const Device = @import("./device.zig").Device;

pub const BufferUsage = enum(u32) {
    vertex = vk.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT,
    index = vk.VK_BUFFER_USAGE_INDEX_BUFFER_BIT,
    transfer_src = vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT,
};

pub const Vertex = extern struct {
    position: [3]f32,
    normal: [3]f32,
    uv: [2]f32,
};

pub const Buffer = struct {
    handle: vk.VkBuffer = null,
    memory: vk.VkDeviceMemory = null,
    usage: BufferUsage = .vertex,
    pub fn init(self: *Buffer, dev: Device, data: []const u8) !void {
        const creation_info: vk.VkBufferCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
            .size = data.len,
            .usage = @backingInt(self.usage),
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
        };
        if (vk.vkCreateBuffer(dev.logical_device, &creation_info, null, &self.handle) != vk.VK_SUCCESS) {
            return error.CannotCreateBuffer;
        }
        errdefer vk.vkDestroyBuffer(dev.logical_device, self.handle, null);

        var requirements: vk.VkMemoryRequirements = undefined;
        vk.vkGetBufferMemoryRequirements(dev.logical_device, self.handle, &requirements);
        const alloc_info: vk.VkMemoryAllocateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = requirements.size,
            .memoryTypeIndex = try dev.find_memory_type(
                requirements.memoryTypeBits,
                vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT,
            ),
        };
        if (vk.vkAllocateMemory(dev.logical_device, &alloc_info, null, &self.memory) != vk.VK_SUCCESS) {
            return error.CannotAllocateMemory;
        }
        errdefer vk.vkFreeMemory(dev.logical_device, self.memory, null);
        if (vk.vkBindBufferMemory(dev.logical_device, self.handle, self.memory, 0) != vk.VK_SUCCESS) {
            return error.CannotBindMemory;
        }

        var mapped: ?*anyopaque = null;
        if (vk.vkMapMemory(dev.logical_device, self.memory, 0, data.len, 0, &mapped) != vk.VK_SUCCESS) {
            return error.CannotMapMemory;
        }
        @memcpy(@as([*]u8, @ptrCast(mapped.?))[0..data.len], data);
        vk.vkUnmapMemory(dev.logical_device, self.memory);
    }
    pub fn deinit(self: *Buffer, dev: Device) void {
        vk.vkDestroyBuffer(dev.logical_device, self.handle, null);
        vk.vkFreeMemory(dev.logical_device, self.memory, null);
        self.handle = null;
        self.memory = null;
    }
};
