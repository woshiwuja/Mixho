const vk = @import("vulkan");

const Device = @import("./device.zig").Device;
const std = @import("std");
pub const Shader = struct {
    path: []const u8,
    module: vk.VkShaderModule = null,
    pub fn init(self: *Shader, allocator: std.mem.Allocator, io: std.Io, dev: Device) !void {
        const shader_data = try std.Io.Dir.cwd().readFileAllocOptions(io, self.path, allocator, .limited(10 * 1024 * 1024), .of(u32), null);
        defer allocator.free(shader_data);

        const creation_info: vk.VkShaderModuleCreateInfo = .{
            .codeSize = shader_data.len,
            .pCode = @ptrCast(shader_data.ptr),
            .sType = vk.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        };
        const res = vk.vkCreateShaderModule(dev.logical_device, &creation_info, null, &self.module);
        if (res != vk.VK_SUCCESS) {
            return error.CantCreateShaderModule;
        }
    }
    pub fn deinit(self: *Shader, dev: Device) void {
        vk.vkDestroyShaderModule(dev.logical_device, self.module, null);
        self.module = null;
    }
};
