const std = @import("std");

pub const Request = struct {
    sender: u32,
    opcode: u16,
    body: []const u8,

    pub fn is(self: Request, sender: u32, opcode: u16) bool {
        return self.sender == sender and self.opcode == opcode;
    }

    pub fn word(self: Request, index: usize) u32 {
        return std.mem.readInt(u32, self.body[index * 4 ..][0..4], .little);
    }

    pub fn lastWord(self: Request) u32 {
        return self.word(self.body.len / 4 - 1);
    }
};

/// Splits what a client sent into requests. `at` ends before a request that has not fully arrived.
pub const Requests = struct {
    bytes: []const u8,
    at: usize = 0,

    pub fn next(self: *Requests) ?Request {
        const rest = self.bytes[self.at..];
        if (rest.len < 8) return null;

        const header = std.mem.readInt(u32, rest[4..8], .little);
        const len: usize = header >> 16;
        if (len < 8 or len > rest.len) return null;

        self.at += len;
        return .{
            .sender = std.mem.readInt(u32, rest[0..4], .little),
            .opcode = @truncate(header),
            .body = rest[8..len],
        };
    }
};
