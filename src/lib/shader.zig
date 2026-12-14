const vk = @import("vulkan");

const Device = @import("./device.zig").Device;
const std = @import("std");
pub const ShaderStage = enum(u32) {
    fragment = vk.VK_SHADER_STAGE_FRAGMENT_BIT,
    vertex = vk.VK_SHADER_STAGE_VERTEX_BIT,
};
pub const max_textures = 8;

pub const Shader = struct {
    path: []const u8,
    entry: [*:0]const u8,
    handle: vk.VkShaderEXT = null,
    stage: ShaderStage = .vertex,
    next_stage: ?ShaderStage = .fragment,
    push_constant_size: u32 = 0,
    texture_count: u32 = 0,
    layout: vk.VkPipelineLayout = null,
    set_layout: vk.VkDescriptorSetLayout = null,
    pub fn init(self: *Shader, allocator: std.mem.Allocator, io: std.Io, dev: Device) !void {
        const shader_data = try std.Io.Dir.cwd().readFileAllocOptions(io, self.path, allocator, .limited(10 * 1024 * 1024), .of(u32), null);
        defer allocator.free(shader_data);

        const push_constant_range: vk.VkPushConstantRange = .{
            .stageFlags = vk.VK_SHADER_STAGE_ALL_GRAPHICS,
            .offset = 0,
            .size = self.push_constant_size,
        };
        const range_count: u32 = if (self.push_constant_size > 0) 1 else 0;

        if (self.texture_count > max_textures) return error.TooManyTextures;
        var bindings: [max_textures]vk.VkDescriptorSetLayoutBinding = undefined;
        for (bindings[0..self.texture_count], 0..) |*binding, i| {
            binding.* = .{
                .binding = @intCast(i),
                .descriptorType = vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
                .descriptorCount = 1,
                .stageFlags = vk.VK_SHADER_STAGE_ALL_GRAPHICS,
            };
        }
        const set_layout_info: vk.VkDescriptorSetLayoutCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .flags = vk.VK_DESCRIPTOR_SET_LAYOUT_CREATE_PUSH_DESCRIPTOR_BIT,
            .bindingCount = self.texture_count,
            .pBindings = &bindings,
        };
        if (vk.vkCreateDescriptorSetLayout(dev.logical_device, &set_layout_info, null, &self.set_layout) != vk.VK_SUCCESS) {
            return error.CannotCreateDescriptorSetLayout;
        }
        errdefer vk.vkDestroyDescriptorSetLayout(dev.logical_device, self.set_layout, null);
        const set_count: u32 = if (self.texture_count > 0) 1 else 0;

        const creation_info: vk.VkShaderCreateInfoEXT = .{
            .sType = vk.VK_STRUCTURE_TYPE_SHADER_CREATE_INFO_EXT,
            .stage = @backingInt(self.stage),
            .nextStage = if (self.next_stage) |s| @backingInt(s) else 0,
            .codeType = vk.VK_SHADER_CODE_TYPE_SPIRV_EXT,
            .codeSize = shader_data.len,
            .pCode = shader_data.ptr,
            .pName = self.entry,
            .setLayoutCount = set_count,
            .pSetLayouts = &self.set_layout,
            .pushConstantRangeCount = range_count,
            .pPushConstantRanges = &push_constant_range,
        };
        if (dev.ext.vkCreateShadersEXT.?(dev.logical_device, 1, &creation_info, null, &self.handle) != vk.VK_SUCCESS) {
            return error.CannotCreateShader;
        }
        errdefer dev.ext.vkDestroyShaderEXT.?(dev.logical_device, self.handle, null);

        const layout_info: vk.VkPipelineLayoutCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
            .setLayoutCount = set_count,
            .pSetLayouts = &self.set_layout,
            .pushConstantRangeCount = range_count,
            .pPushConstantRanges = &push_constant_range,
        };
        if (vk.vkCreatePipelineLayout(dev.logical_device, &layout_info, null, &self.layout) != vk.VK_SUCCESS) {
            return error.CannotCreatePipelineLayout;
        }
    }
    pub fn deinit(self: *Shader, dev: Device) void {
        dev.ext.vkDestroyShaderEXT.?(dev.logical_device, self.handle, null);
        vk.vkDestroyPipelineLayout(dev.logical_device, self.layout, null);
        vk.vkDestroyDescriptorSetLayout(dev.logical_device, self.set_layout, null);
        self.handle = null;
        self.layout = null;
        self.set_layout = null;
    }
};
