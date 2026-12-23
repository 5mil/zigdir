# zigdir

**Zig rewrite of the [dir](https://github.com/5mil/dir) knowledge platform.**

A lightweight, systems-language implementation of an entity-centric knowledge graph — designed as a faster, more structured successor to traditional wiki formats.

## What is this?

The original `dir` is a NocoBase (Node.js) + PostgreSQL plugin-based platform with:

- Entity / Fact / Source / Citation / Relation / Revision model
- Three-tier governance (solo / board / open)
- Reputation scoring (WikiTrust-inspired)
- Mining integrations (Fennac, DigiByte Skein) that feed reputation events
- Psychology-driven UI concepts (Gestalt, OOUX, cognitive load)

`zigdir` reimplements the **core data model and API** in pure Zig for:

- Single binary deployment
- Low memory / high performance
- No Node.js / NocoBase runtime dependency
- Easy self-hosting

## Current Status (v0.2)

- **SQLite persistence** (`src/storage.zig`) — entities and facts stored in `zigdir.db`
- In-memory model types retained for API responses
- Simple HTTP server (`std.net`) with JSON API:
  - `GET /entities`
  - `GET /entity/<slug>`
  - `GET /search?q=<query>`
- CLI: `serve`, `list`, `search`, `seed`
- Schema auto-created on first run

## Build & Run

Requires Zig 0.13+ and system `libsqlite3` (e.g. `apt install libsqlite3-dev` or `brew install sqlite`).

```sh
zig build run -- seed
zig build run -- serve 8080
# then curl http://127.0.0.1:8080/entities
curl http://127.0.0.1:8080/search?q=zig
```

Database file: `zigdir.db` (override by passing path as last argument where supported).

## Roadmap for full parity

- [x] Persistent storage (SQLite)
- [ ] Facts, Sources, Citations, Relations fully wired
- [ ] Revisions + governance modes
- [ ] Reputation formula
- [ ] Static or server-rendered UI
- [ ] Import from original NocoBase schema / Wikipedia dumps
- [ ] Mining event ingestion hooks

## Original Project

See https://github.com/5mil/dir for the NocoBase version, design docs, and full vision.

---

*Built as a complete ground-up rewrite in Zig. Core concepts preserved, runtime replaced. SQLite persistence added.*
