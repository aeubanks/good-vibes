# Architecture & Mental Model

<!--
Rules for this document:
- Stay under ~150 lines.
- Describe the mental model, canonical data ownership, and invariants — NOT a file-by-file directory tour.
- Update this file in any PR that changes core types, ownership, or invariants.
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

## Boundaries & Non-Goals

- **<Non-goal>**: <What this system intentionally does NOT model or support.>
- **External / compatibility contracts**: <File formats, APIs, scripts, or wire schemas that must stay compatible.>
