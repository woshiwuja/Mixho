const std = @import("std");
const mx = @import("Mixho");
const Stylized = @import("stylized.zig").Stylized;
const Cube = @import("cube.zig").Cube;
const Knight = @import("knight.zig").Knight;
const transform = mx.transform;

pub const App = struct {
    core: mx.core.Core = undefined,
    gpa: std.mem.Allocator,
    stylized: Stylized = .{},
    cube: Cube = .{},
    knight: Knight = .{},

    pub fn init(self: *App) !void {
        try Stylized.addShaders(&self.core);
        try self.core.init();

        try self.cube.spawn(&self.core);
        try self.knight.spawn(&self.core.world);
        try self.stylized.spawn(&self.core.world);

        _ = try self.core.world.addSystem(.ui, cameraPanel, mx.ecs.Q);
        _ = try self.core.world.addSystem(.ui, renderTargetPanel, mx.ecs.Q);
        _ = try self.core.world.addSystem(.ui, statsPanel, mx.ecs.Q);
        _ = try self.core.world.addSystem(.update, transform.moveSystem, transform.move_query);
        _ = try self.core.world.addSystem(.ui, transform.moveUI, transform.move_query);
    }

    pub fn run(self: *App) !void {
        while (self.core.running) {
            self.core.poll();
            const extents = self.core.presentation.swapchain.extents;
            const aspect = @as(f32, @floatFromInt(extents.width)) / @as(f32, @floatFromInt(@max(extents.height, 1)));
            self.stylized.updateScene(&self.cube.params, self.core.camera, aspect);
            self.stylized.updateScene(&self.knight.params, self.core.camera, aspect);
            self.stylized.update(self.core.camera);
            try self.core.update();
        }
    }

    pub fn deinit(self: *App) void {
        self.core.device.wait_idle();
        self.core.deinit();
    }

    pub fn fromWorld(world: *mx.ecs.World) *App {
        const core: *mx.core.Core = @ptrCast(@alignCast(world.ctx.?));
        return @fieldParentPtr("core", core);
    }

    pub fn addShaders(core: *mx.core.Core, comptime name: []const u8, path: []const u8, push_constant_size: u32, texture_count: u32) !void {
        try core.shaders.put(core.allocator, name ++ "_vert", .{
            .path = path,
            .entry = "vertMain",
            .group = name,
            .stage = .vertex,
            .next_stage = .fragment,
            .push_constant_size = push_constant_size,
            .texture_count = texture_count,
        });
        try core.shaders.put(core.allocator, name ++ "_frag", .{
            .path = path,
            .entry = "fragMain",
            .group = name,
            .stage = .fragment,
            .next_stage = null,
            .push_constant_size = push_constant_size,
            .texture_count = texture_count,
        });
    }

    fn cameraPanel(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        fromWorld(world).core.camera.panel();
    }

    fn renderTargetPanel(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        fromWorld(world).core.presentation.render_target.panel();
    }

    fn statsPanel(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        fromWorld(world).core.statsPanel();
    }
};
