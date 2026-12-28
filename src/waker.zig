const std = @import("std");

const types = @import("types.zig");
const Error = types.Error;

pub const Waker = struct {
    fd: i32,

    pub fn wake(self: Waker) void {
        // A full pipe already wakes the app, so a failed write is fine.
        _ = std.c.write(self.fd, &.{0}, 1);
    }
};

pub const WakePipe = struct {
    ends: [2]i32,

    pub fn init() Error!WakePipe {
        var ends: [2]i32 = undefined;
        const flags: std.c.O = .{
            .CLOEXEC = true,
            .NONBLOCK = true,
        };
        if (std.c.pipe2(&ends, flags) != 0) return error.SystemResources;

        return .{ .ends = ends };
    }

    pub fn deinit(self: *WakePipe) void {
        for (self.ends) |end| _ = std.c.close(end);
    }

    pub fn waker(self: WakePipe) Waker {
        return .{ .fd = self.ends[1] };
    }

    pub fn drain(self: WakePipe) bool {
        var bytes: [64]u8 = undefined;
        var woken = false;
        while (std.c.read(self.ends[0], &bytes, bytes.len) > 0) woken = true;

        return woken;
    }
};

test "waker signals across threads" {
    var pipe = try WakePipe.init();
    defer pipe.deinit();

    try std.testing.expect(!pipe.drain());

    const handle = pipe.waker();
    const thread = try std.Thread.spawn(.{}, Waker.wake, .{handle});
    thread.join();

    var poll_fds: [1]std.posix.pollfd = .{
        .{
            .fd = pipe.ends[0],
            .events = std.posix.POLL.IN,
            .revents = 0,
        },
    };
    const ready = try std.posix.poll(&poll_fds, 1000);
    try std.testing.expectEqual(@as(usize, 1), ready);
    try std.testing.expect(pipe.drain());
    try std.testing.expect(!pipe.drain());
}
