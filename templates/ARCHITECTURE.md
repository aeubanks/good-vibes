# Architecture & Mental Model

<!--
Rules for this document:
- Limit this doc to core types, module ownership, dependency boundaries, and cross-cutting invariants — NOT a directory tour.
- Do NOT include private helper names, tuning constants, layout/pixel offsets, keybindings, UI copy, or per-function walkthroughs.
- Routine feature and bugfix commits should not touch `ARCHITECTURE.md`; update it only when core types, ownership, dependency boundaries, or invariants change.
- If a proposed feature forces an awkward exception here, treat it as a signal to redesign or refactor first.
-->

## Mental Model

<1 short paragraph explaining what the system fundamentally transforms or manages, and the core pipeline/lifecycle.>

## Core Data Model & Sources of Truth

| Concept / Type | Canonical Owner | Lifecycle | Derived Views (never authoritative) |
| :--- | :--- | :--- | :--- |
| `<Entity>` | `<Owner>` | `<Created -> Validated -> Consumed>` | `<Cache / UI projection / Index>` |

## Invariants

Conditions guaranteed at system boundaries so downstream code **never** handles violations:

1. **<Invariant name>**: <Exact guarantee and the boundary where it is enforced.>
2. **<Invariant name>**: <Exact guarantee and the boundary where it is enforced.>

