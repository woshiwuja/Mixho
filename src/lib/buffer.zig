const vk = @import("vulkan");
const Device = @import("./device.zig").Device;
const Queue = @import("./queue.zig").Queue;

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
        try self.create(dev, data.len, @backingInt(self.usage), vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
        errdefer self.deinit(dev);
        var mapped: ?*anyopaque = null;
        if (vk.vkMapMemory(dev.logical_device, self.memory, 0, data.len, 0, &mapped) != vk.VK_SUCCESS) {
            return error.CannotMapMemory;
        }
        @memcpy(@as([*]u8, @ptrCast(mapped.?))[0..data.len], data);
        vk.vkUnmapMemory(dev.logical_device, self.memory);
    }

    pub fn initDeviceLocal(self: *Buffer, dev: Device, queue: Queue, data: []const u8) !void {
        var staging: Buffer = .{ .usage = .transfer_src };
        try staging.init(dev, data);
        defer staging.deinit(dev);
        try self.create(dev, data.len, @backingInt(self.usage) | vk.VK_BUFFER_USAGE_TRANSFER_DST_BIT, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
        errdefer self.deinit(dev);
        const Copy = struct {
            src: vk.VkBuffer,
            dst: vk.VkBuffer,
            size: vk.VkDeviceSize,
            fn record(copy: @This(), cmd: vk.VkCommandBuffer) void {
                const region: vk.VkBufferCopy = .{ .size = copy.size };
                vk.vkCmdCopyBuffer(cmd, copy.src, copy.dst, 1, &region);
            }
        };
        try queue.submitOnce(dev, Copy{ .src = staging.handle, .dst = self.handle, .size = data.len }, Copy.record);
    }

    fn create(self: *Buffer, dev: Device, size: usize, usage: vk.VkBufferUsageFlags, properties: vk.VkMemoryPropertyFlags) !void {
        const creation_info: vk.VkBufferCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
            .size = size,
            .usage = usage,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
        };
        if (vk.vkCreateBuffer(dev.logical_device, &creation_info, null, &self.handle) != vk.VK_SUCCESS) {
            return error.CannotCreateBuffer;
        }
        errdefer {
            vk.vkDestroyBuffer(dev.logical_device, self.handle, null);
            self.handle = null;
        }

        var requirements: vk.VkMemoryRequirements = undefined;
        vk.vkGetBufferMemoryRequirements(dev.logical_device, self.handle, &requirements);
        const alloc_info: vk.VkMemoryAllocateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = requirements.size,
            .memoryTypeIndex = try dev.find_memory_type(requirements.memoryTypeBits, properties),
        };
        if (vk.vkAllocateMemory(dev.logical_device, &alloc_info, null, &self.memory) != vk.VK_SUCCESS) {
            return error.CannotAllocateMemory;
        }
        errdefer {
            vk.vkFreeMemory(dev.logical_device, self.memory, null);
            self.memory = null;
        }
        if (vk.vkBindBufferMemory(dev.logical_device, self.handle, self.memory, 0) != vk.VK_SUCCESS) {
            return error.CannotBindMemory;
        }
    }
    pub fn deinit(self: *Buffer, dev: Device) void {
        vk.vkDestroyBuffer(dev.logical_device, self.handle, null);
        vk.vkFreeMemory(dev.logical_device, self.memory, null);
        self.handle = null;
        self.memory = null;
    }
};
