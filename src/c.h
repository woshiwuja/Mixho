// vulkan.h prima di SDL_vulkan.h: SDL riusa i tipi Vk* di Vulkan invece di
// ridefinirli.
#include <vulkan/vulkan.h>
#include <SDL3/SDL.h>
#include <SDL3/SDL_vulkan.h>
