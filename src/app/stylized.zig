const std = @import("std");
const mx = @import("Mixho");
const ig = @import("imgui");
const za = @import("zalgebra");
const App = @import("app.zig").App;

pub const SceneParams = extern struct {
    view_proj: mx.common.Mat4 = identity,
    view: mx.common.Mat4 = identity,
    light_dir: [3]f32 = .{ -0.4, -0.8, -0.5 },
    ambient: f32 = 0.15,
};

pub const CompositeParams = extern struct {
    shadow_tint: [3]f32 = .{ 0.45, 0.5, 0.8 },
    levels: f32 = 3,
    dark_color: [3]f32 = .{ 0.05, 0.05, 0.12 },
    depth_edge: f32 = 0.1,
    normal_edge: f32 = 0.3,
    dither_mode: u32 = 0,
    near: f32 = 0.1,
    far: f32 = 100.0,
    yaw: f32 = 0,
    pitch: f32 = 0,
    tan_half_fov: f32 = 0.577,
    _pad: f32 = 0,
};

pub const identity: mx.common.Mat4 = .{
    .{ 1, 0, 0, 0 },
    .{ 0, 1, 0, 0 },
    .{ 0, 0, 1, 0 },
    .{ 0, 0, 0, 1 },
};

pub const scene_shaders: []const []const u8 = &.{ "scene_vert", "scene_frag" };

pub const Stylized = struct {
    scene: SceneParams = .{},
    composite: CompositeParams = .{},

    pub fn addShaders(core: *mx.core.Core) !void {
        try App.addShaders(core, "scene", "zig-out/shaders/stylized_scene.spv", mx.render.model_size + @sizeOf(SceneParams), 1);
        try core.shaders.put(core.allocator, "composite", .{
            .path = "zig-out/shaders/stylized_composite.spv",
            .entry = "compMain",
            .stage = .compute,
            .next_stage = null,
            .push_constant_size = @sizeOf(CompositeParams),
            .texture_count = 4,
            .storage_image_count = 1,
        });
    }

    pub fn spawn(self: *Stylized, world: *mx.ecs.World) !void {
        const post = try world.new();
        try world.add(post, mx.render.Renderable{
            .shaders = &.{"composite"},
            .push_constants = std.mem.asBytes(&self.composite),
        });
        try world.add(post, mx.render.PostProcess{});
        _ = try world.addSystem(.ui, panelSystem, mx.ecs.Q);
        _ = try world.addSystem(.postupdate, cameraSystem, mx.camera.query);
    }

    pub fn update(self: *Stylized, camera: mx.camera.Camera, position: za.Vec3, aspect: f32) void {
        self.composite.near = camera.near;
        self.composite.far = camera.far;
        self.composite.yaw = camera.yaw;
        self.composite.pitch = camera.pitch;
        self.composite.tan_half_fov = @tan(camera.fov * 0.5);
        self.scene.view_proj = camera.view_projection(position, aspect);
        self.scene.view = camera.view(position).data;
    }

    pub fn sceneRenderable(self: *Stylized) mx.render.Renderable {
        return .{ .shaders = scene_shaders, .push_constants = std.mem.asBytes(&self.scene) };
    }

    pub fn panel(self: *Stylized) void {
        const comp = &self.composite;
        _ = ig.igBegin("Stylized", null, ig.ImGuiWindowFlags_AlwaysAutoResize);
        ig.igSeparatorText("Scene");
        _ = ig.igDragFloat3("light dir", &self.scene.light_dir, 0.01, -1, 1, "%.2f", 0);
        _ = ig.igDragFloat("ambient", &self.scene.ambient, 0.005, 0, 1, "%.3f", ig.ImGuiSliderFlags_AlwaysClamp);
        ig.igSeparatorText("Composite");
        _ = ig.igDragFloat("levels", &comp.levels, 0.05, 2, 16, "%.0f", ig.ImGuiSliderFlags_AlwaysClamp);
        _ = ig.igColorEdit3("shadow tint", &comp.shadow_tint, 0);
        _ = ig.igColorEdit3("dark color", &comp.dark_color, 0);
        _ = ig.igDragFloat("depth edge", &comp.depth_edge, 0.005, 0, 2, "%.3f", ig.ImGuiSliderFlags_AlwaysClamp);
        _ = ig.igDragFloat("normal edge", &comp.normal_edge, 0.005, 0, 2, "%.3f", ig.ImGuiSliderFlags_AlwaysClamp);
        if (ig.igRadioButton_Bool("bayer", comp.dither_mode == 0)) {
            comp.dither_mode = 0;
        }
        ig.igSameLine(0, -1);
        if (ig.igRadioButton_Bool("lines", comp.dither_mode == 1)) {
            comp.dither_mode = 1;
        }
        ig.igEnd();
    }

    // ponytail: uses the first camera, add an active-camera marker when there are several.
    fn cameraSystem(world: *mx.ecs.World, it: *mx.ecs.World.Iterator) !void {
        const e = it.next() orelse return;
        const app = App.fromWorld(world);
        const extents = app.core.presentation.render_target.extent;
        const aspect = @as(f32, @floatFromInt(extents.width)) / @as(f32, @floatFromInt(@max(extents.height, 1)));
        app.stylized.update(world.get(mx.camera.Camera, e).?.*, world.get(mx.transform.Transform, e).?.position, aspect);
    }

    fn panelSystem(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        App.fromWorld(world).stylized.panel();
    }
};
