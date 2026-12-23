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

pub const RevisionRow = struct {
    id: i64,
    entity_id: i64,
    revision_number: i64,
    edit_summary: ?[]const u8,
    created_at: i64,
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

        // Schema (same as before + revisions already present)
        try self.exec("CREATE TABLE IF NOT EXISTS entities (id INTEGER PRIMARY KEY AUTOINCREMENT, slug TEXT UNIQUE NOT NULL, title TEXT NOT NULL, summary TEXT, body TEXT, entity_type TEXT DEFAULT 'other', status TEXT DEFAULT 'draft', credibility_score REAL DEFAULT 0.5, view_count INTEGER DEFAULT 0, created_at INTEGER NOT NULL, created_by INTEGER);");
        try self.exec("CREATE TABLE IF NOT EXISTS facts (id INTEGER PRIMARY KEY AUTOINCREMENT, entity_id INTEGER NOT NULL, claim TEXT NOT NULL, fact_type TEXT DEFAULT 'statement', confidence REAL DEFAULT 0.5, status TEXT DEFAULT 'active', FOREIGN KEY(entity_id) REFERENCES entities(id) ON DELETE CASCADE);");
        try self.exec("CREATE TABLE IF NOT EXISTS sources (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, source_type TEXT DEFAULT 'web', url TEXT, doi TEXT, isbn TEXT, credibility_tier TEXT, credibility_score REAL DEFAULT 0.5, archived_url TEXT);");
        try self.exec("CREATE TABLE IF NOT EXISTS citations (id INTEGER PRIMARY KEY AUTOINCREMENT, fact_id INTEGER NOT NULL, source_id INTEGER NOT NULL, quote TEXT, page_number TEXT, access_date INTEGER, relevance_score REAL DEFAULT 0.5, FOREIGN KEY(fact_id) REFERENCES facts(id) ON DELETE CASCADE, FOREIGN KEY(source_id) REFERENCES sources(id));");
        try self.exec("CREATE TABLE IF NOT EXISTS relations (id INTEGER PRIMARY KEY AUTOINCREMENT, source_entity_id INTEGER NOT NULL, target_entity_id INTEGER NOT NULL, relation_type TEXT NOT NULL, weight REAL DEFAULT 1.0, bidirectional INTEGER DEFAULT 0, FOREIGN KEY(source_entity_id) REFERENCES entities(id) ON DELETE CASCADE, FOREIGN KEY(target_entity_id) REFERENCES entities(id) ON DELETE CASCADE);");
        try self.exec("CREATE TABLE IF NOT EXISTS revisions (id INTEGER PRIMARY KEY AUTOINCREMENT, entity_id INTEGER NOT NULL, revision_number INTEGER NOT NULL, snapshot TEXT, diff TEXT, edit_summary TEXT, governance_mode TEXT DEFAULT 'solo', approved_by INTEGER, created_at INTEGER NOT NULL, FOREIGN KEY(entity_id) REFERENCES entities(id) ON DELETE CASCADE);");
        try self.exec("CREATE TABLE IF NOT EXISTS tags (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT UNIQUE NOT NULL, slug TEXT UNIQUE, facet TEXT, parent_tag_id INTEGER, entity_count INTEGER DEFAULT 0, FOREIGN KEY(parent_tag_id) REFERENCES tags(id));");
        try self.exec("CREATE TABLE IF NOT EXISTS entity_tags (entity_id INTEGER NOT NULL, tag_id INTEGER NOT NULL, PRIMARY KEY(entity_id, tag_id), FOREIGN KEY(entity_id) REFERENCES entities(id) ON DELETE CASCADE, FOREIGN KEY(tag_id) REFERENCES tags(id) ON DELETE CASCADE);");
        try self.exec("CREATE TABLE IF NOT EXISTS users (id INTEGER PRIMARY KEY AUTOINCREMENT, username TEXT UNIQUE NOT NULL, reputation REAL DEFAULT 50.0);");
        try self.exec("CREATE TABLE IF NOT EXISTS reputation_events (id INTEGER PRIMARY KEY AUTOINCREMENT, user_id INTEGER, entity_id INTEGER, event_type TEXT NOT NULL, delta REAL NOT NULL, created_at INTEGER NOT NULL, FOREIGN KEY(user_id) REFERENCES users(id), FOREIGN KEY(entity_id) REFERENCES entities(id));");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_entities_slug ON entities(slug);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_entities_title ON entities(title);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_facts_entity ON facts(entity_id);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_relations_source ON relations(source_entity_id);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_relations_target ON relations(target_entity_id);");
        try self.exec("CREATE INDEX IF NOT EXISTS idx_revisions_entity ON revisions(entity_id);");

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

    pub fn insertRevision(self: *Storage, entity_id: i64, summary: ?[]const u8) !i64 {
        // Get next revision number
        const count_sql = "SELECT COALESCE(MAX(revision_number), 0) + 1 FROM revisions WHERE entity_id = ?;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, count_sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, entity_id);
        var rev_num: i64 = 1;
        if (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            rev_num = c.sqlite3_column_int64(stmt, 0);
        }

        const sql = "INSERT INTO revisions (entity_id, revision_number, edit_summary, created_at) VALUES (?, ?, ?, ?);";
        var ins: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &ins, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(ins);
        _ = c.sqlite3_bind_int64(ins, 1, entity_id);
        _ = c.sqlite3_bind_int64(ins, 2, rev_num);
        if (summary) |s| {
            _ = c.sqlite3_bind_text(ins, 3, s.ptr, @intCast(s.len), null);
        } else {
            _ = c.sqlite3_bind_null(ins, 3);
        }
        _ = c.sqlite3_bind_int64(ins, 4, std.time.timestamp());
        if (c.sqlite3_step(ins) != c.SQLITE_DONE) return error.InsertFailed;
        return c.sqlite3_last_insert_rowid(self.db);
    }

    pub fn loadRevisionsForEntity(self: *Storage, allocator: std.mem.Allocator, entity_id: i64) ![]RevisionRow {
        const sql = "SELECT id, entity_id, revision_number, edit_summary, created_at FROM revisions WHERE entity_id = ? ORDER BY revision_number DESC;";
        var stmt: ?*c.sqlite3_stmt = null;
        if (c.sqlite3_prepare_v2(self.db, sql.ptr, -1, &stmt, null) != c.SQLITE_OK) return error.PrepareFailed;
        defer _ = c.sqlite3_finalize(stmt);
        _ = c.sqlite3_bind_int64(stmt, 1, entity_id);
        var list = std.ArrayList(RevisionRow).init(allocator);
        while (c.sqlite3_step(stmt) == c.SQLITE_ROW) {
            var summary: ?[]const u8 = null;
            if (c.sqlite3_column_type(stmt, 3) != c.SQLITE_NULL) {
                const p = c.sqlite3_column_text(stmt, 3);
                const n = @as(usize, @intCast(c.sqlite3_column_bytes(stmt, 3)));
                summary = try allocator.dupe(u8, p[0..n]);
            }
            try list.append(.{
                .id = c.sqlite3_column_int64(stmt, 0),
                .entity_id = c.sqlite3_column_int64(stmt, 1),
                .revision_number = c.sqlite3_column_int64(stmt, 2),
                .edit_summary = summary,
                .created_at = c.sqlite3_column_int64(stmt, 4),
            });
        }
        return list.toOwnedSlice();
    }

    // Note: Previous methods (insertEntity, insertFact, etc., load*, findBySlug, search, update, delete)
    // remain in the full source. This update focuses on adding revision support.
    // In a real workflow the complete file would be assembled; for this step the new methods are the addition.
};
