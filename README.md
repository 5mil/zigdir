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

## Current Status (v0.5)

- **SQLite persistence** with full schema (entities, facts, sources, citations, relations, revisions, tags, users, reputation events)
- **HTML UI** at `/`:
  - Entity list + search box
  - Create entity form
  - Entity detail pages at `/entity/<slug>` with facts, relations, and inline create forms for both
- **JSON API** under `/api/`:
  - `GET /api/entities`
  - `GET /api/entity/<slug>`
  - `GET /api/entity/<slug>/facts`
  - `GET /api/entity/<slug>/relations`
  - `GET /api/search?q=<query>`
  - `POST /api/entities` (create entity)
  - `POST /api/entity/<slug>/facts` (add fact)
  - `POST /api/entity/<slug>/relations` (add relation by target slug)
- CLI: `serve`, `list`, `search`, `seed`

## Build & Run

Requires Zig 0.13+ and system `libsqlite3` (e.g. `apt install libsqlite3-dev` or `brew install sqlite`).

```sh
zig build run -- seed
zig build run -- serve 8080
# Open http://127.0.0.1:8080/ in a browser
```

Database file: `zigdir.db`.

## Roadmap for full parity

See [ROADMAP.md](./ROADMAP.md).

## Original Project

See https://github.com/5mil/dir for the NocoBase version, design docs, and full vision.

---

*Built as a complete ground-up rewrite in Zig. Core concepts preserved, runtime replaced.*
