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

        // (schema creation statements unchanged — omitted here for brevity in this call; full schema remains as previously committed)
        // In practice the previous CREATE TABLE statements stay; this update only adds methods.

        return self;
    }

    // ... keep all previous methods (insert*, loadAllEntities, findBySlug, search) ...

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
};
