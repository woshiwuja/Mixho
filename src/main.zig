const std = @import("std");
const App = @import("app/app.zig").App;

pub fn main(init: std.process.Init) !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    var app: App = .{ .gpa = init.gpa, .core = .{ .allocator = arena.allocator(), .io = init.io, .window = .{ .width = 800, .height = 600, .title = "Mixho" } } };
    for (try init.minimal.args.toSlice(init.arena.allocator())) |arg| {
        if (std.mem.startsWith(u8, arg, "--gpu=")) {
            app.core.gpu = try std.fmt.parseInt(u32, arg["--gpu=".len..], 10);
        }
    }
    app.core.camera = .{ .target = .{ 0.9, 0.5, 0 }, .distance = 5, .pitch = -0.2 };
    app.core.world = .{
        .allocator = arena.allocator(),
    };
    try app.init();
    defer app.deinit();

    try app.run();
}
