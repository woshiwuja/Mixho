const za = @import("zalgebra");
const ecs = @import("./ecs.zig");
const Core = @import("./core.zig").Core;
const ig = @import("imgui");

pub const Transform = struct {
    position: za.Vec3 = za.Vec3.zero(),
    rotation: za.Vec3 = za.Vec3.zero(),
    scale: za.Vec3 = za.Vec3.one(),

    pub fn matrix(self: Transform) za.Mat4 {
        return za.Mat4.fromTranslate(self.position)
            .mul(za.Mat4.fromEulerAngles(self.rotation))
            .mul(za.Mat4.fromScale(self.scale));
    }
};
pub const Velocity = struct {
    value: za.Vec3 = za.Vec3.zero(),
};

pub const move_query = ecs.Q.with(Transform).with(Velocity);

pub fn moveSystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
    const core: *Core = @ptrCast(@alignCast(world.ctx.?));
    while (it.next()) |e| {
        const t = world.get(Transform, e).?;
        const v = world.get(Velocity, e).?;
        t.position = t.position.add(v.value.scale(core.delta_time));
    }
}

pub fn moveUI(world: *ecs.World, it: *ecs.World.Iterator) !void {
    _ = ig.igBegin("Move", null, 0);
    while (it.next()) |e| {
        const t = world.get(Transform, e).?;
        const v = world.get(Velocity, e).?;
        ig.igPushID_Int(@intCast(e.id));
        ig.igText("Entity %u", @as(c_uint, e.id));
        _ = ig.igDragFloat3("position", &t.position.data, 0.01, 0, 0, "%.2f", 0);
        _ = ig.igDragFloat3("rotation", &t.rotation.data, 0.01, 0, 0, "%.2f", 0);
        _ = ig.igDragFloat3("scale", &t.scale.data, 0.01, 0, 0, "%.2f", 0);
        _ = ig.igDragFloat3("velocity", &v.value.data, 0.01, 0, 0, "%.2f", 0);
        ig.igSeparator();
        ig.igPopID();
    }
    ig.igEnd();
}
