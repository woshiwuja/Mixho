const std = @import("std");
const ig = @import("imgui");
const ecs = @import("./ecs.zig");

pub fn panelSystem(world: *ecs.World, _: *ecs.World.Iterator) !void {
    _ = ig.igBegin("Entities", null, 0);
    defer ig.igEnd();
    var e: u32 = 0;
    while (e < world.next_id) : (e += 1) {
        if (!world.isAlive(.{ .id = e })) {
            continue;
        }
        var label: [32]u8 = undefined;
        _ = try std.fmt.bufPrint(&label, "Entity {d}\x00", .{e});
        if (!ig.igTreeNode_Str(&label)) {
            continue;
        }
        var it = world.stores.valueIterator();
        while (it.next()) |s| {
            if (s.has(s.ptr, e)) {
                s.inspect(s.ptr, e);
            }
        }
        ig.igTreePop();
    }
    if (ig.igButton("Add", .{ .x = 20, .y = 10 })) {
        _ = try world.new();
    }
}

// Widget for `ptr.*`. Const pointers are shown disabled, so ImGui never writes through them.
pub fn field(label: [*:0]const u8, ptr: anytype) void {
    const P = @TypeOf(ptr);
    const is_const = @typeInfo(P).pointer.attrs.@"const";
    if (is_const) {
        ig.igBeginDisabled(true);
    }
    defer if (is_const) {
        ig.igEndDisabled();
    };
    editable(label, @constCast(ptr));
}

fn editable(label: [*:0]const u8, ptr: anytype) void {
    const T = @typeInfo(@TypeOf(ptr)).pointer.child;
    switch (@typeInfo(T)) {
        .bool => {
            _ = ig.igCheckbox(label, ptr);
        },
        .int, .float => {
            if (dataType(T)) |dt| {
                const speed: f32 = if (@typeInfo(T) == .float) 0.01 else 1;
                _ = ig.igDragScalar(label, dt, ptr, speed, null, null, null, 0);
            } else {
                text(label, ptr.*);
            }
        },
        .@"enum" => |info| {
            if (info.mode != .exhaustive) {
                text(label, ptr.*);
                return;
            }
            if (ig.igBeginCombo(label, @tagName(ptr.*), 0)) {
                inline for (info.field_names) |name| {
                    const value = @field(T, name);
                    if (ig.igSelectable_Bool(name, ptr.* == value, 0, .{ .x = 0, .y = 0 })) {
                        ptr.* = value;
                    }
                }
                ig.igEndCombo();
            }
        },
        .array => |info| {
            if (info.child == f32 and info.len >= 2 and info.len <= 4) {
                _ = switch (info.len) {
                    2 => ig.igDragFloat2(label, ptr, 0.01, 0, 0, "%.3f", 0),
                    3 => ig.igDragFloat3(label, ptr, 0.01, 0, 0, "%.3f", 0),
                    else => ig.igDragFloat4(label, ptr, 0.01, 0, 0, "%.3f", 0),
                };
                return;
            }
            list(label, ptr[0..]);
        },
        .optional => {
            if (ptr.*) |*value| {
                field(label, value);
            } else {
                text(label, @as([]const u8, "null"));
            }
        },
        .pointer => |info| {
            if (info.size == .slice and info.child == u8) {
                text(label, @as([]const u8, ptr.*));
            } else if (info.size == .slice and @typeInfo(info.child) != .@"opaque") {
                list(label, ptr.*);
            } else {
                text(label, ptr.*);
            }
        },
        .@"struct" => |info| {
            // Packed fields have no address, so the whole struct is printed instead.
            if (info.layout == .@"packed") {
                text(label, ptr.*);
                return;
            }
            // za.Vec3 & co: a struct wrapping one `data` array is shown as the array.
            if (info.field_names.len == 1 and comptime std.mem.eql(u8, info.field_names[0], "data")) {
                field(label, &ptr.data);
                return;
            }
            if (!ig.igTreeNode_Str(label)) {
                return;
            }
            inline for (info.field_names) |name| {
                field(name, &@field(ptr, name));
            }
            ig.igTreePop();
        },
        .@"union" => |info| {
            if (info.tag_type == null) {
                text(label, @as([]const u8, "untagged union"));
                return;
            }
            switch (ptr.*) {
                inline else => |*payload, tag| {
                    var buf: [128]u8 = undefined;
                    const name = std.fmt.bufPrint(&buf, "{s} ({s})\x00", .{ std.mem.span(label), @tagName(tag) }) catch return;
                    field(@ptrCast(name.ptr), payload);
                },
            }
        },
        else => text(label, ptr.*),
    }
}

fn list(label: [*:0]const u8, items: anytype) void {
    var buf: [128]u8 = undefined;
    const name = std.fmt.bufPrint(&buf, "{s} [{d}]\x00", .{ std.mem.span(label), items.len }) catch return;
    if (!ig.igTreeNode_Str(@ptrCast(name.ptr))) {
        return;
    }
    // ponytail: first 256 elements only, add an ImGuiListClipper when bigger lists matter.
    for (items[0..@min(items.len, 256)], 0..) |*item, i| {
        var index: [16]u8 = undefined;
        _ = std.fmt.bufPrint(&index, "[{d}]\x00", .{i}) catch return;
        ig.igPushID_Int(@intCast(i));
        field(@ptrCast(&index), item);
        ig.igPopID();
    }
    ig.igTreePop();
}

fn dataType(comptime T: type) ?ig.ImGuiDataType {
    return switch (T) {
        i8 => ig.ImGuiDataType_S8,
        u8 => ig.ImGuiDataType_U8,
        i16 => ig.ImGuiDataType_S16,
        u16 => ig.ImGuiDataType_U16,
        i32, c_int => ig.ImGuiDataType_S32,
        u32, c_uint => ig.ImGuiDataType_U32,
        i64, isize => ig.ImGuiDataType_S64,
        u64, usize => ig.ImGuiDataType_U64,
        f32 => ig.ImGuiDataType_Float,
        f64 => ig.ImGuiDataType_Double,
        else => null,
    };
}

fn text(label: [*:0]const u8, value: anytype) void {
    var buf: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    if (@TypeOf(value) == []const u8) {
        w.print("{s}: {s}", .{ std.mem.span(label), value }) catch {};
    } else {
        w.print("{s}: {any}", .{ std.mem.span(label), value }) catch {};
    }
    const out = w.buffered();
    ig.igTextUnformatted(out.ptr, out.ptr + out.len);
}
