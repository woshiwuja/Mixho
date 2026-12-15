const std = @import("std");
const Phase = enum {
    preupdate,
    update,
    postupdate,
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
const Entity = struct {
    id: u32,
};

fn Component(comptime T: type) type {
    return struct {
        value: T,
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
    return &next;
}
pub fn Query(comptime ts: []const QueryTerm) type {
    if (ts.len > max_terms) @compileError(std.fmt.comptimePrint("Too many query terms, max: {}, got: {}", .{ max_terms, ts.len }));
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
        run: *const fn (*World, *Iterator) void,
        needs: ?*System = null,
        query: QueryDescription,
        enabled: bool = true,
    };
    allocator: std.mem.Allocator,
    next_id: u32 = 0,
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
        while (it.next()) |store| store.deinit(store.ptr, self.allocator);
        self.stores.deinit(self.allocator);
        self.systems.deinit(self.allocator);
    }

    pub fn new(self: *World) Entity {
        defer self.next_id += 1;
        return .{ .id = self.next_id };
    }

    pub fn addSystem(self: *World, phase: Phase, func: *const fn (world: *World, iterator: *Iterator) void, comptime query_type: type) !void {
        try self.systems.append(self.allocator, .{ .phase = phase, .query = query_type.desc(), .run = func });
    }

    pub fn iter(self: *World, desc: QueryDescription) Iterator {
        var d: ?[]const u32 = null;
        for (desc.ids[0..desc.len], desc.operators[0..desc.len]) |id, oper| {
            if (oper != .with) continue;
            const store = self.stores.get(id) orelse return .{ .world = self, .desc = desc, .driver = &.{} };
            const entities = store.entities(store.ptr);
            if (d == null or entities.len < d.?.len) {
                d = entities;
            }
        }
        return .{ .world = self, .desc = desc, .driver = d };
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
    pub fn progress(self: *World) void {
        for (self.systems.items) |sys| sys.has_run = false;
        for (std.enums.values(Phase)) |phase| {
            for (self.systems.items) |sys| {
                if (sys.phase != phase) continue;
                const ready = if (sys.needs) |n| n.has_run else true;
                switch (sys.enabled and ready) {
                    true => {
                        var it = self.iter(sys.query);
                        sys.run(self, &it);
                        sys.has_run = true;
                    },
                    false => {},
                }
            }
        }
    }
};
