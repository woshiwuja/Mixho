const std = @import("std");
const event = @import("event.zig");
const sdl = @import("sdl");
const ig = @import("imgui");
const za = @import("zalgebra");
const common = @import("./common.zig");

pub const Camera = struct {
    x: f32 = 0.0,
    y: f32 = 0.0,
    z: f32 = 0.0,
    pitch: f32 = 0.0,
    yaw: f32 = 0.0,
    roll: f32 = 0.0,
    fov: f32 = std.math.degreesToRadians(60.0),
    near: f32 = 0.1,
    far: f32 = 100.0,
    speed: f32 = 1.0,
    turn_speed: f32 = 1.0,
    mouse_sensitivity: f32 = 0.003,
    looking: bool = false,

    pub fn projection(self: Camera, aspect: f32) za.Mat4 {
        var p = za.Mat4.perspectiveZeroOne(std.math.radiansToDegrees(self.fov), aspect, self.near, self.far);
        p.data[1][1] = -p.data[1][1];
        return p;
    }

    pub fn view(self: Camera) za.Mat4 {
        const deg = std.math.radiansToDegrees;
        return za.Mat4.fromRotation(deg(-self.roll), za.Vec3.new(0, 0, 1))
            .mul(za.Mat4.fromRotation(deg(-self.pitch), za.Vec3.new(1, 0, 0)))
            .mul(za.Mat4.fromRotation(deg(-self.yaw), za.Vec3.new(0, 1, 0)))
            .mul(za.Mat4.fromTranslate(za.Vec3.new(-self.x, -self.y, -self.z)));
    }

    pub fn view_projection(self: Camera, aspect: f32) common.Mat4 {
        return self.projection(aspect).mul(self.view()).data;
    }
    // Una volta per frame: muove la camera finché i tasti restano premuti, anche più di uno insieme.
    // Gli eventi KEY_DOWN arrivano solo alla pressione e poi con la ripetizione del sistema, per un tasto alla volta.
    pub fn move(self: *Camera, dt: f32) void {
        if (ig.mx_imgui_want_capture_keyboard()) return;
        const keys = sdl.SDL_GetKeyboardState(null);
        var forward = held(keys, .W) - held(keys, .S);
        var right = held(keys, .D) - held(keys, .A);
        const length = @sqrt(forward * forward + right * right);
        if (length == 0) return;
        // In diagonale la direzione va normalizzata, altrimenti la velocità sarebbe √2 volte più alta.
        forward /= length;
        right /= length;
        const step = self.speed * dt;
        const fx = -@sin(self.yaw);
        const fz = -@cos(self.yaw);
        self.x += (fx * forward - fz * right) * step;
        self.z += (fz * forward + fx * right) * step;
    }

    fn held(keys: [*c]const bool, key: event.Key) f32 {
        return if (keys[@backingInt(key)]) 1 else 0;
    }

    pub fn control(self: *Camera, e: event.Event) void {
        switch (e.down) {
            true => {},
            false => switch (e.handle.type) {
                sdl.SDL_EVENT_MOUSE_BUTTON_DOWN, sdl.SDL_EVENT_MOUSE_BUTTON_UP => {
                    if (e.handle.button.button != sdl.SDL_BUTTON_RIGHT) return;
                    const pressed = e.handle.type == sdl.SDL_EVENT_MOUSE_BUTTON_DOWN;
                    if (pressed and ig.mx_imgui_want_capture_mouse()) return;
                    self.looking = pressed;
                    _ = sdl.SDL_SetWindowRelativeMouseMode(sdl.SDL_GetWindowFromID(e.handle.button.windowID), pressed);
                },
                sdl.SDL_EVENT_MOUSE_MOTION => {
                    if (!self.looking) return;
                    const limit = std.math.degreesToRadians(89.0);
                    self.yaw -= e.handle.motion.xrel * self.mouse_sensitivity;
                    self.pitch = std.math.clamp(self.pitch - e.handle.motion.yrel * self.mouse_sensitivity, -limit, limit);
                },
                else => {},
            },
        }
    }
    pub fn panel(self: *Camera) void {
        _ = ig.igBegin("Camera", null, ig.ImGuiWindowFlags_AlwaysAutoResize);
        _ = ig.igSliderFloat("speed", &self.speed, 0, 1000, "%.1f", 0);
        _ = ig.igSliderFloat("turn speed", &self.turn_speed, 0, 1000, "%.1f", 0);
        _ = ig.igSliderFloat("pitch", &self.pitch, 0, 1000, "%.1f", 0);
        _ = ig.igSliderFloat("yaw", &self.yaw, 0, 1000, "%.1f", 0);
        _ = ig.igSliderFloat("roll", &self.roll, 0, 1000, "%.1f", 0);
        ig.igEnd();
    }
};
