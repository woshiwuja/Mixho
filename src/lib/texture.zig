const vk = @import("vulkan");
const Device = @import("./device.zig").Device;
const Queue = @import("./queue.zig").Queue;
const Buffer = @import("./buffer.zig").Buffer;
const transitionImageLayout = @import("./command.zig").transitionImageLayout;

pub const Sampler = struct {
    handle: vk.VkSampler = null,
    pub fn init(self: *Sampler, dev: Device) !void {
        const creation_info: vk.VkSamplerCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
            .magFilter = vk.VK_FILTER_LINEAR,
            .minFilter = vk.VK_FILTER_LINEAR,
            .mipmapMode = vk.VK_SAMPLER_MIPMAP_MODE_LINEAR,
            .addressModeU = vk.VK_SAMPLER_ADDRESS_MODE_REPEAT,
            .addressModeV = vk.VK_SAMPLER_ADDRESS_MODE_REPEAT,
            .addressModeW = vk.VK_SAMPLER_ADDRESS_MODE_REPEAT,
            .maxLod = vk.VK_LOD_CLAMP_NONE,
        };
        if (vk.vkCreateSampler(dev.logical_device, &creation_info, null, &self.handle) != vk.VK_SUCCESS) {
            return error.CannotCreateSampler;
        }
    }
    pub fn deinit(self: *Sampler, dev: Device) void {
        vk.vkDestroySampler(dev.logical_device, self.handle, null);
        self.handle = null;
    }
};

pub const Texture = struct {
    image: vk.VkImage = null,
    memory: vk.VkDeviceMemory = null,
    view: vk.VkImageView = null,
    format: vk.VkFormat = vk.VK_FORMAT_R8G8B8A8_SRGB,

    pub fn init(self: *Texture, dev: Device, queue: Queue, pixels: []const u8, width: u32, height: u32) !void {
        if (pixels.len != @as(usize, width) * height * 4) return error.WrongPixelCount;

        const image_info: vk.VkImageCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
            .imageType = vk.VK_IMAGE_TYPE_2D,
            .format = self.format,
            .extent = .{ .width = width, .height = height, .depth = 1 },
            .mipLevels = 1,
            .arrayLayers = 1,
            .samples = vk.VK_SAMPLE_COUNT_1_BIT,
            .tiling = vk.VK_IMAGE_TILING_OPTIMAL,
            .usage = vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT | vk.VK_IMAGE_USAGE_SAMPLED_BIT,
            .sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE,
            .initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED,
        };
        if (vk.vkCreateImage(dev.logical_device, &image_info, null, &self.image) != vk.VK_SUCCESS) {
            return error.CannotCreateImage;
        }
        errdefer vk.vkDestroyImage(dev.logical_device, self.image, null);

        var requirements: vk.VkMemoryRequirements = undefined;
        vk.vkGetImageMemoryRequirements(dev.logical_device, self.image, &requirements);
        const alloc_info: vk.VkMemoryAllocateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
            .allocationSize = requirements.size,
            .memoryTypeIndex = try dev.find_memory_type(requirements.memoryTypeBits, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT),
        };
        if (vk.vkAllocateMemory(dev.logical_device, &alloc_info, null, &self.memory) != vk.VK_SUCCESS) {
            return error.CannotAllocateMemory;
        }
        errdefer vk.vkFreeMemory(dev.logical_device, self.memory, null);
        if (vk.vkBindImageMemory(dev.logical_device, self.image, self.memory, 0) != vk.VK_SUCCESS) {
            return error.CannotBindMemory;
        }

        var staging: Buffer = .{ .usage = .transfer_src };
        try staging.init(dev, pixels);
        defer staging.deinit(dev);
        try self.upload(dev, queue, staging, width, height);

        const view_info: vk.VkImageViewCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
            .image = self.image,
            .viewType = vk.VK_IMAGE_VIEW_TYPE_2D,
            .format = self.format,
            .subresourceRange = .{
                .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT,
                .levelCount = 1,
                .layerCount = 1,
            },
        };
        if (vk.vkCreateImageView(dev.logical_device, &view_info, null, &self.view) != vk.VK_SUCCESS) {
            return error.CannotCreateImageView;
        }
    }

    pub fn deinit(self: *Texture, dev: Device) void {
        vk.vkDestroyImageView(dev.logical_device, self.view, null);
        vk.vkDestroyImage(dev.logical_device, self.image, null);
        vk.vkFreeMemory(dev.logical_device, self.memory, null);
        self.view = null;
        self.image = null;
        self.memory = null;
    }

    fn upload(self: *Texture, dev: Device, queue: Queue, staging: Buffer, width: u32, height: u32) !void {
        const Upload = struct {
            image: vk.VkImage,
            staging: vk.VkBuffer,
            width: u32,
            height: u32,
            fn record(job: @This(), cmd: vk.VkCommandBuffer) void {
                transitionImageLayout(
                    cmd,
                    job.image,
                    vk.VK_IMAGE_LAYOUT_UNDEFINED,
                    vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                    0,
                    vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
                    vk.VK_PIPELINE_STAGE_2_NONE,
                    vk.VK_PIPELINE_STAGE_2_COPY_BIT,
                    vk.VK_IMAGE_ASPECT_COLOR_BIT,
                );
                const region: vk.VkBufferImageCopy = .{
                    .imageSubresource = .{ .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT, .layerCount = 1 },
                    .imageExtent = .{ .width = job.width, .height = job.height, .depth = 1 },
                };
                vk.vkCmdCopyBufferToImage(cmd, job.staging, job.image, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
                transitionImageLayout(
                    cmd,
                    job.image,
                    vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                    vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                    vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
                    vk.VK_ACCESS_2_SHADER_SAMPLED_READ_BIT,
                    vk.VK_PIPELINE_STAGE_2_COPY_BIT,
                    vk.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT,
                    vk.VK_IMAGE_ASPECT_COLOR_BIT,
                );
            }
        };
        try queue.submitOnce(dev, Upload{ .image = self.image, .staging = staging.handle, .width = width, .height = height }, Upload.record);
    }
};
