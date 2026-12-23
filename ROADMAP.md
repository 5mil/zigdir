# zigdir Roadmap

Current state (v0.4): Full schema, HTML UI at `/` with entity list/detail and create form, JSON API under `/api/`, POST for new entities, seed with sample facts/relations.

Goal: Self-sufficient entity-centric knowledge graph with persistence, governance, search, provenance, and a usable interface.

## Phase 1 — Complete core data model & storage
- [x] Extend schema for remaining tables: `sources`, `citations`, `relations`, `revisions`, `tags`, `entity_tags`, `users` (minimal), `reputation_events`.
- [x] Implement basic CRUD in `storage.zig` for Facts, Sources, Relations (insert + load; update/delete for entities).
- [ ] Add migration system (version table + ordered SQL migrations).
- [ ] Switch from “load all into memory” to query-on-demand for large datasets; keep lightweight cache if needed.
- [ ] Add transactions, prepared statements, and proper error handling around SQLite.

## Phase 2 — API completeness
- [x] Basic expanded HTTP server:
  - GET /api/entities, /api/entity/<slug>, /api/entity/<slug>/facts, /api/entity/<slug>/relations, /api/search
  - POST /api/entities (form)
- [ ] PUT /entities/:slug, DELETE /entities/:slug
- [ ] Fact / Source / Citation / Relation write endpoints
- [ ] Add JSON request parsing for writes.
- [ ] Implement pagination, sorting, and basic filtering on list endpoints.
- [ ] Add request logging and simple rate limiting.

## Phase 3 — Search, facets & tags
- [ ] Full-text search using SQLite FTS5 on title + summary + body + claims.
- [ ] Tag / facet system with hierarchical support.
- [ ] Faceted filtering endpoints (`/search?q=...&type=person&tag=...`).
- [ ] Autocomplete / suggest endpoint.

## Phase 4 — Revisions & governance
- [ ] Snapshot + diff storage on every entity edit.
- [ ] Governance modes per entity or global: `solo`, `board`, `open`.
- [ ] Edit queue / moderation workflow: pending → approved / rejected.
- [ ] Rollback endpoint that restores a prior revision.
- [ ] Basic user identity (local accounts or API keys) for `created_by` / `approved_by`.

## Phase 5 — Reputation
- [ ] Implement WikiTrust-style formula: `CLAMP(50 + approved×2 − rejected×2 − rollbacks×5, 0, 100)`.
- [ ] Reputation event log (edits, approvals, mining shares, etc.).
- [ ] Expose reputation on user and entity responses.
- [ ] Optional: simple contributor leaderboard.

## Phase 6 — UI
- [x] Basic static/server-rendered HTML frontend:
  - Entity list / search page (list + create form)
  - Entity detail page with facts and relations
- [ ] Create / edit forms for facts and relations
- [ ] Breadcrumb / index navigation
- [ ] Apply basic Gestalt / low-cognitive-load principles (improved styling).
- [ ] Optional: small HTMX or vanilla JS layer for live search and inline edits.

## Phase 7 — Mining & external event hooks
- [ ] Simple HTTP or file-based ingest endpoint for reputation events (accepted mining shares).
- [ ] Optional lightweight wrappers or documented integration points for existing Fennac / DigiByte scripts.
- [ ] Event → reputation update pipeline.

## Phase 8 — Import, deployment & polish
- [ ] Importer: JSON/CSV dump from the original NocoBase schema or a simplified Wikipedia-style export.
- [ ] Configuration via environment variables / config file.
- [ ] Dockerfile or single-binary release process.
- [ ] Tests: unit tests for storage, integration tests for API.
- [ ] Documentation: updated architecture, API reference, self-hosting guide.
- [ ] CI: Zig build + test on push.

## Suggested order
1. Finish Phase 1–2 (usable persistent API with writes).
2. Phase 3 + 4 (search + governance).
3. Improve Phase 6 UI.
4. Phase 5, 7, 8 are additive.
