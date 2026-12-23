const std = @import("std");
const c = @cImport({
    @cInclude("sqlite3.h");
});
const model = @import("model.zig");

pub const Storage = struct {
    db: ?*c.sqlite3 = null,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, path: []const u8) !Storage {
        var self = Storage{ .allocator = allocator };
        const path_z = try allocator.dupeZ(u8, path);
        defer allocator.free(path_z);

        const rc = c.sqlite3_open(path_z.ptr, &self.db);
        if (rc != c.SQLITE_OK) {
            std.debug.print("Failed to open database: {s}\n", .{c.sqlite3_errmsg(self.db)});
            return error.OpenFailed;
        }

        try self.exec(
            \\CREATE TABLE IF NOT EXISTS entities (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  slug TEXT UNIQUE NOT NULL,
            \\  title TEXT NOT NULL,
            \\  summary TEXT,
            \\  body TEXT,
            \\  entity_type TEXT DEFAULT 'other',
            \\  status TEXT DEFAULT 'draft',
            \\  credibility_score REAL DEFAULT 0.5,
            \\  view_count INTEGER DEFAULT 0,
            \\  created_at INTEGER NOT NULL
            \\);
        );

        try self.exec(
            \\CREATE TABLE IF NOT EXISTS facts (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  entity_id INTEGER NOT NULL,
            \\  claim TEXT NOT NULL,
            \\  fact_type TEXT DEFAULT 'statement',
            \\  confidence REAL DEFAULT 0.5,
            \\  status TEXT DEFAULT 'active',
            \\  FOREIGN KEY(entity_id) REFERENCES entities(id) ON DELETE CASCADE
            \\);
        );

        try self.exec("CREATE INDEX IF NOT EXISTS idx_entities_slug ON entities(slug);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_entities_title ON entities(title);");

        return self;
    }

    pub fn deinit(self: *Storage) void {
        if (self.db) |db| {
            _ = c.sqlite3_close(db);
        }
    }

    fn exec(self: *Storage, sql: []const u8) !void {
        var errmsg: [*c]u8 = null;
        const rc = c.sqlite3_exec(self.db, sql.ptr, null, null, &errmsg);
        if (rc != c.SQLITE_OK) {
            if (errmsg) |e| {
                std.debug.print("SQL error: {s}\n", .{e});
                c.sqlite3_free(e);
            }
            return error.SqlError;
        }
    }

    pub fn insertEntity(self: *Storage, slug: []const u8, title: []const u8, summary: ?[]const u8) !i64 {
        const sql = "INSERT INTO entities (slug, title, summary, created_at) VALUES (?, ?, ?, ?);";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, @intCast(sql.len), &stmt, null) != c.SQLITE_OK) {
            return error.PrepareFailed;
        }
        defer _ = c.sqlite3_finalize(stmt);

        _ = c.sqlite3_bind_text(stmt, 1, slug.ptr, @intCast(slug.len), null);
        _ = c.sqlite3_bind_text(stmt, 2, title.ptr, @intCast(title.len), null);
        if (summary) |s| {
            _ = c.sqlite3_bind_text(stmt, 3, s.ptr, @intCast(s.len), null);
        } else {
            _ = c.sqlite3_bind_null(stmt, 3);
        }
        _ = c.sqlite3_bind_int64(stmt, 4, std.time.timestamp());

        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) {
            return error.InsertFailed;
        }
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn loadAllEntities(self: *Storage, allocator: std.mem.Allocator) ![]model.Entity {
        const sql = "SELECT id, slug, title, summary, entity_type, status, credibility_score, view_count, created_at FROM entities ORDER BY id;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) {
            return error.PrepareFailed;
        }
        defer _ = c.sqlite3_finalize(stmt);

        var list = std.ArrayList(model.Entity).init(allocator);
        errdefer list.deinit();

        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            const id = @as(u64, @intCast(c.sqlite3_column_int64(stmt, 0)));
            const slug_ptr = c.sqlite3_column_text(stmt, 1);
            const slug_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 1)));
            const title_ptr = c.sqlite3_column_text(stmt, 2);
            const title_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 2)));

            const slug = try allocator.dupe(u8, slug_ptr[0..slug_len]);
            const title = try allocator.dupe(u8, title_ptr[0..title_len]);

            var summary: ?[]const u8 = null;
            if (c.sqlite3_column_type(stmt, 3) != c.SQLITE_NULL) {
                const sum_ptr = c.sqlite3_column_text(stmt, 3);
                const sum_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 3)));
                summary = try allocator.dupe(u8, sum_ptr[0..sum_len]);
            }

            const e = model.Entity{
                .id = id,
                .slug = slug,
                .title = title,
                .summary = summary,
                .entity_type = .other,
                .status = .published,
                .credibility_score = @floatCast(c.sqlite3_column_double(stmt, 6)),
                .view_count = @intCast(c.sqlite3_column_int64(stmt, 7)),
                .created_at = c.sqlite3_column_int64(stmt, 8),
            };
            try list.append(e);
        }
        return list.toOwnedSlice();
    }

    pub fn findBySlug(self: *Storage, allocator: std.mem.Allocator, slug: []const u8) !?model.Entity {
        const sql = "SELECT id, slug, title, summary, body, credibility_score, view_count, created_at FROM entities WHERE slug = ? LIMIT 1;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);

        _ = c.sqlite3_bind_text(stmt, 1, slug.ptr, @intCast(slug.len), null);

        if (c.sqlite3_step(stmt) != c.SQLITE_ROW) return null;

        const id = @as(u64, @intCast(c.sqlite3_column_int64(stmt, 0)));
        const title_ptr = c.sqlite3_column_text(stmt, 2);
        const title_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 2)));
        const title = try allocator.dupe(u8, title_ptr[0..title_len]);

        var summary: ?[]const u8 = null;
        if (c.sqlite3_column_type(stmt, 3) != c.SQLITE_NULL) {
            const p = c.sqlite3_column_text(stmt, 3);
            const n = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 3)));
            summary = try allocator.dupe(u8, p[0..n]);
        }

        var body: ?[]const u8 = null;
        if (c.sqlite3_column_type(stmt, 4) != c.SQLITE_NULL) {
            const p = c.sqlite3_column_text(stmt, 4);
            const n = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 4)));
            body = try allocator.dupe(u8, p[0..n]);
        }

        return model.Entity{
            .id = id,
            .slug = try allocator.dupe(u8, slug),
            .title = title,
            .summary = summary,
            .body = body,
            .credibility_score = @floatCast(c.sqlite3_column_double(stmt, 5)),
            .view_count = @intCast(c.sqlite3_column_int64(stmt, 6)),
            .created_at = c.sqlite3_column_int64(stmt, 7),
        };
    }

    pub fn search(self: *Storage, allocator: std.mem.Allocator, query: []const u8) ![]model.Entity {
        const sql = "SELECT id, slug, title, summary FROM entities WHERE title LIKE ? OR summary LIKE ? ORDER BY title;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);

        var like_buf = try allocator.alloc(u8, query.len + 2);
        defer allocator.free(like_buf);
        like_buf[0] = '%';
        @memcpy(like_buf[1 .. 1 + query.len], query);
        like_buf[1 + query.len] = '%';

        _ = c.sqlite3_bind_text(stmt, 1, like_buf.ptr, @intCast(like_buf.len), null);
        _ = c.sqlite3_bind_text(stmt, 2, like_buf.ptr, @intCast(like_buf.len), null);

        var list = std.ArrayList(model.Entity).init(allocator);
        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            const id = @as(u64, @intCast(c.sqlite3_column_int64(stmt, 0)));
            const slug_ptr = c.sqlite3_column_text(stmt, 1);
            const slug_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 1)));
            const title_ptr = c.sqlite3_column_text(stmt, 2);
            const title_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 2)));

            var summary: ?[]const u8 = null;
            if (c.sqlite3_column_type(stmt, 3) != c.SQLITE_NULL) {
                const p = c.sqlite3_column_text(stmt, 3);
                const n = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 3)));
                summary = try allocator.dupe(u8, p[0..n]);
            }

            try list.append(.{
                .id = id,
                .slug = try allocator.dupe(u8, slug_ptr[0..slug_len]),
                .title = try allocator.dupe(u8, title_ptr[0..title_len]),
                .summary = summary,
                .created_at = 0,
            });
        }
        return list.toOwnedSlice();
    }
};
