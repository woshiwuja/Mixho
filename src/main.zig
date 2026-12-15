const std = @import("std");
const mx = @import("Mixho");

const App = struct {
    core: mx.core.Core = undefined,
    gpa: std.mem.Allocator,

    fn init(self: *App) !void {
        try self.core.init();
    }

    fn run(self: *App) !void {
        while (self.core.running) {
            self.core.poll();
            self.core.camera.panel();
            try self.core.update();
        }
    }

    fn deinit(self: *App) void {
        self.core.device.wait_idle();
        self.core.deinit();
    }
};

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    var app: App = .{ .gpa = init.gpa, .core = .{ .allocator = arena.allocator(), .io = init.io, .window = .{ .width = 800, .height = 600, .title = "Mixho" } } };
    app.core.camera = .{ .y = 0.3, .z = 2.5, .pitch = -0.15 };
    app.core.world = .{
        .allocator = arena.allocator(),
    };
    try app.init();
    defer app.deinit();

    try app.run();
}
