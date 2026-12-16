const std = @import("std");
const cmd = @import("command.zig");
const Texture = @import("texture.zig").Texture;
const Model = @import("model.zig").Model;
const ecs = @import("ecs.zig");
const Core = @import("core.zig").Core;
const Transform = @import("transform.zig").Transform;
// Push constants delle entità con Model: [0, model_size) è la matrice model dal Transform,
// Renderable.push_constants segue a offset model_size.
pub const model_size = @sizeOf([4][4]f32);

pub const Renderable = struct {
    shaders: []const []const u8,
    push_constants: []const u8 = &.{},
    cull_mode: cmd.CullMode = .back,
};

pub const PostProcess = struct {};

pub const RenderQuery = ecs.Q.with(Renderable).with(Model).with(Transform).without(PostProcess);
pub const PostProcessQuery = ecs.Q.with(Renderable).with(PostProcess);

fn bindShaders(core: *Core, frame: *cmd.FrameData, renderable: *const Renderable, model: []const u8) !cmd.Shader {
    for (renderable.shaders) |name| {
        frame.bind(core.shaders.get(name) orelse return error.ShaderNotFound, core.device);
    }
    const shader = core.shaders.get(renderable.shaders[0]).?;
    frame.pushConstants(shader, 0, model);
    if (renderable.push_constants.len > 0) {
        frame.pushConstants(shader, model_size, renderable.push_constants);
    }
    frame.setCullMode(renderable.cull_mode);
    return shader;
}

pub fn system(world: *ecs.World, it: *ecs.World.Iterator) !void {
    const core: *Core = @ptrCast(@alignCast(world.ctx.?));
    const frame = &core.frame_data[core.current_frame];
    while (it.next()) |e| {
        const model = world.get(Transform, e).?.matrix();
        const shader = try bindShaders(core, frame, world.get(Renderable, e).?, std.mem.asBytes(&model.data));
        for (world.get(Model, e).?.meshes) |mesh| {
            if (mesh.texture) |texture| {
                frame.bindTextures(shader, &.{texture}, core.sampler);
            }
            if (mesh.vertex_buffer) |vertices| {
                frame.bindVertices(vertices, core.device);
            }
            if (mesh.index_buffer) |indices| {
                frame.bindIndices(indices);
                frame.drawIndexed(mesh.index_count);
            } else {
                frame.draw(mesh.vertex_count);
            }
        }
    }
}

pub fn postProcessSystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
    const core: *Core = @ptrCast(@alignCast(world.ctx.?));
    const frame = &core.frame_data[core.current_frame];
    const gbuffer = core.presentation.gbuffers[core.current_frame].views();
    const target = core.presentation.render_target.frame(core.current_frame);
    const groups_x = (target.extent.width + 7) / 8;
    const groups_y = (target.extent.height + 7) / 8;
    while (it.next()) |e| {
        const renderable = world.get(Renderable, e).?;
        const shader = core.shaders.get(renderable.shaders[0]) orelse return error.ShaderNotFound;
        frame.bind(shader, core.device);
        if (renderable.push_constants.len > 0) {
            frame.pushConstants(shader, 0, renderable.push_constants);
        }
        frame.bindImages(shader, &gbuffer, &.{target.color.view}, core.sampler);
        frame.dispatch(groups_x, groups_y, 1);
    }
}
