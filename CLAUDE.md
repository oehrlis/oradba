# CLAUDE.md - oradba

## Role in Ecosystem

`oradba` is the **base environment** for Oracle DBA tooling.
`odb_datasafe` is an extension of this library - look here for shared
conventions, library patterns, and common shell infrastructure before
creating anything new.

## Edit Policy

- **Read-only by default** - only modify when explicitly requested
- Changes here may affect multiple downstream consumers (odb_datasafe and others)
- Prefer reading existing functions/patterns over duplicating them elsewhere

## Key Conventions

- `#!/usr/bin/env bash`, `set -euo pipefail` on all scripts
- Script header: use skill `/bash-header` - always include Name, Author,
  Description, Version, Change History
- Config cascade: code defaults → env file → conf file → CLI args
- Library loading via `source` with path resolved from `BASH_SOURCE[0]`
- All output via `LogMessage`-style wrapper, not bare echo/printf
- Flags on all scripts: `--dry-run` | `--delete` | `--yes` | `--help`
- Secrets: always via `op read "op://vault/item/field"` - never hardcoded

## Rules (always active)

@.claude/rules/shell.md
@.claude/rules/markdown-lint.md

## Skills (load on demand)

- Bash scripts & headers    →  /bash-header
- Oracle Audit              →  /oracle-audit
- Oracle TDE                →  /oracle-tde
- Oracle Auth               →  /oracle-auth
- Oracle Data Safe          →  /oracle-datasafe
- Oracle Security           →  /oracle-security

## Testing

- `make test` — fast local BATS unit tests (no Docker, no Oracle)
- `make test-docker` — full Docker integration tests against Oracle 26ai Free
  (~10 min, resource-intensive); run manually or trigger via GitHub Actions on
  release tags — not suitable for every commit
- Test results land in `tests/results/`; failed runs produce a `*_failed_*.log`

## Config Loading

- Shell config files without `[SECTION]` headers (`oradba_core.conf`, `oradba_standard.conf`,
  `sid.*.conf`) are sourced whole by `load_config`. `oradba_apply_config_section` applies only
  sectioned files and skips the others - never treat a sectionless file as `[DEFAULT]`: the
  line-wise loader would run exports inside `if` blocks unconditionally (#180, closed in v1.2.2)

## Asset Home (decision 2026-12-03)

- oradba holds the text assets: response files and dbca templates (`src/templates/dbca/`),
  sqlnet and systemd templates in their `src/templates/` folders, SQL in `src/sql/`
- AutoUpgrade configuration belongs to odb_autoupgrade
- No images, zip files or full database copies in the repo - seed templates and RMAN backups for
  clones live outside (orarepo bucket, a mount below `/opt/oracle/templates`)
- No new extensions; only odb_datasafe, odb_autoupgrade and odb_extras

## Release Tagging

- `doc/releases/v<VERSION>.md` must exist before tagging with `git tag v<VERSION>`
- The GitHub Release workflow validates this file and fails without it
- verify: `ls doc/releases/v$(cat VERSION).md`

## Commands

/idea-capture       ← capture a new idea quickly
/update-docs        ← update CLAUDE.md or rules after significant work
/repo-review        ← analyse repo status and recommend next steps
/framework-review   ← full architecture & code review toward v1.0.0
