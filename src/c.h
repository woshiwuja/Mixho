// vulkan.h prima di SDL_vulkan.h: SDL riusa i tipi Vk* di Vulkan invece di
// ridefinirli.
#include <vulkan/vulkan.h>
#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>
// Dopo Vulkan e SDL: cimgui_impl.h usa i loro tipi (VkInstance, SDL_Window, ...).
#define CIMGUI_DEFINE_ENUMS_AND_STRUCTS
#define IMGUI_DISABLE_OBSOLETE_FUNCTIONS
#define CIMGUI_USE_SDL3
#define CIMGUI_USE_VULKAN
#include "cimgui.h"
#include "cimgui_impl.h"

// translate-c rende ImGuiContext opaco e poi rifiuta ImGuiIO, che ne contiene un puntatore:
// i campi di ImGuiIO che servono a Zig si leggono da qui (src/imgui_io.c).
bool mx_imgui_want_capture_mouse(void);
bool mx_imgui_want_capture_keyboard(void);
void mx_imgui_enable_docking(void);
