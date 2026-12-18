const vk = @import("vulkan");
const sdl = @import("sdl");
const ig = @import("imgui");

const Window = @import("./window.zig").Window;
const Device = @import("./device.zig").Device;
const Queue = @import("./queue.zig").Queue;
const Swapchain = @import("./presentation.zig").Swapchain;
const FrameData = @import("./command.zig").FrameData;

pub const Imgui = struct {
    context: ?*ig.ImGuiContext = null,
    pub fn init(
        self: *Imgui,
        instance: vk.VkInstance,
        window: Window,
        dev: Device,
        queue: Queue,
        swapchain: Swapchain,
        color_format: vk.VkFormat,
    ) !void {
        self.context = ig.igCreateContext(null) orelse return error.CannotCreateImguiContext;
        errdefer ig.igDestroyContext(self.context);
        ig.mx_imgui_enable_docking();

        if (!ig.ImGui_ImplSDL3_InitForVulkan(window.handle)) {
            return error.CannotInitImguiSdl;
        }
        errdefer ig.ImGui_ImplSDL3_Shutdown();

        var info: ig.ImGui_ImplVulkan_InitInfo = .{
            .ApiVersion = vk.VK_API_VERSION_1_4,
            .Instance = instance,
            .PhysicalDevice = dev.physical_device,
            .Device = dev.logical_device,
            .QueueFamily = queue.family,
            .Queue = queue.handle,
            .DescriptorPoolSize = 16,
            .MinImageCount = swapchain.min_image_count,
            .ImageCount = @intCast(swapchain.images.len),
            .UseDynamicRendering = true,
            .PipelineInfoMain = .{
                .MSAASamples = vk.VK_SAMPLE_COUNT_1_BIT,
                .PipelineRenderingCreateInfo = .{
                    .sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RENDERING_CREATE_INFO,
                    .colorAttachmentCount = 1,
                    .pColorAttachmentFormats = &color_format,
                    .depthAttachmentFormat = vk.VK_FORMAT_UNDEFINED,
                },
            },
        };
        if (!ig.ImGui_ImplVulkan_Init(&info)) {
            return error.CannotInitImguiVulkan;
        }
    }

    pub fn deinit(self: *Imgui) void {
        ig.ImGui_ImplVulkan_Shutdown();
        ig.ImGui_ImplSDL3_Shutdown();
        ig.igDestroyContext(self.context);
        self.context = null;
    }

    pub fn processEvent(self: *Imgui, event: *const sdl.SDL_Event) bool {
        _ = self;
        return ig.ImGui_ImplSDL3_ProcessEvent(event);
    }

    pub fn newFrame(self: *Imgui) void {
        _ = self;
        ig.ImGui_ImplVulkan_NewFrame();
        ig.ImGui_ImplSDL3_NewFrame();
        ig.igNewFrame();
        _ = ig.igDockSpaceOverViewport(0, null, 0, null);
    }

    pub fn render(self: *Imgui, frame: *FrameData) void {
        _ = self;
        ig.igRender();
        ig.ImGui_ImplVulkan_RenderDrawData(ig.igGetDrawData(), frame.command_buffer.handle, null);
    }
};
