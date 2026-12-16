const vk = @import("vulkan");

const Device = @import("./device.zig").Device;
const std = @import("std");
pub const ShaderStage = enum(u32) {
    fragment = vk.VK_SHADER_STAGE_FRAGMENT_BIT,
    vertex = vk.VK_SHADER_STAGE_VERTEX_BIT,
    compute = vk.VK_SHADER_STAGE_COMPUTE_BIT,

    pub fn resourceStages(self: ShaderStage) vk.VkShaderStageFlags {
        return switch (self) {
            .compute => vk.VK_SHADER_STAGE_COMPUTE_BIT,
            .vertex, .fragment => vk.VK_SHADER_STAGE_ALL_GRAPHICS,
        };
    }

    pub fn bindPoint(self: ShaderStage) vk.VkPipelineBindPoint {
        return switch (self) {
            .compute => vk.VK_PIPELINE_BIND_POINT_COMPUTE,
            .vertex, .fragment => vk.VK_PIPELINE_BIND_POINT_GRAPHICS,
        };
    }
};
pub const max_textures = 8;
const max_group = 4;

pub const Shader = struct {
    path: []const u8,
    entry: [*:0]const u8,
    handle: vk.VkShaderEXT = null,
    stage: ShaderStage = .vertex,
    next_stage: ?ShaderStage = .fragment,
    push_constant_size: u32 = 0,
    texture_count: u32 = 0,
    storage_image_count: u32 = 0,
    group: []const u8 = "",
    layout: vk.VkPipelineLayout = null,
    set_layout: vk.VkDescriptorSetLayout = null,
    pub fn init(self: *Shader, allocator: std.mem.Allocator, io: std.Io, dev: Device) !void {
        var group = [_]*Shader{self};
        try initGroup(&group, allocator, io, dev);
    }

    pub fn initGroup(shaders: []const *Shader, allocator: std.mem.Allocator, io: std.Io, dev: Device) !void {
        if (shaders.len > max_group) return error.TooManyLinkedShaders;
        var codes: [max_group][]align(4) u8 = undefined;
        var loaded: usize = 0;
        defer {
            for (codes[0..loaded]) |code| {
                allocator.free(code);
            }
        }
        var ranges: [max_group]vk.VkPushConstantRange = undefined;
        var infos: [max_group]vk.VkShaderCreateInfoEXT = undefined;
        var handles: [max_group]vk.VkShaderEXT = undefined;
        var layouts_created: usize = 0;
        errdefer {
            for (shaders[0..layouts_created]) |shader| {
                vk.vkDestroyDescriptorSetLayout(dev.logical_device, shader.set_layout, null);
            }
        }
        const flags: vk.VkShaderCreateFlagsEXT = if (shaders.len > 1) vk.VK_SHADER_CREATE_LINK_STAGE_BIT_EXT else 0;
        for (shaders, 0..) |self, i| {
            if (self.stage == .compute and (self.next_stage != null or shaders.len > 1)) {
                return error.ComputeShaderCannotBeLinked;
            }
            codes[i] = try std.Io.Dir.cwd().readFileAllocOptions(io, self.path, allocator, .limited(10 * 1024 * 1024), .of(u32), null);
            loaded += 1;
            ranges[i] = .{
                .stageFlags = self.stage.resourceStages(),
                .offset = 0,
                .size = self.push_constant_size,
            };
            try self.createSetLayout(dev);
            layouts_created += 1;
            infos[i] = .{
                .sType = vk.VK_STRUCTURE_TYPE_SHADER_CREATE_INFO_EXT,
                .flags = flags,
                .stage = @backingInt(self.stage),
                .nextStage = if (self.next_stage) |s| @backingInt(s) else 0,
                .codeType = vk.VK_SHADER_CODE_TYPE_SPIRV_EXT,
                .codeSize = codes[i].len,
                .pCode = codes[i].ptr,
                .pName = self.entry,
                .setLayoutCount = self.setCount(),
                .pSetLayouts = &self.set_layout,
                .pushConstantRangeCount = if (self.push_constant_size > 0) 1 else 0,
                .pPushConstantRanges = &ranges[i],
            };
        }
        if (dev.ext.vkCreateShadersEXT.?(dev.logical_device, @intCast(shaders.len), &infos, null, &handles) != vk.VK_SUCCESS) {
            return error.CannotCreateShader;
        }
        var layouts_done: usize = 0;
        errdefer {
            for (shaders[0..layouts_done]) |shader| {
                vk.vkDestroyPipelineLayout(dev.logical_device, shader.layout, null);
            }
            for (handles[0..shaders.len]) |handle| {
                dev.ext.vkDestroyShaderEXT.?(dev.logical_device, handle, null);
            }
        }
        for (shaders, handles[0..shaders.len], ranges[0..shaders.len]) |self, handle, *range| {
            const layout_info: vk.VkPipelineLayoutCreateInfo = .{
                .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
                .setLayoutCount = self.setCount(),
                .pSetLayouts = &self.set_layout,
                .pushConstantRangeCount = if (self.push_constant_size > 0) 1 else 0,
                .pPushConstantRanges = range,
            };
            if (vk.vkCreatePipelineLayout(dev.logical_device, &layout_info, null, &self.layout) != vk.VK_SUCCESS) {
                return error.CannotCreatePipelineLayout;
            }
            layouts_done += 1;
            self.handle = handle;
        }
    }

    fn setCount(self: *const Shader) u32 {
        return if (self.texture_count + self.storage_image_count > 0) 1 else 0;
    }

    fn createSetLayout(self: *Shader, dev: Device) !void {
        const count = self.texture_count + self.storage_image_count;
        if (count > max_textures) return error.TooManyTextures;
        var bindings: [max_textures]vk.VkDescriptorSetLayoutBinding = undefined;
        for (bindings[0..count], 0..) |*binding, i| {
            binding.* = .{
                .binding = @intCast(i),
                .descriptorType = if (i < self.texture_count) vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER else vk.VK_DESCRIPTOR_TYPE_STORAGE_IMAGE,
                .descriptorCount = 1,
                .stageFlags = self.stage.resourceStages(),
            };
        }
        const set_layout_info: vk.VkDescriptorSetLayoutCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
            .flags = vk.VK_DESCRIPTOR_SET_LAYOUT_CREATE_PUSH_DESCRIPTOR_BIT,
            .bindingCount = count,
            .pBindings = &bindings,
        };
        if (vk.vkCreateDescriptorSetLayout(dev.logical_device, &set_layout_info, null, &self.set_layout) != vk.VK_SUCCESS) {
            return error.CannotCreateDescriptorSetLayout;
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
