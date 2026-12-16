const std = @import("std");
const mx = @import("Mixho");
const stylized = @import("stylized.zig");

pub const Knight = struct {
    params: stylized.SceneParams = .{
        .model = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 }, .{ 1.7, -0.72, -2.5, 1 } },
    },

    pub fn spawn(self: *Knight, world: *mx.ecs.World) !void {
        const entity = world.new();
        try world.add(entity, mx.render.Renderable{
            .shaders = stylized.scene_shaders,
            .push_constants = std.mem.asBytes(&self.params),
        });
        try world.add(entity, mx.model.ModelSource{ .path = "zig-out/models/knight_statue.glb" });
        try world.add(entity, mx.transform.Transform{});
        try world.add(entity, mx.transform.Velocity{});
    }
};
