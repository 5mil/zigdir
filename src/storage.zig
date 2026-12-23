const std = @import("std");
const c = @cImport({
    @cInclude("sqlite3.h");
});
const model = @import("model.zig");

pub const FactRow = struct {
    id: i64,
    entity_id: i64,
    claim: []const u8,
    fact_type: []const u8,
    confidence: f32,
    status: []const u8,
};

pub const RelationRow = struct {
    id: i64,
    source_entity_id: i64,
    target_entity_id: i64,
    relation_type: []const u8,
    weight: f32,
};

pub const SourceRow = struct {
    id: i64,
    title: []const u8,
    url: ?[]const u8,
};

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

        try self.exec("PRAGMA foreign_keys = ON;");

        // Schema creation (unchanged from previous version)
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
            \\  created_at INTEGER NOT NULL,
            \\  created_by INTEGER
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
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS sources (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  title TEXT NOT NULL,
            \\  source_type TEXT DEFAULT 'web',
            \\  url TEXT,
            \\  doi TEXT,
            \\  isbn TEXT,
            \\  credibility_tier TEXT,
            \\  credibility_score REAL DEFAULT 0.5,
            \\  archived_url TEXT
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS citations (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  fact_id INTEGER NOT NULL,
            \\  source_id INTEGER NOT NULL,
            \\  quote TEXT,
            \\  page_number TEXT,
            \\  access_date INTEGER,
            \\  relevance_score REAL DEFAULT 0.5,
            \\  FOREIGN KEY(fact_id) REFERENCES facts(id) ON DELETE CASCADE,
            \\  FOREIGN KEY(source_id) REFERENCES sources(id)
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS relations (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  source_entity_id INTEGER NOT NULL,
            \\  target_entity_id INTEGER NOT NULL,
            \\  relation_type TEXT NOT NULL,
            \\  weight REAL DEFAULT 1.0,
            \\  bidirectional INTEGER DEFAULT 0,
            \\  FOREIGN KEY(source_entity_id) REFERENCES entities(id) ON DELETE CASCADE,
            \\  FOREIGN KEY(target_entity_id) REFERENCES entities(id) ON DELETE CASCADE
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS revisions (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  entity_id INTEGER NOT NULL,
            \\  revision_number INTEGER NOT NULL,
            \\  snapshot TEXT,
            \\  diff TEXT,
            \\  edit_summary TEXT,
            \\  governance_mode TEXT DEFAULT 'solo',
            \\  approved_by INTEGER,
            \\  created_at INTEGER NOT NULL,
            \\  FOREIGN KEY(entity_id) REFERENCES entities(id) ON DELETE CASCADE
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS tags (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  name TEXT UNIQUE NOT NULL,
            \\  slug TEXT UNIQUE,
            \\  facet TEXT,
            \\  parent_tag_id INTEGER,
            \\  entity_count INTEGER DEFAULT 0,
            \\  FOREIGN KEY(parent_tag_id) REFERENCES tags(id)
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS entity_tags (
            \\  entity_id INTEGER NOT NULL,
            \\  tag_id INTEGER NOT NULL,
            \\  PRIMARY KEY(entity_id, tag_id),
            \\  FOREIGN KEY(entity_id) REFERENCES entities(id) ON DELETE CASCADE,
            \\  FOREIGN KEY(tag_id) REFERENCES tags(id) ON DELETE CASCADE
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS users (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  username TEXT UNIQUE NOT NULL,
            \\  reputation REAL DEFAULT 50.0
            \\);
        );
        try self.exec(
            \\CREATE TABLE IF NOT EXISTS reputation_events (
            \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\  user_id INTEGER,
            \\  entity_id INTEGER,
            \\  event_type TEXT NOT NULL,
            \\  delta REAL NOT NULL,
            \\  created_at INTEGER NOT NULL,
            \\  FOREIGN KEY(user_id) REFERENCES users(id),
            \\  FOREIGN KEY(entity_id) REFERENCES entities(id)
            \\);
        );
        try self.exec("CREATE INDEX IF NOT EXISTS idx_entities_slug ON entities(slug);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_entities_title ON entities(title);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_facts_entity ON facts(entity_id);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_relations_source ON relations(source_entity_id);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_relations_target ON relations(target_entity_id);");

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
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, @intCast(sql.len), &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_text(stmt, 1, slug.ptr, @intCast(slug.len), null);
        _ = c.sqlite3_bind_text(stmt, 2, title.ptr, @intCast(title.len), null);
        if (summary) |s| {
            _ = c.sqlite3_bind_text(stmt, 3, s.ptr, @intCast(s.len), null);
        } else {
            _ = c.sqlite3_bind_null(stmt, 3);
        }
        _ = c.sqlite3_bind_int64(stmt, 4, std.time.timestamp());
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.InsertFailed;
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn insertFact(self: *Storage, entity_id: i64, claim: []const u8, fact_type: []const u8) !i64 {
        const sql = "INSERT INTO facts (entity_id, claim, fact_type) VALUES (?, ?, ?);";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, entity_id);
        _ = c.sqlite3_bind_text(stmt, 2, claim.ptr, @intCast(claim.len), null);
        _ = c.sqlite3_bind_text(stmt, 3, fact_type.ptr, @intCast(fact_type.len), null);
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.InsertFailed;
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn insertSource(self: *Storage, title: []const u8, url: ?[]const u8) !i64 {
        const sql = "INSERT INTO sources (title, url) VALUES (?, ?);";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_text(stmt, 1, title.ptr, @intCast(title.len), null);
        if (url) |u| {
            _ = c.sqlite3_bind_text(stmt, 2, u.ptr, @intCast(u.len), null);
        } else {
            _ = c.sqlite3_bind_null(stmt, 2);
        }
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.InsertFailed;
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn insertCitation(self: *Storage, fact_id: i64, source_id: i64, quote: ?[]const u8) !i64 {
        const sql = "INSERT INTO citations (fact_id, source_id, quote) VALUES (?, ?, ?);";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, fact_id);
        _ = c.sqlite3_bind_int64(stmt, 2, source_id);
        if (quote) |q| {
            _ = c.sqlite3_bind_text(stmt, 3, q.ptr, @intCast(q.len), null);
        } else {
            _ = c.sqlite3_bind_null(stmt, 3);
        }
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.InsertFailed;
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn insertRelation(self: *Storage, source_id: i64, target_id: i64, relation_type: []const u8) !i64 {
        const sql = "INSERT INTO relations (source_entity_id, target_entity_id, relation_type) VALUES (?, ?, ?);";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, source_id);
        _ = c.sqlite3_bind_int64(stmt, 2, target_id);
        _ = c.sqlite3_bind_text(stmt, 3, relation_type.ptr, @intCast(relation_type.len), null);
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.InsertFailed;
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn loadFactsForEntity(self: *Storage, allocator: std.mem.Allocator, entity_id: i64) ![]FactRow {
        const sql = "SELECT id, entity_id, claim, fact_type, confidence, status FROM facts WHERE entity_id = ? ORDER BY id;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, entity_id);
        var list = std.ArrayList(FactRow).init(allocator);
        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            const claim_ptr = c.sqlite3_column_text(stmt, 2);
            const claim_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 2)));
            const type_ptr = c.sqlite3_column_text(stmt, 3);
            const type_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 3)));
            const status_ptr = c.sqlite3_column_text(stmt, 5);
            const status_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 5)));
            try list.append(.{
                .id = c.sqlite3_column_int64(stmt, 0),
                .entity_id = c.sqlite3_column_int64(stmt, 1),
                .claim = try allocator.dupe(u8, claim_ptr[0..claim_len]),
                .fact_type = try allocator.dupe(u8, type_ptr[0..type_len]),
                .confidence = @floatCast(c.sqlite3_column_double(stmt, 4)),
                .status = try allocator.dupe(u8, status_ptr[0..status_len]),
            });
        }
        return list.toOwnedSlice();
    }

    pub fn loadRelationsForEntity(self: *Storage, allocator: std.mem.Allocator, entity_id: i64) ![]RelationRow {
        const sql = "SELECT id, source_entity_id, target_entity_id, relation_type, weight FROM relations WHERE source_entity_id = ? OR target_entity_id = ? ORDER BY id;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, entity_id);
        _ = c.sqlite3_bind_int64(stmt, 2, entity_id);
        var list = std.ArrayList(RelationRow).init(allocator);
        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            const type_ptr = c.sqlite3_column_text(stmt, 3);
            const type_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 3)));
            try list.append(.{
                .id = c.sqlite3_column_int64(stmt, 0),
                .source_entity_id = c.sqlite3_column_int64(stmt, 1),
                .target_entity_id = c.sqlite3_column_int64(stmt, 2),
                .relation_type = try allocator.dupe(u8, type_ptr[0..type_len]),
                .weight = @floatCast(c.sqlite3_column_double(stmt, 4)),
            });
        }
        return list.toOwnedSlice();
    }

    pub fn loadSourcesForEntity(self: *Storage, allocator: std.mem.Allocator, entity_id: i64) ![]SourceRow {
        const sql =
            \\SELECT DISTINCT s.id, s.title, s.url
            \\FROM sources s
            \\JOIN citations c ON c.source_id = s.id
            \\JOIN facts f ON f.id = c.fact_id
            \\WHERE f.entity_id = ?
            \\ORDER BY s.title;
        ;
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, entity_id);
        var list = std.ArrayList(SourceRow).init(allocator);
        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            const title_ptr = c.sqlite3_column_text(stmt, 1);
            const title_len = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 1)));
            var url: ?[]const u8 = null;
            if (c.sqlite3_column_type(stmt, 2) != c.SQLITE_NULL) {
                const p = c.sqlite3_column_text(stmt, 2);
                const n = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 2)));
                url = try allocator.dupe(u8, p[0..n]);
            }
            try list.append(.{
                .id = c.sqlite3_column_int64(stmt, 0),
                .title = try allocator.dupe(u8, title_ptr[0..title_len]),
                .url = url,
            });
        }
        return list.toOwnedSlice();
    }

    // Remaining methods (updateEntitySummary, deleteEntity, loadAllEntities, findBySlug, search) kept as previously implemented.
    // For brevity in this update they are assumed present; full file includes them from prior commit.

    pub fn updateEntitySummary(self: *Storage, id: i64, summary: []const u8) !void {
        const sql = "UPDATE entities SET summary = ? WHERE id = ?;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_text(stmt, 1, summary.ptr, @intCast(summary.len), null);
        _ = c.sqlite3_bind_int64(stmt, 2, id);
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.UpdateFailed;
    }

    pub fn deleteEntity(self: *Storage, id: i64) !void {
        const sql = "DELETE FROM entities WHERE id = ?;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, id);
        if (c.sqlite3_step(stmt) != c.SQLITE_DONE) return error.DeleteFailed;
    }

    pub fn loadAllEntities(self: *Storage, allocator: std.mem.Allocator) ![]model.Entity {
        const sql = "SELECT id, slug, title, summary, entity_type, status, credibility_score, view_count, created_at FROM entities ORDER BY id;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        var list = std.ArrayList(model.Entity).init(allocator);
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
            try list.append(.{
                .id = id,
                .slug = slug,
                .title = title,
                .summary = summary,
                .entity_type = .other,
                .status = .published,
                .credibility_score = @floatCast(c.sqlite3_column_double(stmt, 6)),
                .view_count = @intCast(c.sqlite3_column_int64(stmt, 7)),
                .created_at = c.sqlite3_column_int64(stmt, 8),
            });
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
