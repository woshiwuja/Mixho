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
        const io = std.process.Init.io;
        const shader_data = try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(10 * 1024 * 1024));
        defer allocator.free(shader_data);

        self.shader.init(path);
    }
};
