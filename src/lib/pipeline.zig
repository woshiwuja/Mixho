const std = @import("std");
const vk = @import("vulkan");
const Shader = @import("./shader.zig").Shader;
pub const Pipeline = struct {
    shader: Shader,
    //   input,
    //   vertex_shader
    //   tesselation
    //   geometry_shader
    //   rasterization
    //   fragment_shader
    //   blend
    pub fn init(self: *Pipeline, allocator: std.mem.Allocator, path: std.fs.path) void {
        _ = allocator;
        self.shader.init(path);
    }
};
