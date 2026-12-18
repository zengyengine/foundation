//! Reservations example: share a capacity, reject a conflict, then expire a timed claim.
const std = @import("std");
const reservations = @import("reservations");

pub fn main() !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();

    var table = reservations.Table.init(gpa.allocator());
    defer table.deinit();
    try table.define(10, 2);

    const first = try table.acquire(.{ .resource = 10, .owner = 1, .duration_ticks = 300 });
    const second = try table.acquire(.{ .resource = 10, .owner = 2 });
    const rejected = if (table.acquire(.{ .resource = 10, .owner = 3 })) |_| false else |_| true;
    table.tick(300);
    const expired = !table.isValid(first);
    const kept = table.isValid(second);
    _ = table.release(second);

    if (!rejected or !expired or !kept or table.remaining(10) != 2) {
        return error.UnexpectedReservations;
    }

    std.debug.print("shared capacity rejected the third owner and expired the timed claim\n", .{});
}
