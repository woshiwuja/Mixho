const mx = @import("Mixho");
const za = @import("zalgebra");
const stylized = @import("stylized.zig");

pub const Knight = struct {
    pub fn spawn(_: *Knight, world: *mx.ecs.World, style: *stylized.Stylized) !void {
        const entity = world.new();
        try world.add(entity, style.sceneRenderable());
        try world.add(entity, mx.model.ModelSource{ .path = "zig-out/models/knight_statue.glb" });
        try world.add(entity, mx.transform.Transform{ .position = za.Vec3.new(1.7, -0.72, -2.5) });
        try world.add(entity, mx.transform.Velocity{});
    }
};
