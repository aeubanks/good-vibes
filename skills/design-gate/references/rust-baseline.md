# New Rust Project Baseline

When initializing a new Rust crate (or workspace, under `[workspace.lints.*]`), include these standard lints in `Cargo.toml`:

```toml
[lints.rust]
unsafe_code = "forbid"
unused = { level = "deny", priority = -1 }

[lints.clippy]
unwrap_used = "deny"
expect_used = "deny"
panic = "deny"
todo = "deny"
unimplemented = "deny"
dbg_macro = "deny"
```

Add `clippy.toml` at the repo root so unit tests stay ergonomic without `#[allow(...)]` clutter:

```toml
allow-unwrap-in-tests = true
allow-expect-in-tests = true
allow-panic-in-tests = true
```

These `allow-*-in-tests = true` settings cover `#[cfg(test)]` modules and `#[test]` functions, not non-`#[test]` helpers in `tests/*.rs` integration test crates; prefer pattern matching, assertions, or returning `Result` in those helpers instead of `unwrap()` or `expect()`.

## Cargo Dependency Soak Time

Ensure Cargo's dependency soak time (`[registry] global-min-publish-age = "7 days"`) is configured and never bypassed via `--config` or `CARGO_REGISTRY_GLOBAL_MIN_PUBLISH_AGE=0` (verified automatically by `pre-merge-check.sh`).

## Shared Compilation Cache (`sccache`)

For shared compilation caching across linked worktrees, install `sccache >= 0.21.0`, set `[build] rustc-wrapper = "sccache"` in `~/.cargo/config.toml`, and keep Cargo's default incremental compilation enabled. Set `SCCACHE_BASEDIRS` to the worktree root itself, never a parent directory such as `/tmp`.
