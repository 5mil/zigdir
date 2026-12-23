# zigdir

**Zig rewrite of the [dir](https://github.com/5mil/dir) knowledge platform.**

A lightweight, systems-language implementation of an entity-centric knowledge graph — designed as a faster, more structured successor to traditional wiki formats.

## Current Status (v0.6)

- **SQLite persistence** with full schema (entities, facts, sources, citations, relations, revisions, tags, users, reputation events)
- **HTML UI** at `/`:
  - Entity list + search box
  - Create entity form
  - Entity detail pages at `/entity/<slug>` showing:
    - Facts (with add form)
    - Relations (with add form)
    - Sources (with add form that can optionally cite a fact)
- **JSON API** under `/api/` for entities, facts, relations, search, and writes
- CLI: `serve`, `list`, `search`, `seed`

## Build & Run

Requires Zig 0.13+ and system `libsqlite3`.

```sh
zig build run -- seed
zig build run -- serve 8080
# Open http://127.0.0.1:8080/
```

Database file: `zigdir.db`.

## Roadmap

See [ROADMAP.md](./ROADMAP.md).

## Original Project

https://github.com/5mil/dir

---

*Self-contained Zig knowledge directory. Sources and citations now visible and editable via the UI.*
