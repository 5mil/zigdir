const std = @import("std");
const model = @import("model.zig");
const storage = @import("storage.zig");

const usage =
    \\zigdir — Zig knowledge directory with SQLite persistence
    \\
    \\Usage:
    \\  zigdir serve [port] [dbpath]   Start HTTP server (HTML UI + JSON API)
    \\  zigdir seed [dbpath]           Seed sample entities, facts, and relations
    \\  zigdir list [dbpath]           List all entities
    \\  zigdir search <query> [dbpath] Search entities by title/summary
    \\
    \\Requires libsqlite3.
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
        const wiki_id = try store.insertEntity("wikipedia", "Wikipedia", "Free encyclopedia collaboratively edited");
        const zig_id = try store.insertEntity("zig", "Zig Programming Language", "A general-purpose programming language designed for robustness, optimality, and clarity");
        const kg_id = try store.insertEntity("knowledge-graph", "Knowledge Graph", "A knowledge base that uses a graph-structured data model");

        _ = try store.insertFact(wiki_id, "Wikipedia is a free online encyclopedia", "statement");
        _ = try store.insertFact(zig_id, "Zig is a systems programming language", "statement");
        _ = try store.insertFact(kg_id, "Knowledge graphs represent entities and their relationships", "statement");

        _ = try store.insertRelation(wiki_id, kg_id, "is-a");
        _ = try store.insertRelation(zig_id, kg_id, "can-model");

        std.debug.print("Seeded sample entities, facts, and relations into {s}\n", .{db_path});
    } else {
        std.debug.print("Unknown command: {s}\n{s}", .{ cmd, usage });
    }
}

fn serve(store: *storage.Storage, port: u16, allocator: std.mem.Allocator) !void {
    const address = try std.net.Address.parseIp("127.0.0.1", port);
    var server = try address.listen(.{ .reuse_address = true });
    defer server.deinit();

    std.debug.print("zigdir serving on http://127.0.0.1:{d} (DB: zigdir.db)\n", .{port});
    std.debug.print("HTML UI: /\nJSON API: /api/entities, /api/entity/<slug>, /api/entity/<slug>/facts, /api/entity/<slug>/relations, /api/search?q=\nPOST /api/entities (form or JSON)\n");

    while (true) {
        const conn = try server.accept();
        defer conn.stream.close();

        var buf: [16384]u8 = undefined;
        const n = try conn.stream.read(&buf);
        const request = buf[0..n];

        var lines = std.mem.splitSequence(u8, request, "\r\n");
        const first = lines.next() orelse continue;
        var parts = std.mem.splitSequence(u8, first, " ");
        const method = parts.next() orelse continue;
        const path = parts.next() orelse continue;

        var response = std.ArrayList(u8).init(allocator);
        defer response.deinit();

        if (std.mem.eql(u8, method, "GET")) {
            if (std.mem.eql(u8, path, "/") or std.mem.eql(u8, path, "/ui")) {
                try renderHtmlList(store, allocator, &response);
            } else if (std.mem.startsWith(u8, path, "/entity/") and !std.mem.startsWith(u8, path, "/api/")) {
                const slug = path["/entity/".len..];
                try renderHtmlEntity(store, allocator, slug, &response);
            } else if (std.mem.eql(u8, path, "/api/entities") or std.mem.eql(u8, path, "/api")) {
                try renderJsonEntities(store, allocator, &response);
            } else if (std.mem.startsWith(u8, path, "/api/entity/") and std.mem.endsWith(u8, path, "/facts")) {
                const slug_end = path.len - "/facts".len;
                const slug = path["/api/entity/".len..slug_end];
                try renderJsonFacts(store, allocator, slug, &response);
            } else if (std.mem.startsWith(u8, path, "/api/entity/") and std.mem.endsWith(u8, path, "/relations")) {
                const slug_end = path.len - "/relations".len;
                const slug = path["/api/entity/".len..slug_end];
                try renderJsonRelations(store, allocator, slug, &response);
            } else if (std.mem.startsWith(u8, path, "/api/entity/")) {
                const slug = path["/api/entity/".len..];
                try renderJsonEntity(store, allocator, slug, &response);
            } else if (std.mem.startsWith(u8, path, "/api/search?q=")) {
                const q = path["/api/search?q=".len..];
                try renderJsonSearch(store, allocator, q, &response);
            } else {
                try response.appendSlice("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
            }
        } else if (std.mem.eql(u8, method, "POST") and (std.mem.eql(u8, path, "/api/entities") or std.mem.eql(u8, path, "/entities"))) {
            try handlePostEntity(store, allocator, request, &response);
        } else {
            try response.appendSlice("HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\n\r\n");
        }

        try conn.stream.writeAll(response.items);
    }
}

fn renderHtmlList(store: *storage.Storage, allocator: std.mem.Allocator, response: *std.ArrayList(u8)) !void {
    const entities = try store.loadAllEntities(allocator);
    defer {
        for (entities) |e| {
            allocator.free(e.slug);
            allocator.free(e.title);
            if (e.summary) |s| allocator.free(s);
        }
        allocator.free(entities);
    }

    try response.appendSlice("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n\r\n");
    try response.appendSlice(
        \\<!DOCTYPE html><html><head><title>zigdir</title>
        \\<style>body{font-family:system-ui,sans-serif;max-width:800px;margin:40px auto;padding:0 20px;line-height:1.5}
        \\h1{margin-bottom:0.2em} a{color:#06c} .card{border:1px solid #ddd;padding:12px;margin:8px 0;border-radius:6px}
        \\form{margin:20px 0;padding:16px;background:#f8f8f8;border-radius:6px} input,textarea{width:100%;padding:8px;margin:4px 0;box-sizing:border-box}
        \\button{padding:8px 16px;background:#06c;color:white;border:none;border-radius:4px;cursor:pointer}</style></head><body>
        \\<h1>zigdir</h1><p>Entity-centric knowledge directory</p>
        \\<form method="POST" action="/api/entities">
        \\  <h3>Create entity</h3>
        \\  <input name="slug" placeholder="slug" required>
        \\  <input name="title" placeholder="title" required>
        \\  <textarea name="summary" placeholder="summary" rows="2"></textarea>
        \\  <button type="submit">Create</button>
        \\</form>
        \\<h2>Entities</h2>
    );

    for (entities) |e| {
        try std.fmt.format(response.writer(),
            \\  <div class="card"><a href="/entity/{s}"><strong>{s}</strong></a><br>{s}</div>
        , .{ e.slug, e.title, e.summary orelse "" });
    }

    try response.appendSlice("</body></html>");
}

fn renderHtmlEntity(store: *storage.Storage, allocator: std.mem.Allocator, slug: []const u8, response: *std.ArrayList(u8)) !void {
    if (try store.findBySlug(allocator, slug)) |e| {
        defer {
            allocator.free(e.slug);
            allocator.free(e.title);
            if (e.summary) |s| allocator.free(s);
            if (e.body) |b| allocator.free(b);
        }
        const facts = try store.loadFactsForEntity(allocator, @intCast(e.id));
        defer {
            for (facts) |f| {
                allocator.free(f.claim);
                allocator.free(f.fact_type);
                allocator.free(f.status);
            }
            allocator.free(facts);
        }
        const rels = try store.loadRelationsForEntity(allocator, @intCast(e.id));
        defer {
            for (rels) |r| allocator.free(r.relation_type);
            allocator.free(rels);
        }

        try response.appendSlice("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n\r\n");
        try std.fmt.format(response.writer(),
            \\<!DOCTYPE html><html><head><title>{s}</title>
            \\<style>body{{font-family:system-ui,sans-serif;max-width:800px;margin:40px auto;padding:0 20px;line-height:1.5}}
            \\a{{color:#06c}} .card{{border:1px solid #ddd;padding:12px;margin:8px 0;border-radius:6px}}</style></head><body>
            \\<p><a href="/">← back</a></p>
            \\<h1>{s}</h1><p>{s}</p>
            \\<h2>Facts</h2>
        , .{ e.title, e.title, e.summary orelse "" });

        for (facts) |f| {
            try std.fmt.format(response.writer(), "<div class=\"card\">{s} <small>({s})</small></div>", .{ f.claim, f.fact_type });
        }

        try response.appendSlice("<h2>Relations</h2>");
        for (rels) |r| {
            try std.fmt.format(response.writer(), "<div class=\"card\">{s}: {d} → {d}</div>", .{ r.relation_type, r.source_entity_id, r.target_entity_id });
        }

        try response.appendSlice("</body></html>");
    } else {
        try response.appendSlice("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
    }
}

fn handlePostEntity(store: *storage.Storage, allocator: std.mem.Allocator, request: []const u8, response: *std.ArrayList(u8)) !void {
    // Simple form body parser (application/x-www-form-urlencoded)
    const body_start = std.mem.indexOf(u8, request, "\r\n\r\n") orelse return;
    const body = request[body_start + 4 ..];

    var slug: ?[]const u8 = null;
    var title: ?[]const u8 = null;
    var summary: ?[]const u8 = null;

    var pairs = std.mem.splitSequence(u8, body, "&");
    while (pairs.next()) |pair| {
        var kv = std.mem.splitSequence(u8, pair, "=");
        const key = kv.next() orelse continue;
        const val = kv.next() orelse "";
        // Basic URL decode (%20 -> space, + -> space)
        const decoded = try urlDecode(allocator, val);
        defer allocator.free(decoded);
        if (std.mem.eql(u8, key, "slug")) slug = try allocator.dupe(u8, decoded);
        if (std.mem.eql(u8, key, "title")) title = try allocator.dupe(u8, decoded);
        if (std.mem.eql(u8, key, "summary")) summary = try allocator.dupe(u8, decoded);
    }

    if (slug) |s| {
        if (title) |t| {
            _ = try store.insertEntity(s, t, summary);
            try response.appendSlice("HTTP/1.1 303 See Other\r\nLocation: /\r\nContent-Length: 0\r\n\r\n");
            return;
        }
    }
    try response.appendSlice("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n");
}

fn urlDecode(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    var out = std.ArrayList(u8).init(allocator);
    var i: usize = 0;
    while (i < input.len) : (i += 1) {
        if (input[i] == '%' and i + 2 < input.len) {
            const hex = input[i + 1 .. i + 3];
            const val = try std.fmt.parseInt(u8, hex, 16);
            try out.append(val);
            i += 2;
        } else if (input[i] == '+') {
            try out.append(' ');
        } else {
            try out.append(input[i]);
        }
    }
    return out.toOwnedSlice();
}

fn renderJsonEntities(store: *storage.Storage, allocator: std.mem.Allocator, response: *std.ArrayList(u8)) !void {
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
}

fn renderJsonEntity(store: *storage.Storage, allocator: std.mem.Allocator, slug: []const u8, response: *std.ArrayList(u8)) !void {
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
}

fn renderJsonFacts(store: *storage.Storage, allocator: std.mem.Allocator, slug: []const u8, response: *std.ArrayList(u8)) !void {
    if (try store.findBySlug(allocator, slug)) |e| {
        defer {
            allocator.free(e.slug);
            allocator.free(e.title);
            if (e.summary) |s| allocator.free(s);
            if (e.body) |b| allocator.free(b);
        }
        const facts = try store.loadFactsForEntity(allocator, @intCast(e.id));
        defer {
            for (facts) |f| {
                allocator.free(f.claim);
                allocator.free(f.fact_type);
                allocator.free(f.status);
            }
            allocator.free(facts);
        }
        try response.appendSlice("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n[");
        for (facts, 0..) |f, i| {
            if (i > 0) try response.appendSlice(",");
            try std.fmt.format(response.writer(),
                \\{{"id":{d},"claim":"{s}","fact_type":"{s}","confidence":{d:.2}}} 
            , .{ f.id, f.claim, f.fact_type, f.confidence });
        }
        try response.appendSlice("]");
    } else {
        try response.appendSlice("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
    }
}

fn renderJsonRelations(store: *storage.Storage, allocator: std.mem.Allocator, slug: []const u8, response: *std.ArrayList(u8)) !void {
    if (try store.findBySlug(allocator, slug)) |e| {
        defer {
            allocator.free(e.slug);
            allocator.free(e.title);
            if (e.summary) |s| allocator.free(s);
            if (e.body) |b| allocator.free(b);
        }
        const rels = try store.loadRelationsForEntity(allocator, @intCast(e.id));
        defer {
            for (rels) |r| allocator.free(r.relation_type);
            allocator.free(rels);
        }
        try response.appendSlice("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n\r\n[");
        for (rels, 0..) |r, i| {
            if (i > 0) try response.appendSlice(",");
            try std.fmt.format(response.writer(),
                \\{{"id":{d},"source":{d},"target":{d},"type":"{s}"}} 
            , .{ r.id, r.source_entity_id, r.target_entity_id, r.relation_type });
        }
        try response.appendSlice("]");
    } else {
        try response.appendSlice("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n");
    }
}

fn renderJsonSearch(store: *storage.Storage, allocator: std.mem.Allocator, q: []const u8, response: *std.ArrayList(u8)) !void {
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
}
