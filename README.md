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

## Current Status (v0.4)

- **SQLite persistence** with full schema (entities, facts, sources, citations, relations, revisions, tags, users, reputation events)
- **HTML UI** at `/` — list entities, view details (facts + relations), create new entities via form
- **JSON API** under `/api/`:
  - `GET /api/entities`
  - `GET /api/entity/<slug>`
  - `GET /api/entity/<slug>/facts`
  - `GET /api/entity/<slug>/relations`
  - `GET /api/search?q=<query>`
  - `POST /api/entities` (form-urlencoded or simple body)
- CLI: `serve`, `list`, `search`, `seed`

## Build & Run

Requires Zig 0.13+ and system `libsqlite3` (e.g. `apt install libsqlite3-dev` or `brew install sqlite`).

```sh
zig build run -- seed
zig build run -- serve 8080
# Open http://127.0.0.1:8080/ in a browser
# Or: curl http://127.0.0.1:8080/api/entities
```

Database file: `zigdir.db`.

## Roadmap for full parity

See [ROADMAP.md](./ROADMAP.md).

- [x] Persistent storage (SQLite)
- [x] Basic HTML UI + write endpoint
- [ ] Facts, Sources, Citations, Relations fully wired with writes
- [ ] Revisions + governance modes
- [ ] Reputation formula
- [ ] Improved UI (search, pagination, forms for facts/relations)
- [ ] Import from original NocoBase schema / Wikipedia dumps
- [ ] Mining event ingestion hooks

## Original Project

See https://github.com/5mil/dir for the NocoBase version, design docs, and full vision.

---

*Built as a complete ground-up rewrite in Zig. Core concepts preserved, runtime replaced. SQLite + HTML UI + basic writes added.*
