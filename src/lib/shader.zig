const vk = @import("vulkan");

const std = @import("std");
const io = @import("std").process.Init.io;
pub const Shader = struct {
    path: std.fs.path,
    vk_shader_module: vk.VkShaderModule = null,
    pub fn init(self: *Shader, path: std.fs.path, allocator: std.mem.Allocator) void {
        const shader_data = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(10 * 1024 * 1024));
        defer allocator.free(shader_data);
        _ = self;
    }
};
