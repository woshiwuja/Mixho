pub const core = @import("lib/core.zig");
pub const window = @import("lib/window.zig");
pub const device = @import("lib/device.zig");
pub const presentation = @import("lib/presentation.zig");
pub const command = @import("lib/command.zig");
pub const queue = @import("lib/queue.zig");
pub const shader = @import("lib/shader.zig");
pub const buffer = @import("lib/buffer.zig");
pub const camera = @import("lib/camera.zig");
pub const common = @import("lib/common.zig");
pub const imgui = @import("lib/imgui.zig");
pub const event = @import("lib/event.zig");
pub const render = @import("lib/render.zig");
pub const texture = @import("lib/texture.zig");
pub const model = @import("lib/model.zig");
pub const ecs = @import("lib/ecs.zig");
pub const transform = @import("lib/transform.zig");

test "jolt: registrazione tipi e shape" {
    const jolt = @import("jolt");
    jolt.JPH_RegisterDefaultAllocator();
    jolt.JPH_CreateFactory();
    defer jolt.JPH_DestroyFactory();
    jolt.JPH_RegisterTypes();
    defer jolt.JPH_UnregisterTypes();
    const sphere = jolt.JPH_SphereShape_Create(1.0);
    try @import("std").testing.expect(sphere != null);
    jolt.JPH_Shape_Destroy(@ptrCast(sphere));
}
