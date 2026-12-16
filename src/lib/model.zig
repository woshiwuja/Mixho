const std = @import("std");
const ai = @import("assimp");
const Vertex = @import("buffer.zig").Vertex;
const Buffer = @import("buffer.zig").Buffer;
const Texture = @import("texture.zig").Texture;
const Device = @import("device.zig").Device;
const Queue = @import("queue.zig").Queue;
const ecs = @import("ecs.zig");
const Core = @import("core.zig").Core;

pub const Mesh = struct {
    vertex_count: u32 = 0,
    vertex_buffer: ?Buffer = null,
    index_buffer: ?Buffer = null,
    index_count: u32 = 0,
    texture: ?Texture = null,

    pub fn deinit(self: *Mesh, dev: Device) void {
        if (self.vertex_buffer) |*buffer| {
            buffer.deinit(dev);
        }
        if (self.index_buffer) |*buffer| {
            buffer.deinit(dev);
        }
        if (self.texture) |*texture| {
            texture.deinit(dev);
        }
        self.* = .{};
    }
};

pub const Model = struct {
    meshes: []Mesh = &.{},

    pub fn deinit(self: *Model, dev: Device) void {
        for (self.meshes) |*mesh| {
            mesh.deinit(dev);
        }
    }

    pub fn load(allocator: std.mem.Allocator, dev: Device, queue: Queue, path: [:0]const u8) !Model {
        const flags = ai.aiProcess_Triangulate | ai.aiProcess_GenSmoothNormals | ai.aiProcess_PreTransformVertices | ai.aiProcess_JoinIdenticalVertices;
        const scene: *const ai.aiScene = ai.aiImportFile(path.ptr, flags) orelse {
            std.log.err("assimp: {s}: {s}", .{ path, ai.aiGetErrorString() });
            return error.CannotLoadModel;
        };
        defer ai.aiReleaseImport(scene);

        const meshes = try allocator.alloc(Mesh, scene.mNumMeshes);
        errdefer allocator.free(meshes);
        var loaded: usize = 0;
        errdefer {
            for (meshes[0..loaded]) |*mesh| {
                mesh.deinit(dev);
            }
        }
        for (meshes, scene.mMeshes[0..scene.mNumMeshes]) |*mesh, src| {
            mesh.* = try loadMesh(allocator, dev, queue, scene, src.*);
            loaded += 1;
        }
        return .{ .meshes = meshes };
    }

    fn loadMesh(allocator: std.mem.Allocator, dev: Device, queue: Queue, scene: *const ai.aiScene, src: ai.aiMesh) !Mesh {
        const vertices = try allocator.alloc(Vertex, src.mNumVertices);
        defer allocator.free(vertices);
        const uvs = src.mTextureCoords[0];
        for (vertices, 0..) |*v, i| {
            const p = src.mVertices[i];
            const n = if (src.mNormals != null) src.mNormals[i] else ai.aiVector3D{ .x = 0, .y = 1, .z = 0 };
            const uv = if (uvs != null) uvs[i] else ai.aiVector3D{ .x = 0, .y = 0, .z = 0 };
            v.* = .{ .position = .{ p.x, p.y, p.z }, .normal = .{ n.x, n.y, n.z }, .uv = .{ uv.x, uv.y } };
        }

        var indices: std.ArrayList(u32) = .empty;
        defer indices.deinit(allocator);
        for (src.mFaces[0..src.mNumFaces]) |face| {
            if (face.mNumIndices != 3) {
                continue;
            }
            try indices.appendSlice(allocator, face.mIndices[0..3]);
        }

        var mesh: Mesh = .{
            .vertex_count = src.mNumVertices,
            .index_count = @intCast(indices.items.len),
        };
        errdefer mesh.deinit(dev);
        mesh.vertex_buffer = .{ .usage = .vertex };
        try mesh.vertex_buffer.?.initDeviceLocal(dev, queue, std.mem.sliceAsBytes(vertices));
        mesh.index_buffer = .{ .usage = .index };
        try mesh.index_buffer.?.initDeviceLocal(dev, queue, std.mem.sliceAsBytes(indices.items));
        mesh.texture = try loadTexture(dev, queue, scene, scene.mMaterials[src.mMaterialIndex]);
        return mesh;
    }

    fn loadTexture(dev: Device, queue: Queue, scene: *const ai.aiScene, material: *const ai.aiMaterial) !Texture {
        var texture: Texture = .{};
        var path: ai.aiString = undefined;
        const found = ai.aiGetMaterialTexture(material, ai.aiTextureType_BASE_COLOR, 0, &path, null, null, null, null, null, null) == ai.aiReturn_SUCCESS or
            ai.aiGetMaterialTexture(material, ai.aiTextureType_DIFFUSE, 0, &path, null, null, null, null, null, null) == ai.aiReturn_SUCCESS;
        if (found) {
            if (ai.aiGetEmbeddedTexture(scene, &path.data)) |embedded| {
                if (embedded.*.mHeight == 0) {
                    var w: c_int = 0;
                    var h: c_int = 0;
                    const bytes: [*]const u8 = @ptrCast(embedded.*.pcData);
                    const pixels = ai.stbi_load_from_memory(bytes, @intCast(embedded.*.mWidth), &w, &h, null, 4) orelse return error.CannotDecodeTexture;
                    defer ai.stbi_image_free(pixels);
                    try texture.init(dev, queue, pixels[0..@intCast(w * h * 4)], @intCast(w), @intCast(h));
                    return texture;
                }
            }
            std.log.warn("assimp: texture {s} non incorporata, uso il base color", .{path.data[0..path.length]});
        }

        var color: ai.aiColor4D = .{ .r = 1, .g = 1, .b = 1, .a = 1 };
        if (ai.aiGetMaterialColor(material, "$clr.base", 0, 0, &color) != ai.aiReturn_SUCCESS) {
            _ = ai.aiGetMaterialColor(material, "$clr.diffuse", 0, 0, &color);
        }
        const pixel = [4]u8{ toSrgb(color.r), toSrgb(color.g), toSrgb(color.b), 255 };
        try texture.init(dev, queue, &pixel, 1, 1);
        return texture;
    }

    fn toSrgb(linear: f32) u8 {
        const c = std.math.clamp(linear, 0, 1);
        const s = if (c <= 0.0031308) c * 12.92 else 1.055 * std.math.pow(f32, c, 1.0 / 2.4) - 0.055;
        return @intFromFloat(@round(s * 255));
    }
};

pub const ModelSource = struct {
    path: [:0]const u8,
};

pub const LoadQuery = ecs.Q.with(ModelSource).without(Model);

pub fn loadSystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
    const core: *Core = @ptrCast(@alignCast(world.ctx.?));
    while (it.next()) |e| {
        const source = world.get(ModelSource, e).?;
        const model = try Model.load(core.allocator, core.device, core.queue, source.path);
        std.log.info("modello {s}: {} mesh", .{ source.path, model.meshes.len });
        try world.add(e, model);
    }
}
