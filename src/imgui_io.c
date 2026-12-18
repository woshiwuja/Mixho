#define CIMGUI_DEFINE_ENUMS_AND_STRUCTS
#include <stdbool.h>
#include "cimgui.h"

bool mx_imgui_want_capture_mouse(void) { return igGetIO_Nil()->WantCaptureMouse; }
bool mx_imgui_want_capture_keyboard(void) { return igGetIO_Nil()->WantCaptureKeyboard; }
void mx_imgui_enable_docking(void) { igGetIO_Nil()->ConfigFlags |= ImGuiConfigFlags_DockingEnable; }
