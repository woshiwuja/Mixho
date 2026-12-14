const Vertex = @import("buffer.zig").Vertex;
const Buffer = @import("buffer.zig").Buffer;
const Texture = @import("texture.zig").Texture;
pub const Mesh = struct {
    vertex_count: u32 = 0,
    vertex_buffer: ?Buffer = null,
    index_buffer: ?Buffer = null,
    index_count: u32 = 0,
};
pub const Model = struct {
    mesh: ?Mesh = .{},
    textures: []const Texture = &.{},
    fn init(self: *Model, path: []const u8) void {
        _ = self;
        _ = path;
    }
};
