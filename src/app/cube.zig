const std = @import("std");
const mx = @import("Mixho");
const stylized = @import("stylized.zig");

const vertices = blk: {
    const faces = [_]struct { n: [3]f32, u: [3]f32, v: [3]f32 }{
        .{ .n = .{ 1, 0, 0 }, .u = .{ 0, 0, -1 }, .v = .{ 0, 1, 0 } },
        .{ .n = .{ -1, 0, 0 }, .u = .{ 0, 0, 1 }, .v = .{ 0, 1, 0 } },
        .{ .n = .{ 0, 1, 0 }, .u = .{ 1, 0, 0 }, .v = .{ 0, 0, -1 } },
        .{ .n = .{ 0, -1, 0 }, .u = .{ 1, 0, 0 }, .v = .{ 0, 0, 1 } },
        .{ .n = .{ 0, 0, 1 }, .u = .{ 1, 0, 0 }, .v = .{ 0, 1, 0 } },
        .{ .n = .{ 0, 0, -1 }, .u = .{ -1, 0, 0 }, .v = .{ 0, 1, 0 } },
    };
    const corners = [_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } };
    var out: [24]mx.buffer.Vertex = undefined;
    for (faces, 0..) |f, i| {
        for (corners, 0..) |c, j| {
            var p: [3]f32 = undefined;
            for (0..3) |k| {
                p[k] = 0.5 * (f.n[k] + c[0] * f.u[k] + c[1] * f.v[k]);
            }
            out[i * 4 + j] = .{ .position = p, .normal = f.n, .uv = .{ (c[0] + 1) / 2, (1 - c[1]) / 2 } };
        }
    }
    break :blk out;
};

const indices = blk: {
    var out: [36]u32 = undefined;
    for (0..6) |i| {
        const b: u32 = @intCast(i * 4);
        out[i * 6 ..][0..6].* = .{ b, b + 1, b + 2, b, b + 2, b + 3 };
    }
    break :blk out;
};

pub const Cube = struct {
    params: stylized.SceneParams = .{},

    pub fn spawn(self: *Cube, core: *mx.core.Core) !void {
        const entity = core.world.new();
        try core.world.add(entity, mx.render.Renderable{
            .shaders = stylized.scene_shaders,
            .push_constants = std.mem.asBytes(&self.params),
        });
        try core.world.add(entity, try model(core));
    }

    fn model(core: *mx.core.Core) !mx.model.Model {
        const dev = core.device;
        var mesh: mx.model.Mesh = .{ .index_count = indices.len, .vertex_count = vertices.len };
        errdefer mesh.deinit(dev);
        mesh.vertex_buffer = .{ .usage = .vertex };
        try mesh.vertex_buffer.?.initDeviceLocal(dev, core.queue, std.mem.sliceAsBytes(&vertices));
        mesh.index_buffer = .{ .usage = .index };
        try mesh.index_buffer.?.initDeviceLocal(dev, core.queue, std.mem.sliceAsBytes(&indices));
        mesh.texture = .{};
        try mesh.texture.?.init(dev, core.queue, &.{ 230, 120, 60, 255 }, 1, 1);
        const meshes = try core.allocator.alloc(mx.model.Mesh, 1);
        meshes[0] = mesh;
        return .{ .meshes = meshes };
    }
};
