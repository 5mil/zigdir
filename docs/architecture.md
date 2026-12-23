# zigdir Architecture

## Data Model (ported from original dir schema)

- **Entity**: Primary knowledge object (person, place, concept, etc.) with slug, title, summary, body, type, status, credibility.
- **Fact**: Atomic claim attached to an Entity.
- **Source / Citation**: Provenance for facts.
- **Relation**: Typed edges between entities (knowledge graph).
- **Revision**: Snapshot + diff for governance and history.
- **Tag / Facet**: Classification for navigation and search.

## Runtime

- Single Zig binary.
- In-memory store (v0.1) → pluggable backend (SQLite planned).
- Minimal HTTP server using Zig std library (no external deps).
- JSON API first; UI can be static HTML or future server-rendered.

## Differences from original

| Aspect          | Original (dir)          | zigdir                  |
|-----------------|-------------------------|-------------------------|
| Language        | TypeScript / Node.js    | Zig                     |
| Platform        | NocoBase plugins        | Standalone binary       |
| Database        | PostgreSQL              | In-memory → SQLite      |
| UI              | React blocks            | API + optional static   |
| Deployment      | Docker + NocoBase       | Single binary           |
| Mining          | Shell + Python scripts  | Event hooks (planned)   |

The goal is a self-sufficient, high-performance knowledge directory that retains the entity-centric, governed, provenance-rich design of the original while eliminating the heavy runtime.
