const std = @import("std");

pub const EntityType = enum {
    person,
    place,
    event,
    concept,
    org,
    work,
    species,
    other,
};

pub const Status = enum {
    draft,
    review,
    published,
    archived,
};

pub const Entity = struct {
    id: u64,
    slug: []const u8,
    title: []const u8,
    summary: ?[]const u8 = null,
    body: ?[]const u8 = null,
    entity_type: EntityType = .other,
    status: Status = .draft,
    credibility_score: f32 = 0.5,
    view_count: u64 = 0,
    created_at: i64,
};

pub const Fact = struct {
    id: u64,
    entity_id: u64,
    claim: []const u8,
    fact_type: []const u8 = "statement",
    confidence: f32 = 0.5,
    status: []const u8 = "active",
};

pub const Source = struct {
    id: u64,
    title: []const u8,
    source_type: []const u8 = "web",
    url: ?[]const u8 = null,
    credibility_score: f32 = 0.5,
};

pub const KnowledgeBase = struct {
    allocator: std.mem.Allocator,
    entities: std.ArrayList(Entity),
    facts: std.ArrayList(Fact),
    next_entity_id: u64 = 1,
    next_fact_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) KnowledgeBase {
        return .{
            .allocator = allocator,
            .entities = std.ArrayList(Entity).init(allocator),
            .facts = std.ArrayList(Fact).init(allocator),
        };
    }

    pub fn deinit(self: *KnowledgeBase) void {
        for (self.entities.items) |e| {
            self.allocator.free(e.slug);
            self.allocator.free(e.title);
            if (e.summary) |s| self.allocator.free(s);
            if (e.body) |b| self.allocator.free(b);
        }
        self.entities.deinit();
        for (self.facts.items) |f| {
            self.allocator.free(f.claim);
        }
        self.facts.deinit();
    }

    pub fn addEntity(self: *KnowledgeBase, slug: []const u8, title: []const u8, summary: ?[]const u8) !u64 {
        const id = self.next_entity_id;
        self.next_entity_id += 1;
        const e = Entity{
            .id = id,
            .slug = try self.allocator.dupe(u8, slug),
            .title = try self.allocator.dupe(u8, title),
            .summary = if (summary) |s| try self.allocator.dupe(u8, s) else null,
            .created_at = std.time.timestamp(),
        };
        try self.entities.append(e);
        return id;
    }

    pub fn findBySlug(self: *const KnowledgeBase, slug: []const u8) ?*const Entity {
        for (self.entities.items) |*e| {
            if (std.mem.eql(u8, e.slug, slug)) return e;
        }
        return null;
    }

    pub fn search(self: *const KnowledgeBase, query: []const u8, allocator: std.mem.Allocator) ![]*const Entity {
        var results = std.ArrayList(*const Entity).init(allocator);
        errdefer results.deinit();
        const lower_q = try std.ascii.allocLowerString(allocator, query);
        defer allocator.free(lower_q);
        for (self.entities.items) |*e| {
            const lower_title = try std.ascii.allocLowerString(allocator, e.title);
            defer allocator.free(lower_title);
            if (std.mem.indexOf(u8, lower_title, lower_q) != null) {
                try results.append(e);
            }
        }
        return results.toOwnedSlice();
    }
};
