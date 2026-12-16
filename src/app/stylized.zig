const std = @import("std");
const mx = @import("Mixho");
const ig = @import("imgui");
const App = @import("app.zig").App;

pub const SceneParams = extern struct {
    view_proj: mx.common.Mat4 = identity,
    view: mx.common.Mat4 = identity,
    model: mx.common.Mat4 = identity,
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
};

pub const identity: mx.common.Mat4 = .{
    .{ 1, 0, 0, 0 },
    .{ 0, 1, 0, 0 },
    .{ 0, 0, 1, 0 },
    .{ 0, 0, 0, 1 },
};

pub const scene_shaders: []const []const u8 = &.{ "scene_vert", "scene_frag" };

pub const Stylized = struct {
    light_dir: [3]f32 = .{ -0.4, -0.8, -0.5 },
    ambient: f32 = 0.15,
    composite: CompositeParams = .{},

    pub fn addShaders(core: *mx.core.Core) !void {
        try App.addShaders(core, "scene", "zig-out/shaders/stylized_scene.spv", @sizeOf(SceneParams), 1);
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
        const post = world.new();
        try world.add(post, mx.render.Renderable{
            .shaders = &.{"composite"},
            .push_constants = std.mem.asBytes(&self.composite),
        });
        try world.add(post, mx.render.PostProcess{});
        _ = try world.addSystem(.ui, panelSystem, mx.ecs.Q);
    }

    pub fn update(self: *Stylized, camera: mx.camera.Camera) void {
        self.composite.near = camera.near;
        self.composite.far = camera.far;
    }

    pub fn updateScene(self: Stylized, params: *SceneParams, camera: mx.camera.Camera, aspect: f32) void {
        params.view_proj = camera.view_projection(aspect);
        params.view = camera.view().data;
        params.light_dir = self.light_dir;
        params.ambient = self.ambient;
    }

    pub fn panel(self: *Stylized) void {
        const comp = &self.composite;
        _ = ig.igBegin("Stylized", null, ig.ImGuiWindowFlags_AlwaysAutoResize);
        ig.igSeparatorText("Scene");
        _ = ig.igDragFloat3("light dir", &self.light_dir, 0.01, -1, 1, "%.2f", 0);
        _ = ig.igDragFloat("ambient", &self.ambient, 0.005, 0, 1, "%.3f", ig.ImGuiSliderFlags_AlwaysClamp);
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

    fn panelSystem(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        App.fromWorld(world).stylized.panel();
    }
};
