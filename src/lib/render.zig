const cmd = @import("command.zig");
const Texture = @import("texture.zig").Texture;
const Model = @import("model.zig").Model;
pub const Renderable = struct {
    shaders: []const []const u8,
    push_constants: []const u8 = &.{},
    cull_mode: cmd.CullMode = .back,
    model: Model = .{},
};
