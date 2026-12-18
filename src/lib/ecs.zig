const std = @import("std");
const inspector = @import("./inspector.zig");
pub const Phase = enum {
    set,
    remove,
    preupdate,
    update,
    postupdate,
    ui,
    render,
    postprocess,
};
const SystemState = enum {
    idle,
    running,
    done,
};

const max_terms: usize = 16;
const QueryOperator = enum {
    with,
    without,
};
pub const Entity = struct {
    id: u32,
};

fn SparseSet(comptime T: type) type {
    return struct {
        const Self = @This();
        sparse: std.AutoHashMapUnmanaged(u32, u32) = .empty,
        entities: std.ArrayList(u32) = .empty,
        values: std.ArrayList(T) = .empty,

        fn put(self: *Self, allocator: std.mem.Allocator, e: u32, value: T) !void {
            if (self.sparse.get(e)) |idx| {
                self.values.items[idx] = value;
                return;
            }
            try self.entities.append(allocator, e);
            errdefer _ = self.entities.pop();
            try self.values.append(allocator, value);
            errdefer _ = self.values.pop();
            try self.sparse.put(allocator, e, @intCast(self.entities.items.len - 1));
        }

        fn get(self: *Self, e: u32) ?*T {
            const idx = self.sparse.get(e) orelse return null;
            return &self.values.items[idx];
        }

        fn remove(self: *Self, e: u32) void {
            const kv = self.sparse.fetchRemove(e) orelse return;
            const idx = kv.value;
            _ = self.entities.swapRemove(idx);
            _ = self.values.swapRemove(idx);
            if (idx < self.entities.items.len) {
                self.sparse.putAssumeCapacity(self.entities.items[idx], idx);
            }
        }

        fn erasedDeinit(ptr: *anyopaque, allocator: std.mem.Allocator) void {
            const self: *Self = @ptrCast(@alignCast(ptr));
            self.sparse.deinit(allocator);
            self.entities.deinit(allocator);
            self.values.deinit(allocator);
            allocator.destroy(self);
        }

        fn erasedEntities(ptr: *anyopaque) []const u32 {
            const self: *Self = @ptrCast(@alignCast(ptr));
            return self.entities.items;
        }

        fn erasedHas(ptr: *anyopaque, e: u32) bool {
            const self: *Self = @ptrCast(@alignCast(ptr));
            return self.sparse.contains(e);
        }

        fn erasedRemove(ptr: *anyopaque, e: u32) void {
            const self: *Self = @ptrCast(@alignCast(ptr));
            self.remove(e);
        }

        fn erasedInspect(ptr: *anyopaque, e: u32) void {
            const self: *Self = @ptrCast(@alignCast(ptr));
            const value = self.get(e) orelse return;
            inspector.field(@typeName(T), value);
        }
    };
}
fn typeID(comptime T: type) usize {
    return @intFromPtr(&struct {
        var id: u8 = 0;
        comptime {
            _ = @alignOf(T);
        }
    }.id);
}
const Store = struct {
    ptr: *anyopaque,
    deinit: *const fn (*anyopaque, std.mem.Allocator) void,
    entities: *const fn (*anyopaque) []const u32,
    has: *const fn (*anyopaque, u32) bool,
    remove: *const fn (*anyopaque, u32) void,
    inspect: *const fn (*anyopaque, u32) void,
};

pub const QueryDescription = struct {
    ids: [max_terms]usize = undefined,
    operators: [max_terms]QueryOperator = undefined,
    len: u8 = 0,
};
pub const QueryTerm = struct {
    T: type,
    operator: QueryOperator = .with,
};

fn append(comptime ts: []const QueryTerm, comptime t: QueryTerm) []const QueryTerm {
    const next = ts ++ [_]QueryTerm{t};
    return next;
}
pub fn Query(comptime ts: []const QueryTerm) type {
    if (ts.len > max_terms) {
        @compileError(std.fmt.comptimePrint("Too many query terms, max: {}, got: {}", .{ max_terms, ts.len }));
    }
    return struct {
        pub const terms = ts;
        pub fn with(comptime T: type) type {
            return Query(append(ts, .{ .T = T, .operator = .with }));
        }
        pub fn without(comptime T: type) type {
            return Query(append(ts, .{ .T = T, .operator = .without }));
        }
        pub fn desc() QueryDescription {
            var description = QueryDescription{ .len = ts.len };
            inline for (ts, 0..) |term, idx| {
                description.ids[idx] = typeID(term.T);
                description.operators[idx] = term.operator;
            }
            return description;
        }
    };
}
pub const Q = Query(&.{});
pub const World = struct {
    pub const System = struct {
        state: SystemState = .idle,
        phase: Phase,
        run: *const fn (*World, *Iterator) anyerror!void,
        needs: ?*System = null,
        query: QueryDescription,
        enabled: bool = true,
        has_run: bool = false,
    };
    allocator: std.mem.Allocator,
    ctx: ?*anyopaque = null,
    next_id: u32 = 0,
    // Bit e acceso da new() a destroy(): un'entità senza componenti esiste comunque.
    alive: std.DynamicBitSetUnmanaged = .{},
    stores: std.AutoHashMapUnmanaged(usize, Store) = .empty,
    systems: std.ArrayList(*System) = .empty,
    pub const Iterator = struct {
        world: *World,
        desc: QueryDescription,
        driver: []const u32,
        i: usize = 0,
        pub fn next(self: *Iterator) ?Entity {
            while (self.i < self.driver.len) {
                const e = self.driver[self.i];
                self.i += 1;
                if (self.world.matches(self.desc, e)) {
                    return .{ .id = e };
                }
            }
            return null;
        }
    };

    pub fn init(self: *World, allocator: std.mem.Allocator) void {
        self.allocator = allocator;
    }

    pub fn deinit(self: *World) void {
        var it = self.stores.valueIterator();
        while (it.next()) |store| {
            store.deinit(store.ptr, self.allocator);
        }
        self.stores.deinit(self.allocator);
        for (self.systems.items) |sys| {
            self.allocator.destroy(sys);
        }
        self.systems.deinit(self.allocator);
        self.alive.deinit(self.allocator);
    }

    pub fn new(self: *World) !Entity {
        try self.alive.resize(self.allocator, self.next_id + 1, false);
        self.alive.set(self.next_id);
        defer self.next_id += 1;
        return .{ .id = self.next_id };
    }

    pub fn isAlive(self: *World, e: Entity) bool {
        return e.id < self.alive.bit_length and self.alive.isSet(e.id);
    }

    pub fn add(self: *World, e: Entity, value: anytype) !void {
        const T = @TypeOf(value);
        try (try self.storeOf(T)).put(self.allocator, e.id, value);
        try self.runEvent(.set, typeID(T), e);
    }

    // Runs `phase` systems on `e` alone. With an id, only systems that have it as a
    // `with` term; null (destroy) means every system whose query `e` matches.
    // Index loop: an event system may add systems, which can reallocate `systems`.
    fn runEvent(self: *World, phase: Phase, id: ?usize, e: Entity) !void {
        var i: usize = 0;
        while (i < self.systems.items.len) : (i += 1) {
            const sys = self.systems.items[i];
            if (sys.phase != phase or !sys.enabled) {
                continue;
            }
            const q = sys.query;
            const watches = if (id) |want| for (q.ids[0..q.len], q.operators[0..q.len]) |qid, oper| {
                if (qid == want and oper == .with) {
                    break true;
                }
            } else false else true;
            if (!watches or !self.matches(q, e.id)) {
                continue;
            }
            const one = [1]u32{e.id};
            var it: Iterator = .{ .world = self, .desc = q, .driver = &one };
            try sys.run(self, &it);
        }
    }

    pub fn get(self: *World, comptime T: type, e: Entity) ?*T {
        const s = self.stores.get(typeID(T)) orelse return null;
        const set: *SparseSet(T) = @ptrCast(@alignCast(s.ptr));
        return set.get(e.id);
    }

    pub fn remove(self: *World, comptime T: type, e: Entity) !void {
        const s = self.stores.get(typeID(T)) orelse return;
        if (!s.has(s.ptr, e.id)) {
            return;
        }
        try self.runEvent(.remove, typeID(T), e);
        s.remove(s.ptr, e.id);
    }

    // Each matching remove system fires once, with all components still present.
    pub fn destroy(self: *World, e: Entity) !void {
        try self.runEvent(.remove, null, e);
        var it = self.stores.valueIterator();
        while (it.next()) |s| {
            s.remove(s.ptr, e.id);
        }
        self.alive.unset(e.id);
    }

    fn storeOf(self: *World, comptime T: type) !*SparseSet(T) {
        const gop = try self.stores.getOrPut(self.allocator, typeID(T));
        if (gop.found_existing) {
            return @ptrCast(@alignCast(gop.value_ptr.ptr));
        }
        errdefer self.stores.removeByPtr(gop.key_ptr);
        const set = try self.allocator.create(SparseSet(T));
        set.* = .{};
        gop.value_ptr.* = .{
            .ptr = set,
            .deinit = SparseSet(T).erasedDeinit,
            .entities = SparseSet(T).erasedEntities,
            .has = SparseSet(T).erasedHas,
            .remove = SparseSet(T).erasedRemove,
            .inspect = SparseSet(T).erasedInspect,
        };
        return set;
    }

    fn matches(self: *World, desc: QueryDescription, e: u32) bool {
        for (desc.ids[0..desc.len], desc.operators[0..desc.len]) |id, oper| {
            const has = if (self.stores.get(id)) |s| s.has(s.ptr, e) else false;
            if (has != (oper == .with)) {
                return false;
            }
        }
        return true;
    }

    pub fn addSystem(self: *World, phase: Phase, func: *const fn (world: *World, iterator: *Iterator) anyerror!void, comptime query_type: type) !*System {
        const sys = try self.allocator.create(System);
        errdefer self.allocator.destroy(sys);
        sys.* = .{ .phase = phase, .query = query_type.desc(), .run = func };
        try self.systems.append(self.allocator, sys);
        return sys;
    }

    pub fn iter(self: *World, desc: QueryDescription) Iterator {
        var d: ?[]const u32 = null;
        for (desc.ids[0..desc.len], desc.operators[0..desc.len]) |id, oper| {
            if (oper != .with) {
                continue;
            }
            const store = self.stores.get(id) orelse return .{ .world = self, .desc = desc, .driver = &.{} };
            const entities = store.entities(store.ptr);
            if (d == null or entities.len < d.?.len) {
                d = entities;
            }
        }
        return .{ .world = self, .desc = desc, .driver = d orelse &.{} };
    }

    pub fn run(self: *World, sys: *System) void {
        switch (sys.state) {
            .idle => {},
            .running => @panic("RUNNING"),
            .done => return,
        }
        if (!sys.enabled) {
            return;
        }
        if (sys.needs) |n| {
            self.run(n);
        }
    }
    pub fn progress(self: *World) !void {
        for (self.systems.items) |sys| {
            sys.has_run = false;
        }
        for (std.enums.values(Phase)) |phase| {
            if (phase == .set or phase == .remove or phase == .ui or phase == .render or phase == .postprocess) {
                continue;
            }
            try self.runPhase(phase);
        }
    }

    pub fn runPhase(self: *World, phase: Phase) !void {
        for (self.systems.items) |sys| {
            if (sys.phase != phase) {
                continue;
            }
            const ready = if (sys.needs) |n| n.has_run else true;
            if (sys.enabled and ready) {
                var it = self.iter(sys.query);
                try sys.run(self, &it);
                sys.has_run = true;
            }
        }
    }
};

test "query" {
    var world: World = .{ .allocator = std.testing.allocator };
    defer world.deinit();
    const a = try world.new();
    const b = try world.new();
    const c = try world.new();
    try world.add(a, @as(u32, 1));
    try world.add(b, @as(u32, 2));
    try world.add(c, @as(u32, 3));
    try world.add(b, @as(f32, 0.5));
    try world.remove(u32, a);
    var it = world.iter(Q.with(u32).without(f32).desc());
    try std.testing.expectEqual(c.id, it.next().?.id);
    try std.testing.expectEqual(null, it.next());
    try std.testing.expectEqual(@as(u32, 2), world.get(u32, b).?.*);
    try std.testing.expectEqual(null, world.get(u32, a));
}

test "set phase" {
    const S = struct {
        var hits: u32 = 0;
        fn onSet(world: *World, it: *World.Iterator) !void {
            while (it.next()) |e| {
                hits += world.get(u32, e).?.*;
            }
        }
    };
    var world: World = .{ .allocator = std.testing.allocator };
    defer world.deinit();
    _ = try world.addSystem(.set, S.onSet, Q.with(u32).with(f32));
    const a = try world.new();
    const b = try world.new();
    try world.add(a, @as(u32, 1)); // no f32 yet: no match
    try world.add(b, @as(u32, 10));
    try world.add(a, @as(f32, 0.5)); // a matches: +1
    try world.add(a, @as(u32, 2)); // re-set: +2
    try world.add(b, @as(u8, 0)); // not a query term
    try world.progress(); // set systems don't run here
    try std.testing.expectEqual(@as(u32, 3), S.hits);
}

test "remove phase" {
    const S = struct {
        var hits: u32 = 0;
        fn onRemove(world: *World, it: *World.Iterator) !void {
            while (it.next()) |e| {
                hits += world.get(u32, e).?.*; // still readable
            }
        }
    };
    var world: World = .{ .allocator = std.testing.allocator };
    defer world.deinit();
    _ = try world.addSystem(.remove, S.onRemove, Q.with(u32).with(f32));
    const a = try world.new();
    const b = try world.new();
    const c = try world.new();
    try world.add(a, @as(u32, 1));
    try world.add(a, @as(f32, 0));
    try world.add(b, @as(u32, 10));
    try world.add(b, @as(f32, 0));
    try world.add(c, @as(u32, 100)); // no f32: never matches
    try world.remove(u32, a); // +1
    try world.remove(u32, a); // already gone: nothing
    try world.remove(u8, b); // not a query term
    try world.destroy(b); // +10, once
    try world.destroy(c);
    try std.testing.expectEqual(@as(u32, 11), S.hits);
    try std.testing.expectEqual(null, world.get(u32, b));
}

test "alive without components" {
    var world: World = .{ .allocator = std.testing.allocator };
    defer world.deinit();
    const a = try world.new();
    try std.testing.expect(world.isAlive(a));
    try world.destroy(a);
    try std.testing.expect(!world.isAlive(a));
}
