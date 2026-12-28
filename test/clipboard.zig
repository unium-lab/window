const std = @import("std");
const window = @import("window");
const App = window.App;
const Event = window.Event;
const Window = window.Window;

const requests_mod = @import("requests.zig");
const Request = requests_mod.Request;
const Requests = requests_mod.Requests;

pub const compositor_name = 1;
pub const wm_base_name = 2;
pub const seat_name = 3;
pub const manager_name = 4;
const offer_id: u32 = 0xff000000;

pub const Ids = struct {
    registry: u32 = 0,
    sync: u32 = 0,
    compositor: u32 = 0,
    surface: u32 = 0,
    wm_base: u32 = 0,
    xdg_surface: u32 = 0,
    toplevel: u32 = 0,
    seat: u32 = 0,
    keyboard: u32 = 0,
    pointer: u32 = 0,
    manager: u32 = 0,
    device: u32 = 0,
    source: u32 = 0,
    acked: bool = false,
    maximized: bool = false,
    offered: u32 = 0,
    selected: u32 = 0,
    serial: u32 = 0,
    dragged: u32 = 0,
    drag_origin: u32 = 0,
    drag_serial: u32 = 0,
    drag_actions: u32 = 0,
    source_destroyed: bool = false,
    // What the client wants the offer to write to.
    receiver: ?i32 = null,
    wanted: [64]u8 = undefined,
    wanted_len: usize = 0,
};

const Result = struct {
    copied: [64]u8 = undefined,
    copied_len: usize = 0,
    wanted: [64]u8 = undefined,
    wanted_len: usize = 0,
    offered: u32 = 0,
    serial: u32 = 0,
    selected_source: bool = false,
};

const Handler = struct {
    window: Window,
    pasted: [64]u8 = undefined,
    pasted_len: usize = 0,
    keys: usize = 0,

    pub fn onEvent(self: *Handler, app: *App, event: Event) void {
        switch (event) {
            .close_requested => |win| {
                win.close();
                app.quit();
            },
            .key => |pressed| {
                if (pressed.state != .pressed) return;

                self.keys += 1;
                const text = app.clipboard();
                @memcpy(self.pasted[0..text.len], text);
                self.pasted_len = text.len;
                app.setClipboard("from the app");
            },
            else => {},
        }
    }
};

fn stringOf(request: Request) []const u8 {
    return request.body[4..][0 .. request.word(0) - 1];
}

fn parse(bytes: []const u8, fd: ?i32, ids: *Ids) void {
    var requests: Requests = .{ .bytes = bytes };
    while (requests.next()) |request| {
        if (request.is(1, 1)) {
            ids.registry = request.word(0);
        } else if (request.is(1, 0)) {
            ids.sync = request.word(0);
        } else if (request.is(ids.registry, 0)) {
            const bound = request.lastWord();
            switch (request.word(0)) {
                compositor_name => ids.compositor = bound,
                wm_base_name => ids.wm_base = bound,
                seat_name => ids.seat = bound,
                manager_name => ids.manager = bound,
                else => {},
            }
        } else if (request.is(ids.compositor, 0)) {
            ids.surface = request.word(0);
        } else if (request.is(ids.wm_base, 2)) {
            ids.xdg_surface = request.word(0);
        } else if (request.is(ids.xdg_surface, 1)) {
            ids.toplevel = request.word(0);
        } else if (request.is(ids.xdg_surface, 4)) {
            ids.acked = true;
        } else if (request.is(ids.toplevel, 9)) {
            ids.maximized = true;
        } else if (request.is(ids.seat, 0)) {
            ids.pointer = request.word(0);
        } else if (request.is(ids.seat, 1)) {
            ids.keyboard = request.word(0);
        } else if (request.is(ids.manager, 0)) {
            ids.source = request.word(0);
        } else if (request.is(ids.manager, 1)) {
            ids.device = request.word(0);
        } else if (request.is(ids.source, 0)) {
            ids.offered += 1;
        } else if (request.is(ids.source, 1)) {
            ids.source_destroyed = true;
        } else if (request.is(ids.source, 2)) {
            ids.drag_actions = request.word(0);
        } else if (request.is(ids.device, 0)) {
            ids.dragged = request.word(0);
            ids.drag_origin = request.word(1);
            ids.drag_serial = request.word(3);
        } else if (request.is(ids.device, 1)) {
            ids.selected = request.word(0);
            ids.serial = request.word(1);
        } else if (request.is(offer_id, 1)) {
            const wanted = stringOf(request);
            @memcpy(ids.wanted[0..wanted.len], wanted);
            ids.wanted_len = wanted.len;
            ids.receiver = fd;
        }
    }
}

const control_data = std.mem.alignForward(usize, @sizeOf(std.c.cmsghdr), @alignOf(usize));

// Reads what the client sent, with the file it may have passed along.
pub fn receive(server: i32, ids: *Ids) bool {
    var fds: [1]std.posix.pollfd = .{.{
        .fd = server,
        .events = std.posix.POLL.IN,
        .revents = 0,
    }};
    const ready = std.posix.poll(&fds, 2000) catch return false;
    if (ready == 0) return false;

    var bytes: [4096]u8 = undefined;
    var vector: [1]std.posix.iovec = .{.{
        .base = &bytes,
        .len = bytes.len,
    }};
    var control: [64]u8 align(@alignOf(usize)) = undefined;
    var message: std.c.msghdr = .{
        .name = null,
        .namelen = 0,
        .iov = &vector,
        .iovlen = 1,
        .control = &control,
        .controllen = control.len,
        .flags = 0,
    };
    const count = std.c.recvmsg(server, &message, 0);
    if (count <= 0) return false;

    var fd: ?i32 = null;
    if (message.controllen >= control_data) {
        const header: *const std.c.cmsghdr = @ptrCast(&control);
        if (header.level == std.c.SOL.SOCKET and header.type == std.c.SCM.RIGHTS)
            fd = std.mem.readInt(i32, control[control_data..][0..4], .little);
    }

    parse(bytes[0..@intCast(count)], fd, ids);

    return true;
}

pub fn Message(comptime capacity: usize) type {
    return struct {
        bytes: [capacity]u8 = undefined,
        len: usize = 8,

        const Self = @This();

        pub fn of(object: u32, opcode: u16) Self {
            var message: Self = .{};
            std.mem.writeInt(u32, message.bytes[0..4], object, .little);
            std.mem.writeInt(u32, message.bytes[4..8], opcode, .little);

            return message;
        }

        pub fn add(self: *Self, value: u32) void {
            std.mem.writeInt(u32, self.bytes[self.len..][0..4], value, .little);
            self.len += 4;
        }

        pub fn addString(self: *Self, text: []const u8) void {
            self.add(@intCast(text.len + 1));
            @memcpy(self.bytes[self.len..][0..text.len], text);
            const padded = std.mem.alignForward(usize, text.len + 1, 4);
            @memset(self.bytes[self.len + text.len ..][0 .. padded - text.len], 0);
            self.len += padded;
        }

        pub fn finished(self: *Self) []const u8 {
            const header = std.mem.readInt(u32, self.bytes[4..8], .little);
            std.mem.writeInt(u32, self.bytes[4..8], header | @as(u32, @intCast(self.len)) << 16, .little);

            return self.bytes[0..self.len];
        }
    };
}

pub fn send(server: i32, bytes: []const u8) void {
    _ = std.c.write(server, bytes.ptr, bytes.len);
}

pub fn sendWords(server: i32, object: u32, opcode: u16, words: []const u32) void {
    var message: Message(64) = .of(object, opcode);
    for (words) |value| message.add(value);
    send(server, message.finished());
}

pub fn sendString(server: i32, object: u32, opcode: u16, text: []const u8) void {
    var message: Message(128) = .of(object, opcode);
    message.addString(text);
    send(server, message.finished());
}

pub fn sendGlobal(server: i32, ids: *const Ids, name: u32, interface: []const u8, version: u32) void {
    var message: Message(128) = .of(ids.registry, 0);
    message.add(name);
    message.addString(interface);
    message.add(version);
    send(server, message.finished());
}

// Asks the source of the client for its text, through a pipe it passes along.
pub fn sendWithFile(server: i32, bytes: []const u8, fd: i32) void {
    var vector: [1]std.posix.iovec_const = .{.{
        .base = bytes.ptr,
        .len = bytes.len,
    }};
    var control: [control_data + 8]u8 align(@alignOf(usize)) = @splat(0);
    const header: *std.c.cmsghdr = @ptrCast(&control);
    header.* = .{
        .len = control_data + 4,
        .level = std.c.SOL.SOCKET,
        .type = std.c.SCM.RIGHTS,
    };
    std.mem.writeInt(i32, control[control_data..][0..4], fd, .little);
    const message: std.c.msghdr_const = .{
        .name = null,
        .namelen = 0,
        .iov = &vector,
        .iovlen = 1,
        .control = &control,
        .controllen = control.len,
        .flags = 0,
    };
    _ = std.c.sendmsg(server, &message, 0);
}

pub fn readAll(fd: i32, into: []u8) usize {
    var filled: usize = 0;
    while (filled < into.len) {
        const count = std.posix.read(fd, into[filled..]) catch break;
        if (count == 0) break;
        filled += count;
    }

    return filled;
}

fn compositor(server: i32, result: *Result) void {
    defer _ = std.c.close(server);
    var ids: Ids = .{};

    while (ids.sync == 0)
        if (!receive(server, &ids)) return;

    sendGlobal(server, &ids, compositor_name, "wl_compositor", 6);
    sendGlobal(server, &ids, wm_base_name, "xdg_wm_base", 5);
    sendGlobal(server, &ids, seat_name, "wl_seat", 8);
    sendGlobal(server, &ids, manager_name, "wl_data_device_manager", 3);
    sendWords(server, ids.sync, 0, &.{0});
    sendWords(server, 1, 1, &.{ids.sync});

    while (ids.device == 0)
        if (!receive(server, &ids)) return;
    sendWords(server, ids.seat, 0, &.{2});

    while (ids.keyboard == 0 or ids.toplevel == 0)
        if (!receive(server, &ids)) return;
    var configure: Message(64) = .of(ids.toplevel, 0);
    configure.add(640);
    configure.add(480);
    configure.add(0);
    send(server, configure.finished());
    sendWords(server, ids.xdg_surface, 0, &.{100});

    while (!ids.acked)
        if (!receive(server, &ids)) return;

    sendWords(server, ids.keyboard, 1, &.{
        30,
        ids.surface,
        0,
    });
    sendWords(server, ids.device, 0, &.{offer_id});
    sendString(server, offer_id, 0, "text/html");
    sendString(server, offer_id, 0, "text/plain;charset=utf-8");
    sendString(server, offer_id, 0, "text/plain");
    sendWords(server, ids.device, 5, &.{offer_id});
    sendWords(server, ids.keyboard, 3, &.{
        31,
        0,
        30,
        1,
    });

    while (ids.receiver == null)
        if (!receive(server, &ids)) return;
    const text = "from the compositor";
    _ = std.c.write(ids.receiver.?, text, text.len);
    _ = std.c.close(ids.receiver.?);
    @memcpy(result.wanted[0..ids.wanted_len], ids.wanted[0..ids.wanted_len]);
    result.wanted_len = ids.wanted_len;

    while (ids.selected == 0)
        if (!receive(server, &ids)) return;
    result.offered = ids.offered;
    result.serial = ids.serial;
    result.selected_source = ids.selected == ids.source;

    var ends: [2]i32 = undefined;
    if (std.c.pipe2(&ends, .{ .CLOEXEC = true }) != 0) return;
    var ask: Message(64) = .of(ids.source, 1);
    ask.addString("UTF8_STRING");
    sendWithFile(server, ask.finished(), ends[1]);
    _ = std.c.close(ends[1]);
    result.copied_len = readAll(ends[0], &result.copied);
    _ = std.c.close(ends[0]);

    sendWords(server, ids.toplevel, 1, &.{});
    while (receive(server, &ids)) {}
}

test "the clipboard pastes what another program offers and offers what was copied" {
    const probe = std.c.dlopen("libwayland-client.so.0", .{ .LAZY = true }) orelse return error.SkipZigTest;
    _ = std.c.dlclose(probe);

    var pair: [2]i32 = .{
        -1,
        -1,
    };
    const kind: u32 = std.c.SOCK.STREAM | std.c.SOCK.CLOEXEC;
    try std.testing.expectEqual(0, std.c.socketpair(std.c.AF.UNIX, kind, 0, &pair));

    var result: Result = .{};
    const server = try std.Thread.spawn(.{}, compositor, .{
        pair[0],
        &result,
    });
    defer server.join();

    var app = try App.initWithFd(std.testing.allocator, pair[1]);
    defer app.deinit();

    var handler: Handler = .{
        .window = try app.createWindow(.{
            .title = "clipboard",
            .width = 640,
            .height = 480,
        }),
    };
    try app.run(&handler);

    try std.testing.expectEqual(1, handler.keys);
    try std.testing.expectEqualStrings("from the compositor", handler.pasted[0..handler.pasted_len]);
    try std.testing.expectEqualStrings("text/plain;charset=utf-8", result.wanted[0..result.wanted_len]);
    try std.testing.expect(result.selected_source);
    try std.testing.expectEqual(31, result.serial);
    try std.testing.expectEqual(5, result.offered);
    try std.testing.expectEqualStrings("from the app", result.copied[0..result.copied_len]);
}
