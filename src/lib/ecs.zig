const std = @import("std");
const Phase = enum {
    preupdate,
    update,
    postupdate,
};

const Entity = struct {
    id: u32,
};

fn Component(comptime T: type) type {
    return struct {
        value: T,
    };
}
fn typeId(comptime T: type) usize {
    _ = T;
    return @intFromPtr(&struct {
        var id: u8 = 0;
    }.id);
}
const Store = struct {
    ptr: *anyopaque,
    deinit: *const fn (*anyopaque, std.mem.Allocator) void,
};

pub const World = struct {
    pub const System = struct {
        phase: Phase,
        run: *const fn (*World) void,
    };
    allocator: std.mem.Allocator,
    next_id: u32 = 0,
    stores: std.AutoHashMapUnmanaged(usize, Store) = .empty,
    systems: std.ArrayList(System) = .empty,
    pub fn init(allocator: std.mem.Allocator) World {
        return .{ .allocator = allocator };
    }
    pub fn deinit(self: *World) void {
        while (self.stores.valueIterator().next()) |store| {
            store.deinit(store.ptr, self.allocator);
            self.stores.deinit(self.allocator);
            self.systems.deinit(self.allocator);
        }
    }
    pub fn new(self: *World) Entity {
        defer self.next_id += 1;
        return .{ .id = self.next_id };
    }
};
