const vk = @import("vulkan");
pub const frame_overlap: u32 = 2;
pub const transient = vk.VK_COMMAND_POOL_CREATE_TRANSIENT_BIT;
pub const reset = vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
pub const Swapchain = @import("./presentation.zig").Swapchain;
pub const RenderTarget = @import("./presentation.zig").RenderTarget;
pub const GBuffer = @import("./presentation.zig").GBuffer;
pub const Shader = @import("./shader.zig").Shader;
pub const Buffer = @import("./buffer.zig").Buffer;
pub const Vertex = @import("./buffer.zig").Vertex;
const Texture = @import("./texture.zig").Texture;
const Sampler = @import("./texture.zig").Sampler;
const max_textures = @import("./shader.zig").max_textures;
const Device = @import("./device.zig").Device;
pub const CullMode = enum(u32) {
    none = vk.VK_CULL_MODE_NONE,
    front = vk.VK_CULL_MODE_FRONT_BIT,
    back = vk.VK_CULL_MODE_BACK_BIT,
    front_and_back = vk.VK_CULL_MODE_FRONT_AND_BACK,
};
pub const CommandBuffer = struct {
    handle: vk.VkCommandBuffer = null,
};
pub const FrameData = struct {
    command_pool: vk.VkCommandPool = null,
    command_buffer: CommandBuffer = .{},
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
        res = vk.vkAllocateCommandBuffers(dev.logical_device, &buffer_alloc_info, &self.command_buffer.handle);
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

    pub fn begin(self: *FrameData, gbuffer: GBuffer, dev: Device) !void {
        const begin_info: vk.VkCommandBufferBeginInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
        };
        const cmd = self.command_buffer.handle;
        if (vk.vkBeginCommandBuffer(cmd, &begin_info) != vk.VK_SUCCESS) {
            return error.CannotBeginCommandBuffer;
        }

        for (gbuffer.colors()) |image| {
            transitionImageLayout(
                cmd,
                image,
                vk.VK_IMAGE_LAYOUT_UNDEFINED,
                vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                0,
                vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
                vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
                vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
                vk.VK_IMAGE_ASPECT_COLOR_BIT,
            );
        }
        transitionImageLayout(
            cmd,
            gbuffer.depth.handle,
            vk.VK_IMAGE_LAYOUT_UNDEFINED,
            vk.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,
            0,
            vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT | vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
            vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
            vk.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | vk.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
            vk.VK_IMAGE_ASPECT_DEPTH_BIT,
        );

        var color_attachments: [3]vk.VkRenderingAttachmentInfo = undefined;
        for (&color_attachments, [_]vk.VkImageView{ gbuffer.albedo.view, gbuffer.light.view, gbuffer.normal.view }) |*attachment, view| {
            attachment.* = .{
                .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
                .imageView = view,
                .imageLayout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                .loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
                .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
                .clearValue = .{ .color = .{ .float32 = .{ 0.0, 0.0, 0.0, 1.0 } } },
            };
        }
        const depth_attachment_info: vk.VkRenderingAttachmentInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = gbuffer.depth.view,
            .imageLayout = vk.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,
            .loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR,
            .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
            .clearValue = .{ .depthStencil = .{ .depth = 1.0, .stencil = 0 } },
        };
        const rendering_info: vk.VkRenderingInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_INFO,
            .renderArea = .{
                .extent = gbuffer.extent,
                .offset = .{ .x = 0, .y = 0 },
            },
            .layerCount = 1,
            .colorAttachmentCount = color_attachments.len,
            .pColorAttachments = &color_attachments,
            .pDepthAttachment = &depth_attachment_info,
        };
        vk.vkCmdBeginRendering(cmd, &rendering_info);

        self.setViewport(gbuffer.extent);
        vk.vkCmdSetRasterizerDiscardEnable(cmd, vk.VK_FALSE);
        vk.vkCmdSetPrimitiveTopology(cmd, vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST);
        vk.vkCmdSetPrimitiveRestartEnable(cmd, vk.VK_FALSE);
        vk.vkCmdSetCullMode(cmd, vk.VK_CULL_MODE_BACK_BIT);
        vk.vkCmdSetFrontFace(cmd, vk.VK_FRONT_FACE_COUNTER_CLOCKWISE);
        vk.vkCmdSetDepthTestEnable(cmd, vk.VK_TRUE);
        vk.vkCmdSetDepthWriteEnable(cmd, vk.VK_TRUE);
        vk.vkCmdSetDepthCompareOp(cmd, vk.VK_COMPARE_OP_LESS);
        vk.vkCmdSetDepthBiasEnable(cmd, vk.VK_FALSE);
        vk.vkCmdSetStencilTestEnable(cmd, vk.VK_FALSE);
        dev.ext.vkCmdSetPolygonModeEXT.?(cmd, vk.VK_POLYGON_MODE_FILL);
        dev.ext.vkCmdSetRasterizationSamplesEXT.?(cmd, vk.VK_SAMPLE_COUNT_1_BIT);
        const sample_mask: vk.VkSampleMask = 0xFFFFFFFF;
        dev.ext.vkCmdSetSampleMaskEXT.?(cmd, vk.VK_SAMPLE_COUNT_1_BIT, &sample_mask);
        dev.ext.vkCmdSetAlphaToCoverageEnableEXT.?(cmd, vk.VK_FALSE);
        setColorOutputs(cmd, dev, color_attachments.len);
        dev.ext.vkCmdSetVertexInputEXT.?(cmd, 0, null, 0, null);
    }

    pub fn composite(self: *FrameData, gbuffer: GBuffer, target: RenderTarget.Frame) void {
        const cmd = self.command_buffer.handle;
        vk.vkCmdEndRendering(cmd);

        for (gbuffer.colors()) |image| {
            transitionImageLayout(
                cmd,
                image,
                vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
                vk.VK_ACCESS_2_SHADER_SAMPLED_READ_BIT,
                vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
                vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
                vk.VK_IMAGE_ASPECT_COLOR_BIT,
            );
        }
        transitionImageLayout(
            cmd,
            gbuffer.depth.handle,
            vk.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,
            vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
            vk.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
            vk.VK_ACCESS_2_SHADER_SAMPLED_READ_BIT,
            vk.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | vk.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
            vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
            vk.VK_IMAGE_ASPECT_DEPTH_BIT,
        );
        transitionImageLayout(
            cmd,
            target.color.handle,
            vk.VK_IMAGE_LAYOUT_UNDEFINED,
            vk.VK_IMAGE_LAYOUT_GENERAL,
            0,
            vk.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT,
            vk.VK_PIPELINE_STAGE_2_BLIT_BIT,
            vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
            vk.VK_IMAGE_ASPECT_COLOR_BIT,
        );
    }

    fn setViewport(self: *FrameData, extent: vk.VkExtent2D) void {
        const viewport: vk.VkViewport = .{
            .x = 0.0,
            .y = 0.0,
            .width = @floatFromInt(extent.width),
            .height = @floatFromInt(extent.height),
            .minDepth = 0.0,
            .maxDepth = 1.0,
        };
        const scissor: vk.VkRect2D = .{ .offset = .{ .x = 0, .y = 0 }, .extent = extent };
        vk.vkCmdSetViewportWithCount(self.command_buffer.handle, 1, &viewport);
        vk.vkCmdSetScissorWithCount(self.command_buffer.handle, 1, &scissor);
    }

    fn setColorOutputs(cmd: vk.VkCommandBuffer, dev: Device, comptime count: u32) void {
        const blend_enable: [count]vk.VkBool32 = @splat(vk.VK_FALSE);
        dev.ext.vkCmdSetColorBlendEnableEXT.?(cmd, 0, count, &blend_enable);
        const write_mask: [count]vk.VkColorComponentFlags = @splat(vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT |
            vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT);
        dev.ext.vkCmdSetColorWriteMaskEXT.?(cmd, 0, count, &write_mask);
    }

    pub fn blit(self: *FrameData, target: RenderTarget.Frame, image_idx: u32, swapchain: Swapchain) void {
        const cmd = self.command_buffer.handle;
        transitionImageLayout(
            cmd,
            target.color.handle,
            vk.VK_IMAGE_LAYOUT_GENERAL,
            vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            vk.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT,
            vk.VK_ACCESS_2_TRANSFER_READ_BIT,
            vk.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
            vk.VK_PIPELINE_STAGE_2_BLIT_BIT,
            vk.VK_IMAGE_ASPECT_COLOR_BIT,
        );
        transitionImageLayout(
            cmd,
            swapchain.images[image_idx],
            vk.VK_IMAGE_LAYOUT_UNDEFINED,
            vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            0,
            vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
            vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
            vk.VK_PIPELINE_STAGE_2_BLIT_BIT,
            vk.VK_IMAGE_ASPECT_COLOR_BIT,
        );

        const subresource: vk.VkImageSubresourceLayers = .{
            .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT,
            .mipLevel = 0,
            .baseArrayLayer = 0,
            .layerCount = 1,
        };
        const region: vk.VkImageBlit2 = .{
            .sType = vk.VK_STRUCTURE_TYPE_IMAGE_BLIT_2,
            .srcSubresource = subresource,
            .srcOffsets = .{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = @intCast(target.extent.width), .y = @intCast(target.extent.height), .z = 1 } },
            .dstSubresource = subresource,
            .dstOffsets = .{ .{ .x = 0, .y = 0, .z = 0 }, .{ .x = @intCast(swapchain.extents.width), .y = @intCast(swapchain.extents.height), .z = 1 } },
        };
        const blit_info: vk.VkBlitImageInfo2 = .{
            .sType = vk.VK_STRUCTURE_TYPE_BLIT_IMAGE_INFO_2,
            .srcImage = target.color.handle,
            .srcImageLayout = vk.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
            .dstImage = swapchain.images[image_idx],
            .dstImageLayout = vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            .regionCount = 1,
            .pRegions = &region,
            .filter = vk.VK_FILTER_NEAREST,
        };
        vk.vkCmdBlitImage2(cmd, &blit_info);

        transitionImageLayout(
            cmd,
            swapchain.images[image_idx],
            vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
            vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            vk.VK_ACCESS_2_TRANSFER_WRITE_BIT,
            vk.VK_ACCESS_2_COLOR_ATTACHMENT_READ_BIT | vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
            vk.VK_PIPELINE_STAGE_2_BLIT_BIT,
            vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
            vk.VK_IMAGE_ASPECT_COLOR_BIT,
        );

        const attachment_info: vk.VkRenderingAttachmentInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_RENDERING_ATTACHMENT_INFO,
            .imageView = swapchain.image_views[image_idx],
            .imageLayout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            .loadOp = vk.VK_ATTACHMENT_LOAD_OP_LOAD,
            .storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE,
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
        vk.vkCmdBeginRendering(cmd, &rendering_info);
    }

    pub fn end(self: *FrameData, image_idx: u32, swapchain: Swapchain) !void {
        vk.vkCmdEndRendering(self.command_buffer.handle);

        transitionImageLayout(
            self.command_buffer.handle,
            swapchain.images[image_idx],
            vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
            vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
            vk.VK_ACCESS_2_COLOR_ATTACHMENT_WRITE_BIT,
            0,
            vk.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
            vk.VK_PIPELINE_STAGE_2_BOTTOM_OF_PIPE_BIT,
            vk.VK_IMAGE_ASPECT_COLOR_BIT,
        );

        if (vk.vkEndCommandBuffer(self.command_buffer.handle) != vk.VK_SUCCESS) {
            return error.CannotEndCommandBuffer;
        }
    }
    pub fn bind(self: *FrameData, shader: Shader, dev: Device) void {
        const stage: vk.VkShaderStageFlagBits = @backingInt(shader.stage);
        dev.ext.vkCmdBindShadersEXT.?(self.command_buffer.handle, 1, &stage, &shader.handle);
    }
    pub fn pushConstants(self: *FrameData, shader: Shader, offset: u32, data: []const u8) void {
        vk.vkCmdPushConstants(self.command_buffer.handle, shader.layout, shader.stage.resourceStages(), offset, @intCast(data.len), data.ptr);
    }
    // Push descriptor: le texture finiscono nel command buffer, ai binding 0..textures.len-1 del set 0.
    pub fn bindTextures(self: *FrameData, shader: Shader, textures: []const Texture, sampler: Sampler) void {
        var views: [max_textures]vk.VkImageView = undefined;
        const count = @min(textures.len, max_textures);
        for (textures[0..count], views[0..count]) |texture, *view| {
            view.* = texture.view;
        }
        self.bindImages(shader, views[0..count], &.{}, sampler);
    }
    pub fn bindImages(self: *FrameData, shader: Shader, views: []const vk.VkImageView, storage: []const vk.VkImageView, sampler: Sampler) void {
        var images: [max_textures]vk.VkDescriptorImageInfo = undefined;
        var writes: [max_textures]vk.VkWriteDescriptorSet = undefined;
        const count = @min(views.len + storage.len, max_textures);
        for (images[0..count], writes[0..count], 0..) |*image, *write, i| {
            const sampled = i < views.len;
            image.* = .{
                .sampler = if (sampled) sampler.handle else null,
                .imageView = if (sampled) views[i] else storage[i - views.len],
                .imageLayout = if (sampled) vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL else vk.VK_IMAGE_LAYOUT_GENERAL,
            };
            write.* = .{
                .sType = vk.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
                .dstBinding = @intCast(i),
                .descriptorCount = 1,
                .descriptorType = if (sampled) vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER else vk.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
                .pImageInfo = image,
            };
        }
        vk.vkCmdPushDescriptorSet(self.command_buffer.handle, shader.stage.bindPoint(), shader.layout, 0, @intCast(count), &writes);
    }
    pub fn dispatch(self: *FrameData, x: u32, y: u32, z: u32) void {
        vk.vkCmdDispatch(self.command_buffer.handle, x, y, z);
    }
    pub fn setCullMode(self: *FrameData, mode: CullMode) void {
        vk.vkCmdSetCullMode(self.command_buffer.handle, @backingInt(mode));
    }
    pub fn draw(self: *FrameData, vertex_count: u32) void {
        vk.vkCmdDraw(self.command_buffer.handle, vertex_count, 1, 0, 0);
    }
    pub fn bindVertices(self: *FrameData, buffer: Buffer, dev: Device) void {
        const binding: vk.VkVertexInputBindingDescription2EXT = .{
            .sType = vk.VK_STRUCTURE_TYPE_VERTEX_INPUT_BINDING_DESCRIPTION_2_EXT,
            .binding = 0,
            .stride = @sizeOf(Vertex),
            .inputRate = vk.VK_VERTEX_INPUT_RATE_VERTEX,
            .divisor = 1,
        };
        const attributes = [_]vk.VkVertexInputAttributeDescription2EXT{
            .{
                .sType = vk.VK_STRUCTURE_TYPE_VERTEX_INPUT_ATTRIBUTE_DESCRIPTION_2_EXT,
                .location = 0,
                .binding = 0,
                .format = vk.VK_FORMAT_R32G32B32_SFLOAT,
                .offset = @offsetOf(Vertex, "position"),
            },
            .{
                .sType = vk.VK_STRUCTURE_TYPE_VERTEX_INPUT_ATTRIBUTE_DESCRIPTION_2_EXT,
                .location = 1,
                .binding = 0,
                .format = vk.VK_FORMAT_R32G32B32_SFLOAT,
                .offset = @offsetOf(Vertex, "normal"),
            },
            .{
                .sType = vk.VK_STRUCTURE_TYPE_VERTEX_INPUT_ATTRIBUTE_DESCRIPTION_2_EXT,
                .location = 2,
                .binding = 0,
                .format = vk.VK_FORMAT_R32G32_SFLOAT,
                .offset = @offsetOf(Vertex, "uv"),
            },
        };
        dev.ext.vkCmdSetVertexInputEXT.?(self.command_buffer.handle, 1, &binding, attributes.len, &attributes);
        const offset: vk.VkDeviceSize = 0;
        vk.vkCmdBindVertexBuffers(self.command_buffer.handle, 0, 1, &buffer.handle, &offset);
    }
    pub fn bindIndices(self: *FrameData, buffer: Buffer) void {
        vk.vkCmdBindIndexBuffer(self.command_buffer.handle, buffer.handle, 0, vk.VK_INDEX_TYPE_UINT32);
    }
    pub fn drawIndexed(self: *FrameData, index_count: u32) void {
        vk.vkCmdDrawIndexed(self.command_buffer.handle, index_count, 1, 0, 0, 0);
    }
};

pub fn transitionImageLayout(
    cmd: vk.VkCommandBuffer,
    image: vk.VkImage,
    old_layout: vk.VkImageLayout,
    new_layout: vk.VkImageLayout,
    src_access: vk.VkAccessFlags2,
    dst_access: vk.VkAccessFlags2,
    src_stage: vk.VkPipelineStageFlags2,
    dst_stage: vk.VkPipelineStageFlags2,
    aspect: vk.VkImageAspectFlags,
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
            .aspectMask = aspect,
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
