const std = @import("std");
const mx = @import("Mixho");
const za = @import("zalgebra");
const jph = mx.physics.jph;
const App = @import("app.zig").App;
const cube = @import("cube.zig");

const TileType = enum { free, floor, water };
const TileMaterial = enum { rock, water, air };
pub const Tile = struct {
    type: TileType = .floor,
    material: TileMaterial = .rock,
};

pub const Map = struct {
    path: []const u8,
    name: []const u8,
    width: usize = 0,
    height: usize = 0,
    tiles: []Tile = &.{},

    pub fn build(self: *Map, allocator: std.mem.Allocator, io: std.Io) !void {
        const text = try std.Io.Dir.cwd().readFileAlloc(io, self.path, allocator, .limited(1024 * 1024));
        defer allocator.free(text);

        self.width = 0;
        self.height = 0;
        var tiles: std.ArrayList(Tile) = .empty;
        errdefer tiles.deinit(allocator);
        var lines = std.mem.tokenizeAny(u8, text, "\r\n");
        while (lines.next()) |line| {
            if (self.width == 0) {
                self.width = line.len;
            }
            if (line.len != self.width) {
                return error.RaggedMap;
            }
            for (line) |ch| {
                const tile: Tile = switch (ch) {
                    '#' => .{ .type = .floor, .material = .rock },
                    'w' => .{ .type = .water, .material = .water },
                    '_' => .{ .type = .free, .material = .air },
                    else => return error.UnknownTile,
                };
                try tiles.append(allocator, tile);
            }
            self.height += 1;
        }
        self.tiles = try tiles.toOwnedSlice(allocator);
    }
};

const rock_shaders: []const []const u8 = &.{ "rock_vert", "rock_frag" };
// Quad per lato di ogni faccia: il displacement nel vertex shader ha bisogno di vertici.
const subdivisions = 8;

pub const Level = struct {
    rock: ?mx.model.Mesh = null,

    pub fn addShaders(core: *mx.core.Core) !void {
        try App.addShaders(core, "rock", "zig-out/shaders/rock.spv", mx.render.model_size + @sizeOf(@import("stylized.zig").SceneParams), 0);
    }

    pub fn spawn(self: *Level, core: *mx.core.Core, path: []const u8, name: []const u8) !void {
        self.rock = try rockMesh(core);
        _ = try core.world.addSystem(.set, buildSystem, mx.ecs.Q.with(Map));
        _ = try core.world.addSystem(.render, drawSystem, mx.ecs.Q.with(Tile).with(mx.transform.Transform));
        try core.world.add(try core.world.new(), Map{ .path = path, .name = name });
    }

    pub fn deinit(self: *Level, dev: mx.device.Device) void {
        if (self.rock) |*mesh| {
            mesh.deinit(dev);
        }
        self.rock = null;
    }

    // ponytail: un set di Map spawna sempre nuove tile; togliere le vecchie quando si ricaricherà un livello.
    fn buildSystem(world: *mx.ecs.World, it: *mx.ecs.World.Iterator) !void {
        const core = &App.fromWorld(world).core;
        while (it.next()) |e| {
            const map = world.get(Map, e).?;
            try map.build(core.allocator, core.io);
            const w: f32 = @floatFromInt(map.width);
            const h: f32 = @floatFromInt(map.height);
            for (map.tiles, 0..) |tile, i| {
                const x: f32 = @floatFromInt(i % map.width);
                const z: f32 = @floatFromInt(i / map.width);
                // Griglia centrata sull'origine, tile da 1 m con la faccia superiore a y = 0.
                const pos = za.Vec3.new(x - w / 2 + 0.5, -0.5, z - h / 2 + 0.5);
                const entity = try world.new();
                try world.add(entity, tile);
                try world.add(entity, mx.transform.Transform{ .position = pos });
                if (tile.material == .rock) {
                    try world.add(entity, try body(pos));
                }
            }
        }
    }

    fn body(pos: za.Vec3) !mx.physics.BodySettings {
        const half: jph.JPH_Vec3 = .{ .x = 0.5, .y = 0.5, .z = 0.5 };
        const shape = jph.JPH_BoxShape_Create(&half, 0.05) orelse return error.ShapeCreateFailed;
        const rpos: jph.JPH_RVec3 = .{ .x = pos.x(), .y = pos.y(), .z = pos.z() };
        const rot: jph.JPH_Quat = .{ .x = 0, .y = 0, .z = 0, .w = 1 };
        const settings = jph.JPH_BodyCreationSettings_Create3(
            @ptrCast(shape),
            &rpos,
            &rot,
            jph.JPH_MotionType_Static,
            @backingInt(mx.physics.ObjectLayer.non_moving),
        ) orelse return error.BodySettingsCreateFailed;
        return .{ .handle = settings, .activation = jph.JPH_Activation_DontActivate };
    }

    // Per ora disegna solo la roccia.
    fn drawSystem(world: *mx.ecs.World, it: *mx.ecs.World.Iterator) !void {
        const app = App.fromWorld(world);
        const core = &app.core;
        const mesh = app.level.rock orelse return;
        const frame = &core.frame_data[core.current_frame];
        for (rock_shaders) |name| {
            frame.bind(core.shaders.get(name) orelse return error.ShaderNotFound, core.device);
        }
        const shader = core.shaders.get(rock_shaders[0]).?;
        frame.pushConstants(shader, mx.render.model_size, std.mem.asBytes(&app.stylized.scene));
        frame.setCullMode(.back);
        frame.bindVertices(mesh.vertex_buffer.?, core.device);
        frame.bindIndices(mesh.index_buffer.?);
        while (it.next()) |e| {
            if (world.get(Tile, e).?.material != .rock) {
                continue;
            }
            const model = world.get(mx.transform.Transform, e).?.matrix();
            frame.pushConstants(shader, 0, std.mem.asBytes(&model.data));
            frame.drawIndexed(mesh.index_count);
        }
    }

    // Cubo da 1 m con ogni faccia divisa in subdivisions x subdivisions quad. I passi sono
    // potenze di due: i vertici sugli spigoli coincidono esatti tra facce e tra blocchi vicini.
    fn rockMesh(core: *mx.core.Core) !mx.model.Mesh {
        const n = subdivisions;
        const row = n + 1;
        var vertices: [cube.faces.len * row * row]mx.buffer.Vertex = undefined;
        var indices: [cube.faces.len * n * n * 6]u32 = undefined;
        var vi: usize = 0;
        var ii: usize = 0;
        for (cube.faces) |f| {
            const base: u32 = @intCast(vi);
            for (0..row) |j| {
                for (0..row) |i| {
                    const a = -1 + 2 * @as(f32, @floatFromInt(i)) / n;
                    const b = -1 + 2 * @as(f32, @floatFromInt(j)) / n;
                    var p: [3]f32 = undefined;
                    for (0..3) |k| {
                        p[k] = 0.5 * (f.n[k] + a * f.u[k] + b * f.v[k]);
                    }
                    vertices[vi] = .{ .position = p, .normal = f.n, .uv = .{ (a + 1) / 2, (1 - b) / 2 } };
                    vi += 1;
                }
            }
            for (0..n) |j| {
                for (0..n) |i| {
                    const c0: u32 = base + @as(u32, @intCast(j * row + i));
                    const c1 = c0 + 1;
                    const c2 = c0 + row + 1;
                    const c3 = c0 + row;
                    indices[ii..][0..6].* = .{ c0, c1, c2, c0, c2, c3 };
                    ii += 6;
                }
            }
        }
        const dev = core.device;
        var mesh: mx.model.Mesh = .{ .index_count = indices.len, .vertex_count = vertices.len };
        errdefer mesh.deinit(dev);
        mesh.vertex_buffer = .{ .usage = .vertex };
        try mesh.vertex_buffer.?.initDeviceLocal(dev, core.queue, std.mem.sliceAsBytes(&vertices));
        mesh.index_buffer = .{ .usage = .index };
        try mesh.index_buffer.?.initDeviceLocal(dev, core.queue, std.mem.sliceAsBytes(&indices));
        return mesh;
    }
};
