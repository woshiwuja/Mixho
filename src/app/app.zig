const std = @import("std");
const mx = @import("Mixho");
const Stylized = @import("stylized.zig").Stylized;
const Cube = @import("cube.zig").Cube;
const Knight = @import("knight.zig").Knight;
const Level = @import("level.zig").Level;
const transform = mx.transform;

pub const App = struct {
    core: mx.core.Core = undefined,
    gpa: std.mem.Allocator,
    stylized: Stylized = .{},
    cube: Cube = .{},
    knight: Knight = .{},
    level: Level = .{},

    pub fn init(self: *App) !void {
        try Stylized.addShaders(&self.core);
        try Level.addShaders(&self.core);
        try self.core.init();
        try self.level.spawn(&self.core, "assets/levels/01.lvl", "01");
        const camera = try self.core.world.new();
        try self.core.world.add(camera, mx.camera.Camera{ .target = .{ 0.9, 0.5, 0 }, .distance = 5, .pitch = -0.2 });
        try self.core.world.add(camera, mx.transform.Transform{});

        try self.cube.spawn(&self.core, &self.stylized);
        try self.knight.spawn(&self.core.world, &self.stylized);
        try self.stylized.spawn(&self.core.world);

        _ = try self.core.world.addSystem(.ui, mx.camera.panelSystem, mx.camera.query);
        _ = try self.core.world.addSystem(.ui, viewportPanel, mx.ecs.Q);
        _ = try self.core.world.addSystem(.ui, renderTargetPanel, mx.ecs.Q);
        _ = try self.core.world.addSystem(.ui, statsPanel, mx.ecs.Q);
        _ = try self.core.world.addSystem(.ui, mx.inspector.panelSystem, mx.ecs.Q);
        _ = try self.core.world.addSystem(.update, transform.moveSystem, transform.move_query);
        _ = try self.core.world.addSystem(.ui, transform.moveUI, transform.move_query);
    }

    pub fn run(self: *App) !void {
        while (self.core.running) {
            self.core.poll();
            try self.core.update();
        }
    }

    pub fn deinit(self: *App) void {
        self.core.device.wait_idle();
        self.level.deinit(self.core.device);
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

    fn viewportPanel(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        const core = &fromWorld(world).core;
        core.presentation.render_target.viewport(core.current_frame);
    }

    fn renderTargetPanel(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        fromWorld(world).core.presentation.render_target.panel();
    }

    fn statsPanel(world: *mx.ecs.World, _: *mx.ecs.World.Iterator) !void {
        fromWorld(world).core.statsPanel();
    }
};
