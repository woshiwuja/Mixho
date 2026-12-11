const std = @import("std");
const Device = @import("./device.zig").Device;
const vk = @import("vulkan");
const Shader = @import("./shader.zig").Shader;

pub const Pipeline = struct {
    shader: Shader,
    vert_entry: [*:0]const u8 = "vertMain",
    frag_entry: [*:0]const u8 = "fragMain",
    topology: vk.VkPrimitiveTopology = vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
    polygon_mode: vk.VkPolygonMode = vk.VK_POLYGON_MODE_FILL,
    cull_mode: vk.VkCullModeFlags = vk.VK_CULL_MODE_BACK_BIT,
    front_face: vk.VkFrontFace = vk.VK_FRONT_FACE_CLOCKWISE,
    line_width: f32 = 1.0,
    samples: vk.VkSampleCountFlagBits = vk.VK_SAMPLE_COUNT_1_BIT,
    blend: bool = false,

    layout: vk.VkPipelineLayout = null,
    handle: vk.VkPipeline = null,

    pub fn init(self: *Pipeline, allocator: std.mem.Allocator, io: std.Io, dev: Device, color_format: vk.VkFormat) !void {
        try self.shader.init(allocator, io, dev);

        defer self.shader.deinit(dev);

        const stages = [_]vk.VkPipelineShaderStageCreateInfo{
            .{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
                .module = self.shader.module,
                .stage = vk.VK_SHADER_STAGE_VERTEX_BIT,
                .pName = self.vert_entry,
            },
            .{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,
                .module = self.shader.module,
                .stage = vk.VK_SHADER_STAGE_FRAGMENT_BIT,
                .pName = self.frag_entry,
            },
        };

        const dynamic_states = [_]vk.VkDynamicState{
            vk.VK_DYNAMIC_STATE_VIEWPORT,
            vk.VK_DYNAMIC_STATE_SCISSOR,
        };
        const dynamic_state: vk.VkPipelineDynamicStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO,
            .dynamicStateCount = dynamic_states.len,
            .pDynamicStates = &dynamic_states,
        };

        const vertex_input: vk.VkPipelineVertexInputStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
        };
        const input_assembly: vk.VkPipelineInputAssemblyStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
            .topology = self.topology,
            .primitiveRestartEnable = vk.VK_FALSE,
        };
        const viewport_state: vk.VkPipelineViewportStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
            .viewportCount = 1,
            .scissorCount = 1,
        };
        const rasterizer: vk.VkPipelineRasterizationStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
            .depthClampEnable = vk.VK_FALSE,
            .rasterizerDiscardEnable = vk.VK_FALSE,
            .polygonMode = self.polygon_mode,
            .cullMode = self.cull_mode,
            .frontFace = self.front_face,
            .depthBiasEnable = vk.VK_FALSE,
            .lineWidth = self.line_width,
        };
        const multisampling: vk.VkPipelineMultisampleStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
            .rasterizationSamples = self.samples,
            .sampleShadingEnable = vk.VK_FALSE,
        };
        const color_blend_attachment: vk.VkPipelineColorBlendAttachmentState = .{
            .blendEnable = if (self.blend) vk.VK_TRUE else vk.VK_FALSE,
            .srcColorBlendFactor = vk.VK_BLEND_FACTOR_SRC_ALPHA,
            .dstColorBlendFactor = vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
            .colorBlendOp = vk.VK_BLEND_OP_ADD,
            .srcAlphaBlendFactor = vk.VK_BLEND_FACTOR_ONE,
            .dstAlphaBlendFactor = vk.VK_BLEND_FACTOR_ZERO,
            .alphaBlendOp = vk.VK_BLEND_OP_ADD,
            .colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT | vk.VK_COLOR_COMPONENT_G_BIT |
                vk.VK_COLOR_COMPONENT_B_BIT | vk.VK_COLOR_COMPONENT_A_BIT,
        };
        const color_blending: vk.VkPipelineColorBlendStateCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
            .logicOpEnable = vk.VK_FALSE,
            .logicOp = vk.VK_LOGIC_OP_COPY,
            .attachmentCount = 1,
            .pAttachments = &color_blend_attachment,
        };

        const layout_info: vk.VkPipelineLayoutCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
        };
        if (vk.vkCreatePipelineLayout(dev.logical_device, &layout_info, null, &self.layout) != vk.VK_SUCCESS) {
            return error.CantCreatePipelineLayout;
        }
        errdefer vk.vkDestroyPipelineLayout(dev.logical_device, self.layout, null);

        const rendering_info: vk.VkPipelineRenderingCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
            .colorAttachmentCount = 1,
            .pColorAttachmentFormats = &color_format,
        };
        const pipeline_info: vk.VkGraphicsPipelineCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
            .pNext = &rendering_info,
            .stageCount = stages.len,
            .pStages = &stages,
            .pVertexInputState = &vertex_input,
            .pInputAssemblyState = &input_assembly,
            .pViewportState = &viewport_state,
            .pRasterizationState = &rasterizer,
            .pMultisampleState = &multisampling,
            .pColorBlendState = &color_blending,
            .pDynamicState = &dynamic_state,
            .layout = self.layout,
            .renderPass = null,
        };
        if (vk.vkCreateGraphicsPipelines(dev.logical_device, null, 1, &pipeline_info, null, &self.handle) != vk.VK_SUCCESS) {
            return error.CantCreateGraphicsPipeline;
        }
    }

    pub fn deinit(self: *Pipeline, dev: Device) void {
        vk.vkDestroyPipeline(dev.logical_device, self.handle, null);
        vk.vkDestroyPipelineLayout(dev.logical_device, self.layout, null);
    }
};
