const std = @import("std");
const Io = std.Io;
const vk = @import("vulkan");
const sdl = @import("sdl");

const Mixho = @import("Mixho");

const Window = struct {
    title: [:0]const u8 = "Default Title",
    width: u32 = 800,
    height: u32 = 600,
    sdl_window: ?*sdl.SDL_Window = null,
    fn init(self: *Window) !void {
        const res = sdl.SDL_CreateWindow(self.title, self.width, self.height, sdl.SDL_WINDOW_RESIZABLE);
        if (res != true) {
            return error.FailedToCreateWindow;
        }
    }
};

const App = struct {
    window: Window,
    info: vk.VkApplicationInfo,
    instance: vk.VkInstance = null,
    fn init(self: *App) !void {
        self.info = .{
            .sType = vk.VK_STRUCTURE_TYPE_APPLICATION_INFO,
            .apiVersion = vk.VK_API_VERSION_1_4,
            .pEngineName = "Mixho",
            .engineVersion = vk.VK_MAKE_VERSION(1, 0, 0),
            .applicationVersion = vk.VK_MAKE_VERSION(1, 0, 0),
        };

        const creation_info: vk.VkInstanceCreateInfo = .{
            .sType = vk.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
            .pApplicationInfo = &self.info,
            .enabledExtensionCount = 0,
            .ppEnabledExtensionNames = null,
            .enabledLayerCount = 0,
            .ppEnabledLayerNames = null,
        };

        if (vk.vkCreateInstance(&creation_info, null, &self.instance) != vk.VK_SUCCESS) {
            return error.VulkanInstanceCreationFailed;
        }
        const res = sdl.SDL_Init(sdl.SDL_INIT_VIDEO);
        if (res != true) {
            return error.FailedSDL;
        }

        try {
            self.window.init();
        } catch {
            return error.FailedWindowInit;
        };
    }
    fn run(self: *App) void {
        _ = self;
    }
    fn deinit(self: *App) !void {
        vk.vkDestroyInstance(self.instance, null);
        sdl.SDL_Quit();
    }
};

pub fn main() !void {
    var app: App = .{
        .window = .{
            .title = "New",
            .width = 800,
            .height = 600,
        },
        .info = .{},
    };
    try {
        app.init();
    } catch {
        return error.FailedInit;
    };
    defer app.deinit();
    app.run();
}
