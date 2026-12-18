const mx = @import("Mixho");
const za = @import("zalgebra");
const jph = mx.physics.jph;
const stylized = @import("stylized.zig");

pub const Knight = struct {
    pub fn spawn(_: *Knight, world: *mx.ecs.World, style: *stylized.Stylized) !void {
        const entity = try world.new();
        const pos = za.Vec3.new(0, 5, 0);

        const half: jph.JPH_Vec3 = .{ .x = 0.3, .y = 0.9, .z = 0.3 };
        const shape = jph.JPH_BoxShape_Create(&half, 0.05) orelse return error.ShapeCreateFailed;
        const rpos: jph.JPH_RVec3 = .{ .x = pos.x(), .y = pos.y(), .z = pos.z() };
        const rot: jph.JPH_Quat = .{ .x = 0, .y = 0, .z = 0, .w = 1 };
        const settings = jph.JPH_BodyCreationSettings_Create3(
            @ptrCast(shape),
            &rpos,
            &rot,
            jph.JPH_MotionType_Dynamic,
            @backingInt(mx.physics.ObjectLayer.moving),
        ) orelse return error.BodySettingsCreateFailed;

        try world.add(entity, style.sceneRenderable());
        try world.add(entity, mx.model.ModelSource{ .path = "zig-out/models/knight_statue.glb" });
        try world.add(entity, mx.transform.Transform{ .position = pos });
        try world.add(entity, mx.transform.Velocity{});
        try world.add(entity, mx.physics.BodySettings{ .handle = settings });
    }
};
