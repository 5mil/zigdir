const std = @import("std");
const model = @import("model.zig");
const storage = @import("storage.zig");

const usage =
    \\zigdir — Zig knowledge directory with SQLite persistence
    \\
    \\Usage:
    \\  zigdir serve [port] [dbpath]   Start HTTP API server (default 8080, zigdir.db)
    \\  zigdir seed [dbpath]           Seed sample entities into the database
    \\  zigdir list [dbpath]           List all entities
    \\  zigdir search <query> [dbpath] Search entities by title/summary
    \\
    \\Requires libsqlite3 (install via system package manager).
    \\Data is stored in zigdir.db by default.
    \\
;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        std.debug.print("{s}", .{usage});
        return;
    }

    const cmd = args[1];
    const db_path = if (args.len > 2 and !std.mem.startsWith(u8, args[2], "-") and !std.ascii.isDigit(args[2][0])) args[2] else "zigdir.db";

    var store = try storage.Storage.init(allocator, db_path);
    defer store.deinit();

    if (std.mem.eql(u8, cmd, "serve")) {
        const port: u16 = if (args.len > 2 and std.ascii.isDigit(args[2][0])) try std.fmt.parseInt(u16, args[2], 10) else 8080;
        try serve(&store, port, allocator);
    } else if (std.mem.eql(u8, cmd, "list")) {
        const entities = try store.loadAllEntities(allocator);
        defer {
            for (entities) |e| {
                allocator.free(e.slug);
                allocator.free(e.title);
                if (e.summary) |s| allocator.free(s);
            }
            allocator.free(entities);
        }
        for (entities) |e| {
            std.debug.print("{d}: {s} - {s}\n", .{ e.id, e.slug, e.title });
        }
    } else if (std.mem.eql(u8, cmd, "search")) {
        if (args.len < 3) {
            std.debug.print("Usage: zigdir search <query> [dbpath]\n", .{});
            return;
        }
        const results = try store.search(allocator, args[2]);
        defer {
            for (results) |e| {
                allocator.free(e.slug);
                allocator.free(e.title);
                if (e.summary) |s| allocator.free(s);
            }
            allocator.free(results);
        }
        for (results) |e| {
            std.debug.print("{s}: {s}\n", .{ e.slug, e.title });
        }
    } else if (std.mem.eql(u8, cmd, "seed")) {
        _ = try store.insertEntity("wikipedia", "Wikipedia", "Free encyclopedia collaboratively edited");
        _ = try store.insertEntity("zig", "Zig Programming Language", "A general-purpose programming language designed for robustness, optimality, and clarity");
        _ = try store.insertEntity("knowledge-graph", "Knowledge Graph", "A knowledge base that uses a graph-structured data model");
        std.debug.print("Seeded sample entities into {s}\n", .{db_path});
    } else {
        std.debug.print("Unknown command: {s}\n{s}", .{ cmd, usage });
    }
}

fn serve(store: *storage.Storage, port: u16, allocator: std.mem.Allocator) !void {
    const address = try std.net.Address.parseIp("127.0.0.1", port);
    var server = try address.listen(.{ .reuse_address = true });
    defer server.deinit();

    std.debug.print("zigdir serving on http://127.0.0.1:{d} (DB: zigdir.db)\n", .{port});
    std.debug.print("Endpoints:\n  GET /entities\n  GET /entity/<slug>\n  GET /search?q=<query>\n");

    while (true) {
        const conn = try server.accept();
        defer conn.stream.close();

        var buf: [8192]u8 = undefined;
        const n = try conn.stream.read(&buf);
        const request = buf[0..n];

        var lines = std.mem.splitSequence(u8, request, "\r\n");
        const first = lines.next() orelse continue;
        var parts = std.mem.splitSequence(u8, first, " ");
        const method = parts.next() orelse continue;
        const path = parts.next() orelse continue;

        if (!std.mem.eql(u8, method, "GET")) {
            try conn.stream.writeAll("HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\n\r\n");
            continue;
        }

        var response = std.ArrayList(u8).init(allocator);
        defer response.deinit();

        if (std.mem.eql(u8, path, "/") or std.mem.eql(u8, path, "/entities")) {
            const entities = try store.loadAllEntities(allocator);
            defer {
                for (entities) |e| {
                    allocator.free(e.slug);
                    allocator.free(e.title);
                    if (e.summary) |s| allocator.free(s);
                }
                allocator.free(entities);
            }
            try response.appendSlice("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n[");
            for (entities, 0..) |e, i| {
                if (i > 0) try response.appendSlice(",");
                try std.fmt.format(response.writer(),
                    \\{{"id":{d},"slug":"{s}","title":"{s}","summary":"{s}"}} 
                , .{ e.id, e.slug, e.title, e.summary orelse "" });
            }
            try response.appendSlice("]");
        } else if (std.mem.startsWith(u8, path, "/entity/")) {
            const slug = path["/entity/".len..];
            if (try store.findBySlug(allocator, slug)) |e| {
                defer {
                    allocator.free(e.slug);
                    allocator.free(e.title);
                    if (e.summary) |s| allocator.free(s);
                    if (e.body) |b| allocator.free(b);
                }
                try std.fmt.format(response.writer(),
                    \\HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n{{"id":{d},"slug":"{s}","title":"{s}","summary":"{s}","body":"{s}"}} 
                , .{ e.id, e.slug, e.title, e.summary orelse "", e.body orelse "" });
            } else {
                try response.appendSlice("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
            }
        } else if (std.mem.startsWith(u8, path, "/search?q=")) {
            const q = path["/search?q=".len..];
            const results = try store.search(allocator, q);
            defer {
                for (results) |e| {
                    allocator.free(e.slug);
                    allocator.free(e.title);
                    if (e.summary) |s| allocator.free(s);
                }
                allocator.free(results);
            }
            try response.appendSlice("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n[");
            for (results, 0..) |e, i| {
                if (i > 0) try response.appendSlice(",");
                try std.fmt.format(response.writer(),
                    \\{{"slug":"{s}","title":"{s}"}} 
                , .{ e.slug, e.title });
            }
            try response.appendSlice("]");
        } else {
            try response.appendSlice("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
        }

        try conn.stream.writeAll(response.items);
    }
}
