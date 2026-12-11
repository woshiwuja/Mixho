const std = @import("std");
const Io = std.Io;
const vk = @import("vulkan");
const sdl = @import("sdl");
const mx = @import("Mixho");

const App = struct {
    core: mx.Core = undefined,

    fn init(self: *App) !void {
        try self.core.init();
    }

    fn run(self: *App) !void {
        while (self.core.running) {
            self.core.poll();
            try self.core.update();
        }
    }

    fn deinit(self: *App) void {
        self.core.deinit();
    }
};

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    var pipelines = [_]mx.Pipeline{
        .{ .shader = .{ .path = "zig-out/shaders/triangle.spv" } },
    };
    var app: App = .{ .core = .{ .allocator = arena.allocator(), .io = init.io, .pipelines = &pipelines, .window = .{ .width = 800, .height = 600, .title = "Mixho" } } };
    try app.init();
    defer app.deinit();

    try app.run();
}
