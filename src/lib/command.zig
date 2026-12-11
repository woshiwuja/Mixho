const vk = @import("vulkan");
pub const frame_overlap: u32 = 2;
pub const transient = vk.VK_COMMAND_POOL_CREATE_TRANSIENT_BIT;
pub const reset = vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
pub const Swapchain = @import("./presentation.zig").Swapchain;
pub const Pipeline = @import("./pipeline.zig").Pipeline;
const Device = @import("./device.zig").Device;
pub const FrameData = struct {
    command_pool: vk.VkCommandPool = null,
    command_buffer: vk.VkCommandBuffer = null,
    present_complete_semaphore: vk.VkSemaphore = null,
    draw_fence: vk.VkFence = null,
    pub fn init(self: *FrameData, dev: Device, family: u32) !void {
        const pool_creation_info: vk.VkCommandPoolCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
            .flags = reset,
            .queueFamilyIndex = family,
        };
        var res = vk.vkCreateCommandPool(dev.logical_device, &pool_creation_info, null, &self.command_pool);
        if (res != vk.VK_SUCCESS) {
            return error.CannotCreateCommandPool;
        }
        errdefer vk.vkDestroyCommandPool(dev.logical_device, self.command_pool, null);
        const buffer_alloc_info: vk.VkCommandBufferAllocateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
            .commandPool = self.command_pool,
            .level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
            .commandBufferCount = 1,
        };
        res = vk.vkAllocateCommandBuffers(dev.logical_device, &buffer_alloc_info, &self.command_buffer);
        if (res != vk.VK_SUCCESS) {
            return error.CannotAllocateBuffer;
        }

        const semaphore_info: vk.VkSemaphoreCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO,
        };
        if (vk.vkCreateSemaphore(dev.logical_device, &semaphore_info, null, &self.present_complete_semaphore) != vk.VK_SUCCESS) {
            return error.CannotCreateSemaphore;
        }
        errdefer vk.vkDestroySemaphore(dev.logical_device, self.present_complete_semaphore, null);

        // Creata già segnalata, altrimenti il primo vkWaitForFences aspetterebbe per sempre.
        const fence_info: vk.VkFenceCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,
            .flags = vk.VK_FENCE_CREATE_SIGNALED_BIT,
        };
        if (vk.vkCreateFence(dev.logical_device, &fence_info, null, &self.draw_fence) != vk.VK_SUCCESS) {
            return error.CannotCreateFence;
        }
    }

    pub fn deinit(self: *FrameData, dev: Device) void {
        vk.vkDestroyFence(dev.logical_device, self.draw_fence, null);
        vk.vkDestroySemaphore(dev.logical_device, self.present_complete_semaphore, null);
        vk.vkDestroyCommandPool(dev.logical_device, self.command_pool, null);
    }

    pub fn begin(self: *FrameData, image_idx: u32, swapchain: Swapchain) !void {
        const begin_info: vk.VkCommandBufferBeginInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        };
        if (vk.vkBeginCommandBuffer(self.command_buffer, &begin_info) != vk.VK_SUCCESS) {
            return error.CannotBeginCommandBuffer;
        }

        transitionImageLayout(
            self.command_buffer,
            swapchain.images[image_idx],
            vk.VK_IMAGE_LAYOUT_UNDEFINED,
            vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            0,
            vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
            vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
            vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
        );

        const attachment_info: vk.VkRenderingAttachmentInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = swapchain.image_views[image_idx],
            .imageLayout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            .loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
            .clearValue = .{ .color = .{ .float32 = .{ 0.0, 0.0, 0.0, 1.0 } } },
        };
        const rendering_info: vk.VkRenderingInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_INFO,
            .renderArea = .{
                .extent = swapchain.extents,
                .offset = .{ .x = 0, .y = 0 },
            },
            .layerCount = 1,
            .colorAttachmentCount = 1,
            .pColorAttachments = &attachment_info,
        };
        vk.vkCmdBeginRendering(self.command_buffer, &rendering_info);

        const viewport: vk.VkViewport = .{
            .x = 0.0,
            .y = 0.0,
            .width = @floatFromInt(swapchain.extents.width),
            .height = @floatFromInt(swapchain.extents.height),
            .minDepth = 0.0,
            .maxDepth = 1.0,
        };
        vk.vkCmdSetViewport(self.command_buffer, 0, 1, &viewport);
        const scissor: vk.VkRect2D = .{ .offset = .{ .x = 0, .y = 0 }, .extent = swapchain.extents };
        vk.vkCmdSetScissor(self.command_buffer, 0, 1, &scissor);
    }

    pub fn end(self: *FrameData, image_idx: u32, swapchain: Swapchain) !void {
        vk.vkCmdEndRendering(self.command_buffer);

        transitionImageLayout(
            self.command_buffer,
            swapchain.images[image_idx],
            vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
            vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
            0,
            vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
            vk.VK_PIPELINE_STAGE_2_BOTTOM_OF_PIPE_BIT,
        );

        if (vk.vkEndCommandBuffer(self.command_buffer) != vk.VK_SUCCESS) {
            return error.CannotEndCommandBuffer;
        }
    }
    pub fn bind(self: *FrameData, pipeline: Pipeline) void {
        vk.vkCmdBindPipeline(self.command_buffer, vk.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline.handle);
    }
    pub fn draw(self: *FrameData) void {
        vk.vkCmdDraw(self.command_buffer, 3, 1, 0, 0);
    }
};

fn transitionImageLayout(
    cmd: vk.VkCommandBuffer,
    image: vk.VkImage,
    old_layout: vk.VkImageLayout,
    new_layout: vk.VkImageLayout,
    src_access: vk.VkAccessFlags2,
    dst_access: vk.VkAccessFlags2,
    src_stage: vk.VkPipelineStageFlags2,
    dst_stage: vk.VkPipelineStageFlags2,
) void {
    const barrier: vk.VkImageMemoryBarrier2 = .{
        .sType = vk.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
        .srcStageMask = src_stage,
        .srcAccessMask = src_access,
        .dstStageMask = dst_stage,
        .dstAccessMask = dst_access,
        .oldLayout = old_layout,
        .newLayout = new_layout,
        .srcQueueFamilyIndex = vk.VK_QUEUE_FAMILY_IGNORED,
        .dstQueueFamilyIndex = vk.VK_QUEUE_FAMILY_IGNORED,
        .image = image,
        .subresourceRange = .{
            .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT,
            .baseMipLevel = 0,
            .levelCount = 1,
            .baseArrayLayer = 0,
            .layerCount = 1,
        },
    };
    const dependency_info: vk.VkDependencyInfo = .{
        .sType = vk.VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
        .imageMemoryBarrierCount = 1,
        .pImageMemoryBarriers = &barrier,
    };
    vk.vkCmdPipelineBarrier2(cmd, &dependency_info);
}
