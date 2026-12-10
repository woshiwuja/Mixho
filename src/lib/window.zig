const sdl = @import("sdl");

pub const Window = struct {
    title: [:0]const u8 = "Default Title",
    width: u32 = 800,
    height: u32 = 600,
    sdl_window: ?*sdl.SDL_Window = null,
    flags: u32 = (sdl.SDL_WINDOW_VULKAN | sdl.SDL_WINDOW_RESIZABLE),
    pub fn init(self: *Window) !void {
        const res = sdl.SDL_Init(sdl.SDL_INIT_VIDEO);
        if (res != true) {
            return error.FailedSDL;
        }
        const w: c_int = @intCast(self.width);
        const h: c_int = @intCast(self.height);
        self.sdl_window = sdl.SDL_CreateWindow(self.title, w, h, self.flags);
    }
    pub fn deinit(self: *Window) void {
        sdl.SDL_DestroyWindow(self.sdl_window);
        sdl.SDL_Quit();
    }
};
