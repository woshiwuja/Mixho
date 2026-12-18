pub const jph = @import("jolt");
const std = @import("std");
const za = @import("zalgebra");
const ecs = @import("./ecs.zig");
const Core = @import("./core.zig").Core;
const Transform = @import("./transform.zig").Transform;

pub const ObjectLayer = enum(jph.JPH_ObjectLayer) {
    non_moving = 0,
    moving = 1,
};
pub const BroadSpaceLayers = enum(jph.JPH_BroadPhaseLayer) {
    non_moving = 0,
    moving = 1,
};
const object_layer_count = @typeInfo(ObjectLayer).@"enum".field_names.len;
const broad_space_layer_count = @typeInfo(BroadSpaceLayers).@"enum".field_names.len;

fn trace(msg: [*c]const u8) callconv(.c) void {
    std.debug.print("JOLT: {s}\n", .{std.mem.span(msg)});
}
fn enable_collision(filter_table: *jph.JPH_ObjectLayerPairFilter, layer1: ObjectLayer, layer2: ObjectLayer) void {
    jph.JPH_ObjectLayerPairFilterTable_EnableCollision(filter_table, @backingInt(layer1), @backingInt(layer2));
    jph.JPH_ObjectLayerPairFilterTable_EnableCollision(filter_table, @backingInt(layer2), @backingInt(layer1));
}
fn map_layer(interface_table: *jph.JPH_BroadPhaseLayerInterface, layer: ObjectLayer, broad: BroadSpaceLayers) void {
    jph.JPH_BroadPhaseLayerInterfaceTable_MapObjectToBroadPhaseLayer(interface_table, @backingInt(layer), @backingInt(broad));
}

const PhysicsSystem = struct {
    handle: ?*jph.JPH_PhysicsSystem = null,
    pub fn init(self: *PhysicsSystem, settings: jph.JPH_PhysicsSystemSettings) !void {
        self.handle = jph.JPH_PhysicsSystem_Create(&settings) orelse return error.PhysicsSystemCreateFailed;
    }
    pub fn deinit(self: *PhysicsSystem) void {
        if (self.handle) |h| {
            jph.JPH_PhysicsSystem_Destroy(h);
        }
        self.handle = null;
    }
};
const BodyInterface = struct {
    handle: ?*jph.JPH_BodyInterface = null,
    fn is_active(self: *BodyInterface, id: u32) bool {
        return jph.JPH_BodyInterface_IsActive(self.handle, id);
    }
    pub fn create(self: *BodyInterface, settings: *jph.JPH_BodyCreationSettings, activation: jph.JPH_Activation) u32 {
        return jph.JPH_BodyInterface_CreateAndAddBody(self.handle, settings, activation);
    }
};
pub const PhysicsEngine = struct {
    trace_handler: jph.JPH_TraceFunc = trace,
    temp_allocator: ?*jph.JPH_TempAllocator = null,
    job_system: ?*jph.JPH_JobSystem = null,
    filter_table: ?*jph.JPH_ObjectLayerPairFilter = null,
    interface_table: ?*jph.JPH_BroadPhaseLayerInterface = null,
    object_vs_broad_filter: ?*jph.JPH_ObjectVsBroadPhaseLayerFilter = null,
    system: PhysicsSystem = .{},
    bodies: BodyInterface = .{},
    settings: jph.JPH_PhysicsSystemSettings = std.mem.zeroInit(jph.JPH_PhysicsSystemSettings, .{
        .maxBodies = 65536,
        .numBodyMutexes = 0,
        .maxBodyPairs = 65536,
        .maxContactConstraints = 65536,
    }),
    pub fn init(self: *PhysicsEngine) !void {
        jph.JPH_RegisterDefaultAllocator();
        jph.JPH_CreateFactory();
        jph.JPH_RegisterTypes();
        jph.JPH_SetTraceHandler(self.trace_handler);
        errdefer self.deinit();

        self.temp_allocator = jph.JPH_TempAllocator_CreateDefault() orelse return error.TempAllocatorCreateFailed;
        self.job_system = jph.JPH_JobSystemThreadPool_Create(null) orelse return error.JobSystemCreateFailed;

        const filter_table = jph.JPH_ObjectLayerPairFilterTable_Create(object_layer_count) orelse return error.FilterTableCreateFailed;
        self.filter_table = filter_table;
        enable_collision(filter_table, .non_moving, .moving);
        enable_collision(filter_table, .moving, .moving);

        const interface_table = jph.JPH_BroadPhaseLayerInterfaceTable_Create(object_layer_count, broad_space_layer_count) orelse return error.BroadPhaseInterfaceCreateFailed;
        self.interface_table = interface_table;
        map_layer(interface_table, .non_moving, .non_moving);
        map_layer(interface_table, .moving, .moving);

        self.object_vs_broad_filter = jph.JPH_ObjectVsBroadPhaseLayerFilterTable_Create(interface_table, broad_space_layer_count, filter_table, object_layer_count) orelse return error.ObjectVsBroadPhaseFilterCreateFailed;

        self.settings.objectLayerPairFilter = self.filter_table;
        self.settings.broadPhaseLayerInterface = self.interface_table;
        self.settings.objectVsBroadPhaseLayerFilter = self.object_vs_broad_filter;
        try self.system.init(self.settings);
        self.bodies.handle = jph.JPH_PhysicsSystem_GetBodyInterface(self.system.handle);
    }
    // Reverse order of init; safe on a partially initialized engine.
    pub fn deinit(self: *PhysicsEngine) void {
        self.bodies.handle = null;
        self.system.deinit();
        if (self.object_vs_broad_filter) |f| {
            jph.JPH_ObjectVsBroadPhaseLayerFilter_Destroy(f);
        }
        if (self.interface_table) |t| {
            jph.JPH_BroadPhaseLayerInterface_Destroy(t);
        }
        if (self.filter_table) |t| {
            jph.JPH_ObjectLayerPairFilter_Destroy(t);
        }
        if (self.job_system) |j| {
            jph.JPH_JobSystem_Destroy(j);
        }
        if (self.temp_allocator) |a| {
            jph.JPH_TempAllocator_Destroy(a);
        }
        self.* = .{};
        jph.JPH_UnregisterTypes();
        jph.JPH_DestroyFactory();
    }
};

pub const BodySettings = struct {
    handle: *jph.JPH_BodyCreationSettings,
    activation: jph.JPH_Activation = jph.JPH_Activation_Activate,
};
pub const Body = struct {
    id: jph.JPH_BodyID,
};

const invalid_body_id: jph.JPH_BodyID = 0xFFFFFFFF;

pub const Physics = struct {
    engine: PhysicsEngine = .{},
    collision_steps: c_int = 1,

    pub fn init(self: *Physics, world: *ecs.World) !void {
        try self.engine.init();
        _ = try world.addSystem(.set, createBodySystem, ecs.Q.with(BodySettings));
        _ = try world.addSystem(.update, stepSystem, ecs.Q);
        _ = try world.addSystem(.postupdate, syncSystem, ecs.Q.with(Body).with(Transform));
        _ = try world.addSystem(.remove, removeBodySystem, ecs.Q.with(Body));
    }

    pub fn deinit(self: *Physics) void {
        self.engine.deinit();
    }

    fn core(world: *ecs.World) *Core {
        return @ptrCast(@alignCast(world.ctx.?));
    }

    fn createBodySystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
        const engine = &core(world).physics.engine;
        while (it.next()) |e| {
            const settings = world.get(BodySettings, e).?.*;
            try world.remove(BodySettings, e);
            const id = engine.bodies.create(settings.handle, settings.activation);
            jph.JPH_BodyCreationSettings_Destroy(settings.handle);
            if (id == invalid_body_id) {
                return error.BodyCreateFailed;
            }
            try world.add(e, Body{ .id = id });
        }
    }

    fn syncSystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
        const bodies = core(world).physics.engine.bodies.handle;
        while (it.next()) |e| {
            const id = world.get(Body, e).?.id;
            var p: jph.JPH_RVec3 = undefined;
            var q: jph.JPH_Quat = undefined;
            jph.JPH_BodyInterface_GetPositionAndRotation(bodies, id, &p, &q);
            const t = world.get(Transform, e).?;
            t.position = za.Vec3.new(@floatCast(p.x), @floatCast(p.y), @floatCast(p.z));
            t.rotation = za.Quat.new(q.w, q.x, q.y, q.z).extractEulerAngles();
        }
    }

    fn removeBodySystem(world: *ecs.World, it: *ecs.World.Iterator) !void {
        const bodies = core(world).physics.engine.bodies.handle;
        while (it.next()) |e| {
            jph.JPH_BodyInterface_RemoveAndDestroyBody(bodies, world.get(Body, e).?.id);
        }
    }

    fn stepSystem(world: *ecs.World, _: *ecs.World.Iterator) !void {
        const c = core(world);
        const engine = &c.physics.engine;
        const result = jph.JPH_PhysicsSystem_Update(engine.system.handle, c.delta_time, c.physics.collision_steps, engine.temp_allocator, engine.job_system);
        if (result != jph.JPH_PhysicsUpdateError_None) {
            return error.PhysicsUpdateFailed;
        }
    }
};

test "physics engine init/deinit" {
    var engine: PhysicsEngine = .{};
    try engine.init();
    defer engine.deinit();
    try std.testing.expect(engine.bodies.handle != null);
}
