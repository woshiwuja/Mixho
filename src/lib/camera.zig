const std = @import("std");
const event = @import("event.zig");
const sdl = @import("sdl");
const ig = @import("imgui");
const za = @import("zalgebra");
const common = @import("./common.zig");
const ecs = @import("./ecs.zig");
const Core = @import("./core.zig").Core;
const Transform = @import("./transform.zig").Transform;

pub const Mode = enum {
    free,
    orbital,
};

pub const Camera = struct {
    mode: Mode = .orbital,
    target: [3]f32 = .{ 0.0, 0.0, 0.0 },
    distance: f32 = 2.5,
    zoom_speed: f32 = 0.1,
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

    // position: the entity Transform; in orbital mode moveSystem keeps it on the orbit.
    pub fn view(self: Camera, position: za.Vec3) za.Mat4 {
        const deg = std.math.radiansToDegrees;
        const e = position.data;
        return za.Mat4.fromRotation(deg(-self.roll), za.Vec3.new(0, 0, 1))
            .mul(za.Mat4.fromRotation(deg(-self.pitch), za.Vec3.new(1, 0, 0)))
            .mul(za.Mat4.fromRotation(deg(-self.yaw), za.Vec3.new(0, 1, 0)))
            .mul(za.Mat4.fromTranslate(za.Vec3.new(-e[0], -e[1], -e[2])));
    }

    pub fn direction(self: Camera) [3]f32 {
        return .{ -@sin(self.yaw) * @cos(self.pitch), @sin(self.pitch), -@cos(self.yaw) * @cos(self.pitch) };
    }

    pub fn orbitEye(self: Camera) za.Vec3 {
        const f = self.direction();
        return za.Vec3.new(
            self.target[0] - f[0] * self.distance,
            self.target[1] - f[1] * self.distance,
            self.target[2] - f[2] * self.distance,
        );
    }

    pub fn view_projection(self: Camera, position: za.Vec3, aspect: f32) common.Mat4 {
        return self.projection(aspect).mul(self.view(position)).data;
    }
    // Una volta per frame: muove la camera finché i tasti restano premuti, anche più di uno insieme.
    // Gli eventi KEY_DOWN arrivano solo alla pressione e poi con la ripetizione del sistema, per un tasto alla volta.
    pub fn move(self: *Camera, t: *Transform, dt: f32) void {
        if (self.mode == .orbital) {
            t.position = self.orbitEye();
            return;
        }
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
        t.position.data[0] += (fx * forward - fz * right) * step;
        t.position.data[2] += (fz * forward + fx * right) * step;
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
                sdl.SDL_EVENT_MOUSE_WHEEL => {
                    if (self.mode != .orbital or ig.mx_imgui_want_capture_mouse()) {
                        return;
                    }
                    self.distance = @max(self.near, self.distance * (1.0 - e.handle.wheel.y * self.zoom_speed));
                },
                else => {},
            },
        }
    }
    pub fn setMode(self: *Camera, t: Transform, mode: Mode) void {
        if (mode == self.mode) {
            return;
        }
        const e = t.position.data;
        if (mode == .orbital) {
            const f = self.direction();
            self.target = .{ e[0] + f[0] * self.distance, e[1] + f[1] * self.distance, e[2] + f[2] * self.distance };
        }
        self.mode = mode;
    }

    pub fn panel(self: *Camera, t: Transform) void {
        _ = ig.igBegin("Camera", null, ig.ImGuiWindowFlags_AlwaysAutoResize);
        if (ig.igRadioButton_Bool("free", self.mode == .free)) {
            self.setMode(t, .free);
        }
        ig.igSameLine(0, -1);
        if (ig.igRadioButton_Bool("orbital", self.mode == .orbital)) {
            self.setMode(t, .orbital);
        }
        if (self.mode == .orbital) {
            _ = ig.igDragFloat3("target", &self.target, 0.01, 0, 0, "%.2f", 0);
            _ = ig.igDragFloat("distance", &self.distance, 0.01, self.near, self.far, "%.2f", 0);
        }
        _ = ig.igDragFloat("speed", &self.speed, 0.1, 0, 1000, "%.1f", 0);
        _ = ig.igDragFloat("turn speed", &self.turn_speed, 0.1, 0, 1000, "%.1f", 0);
        _ = ig.igDragFloat("pitch", &self.pitch, 0.01, 0, 1000, "%.1f", 0);
        _ = ig.igDragFloat("yaw", &self.yaw, 0.01, 0, 1000, "%.1f", 0);
        _ = ig.igDragFloat("roll", &self.roll, 0.01, 0, 1000, "%.1f", 0);
        ig.igEnd();
    }
};

pub const query = ecs.Q.with(Camera).with(Transform);

pub fn moveSystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
    const core: *Core = @ptrCast(@alignCast(world.ctx.?));
    while (it.next()) |e| {
        world.get(Camera, e).?.move(world.get(Transform, e).?, core.delta_time);
    }
}

pub fn panelSystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
    while (it.next()) |e| {
        world.get(Camera, e).?.panel(world.get(Transform, e).?.*);
    }
}
