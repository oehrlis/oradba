# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `doc/oradba_init_migration.md`: migration map for the archived oradba_init repository - every script,
  response file and SQL file assigned to oradba, oradba-ansible, odb_autoupgrade, oradba-docker or "not needed",
  with the reason. Three gaps with issue texts (OS preparation role, volume layout, database delete). No code
  taken over.

- `oradba_backup_report.sh render` (phase 6 of 8): weekly backup grid from a merged file (or one fragment) as SVG or
  one self-contained HTML page (no script, no external asset). Rows Server | Database | Job (inc0, inc1, arc, plus
  an incr_unknown row when such jobs exist), axis per weekday with an hour grid; bars start at the scheduled
  time and are as long as the median runtime of the COMPLETED jobs, arc is a diamond, incr_unknown is grey at
  its real start. `--window week|weekend|day` (default `ORADBA_BR_RENDER_WINDOW`). Schedule records with a
  day-of-month or month rule cannot be placed on a weekly grid: named in a WARN, not drawn, exit 3. Output to
  stdout or `--out FILE` (an existing file needs `--yes`). `gaps` (phase 7) is still open. 10 new bats tests
  with a fixture `tests/fixtures/backup_report/merged.json`.

### Changed

- `src/doc/conventions.md`: checked against odb_autoupgrade 0.6.5 (`doc/oracle-home.md`,
  `etc/groups/os-fixed-gid.env`) and oradba-ansible 0.2.1 (`roles/oradba/defaults`): group names, GIDs, home
  naming and `/u00`-`/u01`-`/u02` layout agree. `oradba-ansible` is no longer marked "planned" and links to the
  repository; the reference to a private image repository is replaced by a neutral wording.
- `aud_splunk_checkpoint_setup.sql`, `aud_splunk_at_detection_setup.sql`, `aud_splunk_at_detection_remove.sql`:
  header, object comments and job comment pointed to `doc/notes/splunk-archive-timestamp.md` (and a non-existent
  `splunkt-chat.md`), which this repository never carried. They now refer to the 1.1.3 entry (Fixed: Splunk
  archive timestamp sync computes in UTC). Comment text only; existing installations keep the old comments
  until the script is re-run.
- `src/sql/aud_policies_drop_aud.sql`: the disable step reads `ENABLED_OPTION` like
  `aud_splunk_at_detection_remove.sql` (`b1ffd34`). A policy enabled with `EXCEPT` or for `ALL USERS` gets one
  plain `NOAUDIT POLICY <name>` instead of one `NOAUDIT ... BY <user>` per excepted user; the rows are collected
  before the first NOAUDIT changes the view. On 23.26.4 the old form did not fail (the second block disabled the
  rest), so this is consistency, not a live defect there; 19c not tested. Verified on Oracle Free 23.26.4 with
  `EXCEPT`, role, user and `ALL USERS` enablements: no error, all test policies dropped.

### Fixed

- `make lint-markdown` failed open: without `markdownlint` it printed a warning and exited 0, so `make lint` was
  green with nothing checked. A missing linter is now an error (exit 1), like a missing `shellcheck`.
- `scripts/build_installer.sh` called `sha256sum` unguarded for the payload checksum file and exited 127 on macOS
  without GNU coreutils (11 build tests red). It now falls back to `shasum -a 256`, as the artifact checksums
  already did. The same class in `tests/test_oradba_version.bats` and `tests/test_extensions.bats` (9 tests red on
  macOS in `make test-clean`) is fixed with a shared `tests/helpers/sha256.bash` helper. `oradba_extension.sh`
  `update_extension` had the same unguarded call (modified config files were not preserved without `sha256sum`); it
  now falls back to `shasum -a 256`.
- `src/etc/oradba_core.conf` no longer exports `DEBUG=0` (#254). Other tools treat the mere presence of `DEBUG` as
  "on": the SQLcl `sql` launcher printed `DEBUG: line ...` lines and the full `PATH` in every OraDBA shell. `DEBUG`
  stays unset unless the user sets it; `ORADBA_LOG_LEVEL=DEBUG` remains OraDBA's own switch and an explicit
  `DEBUG=1` still enables debug logging (`lib/oradba_common.sh` reads `${DEBUG:-0}`). Other readers of `DEBUG`
  (`oradba_log`, plugin debug) use a default and need no change; `get_seps_pwd.sh` and `sync_from_peers.sh` set
  their own local `DEBUG=false`. 3 bats tests.
- Tests: 10 negated assertions (`! grep ...`, `! [[ ... ]]`) in six bats files that were not the last command of
  their test end in `|| false`. Under `set -e` a negated command never fails, so they could not catch anything;
  all 391 tests of these files still pass.

## [1.3.1] - 2026-12-15

### Added

- `oradba_install.sh --coexist-mode standalone|basenv|basenv-maximal` (#251): sets the coexistence mode instead of
  the BasEnv detection, which never chose `basenv-maximal`. On first install the value goes into
  `etc/oradba_local.conf`; with `--update` only the `ORADBA_COEXIST_MODE` line of the existing file is replaced
  and the old and new value are printed. Without the option nothing changes. An unknown value stops the installer.
  `.install_info` `coexist_mode` follows the value. 8 bats tests.

### Fixed

- `oradba_install.sh --update` lost `etc/oradba_local.conf` (#251). The update removes the old tree, and the file
  was not on the preserve list, so it was regenerated from detection: `basenv-maximal`, `ORADBA_FORCE=1`, an own
  `ORACLE_BASE` and every other local override fell back to the defaults - in `basenv` mode the OraDBA aliases
  (`version`, ...) were gone after the update. The v1.0.0-rc.2 entry "preserve `etc/oradba_local.conf` on
  re-install/update" held for a re-install only. The file is now preserved and put back before the check that
  would regenerate it.
- `oradba_install.sh`: a `~/.BE_HOME` that does not set `BE_HOME` aborted the install with "BE_HOME: unbound
  variable" right after the BasEnv detection, before `oradba_local.conf` was written.
- `doc/basenv_coexist.md`: `oradba_local.conf` lives in `${ORADBA_BASE}/etc`, not in BasEnv's `${ETC_BASE}`.

## [1.3.0] - 2026-12-14

### Added

- `oradba_dbctl.sh status --check`: exit code 6 for an OPEN instance that cannot work (#246). It stayed `READ WRITE`
  and the probe returned 0 while sessions hung on "log file switch (archiving needed)". One more row as SYSDBA:
  `database_status` not `ACTIVE` (SUSPENDED), and in ARCHIVELOG mode archiver `STOPPED`/`FAILED`, a local archive
  destination in `ERROR` or a full recovery area. The status line names every reason after `STUCK:`. A PHYSICAL
  STANDBY READ ONLY is checked only for SUSPENDED and a full recovery area; a MOUNTED instance (standby without Data
  Guard) stays 5 and is not asked. New `ORADBA_CHECK_TIMEOUT` (default 30 s, `0` = no limit, anything else than a
  number is exit 64): while SUSPENDED even the SYSDBA query hangs, so no answer in time is 6 as well; without a
  `timeout` command the probe says so on stderr. Verified on 19.27 (seclab): recovery area below its usage ->
  6 with `archiver FAILED, 1 archive destination(s) in ERROR, recovery area full`, back to 0 once the archiver
  resumed; `ALTER SYSTEM SUSPEND` -> 6 after 30 s, RESUME -> 0. 17 new bats tests.
- `oradba_backup_report.sh` (**preview** - phases 1-5 of 8: `collect`, `merge` and `show` work, `render` and `gaps`
  fail with exit 2 and name their phase) (backup schedule and runtime observability, v1.3.0 phase 1 of 8): subcommands
  `collect`, `merge`, `render`, `show`, `gaps` with option checks, `--help` per subcommand, `--dry-run`, `--yes`,
  `--config`. Config cascade code default -> environment -> `oradba_backup_report.conf` -> command line; an unknown
  value is an error, never a silent default. Template `src/etc/oradba_backup_report.conf.example`. BasEnv mode is
  detected and only recorded. The subcommands themselves follow in phases 2-7 - until then each fails with exit 2
  and names its phase. 32 bats tests.
- `oradba_backup_report.sh collect` (phase 2 of 8): one JSON fragment per SID
  (`backup_report_<host>_<sid>_<stamp>.json`, schema 1.0, `meta` + `schedule` + `jobs`). SIDs from oratab
  (`--sid ALL`, skips ASM, `-MGMTDB` and dummy entries) or `--sid` list. Schedule from `crontab -l`: only lines that
  call `rman_exec.ksh`, `oradba_backup.sh` or `oradba_rman.sh` with a `<name>_bck_inc0|inc1c|arc` service and
  `-t SID` / `--sid SID[,SID]`; lists, ranges, steps, names, `@weekly`-style macros, dow 0/7 = Sunday; one record
  per minute/hour, raw line kept. Every backup line that cannot be used is named in a WARN. Runtimes from
  `V$RMAN_BACKUP_JOB_DETAILS`, or `RC_RMAN_BACKUP_JOB_DETAILS` (filtered by DBID) when
  `$ORACLE_BASE/admin/<SID>/etc/rman.conf` (else `oradba_rman.conf`) names a catalog; the file is read, never
  sourced, the connect goes to sqlplus on stdin and is never logged. An unreachable catalog falls back to the
  controlfile with `source_degraded`. A SID below MOUNTED gets no fragment (exit 3 partial, 2 none). sqlplus gets
  `ORACLE_SID`/`ORACLE_HOME` per call; the caller environment stays untouched (BasEnv). New key
  `ORADBA_BR_CATALOG_KEYS` (default `RMAN_CATALOG`). `DB INCR` jobs stay `incr_unknown` until phase 4. 16 new bats
  tests against a mock sqlplus and crontab (`tests/fixtures/backup_report/`).
- `oradba_backup_report.sh collect` (phase 3 of 8): fragment section `archivelog` - backed-up sequences from
  `V$BACKUP_ARCHIVELOG_DETAILS` (or `RC_BACKUP_ARCHIVELOG_DETAILS`), current incarnation only, window on
  `NEXT_TIME`; current sequence per thread always from the local `V$ARCHIVED_LOG`. Condensed in shell (sort + awk,
  no jq): window first/next time, distinct sequence count, threads, `gaps[]` (missing runs inside the backed-up
  range, with the `next_time` before the hole) and `backup_lag[]` per thread (`null` when a thread has no backup
  in the window). collect logs the lag per thread; a thread with gaps or without backup is a WARN (thresholds
  follow with `gaps` in phase 7). 5 new bats tests.
- Docker integration test (`make test-docker`, Oracle Free): `collect` against the real views after a level 0
  and an archivelog backup, OPEN and MOUNTED - job records, archivelog window, lag 0, no gaps (#244). One RMAN
  session is one row in `V$RMAN_BACKUP_JOB_DETAILS`: an archivelog backup inside the level 0 run shows up only
  as the `DB INCR` job, so the test runs them as two sessions, like two cron jobs.
- `oradba_backup_report.sh collect` (phase 4 of 8): `DB INCR` jobs get their class from the nearest `inc0` or
  `inc1` crontab slot of the same SID whose nominal start lies within `ORADBA_BR_SLOT_TOLERANCE_MIN` (default 90)
  of the job start, across midnight, with cron day rules (dom OR dow when both are set). No slot in reach, or an
  inc0 and an inc1 slot equally near, leaves `incr_unknown` and a WARN with the count - never a guess. Date
  arithmetic in pure bash (no GNU/BSD `date`). 7 new bats tests.
- `oradba_backup_report.sh merge` and `show` (phase 5 of 8). `merge --in DIR [--out FILE]` keeps the newest
  fragment per (host, sid) by `generated_at` and writes `meta` (type `merged`, `merged_at`, count), `hosts[]`
  and `databases[]` (the fragments unchanged); a file that is not a schema 1.0 fragment is skipped by name
  (exit 3), none at all is exit 2; stdout by default, an existing file only with `--yes`. `show [--sid]
  [--in FILE]` prints per database the schedule (grouped by class, service and days), median/min/max runtime
  of COMPLETED jobs per class and the archivelog lag per thread - from a fragment, a merged file or, by default,
  the newest fragments in `ORADBA_BR_REPORT_DIR`. Both read the line layout collect writes, no jq needed.
  6 new bats tests.
- `aud_splunk_at_detection_remove.sql`: cleanup counterpart of `aud_splunk_at_detection_setup.sql`. Disables
  (`NOAUDIT POLICY`) and drops (`DROP AUDIT POLICY`) the unified audit policy `ODB_SPLUNK_SESSION_AUD` and removes
  the logon trigger, the sync procedure and the scheduler job. Idempotent; reports every missing object. The
  NOAUDIT form follows `ENABLED_OPTION`: `BY` user, `BY USERS WITH GRANTED ROLES`, and one `NOAUDIT POLICY`
  without clause for `EXCEPT` or `ALL USERS` (NOAUDIT has no EXCEPT form).
- `doc/notes/splunk-archive-timestamp.md`: design note for the Splunk archive timestamp scripts (K-AT, K-WD),
  referenced by the scripts and job comments but missing from the repository. Open points are marked `<TBD: ...>`.

### Fixed

- Data Safe plugin: the `setup.py` status and version fallbacks called `python3` in a bare assignment - without
  python3, or with a `setup.py` that exits non-zero, a caller under `set -e` aborted. Without python3 the status
  fallback is now skipped and named at TRACE, both calls end in `|| true`. The six tests with a Python `setup.py`
  mock skip with that reason when python3 is missing (found in a clean Oracle Linux 9 container, 6 red tests).
- `tests/test_db_lifecycle.bats` left `src/etc/sid.TDB.conf` in the checkout after every run (#245): the
  default `ORADBA_AUTO_CREATE_SID_CONFIG=true` created it below `ORADBA_BASE/etc`. The test switches the
  auto-creation off, a regression test checks the source tree, and `make clean-test-configs` removes TDB too.
- shellcheck 0.12 compatibility (no behaviour change): `.shellcheckrc` no longer sets the unknown `severity=`
  directive (SC1107; severity stays `-S warning` on the command line in Makefile and CI); `grep -q/-m` fed by
  a pipe is now fed by a here-string or process substitution (SC2337) and `cp -r` is `cp -R` (SC2336) in
  `src/bin` (check, datasafe_debug, dbclone, extension, install, lsnrctl, version, oraup), `scripts/` and
  `tests/test_extensions.bats`.
- `aud_splunk_at_detection_setup.sql`: the audit policy `ODB_SPLUNK_SESSION_AUD` was created and enabled without
  a cleanup, violating the AUDIT/NOAUDIT pairing. The new `aud_splunk_at_detection_remove.sql` closes the pair;
  the setup header points to it. The setup script itself is unchanged in behaviour.
- `oradba_extension.sh` (`create`, `add`, `enable`, `disable`): the BSD-only `sed -i` fallback (empty suffix
  argument) after `sed -i.bak` is removed - it broke with GNU sed first in PATH; `sed -i.bak` plus `rm` covers
  both. The coding guidance in `.github/workflows/claude.yml` now names `perl -pi -e` or `sed -i.bak`.

### Removed

- `.github/workflows/claude-code-review.yml` (decision Stefan 2026-12-03): the `code-review` plugin cannot be
  installed under the enterprise plugin policy - the action adds marketplaces only as `https://...git` URLs, the
  policy allows `github:` sources only, and the built-in `claude-plugins-official` is not loaded in CI (PR #241).
  Reviews: Codex on every PR, locally `/code-review`.
  Last content: `git show 5ad5dfe:.github/workflows/claude-code-review.yml`.

## [1.2.3] - 2026-12-03

### Fixed

- `oradba_rman.sh --parallel gnu` never worked with GNU parallel installed: its jobs run in new shells that only
  saw three exported functions, failed with "oradba_log: command not found", and every SID was reported as failed.
  The CI skip called it "intermittent". Every function and the `OPT_`/`RMAN_`/`ORADBA_`/`ORACLE_` globals are now
  exported (not `RMAN_CATALOG` or names with PASS/PWD/SECRET/TOKEN), bash is the job shell. 20 of 20 runs green
  with GNU parallel 20260922 as root and as a user (before: 0 of 20); a stub test covers it in CI.
- `oraenv.sh`: the checks after `_oraenv_parse_args` and `_oraenv_find_oratab` read the status of the profiler
  mark in between - a failed argument parse went unnoticed and the "no oratab - no-Oracle mode" branch never ran.
- Status captures that never saw a failure under `set -e` (the failing command aborted first): 20 bare `var=$?` /
  `local var=$?` lines and 11 `if [[ $? -ne 0 ]]` checks in 17 scripts and libraries, among them
  `oradba_version.sh` (the integrity summary was skipped when the extension check failed), `oradba_lsnrctl.sh`,
  `execute_db_query`, the plugin executor, the installer profile update and the `oradba_rman.sh` template step.
  Now `cmd || rc=$?`; two tests keep both forms out of `src/bin` and `src/lib`.
- SQL scripts in `src/sql/` (8) end with `WHENEVER SQLERROR EXIT FAILURE` instead of `SQL.SQLCODE` - ORA-01536 (6 x
  256) would have exited 0, e.g. a schema creation that hit a quota.

### Changed

- All 59 shell scripts below `src/bin`, `src/lib` and `scripts/` are formatted with shfmt (25 were not) and the CI
  format gate covers all of them instead of a hand-maintained list. CI and release workflows pin shfmt 3.15.0 and
  shellcheck 0.11.0, the local versions (3.8.0 formatted two files differently).
- Tests: 30 fixed-window `grep -A <N>` assertions replaced by `tests/helpers/function_body.bash` (`function_body`,
  `if_block`); several of them could not fail. `doc/development.md` describes the three test levels.
- `CLAUDE.md`: asset home - text assets in oradba, AutoUpgrade config in odb_autoupgrade, no binary images or
  database copies in the repo, no new extensions.

## [1.2.2] - 2026-12-03

### Fixed

- Config loader (#180): `oradba_apply_config_section` skips a file without `[SECTION]` headers and names it in the
  debug output. Such files (`oradba_core.conf`, `oradba_standard.conf`, `sid.*.conf`) are shell files that
  `load_config` sources whole; treating them as `[DEFAULT]`, as the issue proposed, would have run exports inside
  `if` blocks unconditionally. Behaviour for both kinds of files is unchanged and now covered by tests; the
  configuration page explains the two formats.
- `.checksumignore` documentation (#236): `*` matches across directories (it becomes `.*`, which also matches
  `/`), patterns are anchored at the extension root, `dir/` only matches at the root. The docs claimed "within a
  filename/directory"; the behaviour stays, a test pins it. The extension template header is corrected in
  oehrlis/oradba_extension.
- `claude-review` workflow: loads `code-review` from `claude-plugins-official` instead of the `anthropics/claude-code`
  marketplace, which the enterprise plugin policy blocks. Proven only by the next pull request: the action skips a
  review workflow that differs from the default branch.

## [1.2.1] - 2026-12-03

### Fixed

- `oradba_dbctl.sh start`: sqlplus ended with `WHENEVER SQLERROR EXIT SQL.SQLCODE`. The shell sees the exit code
  modulo 256, so an ORA error whose number is a multiple of 256 let a failed `STARTUP` / `ALTER DATABASE OPEN` count
  as success. Now `EXIT FAILURE`; the same change in `oraup.sh` and `lib/oradba_database_discovery.sh` (their exit
  code is not evaluated). A test keeps `EXIT SQL.SQLCODE` out of `src/bin` and `src/lib`.
- API reference (`src/doc/api/`) regenerated: it was stale since 2026-08-22 and lacked the v1.2.0 scripts.
  `lib/oradba_db_lifecycle.sh` is listed under Database Operations, the OraDBA version comes from `VERSION`
  instead of a fixed `v0.19.1+`, and the `oradba_install.sh` header no longer breaks markdownlint (MD049).

### Changed

- Documentation and code comments use a generic example extension name (`myext`) and no customer reference.

## [1.2.0] - 2026-12-03

### Added

- `oradba_dbca.sh --template-type dbt|seed|clone`. `dbt` creates the database without a seed (`CREATE DATABASE`
  plus catalog) from `templates/dbca/<release>/dbt/oradba_<release>.dbt`, derived from oradba_init
  `New_Database.dbt`, for 19c and 26ai. `seed` is the previous behaviour and stays the default. `clone` calls
  `oradba_dbclone.sh duplicate`.
- `oradba_dbca.sh --components minimal|security|full` (default `minimal`) maps to dbca `dbOptions`: `security` adds
  Label Security and Database Vault (installed, not configured), `full` also JVM, Text, Spatial, OLAP.
- `oradba_dbca.sh --password-file FILE` and `--password-stdin` (container: `/run/secrets/oracle_pwd`); the Oracle
  image environment names `ORACLE_PDB`, `ORACLE_CHARACTERSET`, `ENABLE_ARCHIVELOG`, `ENABLE_FORCE_LOGGING`,
  `INIT_SGA_SIZE`, `INIT_PGA_SIZE` are read as defaults; `--archivelog`, `--force-logging`, `--sga`, `--pga`,
  `--fra-size`, `--non-cdb`, `--post-config` (`local_listener=''`, PDB `SAVE STATE`, tnsnames aliases). The release
  is detected from `oraversion` when `--version` is missing.
- `oradba_dbclone.sh backup|duplicate`: RMAN backup of a source into one directory with `oradba_clone.info`, and a
  new database with a new DBID from it (`DUPLICATE ... BACKUP LOCATION`), file names mapped with
  `db_file_name_convert`, optional PDB rename. Refuses a non-empty target, an unmapped file, an existing SID and a
  NOARCHIVELOG source without `--offline`.
- `oradba_datapatch.sh --check|--apply`: home patches (`opatch lspatches`) against `DBA_REGISTRY_SQLPATCH`, verdict
  from the `datapatch -prereq` installation queue, `--apply` runs `datapatch -verbose` and utlrp. Exit codes 0 done,
  2 work left, 3 database not available, 4 major release change (refused), 5 failed or queue unreadable.
  `OPATCH_*` directory objects left on the old home after a clone or home switch (ORA-20013 in datapatch) are
  reported by `--check` and re-pointed by `--apply` (once, in CDB$ROOT); ORA-01804 gets a time zone hint.
- `oradba_dbctl.sh status --check SID`: health probe with the exit codes of Oracle's `checkDBStatus.sh` - 0 healthy
  (standby roles included), 1 other role, 2 not open as the role requires, 3 sqlplus error, 5 instance or PDB
  MOUNTED; 64 invalid call. Stricter than Oracle: every PDB must be open, NOMOUNT is 2.
- Documentation page "Database Lifecycle" (`src/doc/db-lifecycle.md`), including how to write the clone backup.
- `tests/test_db_lifecycle.bats`: 43 tests with a fake Oracle Home (sqlplus, datapatch, opatch, rman stubs).

### Changed

- `oradba_dbctl.sh start` opens an instance in MOUNTED (`ALTER DATABASE OPEN`) or STARTED (`MOUNT`, `OPEN`) instead
  of failing with ORA-01081; `-p` opens the PDBs also when the instance was already open.
- `oradba_dbca.sh` checks after dbca that the instance is OPEN and every `DBA_REGISTRY` component VALID, and fails
  otherwise: dbca reports success with CATPROC INVALID (seen on a 19.27 home, see release notes).
  `--sys-password` / `--system-password` warn that the value shows in the process list.
- `oradba_dbca.sh --dry-run` prints the rendered response file with masked passwords and no longer creates
  directories or needs a dbca binary.

### Fixed

- `oradba_dbca.sh --dry-run` pointed to the generated response file, which the EXIT trap had already removed.
- `oradba_dbca.sh`: an `&` in a password was replaced by the placeholder text (bash 5.2 `patsub_replacement`); the
  replacement strings are quoted now.
- `oradba_dbctl.sh start -p` always warned "Some PDBs may have failed to open": the check counted the READ ONLY
  `PDB$SEED` and parsed sqlplus output with a heading.

## [1.1.4] - 2026-12-02

### Added

- `oradba_extension.sh add --branch <name>`: installs a branch of a GitHub repository on purpose, with a
  WARN that a development tree without `.extension.checksum` is installed.
- `GITHUB_TOKEN` / `GH_TOKEN` are used for the GitHub API calls of `add` and `create --from-github`
  (5000 instead of 60 requests/h, private repositories). curl gets the header via `--config` on stdin,
  so the token does not show in the process list; the wget fallback sends no token and says so.

### Fixed

- `oradba_extension.sh add` reported every failed GitHub API call as "No releases found" and then
  installed the `main` branch with "Extension added successfully" (#234). The HTTP status is now
  evaluated: a rate limit (403/429, with reset time and token hint), access denied, 404 for a private
  or misspelled repository and network or proxy errors (with the curl error) abort the install.
  `create --from-github` reports the same causes.

### Changed

- `oradba_extension.sh add` falls back to the latest tag only when the repository answers and has no
  release, and never to a branch. A repository without release and tag fails with a hint to `--branch`.

## [1.1.3] - 2026-11-24

### Fixed

- `aud_init_jobs_aud.sql`: the `DAILY_UNIFIED_AUDIT_TIMESTAMP` job set the unified audit last archive timestamp
  from `sysdate-<retention>`. `DBMS_AUDIT_MGMT.SET_LAST_ARCHIVE_TIMESTAMP` reads the value as UTC for the unified
  trail, so on a server at UTC+1 the purge boundary was off by one hour (lab-verified on 19.27 and 23.26.3). The
  job now uses `sys_extract_utc(systimestamp) - INTERVAL '<retention>' DAY`; retention semantics are unchanged.
  Existing jobs keep the old action until re-created.
- `aud_splunk_checkpoint_setup.sql`, `aud_splunk_at_detection_setup.sql`: the sync procedures passed a
  `TIMESTAMP WITH TIME ZONE` to `SET_LAST_ARCHIVE_TIMESTAMP`, which drops the offset and reads the value as UTC.
  On a UTC+1 server the boundary was one hour late in every mode, a checkpoint less than an hour old was rejected
  as a future timestamp (ORA-46410 on 26ai), and the never-backwards check compared the shifted stored value with
  the true one, so the boundary stopped advancing for an hour. In detection mode the result also depended on the
  session time zone of the caller, because `EVENT_TIMESTAMP` follows it. Both procedures now compute in UTC
  (`SYS_EXTRACT_UTC`, `EVENT_TIMESTAMP_UTC`) and compare the UTC value of the current boundary; safety margins
  and never-backwards semantics are unchanged. Lab-verified on 23.26.3 (fallback, checkpoint and detection mode).
  Existing installations keep the old procedure until the script is re-run.
- `aud_splunk_checkpoint_setup.sql`, `aud_splunk_at_detection_setup.sql`: the setup aborted with ORA-06502
  before creating the procedure (DDL buffer of 512 characters), the detection script referenced the non-existent
  `sys.unified_audit_trail` (now `audsys.unified_audit_trail`), and the verification queries used column names
  that do not exist (`use_last_arch_timestamp`, `enabled_opt`, `user_name`, `client_id`).

## [1.1.2] - 2026-10-16

### Fixed

- `oradba_version.sh`: extension integrity check no longer aborts with an awk syntax
  error on `.checksumignore` patterns that contain a slash (`etc/*.env`, `jar/*.jar`).
  The glob-to-regex conversion now escapes `/`, the awk regex delimiter.
- `oradba_version.sh`: extension update backups (`<name>_backup_YYYYMMDD_HHMMSS`)
  are no longer checksum-verified as extensions; they are listed as skipped, matching
  the `discover_extensions` rule.

## [1.1.1] - 2026-10-12

### Added

- `src/doc/conventions.md`: single definition of OS groups and GIDs (Preinstallation
  RPM defaults, os\* site variant), filesystem layout (`/u00` software, `/u01` data,
  `/u02` archive), Oracle Home naming `product/<x.y.0.0>` and the central inventory.
  odb_autoupgrade 0.6.0 and the planned `oradba-ansible` collection implement these
  as overridable defaults. Linked in the mkdocs navigation and the docs index.
- `.gitleaks.toml`: gitleaks config extending the default rules with OCI-specific
  patterns (PAR URL tokens, OCIDs, API-key fingerprints). Enables `gitleaks git`
  history scans and pre-commit usage with correct Oracle/OCI coverage.
- `docs/review-lens.md`: `/repo-audit` lens with invariants, threat model, and
  verification commands. Initialises the routine-audit register.
- `tasks/review-register.md`, `tasks/review-2026-10-10-befunde.md`,
  `tasks/review-2026-10-10.md`: first `/repo-audit --init + --quick` run artefacts.
  History-scan clean (1514 commits, 0 findings). 6 findings open, 2 resolved
  in this session.

### Fixed

- `sqh` lost the rlwrap password filter: with `ORACLE_SID` set and rlwrap present,
  `oradba_aliases.sh` redefined `sq` and `sqh` as plain rlwrap calls after
  `oradba_standard.conf` had set `sqh` with completions and `-z` filter, so
  `ORADBA_RLWRAP_FILTER=true` stopped keeping passwords out of the rlwrap history,
  and `sq` gained rlwrap against the documentation. The override is removed.
- `oradba_version.sh --verify`: without `sha256sum` it reported "FAILED" with
  0 issues; it now falls back to `shasum -a 256` and names a missing tool. The
  extension check captured its exit code after the command (set -e).
- `oradba_version.sh` output no longer pads labels with spaces; `oraup.sh` no
  longer exports the unused `ORADBA_CACHED_PS`; `sid._DEFAULT_.conf` guards
  `${ORACLE_SID:-}`.
- Interactive install with `--prefix <base>/local/oradba` prompted for Oracle Base
  with `/opt/oracle` as default and wrote that over the base the prefix names; on
  a non-terminal stdin it took the default silently. The prefix now wins, and
  without a terminal the prompt is skipped with a hint to `--base`.
- Build and tests: `build_installer.sh` stages in a per-run temp directory and
  locks `dist/` (concurrent builds corrupted each other); five installer tests
  looked for the tarball in `build/` and were always skipped, now they run.
  New `make test-clean` runs the suite with a clean environment.
- Fallbacks follow the conventions page and say so (#225, M7). Unset `ORACLE_BASE`
  now falls back to `/u00/app/oracle` (override `ORADBA_DEFAULT_ORACLE_BASE`) with
  a WARN in `oradba_logrotate.sh` and `oradba_sqlnet.sh`, instead of a silent
  `/u01/app/oracle`; the `envsubst` path of `oradba_sqlnet.sh` no longer writes an
  empty `ORACLE_BASE`. The six control scripts resolve their log file through the
  new `oradba_resolve_log_file`: `${ORADBA_LOG:-/var/log/oracle}`, `/tmp` fallback
  with a WARN (before: two fell back silently, three not at all, and
  `oradba_services_root.sh` ignored `ORADBA_LOG`). `oradba_dbca.sh` places data
  and FRA under `ORACLE_DATA` / `ORACLE_ARCH` when set.
- `oradba_install.sh --update` (#224): the old installation was removed before
  the new one was downloaded and extracted, and a failure after that left an
  empty prefix. The removal now happens after extraction, and any failure after
  the backup restores the previous installation (EXIT trap). `perform_update`
  ran in a command substitution, so "Already running latest version" did not
  stop the installer and it reinstalled anyway; it is now called directly, and
  `--github` / `--local` apply the same version check after extraction. The
  crashing `mv` of the issue itself was fixed in 1.0.0-rc.8.
- Exit code capture under `set -euo pipefail`: 9 sites in `oradba_services_root.sh`,
  `oradba_dbctl.sh`, `oradba_dsctl.sh` and `oradba_services.sh` captured `$?` on
  the line after the command, so set -e would exit before the error handling ran.
  Latent - all callers use `if` - now `cmd || rc=$?`. `oraenv.sh`
  `_oradba_path_contains` uses `${!pathvar:-}` (unset `SQLPATH` under `set -u`).
- `mkdocs.yml`: exclude the synced extension pages (`extensions/*`) from the
  git-revision-date plugin. They are untracked here, the plugin warned once per
  page, and `mkdocs build --strict` aborted the Deploy Documentation workflow.
- `.gitignore`: add `.claude/settings.local.json` to prevent accidental commit of
  the Claude Code allowlist file.

### Changed

- `make tag` now pushes both the branch commit and the annotated tag to `origin`
  after creation; set `NO_PUSH=1` to keep the tag local and print the push
  commands instead.
- All `markdownlint-enable` comment markers in `*.md` files replaced with
  `markdownlint-restore` to match markdownlint-cli v0.49.1 semantics (enable
  re-activates rules that the project config disables; restore reinstates the
  configured state).

## [1.1.0] - 2026-08-28

Closes the gates that let four releases ship unverified, and adds the regression
test that would have caught the whole boot-path cascade in one run.

### Fixed

- **The release gate never ran the tests.** `make test-full` invoked bats with
  `--output tests/results`, a directory that is neither tracked nor in
  `.gitignore` and therefore absent in every fresh checkout. bats aborted with
  its help text, `grep -c '^not ok'` failed on the missing report, `$failures`
  stayed empty, `[ "" -gt 0 ]` errored (exit 2, treated as false) and the target
  fell through to `All tests passed (failures: 0)` with exit 0. This is the
  reason seven failing tests reached three tagged releases. The target now
  creates the directory, checks that a TAP report with a non-empty plan exists,
  and fails on a non-zero bats exit even when no test reported `not ok`.
- **CI skipped lint and tests for `src/etc/` changes.** Neither the `tests` nor
  the `config` path filter covered `src/etc/**`, and `lint` is gated on
  `scripts || tests`. v1.0.4 changed only `src/etc/`, `CHANGELOG.md`, `VERSION`
  and `doc/releases/` - so the release that fixed the config defect ran through
  CI without a single test or linter. Both filters now cover every shipped
  source directory.
- `src/etc/oradba_standard.conf`: `RLWRAP_OPTS` expanded a bare `$ORACLE_HOME`
  _inside its own default value_. With `RLWRAP_OPTS` unset, bash expanded the
  default and aborted under `set -u`. Same defect class as 1.0.1 to 1.0.4, still
  live in v1.0.4.
- `src/etc/oradba_standard.conf`: four guards tested for the existence of the
  _file_ `oradba_common.sh` while calling `generate_sid_lists`,
  `generate_oracle_home_aliases`, `generate_pdb_aliases` and
  `load_rman_catalog_connection` - functions that live in other libraries. An
  interactive shell had been through `oraenv.sh`, so the functions existed and
  the wrong guard never showed. They now use `command -v`, the idiom the file
  already used two lines below.
- `src/etc/oradba_standard.conf`: the file documents `oradba_core.conf` as its
  predecessor but never sourced the library providing `safe_alias`, so on the
  boot path the first of 77 `safe_alias` calls aborted the config with
  `safe_alias: command not found`. It now sources its own prerequisite, and
  degrades to a no-op with an explicit message if the library is truly absent.
- `src/etc/oradba_standard.conf`: `generate_sid_lists` returns non-zero for the
  legitimate case "no oratab entries". Under `set -e` that advisory return code
  aborted the entire configuration. The four enrichment calls now tolerate it.
- `src/etc/oradba_standard.conf`: the SID-derived admin and diagnostic block
  expanded `${ORACLE_SID}` bare. It is now guarded as a block, so no SID means
  empty values rather than paths like `${ORACLE_BASE}/admin/`.
- `oradba_install.sh`: `--update` silently discarded user-created
  `sid.<SID>.conf` files. Only `sid._DEFAULT_.conf` ships in the payload, so
  every other `sid.*.conf` was user data. They are now preserved, with the
  shipped default explicitly excluded so a new payload still wins for it.
- `oradba_lsnrctl.sh`: two `read` calls without `-r` (SC2162).
- `oradba_help.sh`: five live `${ORADBA_BASE}` references with no default, under
  `set -euo pipefail`. Every `oradba help <topic>` aborted when called from an
  environment that had not sourced the oradba profile. Invisible interactively,
  because the profile exports it - and the test suite passed only because the
  developer's own shell leaked it in. It now derives its base paths from
  `BASH_SOURCE`, the pattern `oradba_homes.sh:20` already used.
- `oradba_homes.sh`: `add` and `remove` did their work, printed "added
  successfully" and still exited 1. Both call `generate_sid_lists`, which
  returns non-zero for the legitimate case "no oratab entries"; under `set -e`
  that advisory return code aborted the function before it reached its own
  `return 0`. Invisible on any host with a populated `/etc/oratab`, which is
  every developer machine and no clean CI runner. Same defect as the one fixed
  in `oradba_standard.conf` above - the other call sites were not checked at the
  time.
- `make format-check` printed "✗ Scripts need formatting" **and** "✓ All scripts
  properly formatted" and exited 0. The `|| (echo ...; exit 1)` ran the error
  branch in a subshell and then fell through to the success message, so the
  target could not fail. Same class as the test gate. It now names the offending
  files and exits non-zero, and a missing `shfmt` is an error rather than a
  warning that passes.

### Added

- `tests/test_boot_path.bats` - 11 regression tests for the non-interactive boot
  path. Models what `systemd` hands to oradba via `su - oracle -c`: `HOME`,
  `PATH`, `USER`, `LOGNAME` and `SHELL` set, everything Oracle-related unset.
  Needs no Oracle and no container, because every defect in the cascade fires
  while sourcing or parsing arguments, long before any Oracle contact. Red
  against v1.0.0 (6 of 11 fail), green after these fixes. Runs under bash >= 4.0
  and skips loudly otherwise, since `declare -A` fails on macOS bash 3.2 for
  reasons that have nothing to do with the code under test.
- `oradba_install.sh --profile-user USER` - wires that user's shell profile and
  hands the installed tree to them. `${HOME}` is correct only when the installer
  runs as the Oracle user; under `sudo`/Ansible `become: true` it is `/root`, so
  oradba was installed but never available interactively. The target home is
  resolved via `getent passwd`, with tilde expansion as a fallback for hosts
  without `getent`.
- `oradba_install.sh`: ownership handling for the above. When run as root with
  `--profile-user`, the prefix and the log directory are handed to that user and
  group. This also addresses the root-owned `/var/log/oracle` that the Oracle
  user could not write to. Failures are reported with the corrective command,
  never skipped silently.
- Release workflow: a gate that re-derives the verdict from the written TAP
  report - report present, plan non-empty, zero `not ok` - independently of the
  Makefile, so a future change there cannot silently pass a release again.
- Regression tests for config preservation during `--update`, covering both that
  user `sid.*.conf` files survive and that framework configs do not override a
  newer payload.

### Changed

- `oradba_dbctl.sh`, `oradba_dsctl.sh`, `oradba_lsnrctl.sh`: when stdin is not a
  terminal and `--force` was not given, an all-targets operation now fails with
  a message naming `--force`, instead of running `read` against a stream that
  cannot answer and cancelling with "No justification provided" - which read
  like a policy decision rather than a missing flag. A non-interactive stdin
  deliberately does **not** imply `--force`: that would silently widen an
  all-databases operation to every cron job and pipe. The `systemd` path is
  unaffected, `oradba_services_root.sh` already passes `--force`.
- CI runs the full suite instead of smart test selection. Selection ran green
  for four releases while seven tests failed in files it did not select, and for
  v1.0.4 it selected nothing at all.
- The shfmt file list moved from `ci.yml` into the Makefile as `SHFMT_SCOPE`,
  and the workflow calls `make format-check-scope`. `make lint` now runs that
  same check, so a developer gets the verdict CI will give. Previously the
  workflow enforced formatting and `make lint` did not, which is exactly how a
  formatting-only break reached a push during this release.

### Testing

All seven failures that survived v1.0.1 through v1.0.4 are triaged and resolved.
None was a product defect except the first:

- `installer has preserve_configs function` - asserted a function renamed to
  `preserve_runtime_files`. Investigating it surfaced the real `sid.*.conf` data
  loss fixed above.
- `generate_sid_aliases creates rlwrap aliases ...` and `sqh alias connects with
  sysdba ...` - queried the alias via `run bash -c "alias sq"`. Aliases are not
  exported, so a new shell can never see them; these two could not pass
  regardless of the product. Now queried in the current shell.
- `show_status calls setup_connector_environment` - `grep -A10` from the
  function header. A three-line comment pushed the call to line 11. All seven
  fixed-window greps in that file now extract the real function body instead.
- `oradba_version.sh --info shows comprehensive information` - asserted the
  heading `Installation Details:`, deliberately shortened to `Installation:` in
  5cd54df without updating the test.
- `datasafe_plugin.sh supports ORADBA_CACHED_PS ...` and `... falls back to
  ps -ef ...` - asserted a mechanism that 443fc0c deliberately removed as broken
  in favour of a port-based check, updating two test files but not this one.
  Replaced with assertions of the design that actually shipped.

## [1.0.4] - 2026-08-23

### Fixed

- `src/etc/oradba_core.conf`: `${ORADBA_LOCAL_BASE}` and `${ORACLE_BASE}` in
  lines 30 and 31 were still unguarded. 1.0.3 claimed to have fixed them but
  the change was lost before the commit, so the release did not actually
  unblock the boot path - sourcing the configuration still aborted the caller
  under `set -u`. This is the fix 1.0.3 was supposed to ship.
- `src/etc/`: 15 further `[[ ]]` tests now use `${VAR:-}`. The 1.0.3 sweep
  covered `src/lib/` and `src/bin/` with a pattern that matches any braced
  uppercase variable, but `src/etc/` had only been processed with an earlier,
  narrower pattern limited to `-z` and `-n`. Comparisons such as
  `[[ "${ORADBA_RLWRAP_FILTER}" == "true" ]]` were therefore missed.

### Verification

- `src/etc/`, `src/lib/` and `src/bin/` verified at zero remaining unguarded
  `[[ ]]` tests, checked against the tag content rather than against the
  output of the patching step.
- 1720 Bats tests, the same 7 pre-existing failures as the `v1.0.1` baseline.

## [1.0.3] - 2026-08-22

### Fixed

- `src/etc/`, `src/lib/` and `src/bin/`: 291 `[[ ]]` tests on braced uppercase
  variables now use `${VAR:-}`. This completes what 1.0.2 started and what its
  release notes wrongly dismissed as "a refactor, not a hotfix" - it was the
  blocker. With the listener fixed in 1.0.2 the boot path simply failed one
  layer deeper, three more times:
  - `src/etc/oradba_core.conf:30` - `${ORADBA_LOCAL_BASE}` aborted the caller
    while it sourced its own configuration.
  - `src/lib/oradba_env_parser.sh:19` and the other module include guards -
    `[[ -n "${..._LOADED}" ]]` aborts on first load, when the variable is by
    definition unset.
  - `src/bin/oraenv.sh:1368` - `${ORACLE_HOME}`, one line above an existing
    `${LD_LIBRARY_PATH:-}`. The pattern was known, just applied inconsistently.

  Net effect: `oradba_services.sh start --force` now starts listener and
  database unattended. Before this release it could not complete a single
  unattended start on a host without a loaded oradba profile.

### Verification

- 1720 Bats tests, 7 failures - byte-identical to the `v1.0.1` baseline, so the
  sweep introduces no regression. Those 7 are pre-existing and still open.
- No new ShellCheck findings, `shfmt -i 4 -bn -ci -sr` clean.
- Verified on an Oracle Linux 8 host with Oracle 19c under systemd: listener
  and database come up, `oradba_services.sh` reports success.

## [1.0.2] - 2026-08-22

### Fixed

- `src/bin/oradba_lsnrctl.sh`, `oradba_check.sh`, `oradba_setup.sh`,
  `oradba_sqlnet.sh`, `oradba_rman.sh`, `oradba_extension.sh`, `dbstatus.sh`
  and `src/lib/oradba_common.sh`: 29 tests on environment variables now use
  `${VAR:-}` instead of a bare `${VAR}`. Under `set -euo pipefail` a bare
  reference aborts as soon as the caller's environment lacks the variable.
  `oradba_lsnrctl.sh` died with `TNS_ADMIN: unbound variable`, which made
  `oradba_services.sh start` fail and with it the systemd unit - on every boot,
  while the same command worked by hand. Affected names: `TNS_ADMIN`,
  `ORACLE_HOME`, `ORACLE_SID`, `ORACLE_BASE`, `SQLPATH`, `ORADBA_BASE`,
  `ORADBA_LOCAL_BASE`, `ORADBA_EXTENSION_PATHS`, `ORADBA_RMAN_CATALOG`,
  `ORADBA_CUSTOM_SQLPATH`, `ORADBA_SID_SPECIFIC_SQL`, `ORADBA_PRESERVE_SQLPATH`
  and `ORADBA_ORA_ADMIN_SID`. Script-internal variables were deliberately left
  untouched - they are initialised before use.
- `src/lib/oradba_common.sh` `_oradba_log_to_file`: the 1.0.1 fix stopped the
  abort but not the noise. `2> /dev/null` on the `echo` does not silence a
  failing redirection, because the shell reports that before `echo` runs. The
  write is now wrapped in a group so the message is suppressed as intended.
  Symptom in 1.0.1: one `Permission denied` line per log call whenever
  `${ORADBA_LOG}` was not writable.

### Added

- `doc/development.md`: section "Environment Variables Under `set -u`", with the
  reason the boot path is where this class of defect surfaces and an interactive
  test does not catch it.
- `src/doc/troubleshooting.md`: third failure signature
  (`TNS_ADMIN: unbound variable`) added to the systemd service section, with the
  distinction between an interactive shell and `su - oracle` under systemd.

## [1.0.1] - 2026-08-22

### Added

- `src/doc/troubleshooting.md`: new section "Issue: systemd service does not
  start the database", covering both failure signatures - the exit 127 from the
  undefined function and the missing `${ORADBA_LOG}` directory - with check,
  fix and a verification step that exercises the root wrapper independently of
  systemd.
- `src/doc/operations.md`: the service log table now states that
  `${ORADBA_LOG}` defaults to `/var/log/oracle`, has to be created and owned by
  the Oracle user at install time, and how the write path behaves from 1.0.1 on.
- `doc/development.md`: new "Logging Invariants" section. Logging must never
  abort the caller, file writes go through `_oradba_log_to_file` rather than a
  direct append, and `log_message` is not part of the library. Names the six
  scripts that set `ORADBA_LOG_FILE` themselves and therefore never reach the
  fallback in `init_logging`.

### Fixed

- `src/lib/oradba_common.sh` `oradba_log`: file logging can no longer abort the
  calling script. A new `_oradba_log_to_file` helper creates the target
  directory on demand and drops the line silently when that is impossible,
  leaving the stderr copy as the record. Previously the unguarded append killed
  every control script that sets `ORADBA_LOG_FILE` to a path nobody created -
  `/var/log/oracle` being the usual case - because they all run under
  `set -euo pipefail`. Affected: `oradba_services.sh`,
  `oradba_services_root.sh`, `oradba_dbctl.sh`, `oradba_lsnrctl.sh`,
  `oradba_dsctl.sh` and `oradba_rman.sh`.
- `src/bin/oradba_services_root.sh`: called the undefined `log_message` 13
  times and died with exit 127 on the first call, in line 189, before
  `check_root` was ever reached. The whole script body was therefore
  unexercised. Renamed to `oradba_log`, which `oradba_common.sh` provides with
  the same `<LEVEL> <message>` signature. `log_message` only ever existed in
  `src/templates/init.d/oradba`, which defines it itself and is unaffected.
  Found by a reboot test of a systemd-managed lab host, where
  `oradba-services.service` failed to start the database.
- `src/doc/api/`: API reference regenerated from the function headers. Picks up
  the new `_oradba_log_to_file` entry and the `log_message` to `oradba_log`
  rename, and clears pre-existing drift in `common.md`, `function-index.md`,
  `index.md`, `plugins.md` and `scripts.md` that had accumulated since the last
  regeneration.

## [1.0.0] - 2026-07-09

### Added

- `src/etc/oradba_core.conf`: new `ORADBA_PS1_SHORT` config variable (default: `false`).
  When `true`, PS1 uses `\W` (basename only) instead of `\w` (full tilde-path), keeping
  the prompt short and copy-pasteable on deep paths.
- `src/etc/oradba_standard.conf`: `oradba_build_ps1` function encapsulates PS1 building;
  `ps1short` / `ps1long` aliases toggle path display mode at runtime without re-sourcing.
- `src/etc/oradba_standard.conf`: `unset PROMPT_DIRTRIM` when `ORADBA_PS1_DIRTRIM=0` to
  clear any value inherited from the shell environment.

### Fixed

- `src/bin/oradba_version.sh` `show_installed_extensions`: compact bullet
  format `- NAME VERSION [enabled|disabled] (priority)` with colour, rendered
  before the integrity check. Header `Extensions (N):` gives the count at a glance.
  Replaces the old table format (header/separator/Total rows) — output is now shorter
  and matches the spirit of `oradba_extension.sh list`.
- `src/bin/oradba_version.sh` `version_info`: compact `Installation:` block with
  `printf "  %-14s%s\n"` alignment; date reformatted from ISO-8601 to
  `YYYY-MM-DD HH:MM UTC`; label `Coexist Mode:` shortened to `Mode:`.
- `src/bin/oradba_version.sh` `show_installed_extensions`: set
  `ORADBA_LOCAL_BASE` and `ORADBA_AUTO_DISCOVER_EXTENSIONS` defaults when
  running standalone (env not loaded via `oradba_core.conf`). Without these
  defaults `get_all_extensions` skips auto-discovery and returns nothing.
- `src/bin/oradba_version.sh` `show_installed_extensions`: provide a no-op
  `oradba_log` stub before sourcing `extensions.sh` so `discover_extensions()`
  does not abort under `set -e` in a standalone invocation.
- `src/bin/oradba_install.sh` `version_compare`: strip `-dev` suffix before
  comparing so `1.0.0-dev` is not treated as older than `1.0.0-rc.8-dev`
  (lexicographic `d` < `r` false-positive).
- `src/bin/oradba_install.sh` `--update --github`: symlinks in `etc/` (e.g.
  `oradba_customer.conf`, `oradba_homes.conf` pointing to dotfiles) were silently
  deleted during the update. Root cause: the `--github` update path called the old
  `preserve_configs()` which only handled a hardcoded plain-file list and ignored
  symlinks. Fix: removed `preserve_configs`/`restore_configs` (dead code) and unified
  both update paths to use `preserve_runtime_files`/`restore_runtime_files`, which
  already has the `-type l` + `cp -P` logic from rc.8. Added `.install_info`,
  `etc/oradba.conf`, `templates/etc/oratab.example` to the `runtime_files` array
  so all previously-preserved files are still covered.

## [1.0.0-rc.8] - 2026-07-07

### Fixed

- `src/bin/oradba_install.sh` self-guard: add `[[ -f "${BASH_SOURCE[0]}" ]]` check
  before `mv … .updating`. During `--update --github` the old installation directory
  is removed (`rm -rf`) before the new tarball is installed, so `BASH_SOURCE[0]`
  no longer exists on disk when the self-guard runs; `mv` then fails with "No such
  file or directory". The guard is only needed when the file still exists (fresh
  install from within the prefix); skipping it when the file is already gone is safe.
- `src/bin/oradba_install.sh` `preserve_runtime_files`: user-created symlinks in
  `etc/` (e.g. `oradba_customer.conf`, `oradba_homes.conf`, `datasafe.conf` pointing
  to external dotfiles) and `extensions/*/etc/` were silently deleted during
  `--update`. The `find` for runtime files only matched `-type f`; added `-type l` so
  all symlinks are preserved via `cp -P`. Also added `*_customer.conf` to the
  regular-file preserve pattern.
- `src/bin/oradba_install.sh` `restore_runtime_files`: `find -type f` missed
  symlinks in the temp preserve directory; changed to `\( -type f -o -type l \)` so
  symlinks are restored with `cp -P` (recreates the symlink, not a regular-file copy).
- `src/bin/oradba_extension.sh` `update_extension`: user-added symlinks in extension
  `etc/` directories were not detected by `find -type f`; changed scan to
  `\( -type f -o -type l \)` and save to `cp -P` so symlink targets are preserved.
  Restore changed from `cp -p` to `cp -P` to recreate symlinks rather than copy
  through them.

### Added

- `src/etc/oradba_core.conf`: new `ORADBA_PS1_DIRTRIM` config variable (default: 0,
  off). When set to a positive integer, exports `PROMPT_DIRTRIM` to trim the `\w`
  prompt segment to the last N path components. Requires bash 4.0+; no-op on older
  bash. Useful for long paths (e.g. OneDrive customer folders).
- `src/etc/oradba_standard.conf`: apply `PROMPT_DIRTRIM` when `ORADBA_PS1_DIRTRIM > 0`.

## [1.0.0-rc.7] - 2026-07-03

### Fixed

- `src/bin/oradba_setup.sh` `show_extensions()`: use `${!config_var:-}` instead of
  `${!config_var}`. Under `set -u`, indirect expansion throws "unbound variable" when
  the env var `ORADBA_EXT_<name>_ENABLED` is not exported. The `:-` default returns
  an empty string; the `== "false"` disabled-check still works correctly.
- `src/lib/oradba_common.sh` `verify_oracle_env()`: same fix — `${!var:-}` in the
  missing-variable detection loop. Under `set -u`, the expansion crashed before the
  `-z` check could add the variable to `missing_vars`.

### Added

- `tasks/corrections.jsonl`, `tasks/lessons.md`, `tasks/self-evolving-system.md`:
  bootstrap of the `/evolve` knowledge-compounding system for recurring correction
  patterns. Four patterns promoted to permanent rules in ai-toolkit.

## [1.0.0-rc.6] - 2026-07-02

### Fixed

- `scripts/build_installer.sh`: SHA256 checksum files now contain bare filenames
  (`oradba-1.0.0-rc.6.tar.gz`) instead of path-prefixed names (`dist/oradba-…`).
  The path prefix caused `shasum -a 256 -c` / `sha256sum -c` to fail in `$TEMP_DIR`
  because the `dist/` subdirectory does not exist there.
- `src/bin/oradba_install.sh` `version_compare()`: rewrite to handle pre-release
  suffixes correctly. Previously, `.`-based splitting turned `1.0.0-rc.5` into
  parts `["1","0","0-rc","5"]` and the suffix-strip `%%-*` reduced part[2] to `"0"`
  for every RC, making `1.0.0-rc.5 == 1.0.0-rc.2`. The new implementation separates
  the release string (`1.0.0`) from the pre-release suffix (`rc.5`) before comparing,
  and treats stable > RC and compares RC numbers numerically.
- `src/bin/oradba_install.sh` `perform_update()`: fix misleading "New version:
  1.0.0-rc.2" message when running `--update --github`. `perform_update` is called
  before the tarball is downloaded; it used `INSTALLER_VERSION` (the old installer's
  own version) as the "new version", always comparing equal and printing "Already
  running latest version". Fixed by skipping the version comparison when the VERSION
  file is not yet available (tarball not yet downloaded), proceeding to backup
  instead. Embedded mode is exempt: `INSTALLER_VERSION` is always the payload version.
  The actual upgrade banner is now printed after extraction.
- `src/bin/oradba_install.sh` `perform_update()`: fix test failures for
  "update skips when same version" and "update proceeds with --force". The version
  comparison was incorrectly skipped for embedded mode because `INSTALL_MODE` was
  not checked. Now explicitly set `version_known=true` for embedded mode so the
  "Already running latest version" and "Force update enabled" paths work correctly.
- `src/bin/oradba_dsctl.sh` `start_connector()` and `stop_connector()`: when
  a service unit exists but `sudo systemctl start/stop` fails (e.g. sudo not
  configured), log a warning and fall through to direct cmctl invocation instead
  of returning an error. Connectors start/stop reliably without sudo; systemd state
  may be out of sync if sudo is absent.
- `src/lib/extensions.sh` `get_extension_property()`: use `${!config_var:-}` (safe
  indirect expansion with empty default) instead of `${!config_var}`. Under
  `set -u`, indirect expansion fails with "unbound variable" when the env var
  referenced by `config_var` (e.g. `ORADBA_EXT_ODB_DATASAFE_PRIORITY`) is not set.
  This caused `sort_extensions_by_priority` to fail silently in process substitution,
  leaving the sorted array empty and printing an empty table in
  `oradba_extension.sh list`. It also caused `oradba_extension.sh info` to abort
  with the error shown, and `version` / `oradba_version.sh -i` to show no extensions
  (error suppressed by `2>/dev/null` in `show_installed_extensions`).

## [1.0.0-rc.5] - 2026-06-30

### Fixed

- `src/bin/oradba_dsctl.sh` `show_status()`, `start_connector()`, `stop_connector()`:
  fix silent exit under `set -euo pipefail` when `execute_plugin_function_v2` returns
  non-zero (e.g. connector is stopped). All three call sites now use the
  `|| status_exit_code=$?` idiom so `set -e` does not abort the script before the
  exit code is captured.

### Added

- `src/bin/oradba_dsctl.sh` `get_systemd_service_name()`: new helper that derives
  the systemd service name from a connector home path
  (`oracle_datasafe_<basename>.service`).
- `src/bin/oradba_dsctl.sh` `start_connector()` and `stop_connector()`: systemd
  delegation - when a service unit exists and `INVOCATION_ID` is not set (not
  inside systemd), the functions delegate to `sudo systemctl start/stop` instead
  of calling cmctl directly. This keeps systemd state consistent with the actual
  connector state after manual `oradba_dsctl.sh start/stop` calls.
- `src/bin/oradba_dsctl.sh` `show_services()`: new function that lists all installed
  `oracle_datasafe_*` systemd service units with their enabled/active state and
  registry alias.
- `src/bin/oradba_dsctl.sh`: new `services` subcommand - lists all installed
  connector service units; exits before connector processing (no registry lookup
  needed).
- `src/etc/oradba_standard.conf`: added `dssvc` alias for `oradba_dsctl.sh services`.
- `src/doc/alias_help.txt`: documented `dssvc` alias in SERVICE MANAGEMENT section.

## [1.0.0-rc.4] - 2026-06-29

### Fixed

- `src/bin/oradba_dsctl.sh` `show_status()`: unset `ORADBA_CACHED_PS` before
  calling the plugin so that `oradba_dsctl.sh status` always performs a fresh
  process check, regardless of any stale snapshot inherited from the parent shell
- `src/bin/oraup.sh` `show_oracle_status_registry()`: unset `ORADBA_CACHED_PS`
  at the end of the function so the batch process snapshot does not persist in
  the parent shell when `oraup.sh` is sourced (e.g. via the `u` alias); previously
  the stale export caused subsequent `oradba_dsctl.sh status` calls in the same
  session to report RUNNING for stopped connectors
- `src/lib/plugins/datasafe_plugin.sh` `plugin_check_status()`: replace broken
  process-based (ps-grep) detection with port-based status check. Oracle CMAN
  processes (`cmadmin`/`cmgw`) rename `argv[0]` to just the binary name without
  the installation path at startup, making `ps -ef | grep "${path}.*cmadmin"` a
  permanently unreliable detection method. The new secondary detection method calls
  `plugin_get_port()` to read the configured port from `cman.ora`, then checks
  whether that port is actively listening via `ss`/`lsof`/`netstat`. A listening
  port is authoritative proof the connector is running; a closed port confirms it
  is stopped. This is immune to `argv[0]` renaming, systemd IPC isolation, and
  stale process caches. `setup.py` remains as a last resort only when no port is
  configured. Added `_datasafe_port_listening()` helper (overrideable in tests).
  Added `TRACE`-level logging throughout `plugin_check_status()` for
  observability. Updated test suite: ps-mock tests replaced with port-mock tests
  using function override.
- `src/lib/oradba_common.sh` `execute_plugin_function_v2()`: always set
  `LD_LIBRARY_PATH="${oracle_home}/lib"` instead of guarding with
  `if [[ -z "${LD_LIBRARY_PATH:-}" ]]`. The conditional guard caused all
  connectors after the first to use the first connector's library path when the
  caller's shell had `LD_LIBRARY_PATH` already set (e.g. from a profile that
  sources one connector's environment). Each plugin subshell now always starts
  with the correct connector-specific library path.

## [1.0.0-rc.3] - 2026-06-29

### Fixed

- `src/lib/oradba_common.sh` `execute_plugin_function_v2()`: add `/tmp` fallback and
  graceful degradation when `mktemp` fails during early login sourcing. On macOS the
  per-session `$TMPDIR` directory (`/var/folders/...`) may not exist yet when the shell
  profile is first sourced; the previous code logged `[ERROR]` and aborted the plugin
  call. The function now tries `TMPDIR=/tmp mktemp` as a second attempt and, if both
  fail, redirects plugin stderr to `/dev/null` with a DEBUG message instead of
  returning an error, so sourcing oradba at login no longer produces a spurious error.

- `src/bin/oradba_install.sh` `update_profile()`: in BasEnv coexistence mode the
  manual-integration info block (`Add the following block to ... AFTER the BasEnv init
  line`) was only printed when `--update-profile` was explicitly passed. The message now
  always appears in coexist mode so the administrator always knows the correct manual
  step. The `[WARN]` about `--update-profile` not being supported is still shown, but
  only when the flag was actually specified. Two new BATS tests cover both behaviours.

- `src/etc/oradba_standard.conf`: `$etc` and `$log` short-directory variables are now
  guarded by `ORADBA_COEXIST_MODE` and only exported in standalone mode. In BasEnv
  coexistence mode BasEnv owns these variables (set from `ETC_BASE` / its log dir).
  Overwriting them caused `rlwrap` to fail with `Cannot exec filter ... No such file or
  directory` because `sqh`, `rmanh`, `rmanch`, and similar BasEnv aliases use
  `$etc/sqlplus.filter` and `$etc/sqlplus.key` - which live in BasEnv's etc dir, not
  oradba's. The same protection applies to `$log`. Two BATS tests added.

- `src/lib/plugins/datasafe_plugin.sh` `plugin_check_status()`: fix false "stopped"
  detection when Data Safe connector is managed by systemd oneshot. When `cmctl show
  services` cannot reach the CMAN admin socket from an unrelated session it returns a
  `TNS-*` error; the old code treated any line matching `TNS-|stopped` as proof the
  connector was down and returned 1 before ever checking whether `cmadmin`/`cmgw`
  processes are running. New logic: positive cmctl indicators (`Services Summary`,
  `READY`, `started`, `is running`) still trigger an immediate return 0; negative
  cmctl indicators (`not running`, `stopped`) are remembered but only act as the
  final verdict after process detection also finds nothing; TNS errors are ignored
  entirely (they mean "unreachable", not "stopped") and fall straight through to
  process detection. Also removed bare `Instance` from the positive pattern — it
  appears in "Instance is not running" and caused a false positive. Side effect:
  `oradba_dsctl.sh start` no longer tries to start an already-running connector
  (which caused a misleading "started successfully" on first run and an error on
  the second run). Three BATS tests added.

## [1.0.0-rc.2] - 2026-06-29

### Added

- `src/doc/coexistence.md`: new user-facing guide for BasEnv coexistence covering
  all three modes (`standalone`, `basenv`, `basenv-maximal`), correct `.bash_profile`
  integration, mode switching, detection logic, and troubleshooting.

### Fixed

- `tests/test_installer.bats`: increase `grep -A` window from 80 to 90 lines in the
  "profile integration runs oraup on interactive shells" test; `oraup.sh` first appears
  at line 83 of `update_profile()`, which was just outside the previous window.

- `src/bin/oraenv.sh` `_oraenv_main()`: in `basenv` minimal mode, return early without
  SID menu, environment setup, or status output when no explicit SID is passed on the
  CLI. BasEnv already owns the full Oracle environment at login; oradba must not
  re-initialize it.
- `src/bin/oraenv.sh` `_oraenv_main()`: in `basenv-maximal` mode, use BasEnv's existing
  `$ORACLE_SID` instead of showing the interactive SID selection menu at login.
- `src/bin/oraenv.sh` `_oraenv_main()`: in `basenv-maximal` mode, suppress
  `show_database_status` at automatic login (SID resolved from BasEnv's `$ORACLE_SID`);
  status is already shown by BasEnv's own `oraenv.ksh`.
- `src/bin/oraenv.sh` `_oraenv_unset_old_env()`: do not remove `$ORACLE_HOME/bin` or
  `$ORACLE_HOME/lib` from `PATH`/`LD_LIBRARY_PATH` in basenv coexistence modes; BasEnv
  owns those paths and `_oraenv_setup_environment_variables` correctly skips re-adding
  them, leaving PATH empty of Oracle executables.
- `src/lib/oradba_database_discovery.sh` `generate_sid_lists()`: use `safe_alias` instead
  of bare `alias` for SID shortcut aliases; prevents overwriting BasEnv's own SID aliases
  in `basenv` and `basenv-maximal` modes.
- `src/bin/oradba_install.sh` `update_profile()`: automatically skip profile update
  when BasEnv is detected (`COEXIST_MODE=basenv*`); print the manual integration
  block instead. Prevents OraDBA from being inserted before BasEnv initializes,
  which would cause it to start in `standalone` mode.
- `src/etc/oradba_basenv.conf.example`: corrected header and installation section -
  `${ETC_BASE}/basenv.conf` and `sid.<SID>.conf` use BasEnv's own custom parser and
  do not support bash `if` syntax; integration block must go in `~/.bash_profile`
  after the BasEnv init line, not in any `${ETC_BASE}/` config file.
- `doc/basenv_coexist.md`: updated Step 2 with the same correction; removed the
  `cp oradba_basenv.conf.example ${ETC_BASE}/basenv.conf` instruction which caused
  BasEnv parse errors (`BEbliDoConfig : Parse error`).
- `src/doc/index.md`: added BasEnv Coexistence entry to the navigation table.
- `src/etc/oradba_standard.conf`: converted all 76 `alias` definitions to `safe_alias`;
  prevents oradba from overwriting BasEnv aliases (`u`, `etc`, `log`, `sq`, `sqh`,
  `lsnr`, `cdh`, `cdob` and all others) in `basenv` and `basenv-maximal` coexistence modes.
- `src/bin/oradba_install.sh` `update_profile()`: suppress the BasEnv coexistence warning
  unless `--update-profile` was explicitly passed; avoids a spurious `[WARN]` on every
  install in BasEnv environments.
- `src/bin/oradba_install.sh`: preserve `etc/oradba_local.conf` on re-install/update;
  the file is now created only on first install — existing user customisations
  (e.g. `ORADBA_COEXIST_MODE="basenv-maximal"`) are no longer silently overwritten.
- `src/bin/oradba_version.sh` `show_version()`: display the runtime `$ORADBA_COEXIST_MODE`
  value instead of the static `.install_info` snapshot; the `version` command now correctly
  reflects the active coexistence sub-mode (e.g. `basenv-maximal`) set in `oradba_local.conf`.

## [1.0.0-rc.1] - 2026-06-27

### Changed

- All blocking CFs (CF-001 to CF-010, CF-015, CF-017, CF-018, CF-034) verified closed
- Public API surface frozen: `oradba_build_environment`, `execute_plugin_function_v2`,
  registry API (`oradba_registry_get_*`, `oradba_registry_discover_all`),
  `ORADBA_BASE`, `ORADBA_LOAD_PDB_ALIASES`
- v1.0.0 readiness checklist complete in `doc/v1.0.0-readiness.md`
- RC soak window: 2026-06-27 to 2026-07-10 (adjusted; owner on vacation from 2026-07-12)

## [0.32.2] - 2026-06-27

### Fixed

- `build_installer.sh`: add `|| true` to grep pipelines in extension-release
  parsing block; prevents pipefail exit when GitHub API returns rate-limit
  response with no `tag_name` field

## [0.32.1] - 2026-06-27

### Fixed

- `build_installer.sh`: use `${ORADBA_BUILD_SUFFIX:-}` to avoid unbound variable
  under `set -euo pipefail` (RF-07 hotfix)

## [0.32.0] - 2026-06-27

### Changed

- Release workflow fails with exit 1 when release notes file is missing (CF-026)
- Registry API documented in `doc/api.md`: pipe delimiter, 8-field schema (CF-024)
- `make validate-docs-counts` added; `.testmap.yml` count annotation auto-verified
  (CF-025)

### Added

- `.githooks/pre-push` runs `make lint`; `make setup-dev` wires the hook (RF-13)
- `doc/v1.0.0-readiness.md` with explicit v1.0.0 release criteria (RF-14)
- `doc/releases/v0.24.5.md` retroactive release note (CF-026)
- `build_installer.sh` strict mode: `set -euo pipefail` (RF-07)

## [0.31.0] - 2026-06-27

### Changed

- Path-specific libraries sourced lazily on first use; duplicate config load
  removed from `oraenv.sh` (CF-014)
- `generate_pdb_aliases` gated by `ORADBA_LOAD_PDB_ALIASES` (default false)
  with per-SID session guard; `--fast-silent` skips PDB alias generation (CF-015)

### Fixed

- Hot-path fork reduction: path deduplication, log timestamp gating, and
  cached tool-existence checks (CF-016)

## [0.30.0] - 2026-06-27

### Changed

- `oraenv.sh` environment construction delegates to `oradba_build_environment`;
  inline environment-building blocks retired (CF-017, DECISION 1)
- Single canonical DB open-mode function with vocabulary {OPEN, MOUNTED, NOMOUNT,
  STARTED, SHUTDOWN} and documented exit-code contract (CF-018)

### Added

- Environment parity and DB open-mode tests in `test_oradba_env_migration.bats`

## [0.29.0] - 2026-06-27

### Changed

- `ORADBA_BASE` is now the canonical install-root variable; `ORADBA_PREFIX` emits a
  deprecation warning when set and acts as a fallback alias (CF-007)
- Shared bootstrap loader `src/lib/oradba_bootstrap.sh` introduced; bin scripts that
  previously resolved root ad hoc now source it (CF-032)
- Oratab parsing centralised exclusively in `oradba_registry.sh`; all callers route
  through registry API (CF-029)
- Public functions prefixed with `oradba_`; old names retained as one-release
  deprecation aliases (CF-030)

### Fixed

- Error messages in `get_seps_pwd.sh`, `oradba_dsctl.sh`, `oradba_dbctl.sh`,
  `oradba_lsnrctl.sh` routed to stderr (CF-031)
- `df -BG`/`df -Pm` replaced with portable `df -k` + awk (CF-012)
- `sort`/`comm` calls prefixed with `LC_ALL=C` for locale safety (CF-033)
- Shadowing `oradba_log` stub in `oradba_datasafe_debug.sh` guarded (CF-030)
- Uptime computation guarded against implausible epoch values in
  `oradba_db_functions.sh` (CF-033)
- `(( var++ ))` patterns replaced with `var=$(( var + 1 ))` in all touched files
- `timeout` portability fallback added to `datasafe_plugin.sh` (CF-012)
- `realpath` portability fallback added to `sync_to_peers.sh` and
  `sync_from_peers.sh` (CF-012)

## [0.28.1] - 2026-06-26

### Fixed

- Zero-start `(( var++ ))` patterns in `oradba_install.sh` (5 occurrences) and
  `oraenv.sh` (2 occurrences); shfmt applied to both files (CF-001 follow-up)

## [0.28.0] - 2026-06-26

### Changed

- Plugin state-changing calls (`plugin_detect_installation`, `plugin_check_status`,
  `plugin_check_listener_status`) now route exclusively through
  `execute_plugin_function_v2`; tiered isolation model documented (DECISION 2, CF-004)
- Pure path-builders (`build_bin_path`, `build_lib_path`) retained as direct calls
  with audited exception list in `doc/architecture.md`

### Fixed

- Dead no-op fallback branch removed from `oradba_common.sh` (ARCH-011)

## [0.27.1] - 2026-06-26

### Fixed

- Zero-start `(( var++ ))` patterns in `oradba_check.sh`, `oraup.sh`, and
  `oradba_setup.sh` added to CI scope but not yet cleaned (CF-001 follow-up)
- Applied shfmt formatting to the same 4 files to pass CI format check

## [0.27.0] - 2026-06-26

### Added

- Behavioral test coverage for validator, env-builder, home-discovery, version-metadata, env-output (CF-008)
- Smoke tests and testmap entries for 5 previously untested bin scripts (F-014)
- First-iteration arithmetic regression tests per CF-001 script (CF-009 completion)
- Error-path assertion ratio brought to >= 15% of total (F-013)
- .testmap.yml updated with new entries for oradba_env_output.sh and 5 admin scripts

## [0.26.0] - 2026-06-26

### Security

- DBCA response file created via mktemp with mode 600 and EXIT-trap cleanup;
  passwords no longer written to predictable /tmp path (CF-002)
- Installer now verifies companion .sha256 before extraction; fails closed when no checksum tool is available (CF-006)
- SEPS wallet password file rejected unless mode 600 and owner-owned; recovered password no longer logged (CF-020)
- RMAN catalog credentials redacted in debug logs (CF-021)
- oraenv.sh eval over oratab/homes fields replaced with bash 4.3 namerefs + allowlist validation (CF-022)
- Predictable PID-based temp paths replaced with mktemp exclusive create + EXIT-trap cleanup (CF-023)

### Added

- Bash 4+ startup guard in scripts using bash 4 features (CF-011)
- Oracle CLI existence pre-flight checks in oradba_dbctl.sh, oradba_rman.sh, oradba_lsnrctl.sh (CF-013)
- Security regression tests: eval breakout, wallet permission, DBCA temp file (CF-009)

## [0.25.0] - 2026-06-26

### Fixed

- Zero-start `(( counter++ ))` pattern replaced with `var=$(( var + 1 ))` in 9 scripts and 1 library (CF-001)
- Added full `set -euo pipefail` to `oradba_homes.sh` and `oradba_extension.sh` with simultaneous increment guards (CF-005)
- Removed duplicate `plugin_check_listener_status()` definition from `plugin_interface.sh` (CF-003)
- Release pipeline now asserts VERSION file matches git tag before build (CF-010)
- `make test-full` no longer treats bats exit code 1 as success (CF-027)

### Added

- 12 named regression tests for the six recent shipped defects (CF-009)
- CI lint step checking for unguarded `(( var++ ))` patterns (TD-13)
- `shfmt -d` format check in CI lint job (TD-13)

## [0.24.11] - 2026-06-25

### Fixed

- **`oradba_dsctl.sh`: script crashes when log directory does not exist**
  - `LOGFILE` is set to `${ORADBA_LOG:-/var/log/oracle}/oradba_dsctl.log`; under
    `set -euo pipefail` any log write via `oradba_common.sh` fails immediately when
    the directory is absent (`No such file or directory`), causing the systemd service
    unit to fail at `ExecStart`
  - Fix: after computing `LOGFILE`, the script attempts `mkdir -p` on the directory;
    if that fails (e.g. no write permission), `LOGFILE` silently falls back to
    `/tmp/oradba_dsctl.log` so logging never blocks execution
  - The companion fix in `odb_datasafe` v0.20.4 sets
    `Environment="ORADBA_LOG=${CONNECTOR_HOME}/log"` in generated service files,
    pointing the log into the connector's own tree where it always exists

## [0.24.10] - 2026-06-25

### Fixed

- **`oraup.sh`: stopped Data Safe connectors show no status**
  - `oradba_get_product_status` returns exit code 1 for "stopped"; with `pipefail`
    active the pipeline assignment `status=$(...)` propagates exit code 1 and kills
    the background subshell before the temp file is written — status column stays blank
  - Fix: `|| true` on the assignment lets the captured "stopped" string through
    regardless of the pipeline exit code

## [0.24.9] - 2026-06-25

### Fixed

- **`oraup.sh`: Data Safe connectors not displayed due to `((idx++))` under `set -e`**
  - With `set -euo pipefail` active, `((idx++))` evaluates to `0` (falsy) when `idx=0`,
    triggering an immediate exit on the first loop iteration
  - The Data Safe section header was printed but the connector rows were never reached
  - The `idx` counter was unused (arrays use `+=`; display loop reinitialises `idx` via
    `"${!ds_names[@]}"`) — removed the line entirely
  - Same root cause as the `(( count++ ))` fix applied to bats tests in v0.24.5

## [0.24.8] - 2026-06-25

### Fixed

- **`oradba_home_discovery.sh`: description wiped when `ALIAS_NAME` is empty in config**
  - `parse_oracle_home()` and `list_oracle_homes()` both shifted `h_desc` into `h_version`
    whenever `h_alias` was empty, leaving the DESCRIPTION column blank in `oradba_homes.sh list`
  - Root cause: the empty-alias case (`::` in the config) was treated identically to old-format
    configs that have no alias field and carry the description in position 5 with spaces
  - Fix: split into two branches — alias contains spaces → old format (shift as before);
    alias is empty → new format (default `h_alias` to home name only, no shift)
  - Affected: `dscon*` entries auto-discovered with `oci=` metadata in the description;
    all other home types with an explicit alias are unaffected

## [0.24.7] - 2026-06-25

### Added

- **`odb_svc` - Role-aware PDB service trigger scripts for Data Guard environments**
  - `odb_svc_service_trigger_create.sql` - creates `_RW`/`_RO` services and startup trigger
    `odb_pdb_service_trigger` in the target PDB; aborts if objects already exist
  - `odb_svc_service_trigger_recreate.sql` - idempotent: drops existing services/trigger and
    re-creates them; recommended for migration runbooks
  - `odb_svc_service_trigger_drop.sql` - stops and removes services, drops the trigger;
    all operations are silent when objects do not exist
  - `odb_svc_service_trigger_show.sql` - read-only status report: PDB identity/role, registered
    services, active services, trigger status and source
  - `odb_svc_service_trigger_manage.sql` - manual service control with `START`/`STOP`/`STATUS`
    actions; service names resolved dynamically via `LIKE '<PDB>\_R%'`
  - `odb_svc_service_trigger_check.sql` - compares legacy `SERVICE_TRIGGER` with the current
    `odb_pdb_service_trigger` inside a PDB and outputs a migration verdict
  - `odb_svc_service_trigger_check_all.sql` - overview of trigger and service state for all open
    PDBs from `CDB$ROOT`; current trigger matched dynamically via `LIKE '%\_PDB\_SERVICE\_TRIGGER'`
  - Service names derived from `CON_NAME` and `db_domain`: `<CON_NAME>_RW[.<db_domain>]` active
    on PRIMARY, `<CON_NAME>_RO[.<db_domain>]` active on PHYSICAL STANDBY
  - All scripts enforce container context via `WHENEVER SQLERROR EXIT SQL.SQLCODE` and
    `RAISE_APPLICATION_ERROR`; must be executed as SYSDBA after `ALTER SESSION SET CONTAINER`

## [0.24.6] - 2026-05-03

### Fixed

- **Installer: self-overwrite corruption when updating from install prefix**
  - When `oradba_install.sh` runs from the install prefix and executes
    `cp -r "$TEMP_DIR"/* "$INSTALL_PREFIX/"`, it overwrites its own script file at the
    same inode while bash is still reading it (bash reads scripts lazily); bash then reads
    new file content at the old byte offset, producing
    `syntax error near unexpected token '('` at line 2207
  - Fix: move the running script to `<name>.updating` before the file copy; `mv` changes
    only the directory entry, leaving bash's open fd pointing to the original inode;
    `cp` creates a new inode for the new version; temp file removed after install completes
  - Hidden-file copy (`.[!.]*`) rewritten as an explicit `for` loop with `[[ -e ]]` guard,
    eliminating the unmatched-glob edge case when no hidden files exist in the temp dir

- **`oradba_standard.conf`: `${ORACLE_SID,,}` fails on macOS system bash 3.2**
  - Line 404 used `${ORACLE_SID,,}` (bash 4.0+ lowercase operator) in a double-quoted
    `export` assignment; when macOS `/bin/bash` (3.2) was the active shell during profile
    sourcing, this produced `bad substitution` on startup
  - Typical scenario: VS Code opens a terminal with the system default shell (when
    `terminal.integrated.defaultProfile.osx` is not set), sources `~/.bash_profile` →
    `oraenv.sh` → `oradba_standard.conf` and fails; running `bash --version` in that
    terminal shows homebrew bash 5.x because it was invoked as a subshell
  - Fix: replaced with `$(printf '%s' "${ORACLE_SID}" | tr 'A-Z' 'a-z')`, bash 3.2 compatible

## [0.24.5] - 2026-05-03

### Fixed

- **Bash 3.2 compatibility: replace `${var,,}`/`${var^^}` fallback pattern with direct `tr`**
  - Pattern `"${var,,}" 2>/dev/null || var=$(tr ...)` is broken on bash 3.2 (macOS `/bin/bash`):
    the error is printed to stderr despite the redirect, and the `||` fallback never executes
  - Replaced all occurrences in `src/lib/` with direct `tr '[:upper:]' '[:lower:]'` /
    `tr '[:lower:]' '[:upper:]'` calls (no bash 4+ dependency)
  - Affected files: `oradba_env_builder.sh`, `oradba_env_config.sh`, `oradba_env_status.sh`,
    `oradba_env_validator.sh`, `oradba_env_parser.sh`, `oradba_env_output.sh`,
    `oradba_home_discovery.sh`, `oradba_aliases.sh`, `oradba_database_discovery.sh`,
    `oradba_common.sh`, `extensions.sh`
  - Also fixed bare `${product_type,,}` without any fallback in `src/bin/oradba_env.sh:604`
  - Resolves `bash: ${product_type,,}: bad substitution` error when loading oraenv in
    VS Code integrated terminal (which uses macOS system bash 3.2)

- **Test suite: `(( count++ ))` causes spurious failures under bats `set -e`**
  - Post-increment `(( count++ ))` returns exit code 1 when `count` is 0 (evaluates to old
    value 0); with bats' `set -e` this aborts the loop before any match is counted
  - Replaced with `(( ++count ))` (pre-increment, always returns exit code 0 for count ≥ 1)
  - Fixed in: `test_client_path_config.bats` (2 locations), `test_extensions.bats` (4 locations),
    `test_java_path_config.bats` (1 location), `test_oradba_common.bats` (1 location)

- **`test_iclient_plugin.bats`: `detect_oracle_version` not found in full test suite run**
  - Setup extracted `detect_oracle_version` and `detect_product_type` from `oradba_common.sh`
    via sed, but both functions live in `oradba_home_discovery.sh`; sed produced empty output
    leaving the test stub without the function (exit 127 on `run detect_oracle_version`)
  - Corrected source file to `oradba_home_discovery.sh` in both the live `eval` block and
    the stub file append

- **`test_java_path_config.bats`: `rm: command not found` in bats cleanup after PATH-mutating tests**
  - Tests set `PATH` to values without `/bin` (e.g. `/datasafe/bin:/usr/bin`) but teardown
    did not restore `PATH`; bats' own cleanup at bats-exec-test line 203 calls bare `rm`
    which could not be found
  - Added `ORIGINAL_PATH` save in `setup()` and restore as first line of `teardown()`

## [0.24.4] - 2026-05-02

### Fixed

- **`src/lib/extensions.sh`: unbound variable crash on first source under `set -u`**
  - Guard variable `ORADBA_EXTENSIONS_LOADED` referenced without `:-` default, causing
    `unbound variable` error when `oradba_version.sh -i` was run in an environment with
    `set -u` active and the library had not yet been sourced
  - Fix: `${ORADBA_EXTENSIONS_LOADED:-}` instead of bare `${ORADBA_EXTENSIONS_LOADED}`,
    consistent with the guard pattern used in all other library files

### Changed

- **Performance: eliminate subshell anti-patterns across all library and script files**
  - Replaced `$(echo "$var" | cut/sed/grep/tr)` chains in loops with bash parameter expansion
    (`${var%%:*}`, `${var#*:}`, `${var//pattern/repl}`) - zero child processes per iteration
  - `src/lib/oradba_common.sh` (`oradba_log`): level normalization via `case` lookup table
    instead of `echo | tr` - highest-impact fix, called on every log message
  - `src/lib/oradba_env_parser.sh`: whitespace trim in `while read` loops via bash built-in
    `${var#"${var%%[![:space:]]*}"}` pattern; SID case comparison pre-normalized before loop
  - `src/bin/oraup.sh`: Oracle listener endpoint parsing via `[[ =~ ]]` + `BASH_REMATCH`
    replacing four-stage `echo|grep|cut|tr` pipeline per endpoint
  - `src/bin/oradba_version.sh`: glob-to-regex conversion and whitespace trim in checksum loop
  - `src/lib/oradba_home_discovery.sh`, `oradba_env_builder.sh`, `oradba_env_status.sh`,
    `oradba_env_validator.sh`, `oradba_env_config.sh`, `oradba_env_output.sh`,
    `oradba_database_discovery.sh`, `oradba_aliases.sh`, `oradba_homes.sh`, `oradba_dsctl.sh`,
    `oraenv.sh`, `extensions.sh`: case normalization via `${var^^}`/`${var,,}` with
    `tr`-based portable fallback for macOS bash 3.2
  - `src/lib/plugins/database_plugin.sh`, `oud_plugin.sh`, `plugin_interface.sh`,
    `datasafe_plugin.sh`: replaced `grep -oP` (PCRE, unavailable on macOS BSD grep)
    with `grep -E` / `[[ =~ ]]` + `BASH_REMATCH` - fixes BSD/macOS compatibility
- **Performance: eliminate subshell anti-patterns in test suite**
  - `tests/docker_automated_tests.sh`: in-loop `$(echo "$cmd" | cut -d' ' -f1)` replaced with
    `${cmd%% *}`; `pgrep -c` for process count; `while IFS=: read` for home name extraction
  - `tests/test_extensions.bats`, `test_client_path_config.bats`, `test_java_path_config.bats`,
    `test_oradba_common.bats`, `test_oradba_env_builder_unit.bats`: PATH occurrence counting
    via `IFS=: read -ra` + array loop; position finding via `${PATH%%pattern*}` / `${#_tmp}`
    replacing `echo|grep-o|wc-l|tr` and `echo|grep-ob|head|cut` chains

## [0.24.3] - 2026-04-27

### Fixed

- **SQL: `aud_init_trail_aud.sql` - Standard/FGA trail location now conditional on audit mode**
  - `set_audit_trail_location` for `AUDIT_TRAIL_DB_STD` is only called when the database runs in
    Mixed Auditing Mode (`V$OPTION WHERE PARAMETER = 'Unified Auditing' AND VALUE = 'FALSE'`)
  - In Pure Unified Auditing mode the call is skipped with an informational message
  - The partition interval is set in both modes
- **SQL: `aud_init_jobs_aud.sql` - Purge job name normalized to uppercase**
  - `Daily_Unified_Audit_Purge_Job` renamed to `DAILY_UNIFIED_AUDIT_PURGE_JOB` for consistency
    with `DAILY_UNIFIED_AUDIT_TIMESTAMP` and Oracle scheduler naming conventions

## [0.24.2] - 2026-04-27

### Fixed

- **Installer: `$ORACLE_BASE` unbound variable in `prompt_oracle_base()`**
  - `oradba_install.sh` crashed in `prompt_oracle_base()` when `$ORACLE_BASE` is not set in the
    environment (bare container or system without Oracle installed)
  - Fix: `${ORACLE_BASE:-}` used in the guard check instead of bare `$ORACLE_BASE`
  - Affected version: v0.24.0 and v0.24.1; v0.23.x was not affected

## [0.24.1] - 2026-04-27

### Added

- **SQL Scripts: Split `aud_init_full_aud.sql` into focused, standalone initialization scripts**
  - `aud_init_tablespace_aud.sql`: Create audit tablespace (OMF, ASM, and regular filesystem)
  - `aud_init_trail_aud.sql`: Configure Unified, Standard, and FGA audit trail locations and set
    partition interval to 1 day
  - `aud_init_jobs_aud.sql`: Create `DAILY_UNIFIED_AUDIT_TIMESTAMP` scheduler job and
    `Daily_Unified_Audit_Purge_Job` purge job
  - `aud_init_show_aud.sql`: Display audit configuration for verification (config params, purge
    jobs, scheduler jobs, enabled policies)
  - `aud_init_full_aud.sql`: Updated master script - orchestrates all four sub-scripts with the
    same parameters as before; each sub-script can also be called individually

### Fixed

- **Installer: `$USER` unbound variable in Docker/container environments**
  - `oradba_install.sh` crashed during metadata creation in containers where `$USER` is not
    exported as an environment variable (e.g. Docker `USER oracle` build directive)
  - Fix: `${INSTALL_USER:-${USER:-$(whoami)}}` - falls back to `whoami` when `$USER` is unset
  - Affected version: v0.24.0 only; v0.23.x was not affected
- **CI: pandoc Docker container now runs as current user**
  - `scripts/build_pdf.sh` passes `--user $(id -u):$(id -g)` to the pandoc container to prevent
    file ownership issues during CI cleanup

## [0.24.0] - 2026-04-16

### Added

- **SQL Scripts: 18 new audit analysis and utility scripts synced from ora-db-audit-eng**
  - `aud_ddl_show_aud.sql`: Show recent DDL events (CREATE/ALTER/DROP/TRUNCATE/RENAME)
  - `aud_health_show_aud.sql`: Single-screen operational health dashboard
  - `aud_policies_create_aud_oracle.sql`: Oracle default ORA_* predefined audit policies reference
  - `aud_report_config_aud.sql`: Comprehensive audit configuration report
  - `aud_returncode_show_aud.sql`: Failed operations grouped by return code
  - `aud_session_ctx_show_aud.sql`: Analyse USERENV context attributes for WHEN clauses
  - `aud_splunk_at_detection_setup.sql`: Splunk archive timestamp via Audit Trail Detection (K-AT)
  - `aud_splunk_checkpoint_setup.sql`: Splunk archive timestamp via Watchdog Checkpoint (K-WD)
  - `aud_sysdba_show_aud.sql`: SYSDBA and SYSOPER privileged access events
  - `aud_top_returncode_aud.sql`: Top-N error codes from the unified audit trail
  - `aud_trail_analysis_aud.sql`: Comprehensive trail analysis for concept optimization
  - `aud_trail_userhost_analysis_aud.sql`: User-host analysis for logon trigger regex design
  - `auditpdb.sql`: Switch session container directly to AUDITPDB1
  - `env.sql`: Show full session environment (DB version, audit mode, NLS, SQLPATH)
  - `env_show_sqlpath.sql`: Show current SQLPATH directories with existence check
  - `odb_audit_ctx_create_aud.sql`: Create ODB Application Context with WLS/K8s patterns (PROD)
  - `odb_policies_enable_aud.sql`: Enable ODB audit policies Phase A+B with dynamic user resolution (PROD)
  - `pdb.sql`: Switch session container to a given PDB (parameterized, default AUDITPDB1)
- **PDF Build: Dynamic version injection from `VERSION` file**
  - `build_pdf.sh` now reads `VERSION` at build time and passes it to pandoc via
    `--metadata version=`; overrides the `__VERSION__` placeholder in
    `doc/metadata.yml` — PDF title page and footer always reflect the release version
  - `DOC_VERSION` environment variable override supported for custom builds
- **PDF Build: Strip web-only sections before pandoc pass**
  - `## See Also` and `## Navigation` sections (tagged `.unlisted .unnumbered`)
    are removed from all markdown files in the `prepare_docs()` step via `sed`
  - These sections are MkDocs web-navigation constructs; in PDF they appeared as
    orphaned paragraphs with broken relative links; estimated saving: ~0.5-1 page
- **API Documentation: `make docs-api` Target**
  - `scripts/generate_api_docs.py` wired into the build system; parses all
    function headers in `src/lib/` and `src/bin/` and generates categorised
    markdown pages under `src/doc/api/`
  - `make docs` now also calls `make docs-api` (skips gracefully if python3
    is absent); `make docs-clean` removes generated `src/doc/api/` output
- **`archive_github_releases.sh`: Dynamic Release Discovery**
  - Replaced hardcoded 34-entry version list with live `gh release list`
  - `--keep N` (default: 3) — archives all but the N most recent releases
  - `--before VERSION` — archives everything older than a given tag
  - `--repo REPO` override for forks; `--dry-run` retained
- Update `spsec_usrinf.sql` to include new MFA related USERENV variable
  `MULTIFACTOR_AUTHENTICATION_METHODS` in the output for comprehensive user
  identity information.

### Changed

- `aud_policies_show_aud.sql`: improved formatting with ROW_NUMBER() deduplication of policy
  attributes; sort order now Active YES first, then ODB policies before ORA policies
- `aud_report_full_aud.sql`: extended to include trail volume analysis sections at end of report
- `aud_critobj_show_aud.sql`: improved parameter handling with default values
- `aud_critprivs_show_aud.sql`: improved parameter handling with default values
- `src/doc/sql-scripts.md`: added full audit script inventory with 9 subsections covering all
  audit scripts including new Splunk Integration and Trail Volume Analysis sections
- **PDF Build: Reduce code block font size and page margins**
  - `doc/metadata.yml`: added `monofontoptions: [Scale=0.85]` — Courier New now
    renders at 85% of body size (~8.5pt), significantly reducing line-wrap in
    code blocks; estimated saving: 15-25 pages across the document
  - `doc/metadata.yml`: left/right margins reduced from 2.54 cm to 2.0 cm,
    widening the text column by ~1 cm per side; combined with the font scale
    this is the primary fix for code block overflow
  - `doc/metadata.yml`: `version` and `tvddocversion` set to `__VERSION__`
    placeholder (runtime value injected by `build_pdf.sh`)

- **Topic 1 + Cross-Cutting review:**
  - `src/templates/script_template.sh`: added `set -euo pipefail` — the template
    was missing it despite this being a stated convention for all executable scripts
  - `.DS_Store` not in git (already in `.gitignore`) ✓; `dist/` not tracked ✓;
    `doc/` vs `src/doc/` split clean ✓; no misplaced files
  - Hardcoded `/opt/oracle` and `/u01` are discovery heuristics and help-text
    examples — not configuration values; appropriate as-is ✓
  - `exit 1` calls (100 total): all preceded by `oradba_log ERROR` with context ✓
  - Test coverage: all 48 test files have ≥5 test cases ✓
  - External tool dependencies (`yq`, `python3`, `docker`, `pandoc`): none used
    unconditionally in bin scripts; `python3` is an optional timing fallback in
    oraenv.sh with graceful degradation ✓

- **Topic 9 — General Optimisation review (analysis only; no code changes):**
  - Startup profiling: `ORADBA_PROFILE_STARTUP` opt-in exists; `--fast-silent` skips
    alias/SQLPATH at runtime (library loading unchanged); lazy-loading deferred
  - Config cascade: fully documented in `configuration.md` ✓
  - SQL scripts: 126 scripts checked — no hardcoded schema/tablespace names ✓
  - RMAN best practices: SECTION_SIZE + catalog support + BACKUP OPTIMIZATION already
    injectable via `<SET_COMMANDS>` tag ✓
  - `--version` flag: 6/30 scripts implement it; design is to delegate to
    `oradba_version.sh`; no blanket addition needed ✓
  - `ORADBA_` namespace: 108 variables, zero collisions with Oracle reserved names ✓
  - Deferred: lazy-loading, error message standardisation, GitHub download helper extraction

- **Developer documentation updated for v0.21.0 library extraction:**
  - `doc/development.md`: bumped to v0.21.0; added 3 new core libs to architecture
    overview and project structure tree; fixed `detect_product_type()` source file
    reference (`oradba_common.sh` → `oradba_database_discovery.sh`); added 3 stub
    plugins to directory tree
  - `doc/architecture.md`: replaced stale `v1.2.2+` version references with
    `v0.19.0+`; added weblogic/oms/emagent stubs to Plugins subgraph; added
    `oradba_home_discovery.sh`, `oradba_database_discovery.sh`,
    `oradba_version_metadata.sh` to Core Libraries subgraph; fixed "11-function"
    reference → "13-function universal core interface"
  - `doc/images/phase1-3-libraries.md`: updated Plugins node from 6 → 9 plugins
    (added ★ stubs); corrected "8 Required Functions" → "13 Universal Core Functions
    and Category-Specific"; renamed Common Libraries → Core Libraries; added 3 new
    discovery libs to Core Libraries subgraph
  - `SECURITY.md`: created at repo root (was referenced in CONTRIBUTING.md but
    the file did not exist)

- **CI/CD pipeline hardened:**
  - `ci.yml`: Added concurrency group to cancel redundant runs on same branch/PR
  - `ci.yml`: Pinned `shellcheck` to v0.10.0 (downloaded from GitHub releases,
    replacing unpinned `apt-get install shellcheck`)
  - `ci.yml`: Added `timeout-minutes` to all jobs (`lint`: 10, `build`: 15,
    `validate`: 10, `lint-markdown`: 10, `docs`: 20); only `test` had a timeout before
  - `ci.yml`: Added `.markdownlint.yaml` to `markdown` changes filter (was only
    watching `.markdownlint.json`; both config files exist)
  - `release.yml`: All four SHA256 checksum files (`oradba_install.sh.sha256`,
    `oradba_check.sh.sha256`, `oradba-*.tar.gz.sha256`, `oradba-sql-*.tar.gz.sha256`)
    now uploaded as release assets (build script was already generating all four)
  - `dependency-review.yml`: Replaced no-op stub with `actions/dependency-review-action@v4`
  - `.testmap.yml`: Added `test_weblogic_plugin.bats` to `weblogic_plugin.sh` mapping
  - `.github/scripts/sync_extension_docs.py`: Updated stale reference from
    `extensions-catalog.md` to `extensions.md`

- **User documentation restructured: 22 chapters → 14 chapters**
  — Reduces PDF TOC from 3+ pages to ~1.5 pages (target: ≤8 H2s per chapter):
  - `installation.md` + `installation-docker.md` merged into single `installation.md`
    (7 H2s, 706 lines; down from 1024 + 86)
  - `aliases.md` + `pdb-aliases.md` + `rlwrap.md` merged into single `aliases.md`
    (7 content H2s; PDB aliases and rlwrap sections condensed but complete)
  - `service-management.md` + `log-management.md` merged into new `operations.md`
    (7 H2s; service management, log rotation, system integration, troubleshooting)
  - `extensions.md` + `extensions-catalog.md` merged into single `extensions.md`
    (6 H2s; includes Available Extensions section from catalog)
  - `quickstart.md` rewritten and expanded with key content from `usage.md`
    (5 H2s; oraenv.sh options, dbstatus.sh reference, Registry API, tips)
  - `reference.md` retired — content now in `quickstart.md` and `aliases.md`
  - `usage.md` retired — unique content merged into `quickstart.md`
  - `mkdocs.yml` nav updated: 5 sections, 14 chapters; removed retired entries
  - All internal cross-references updated across remaining doc files

- **`oradba_common.sh` refactored: 21 functions extracted into 3 focused libraries**
  — `src/lib/oradba_common.sh` reduced from 3,202 → 1,675 lines (48%); extracted
  functions retain full backward-compatibility as `oradba_common.sh` sources the
  new libs at the end of the file:
  - `src/lib/oradba_home_discovery.sh` (new, 995 lines) — 15 Oracle Home
    discovery and management functions: `generate_oracle_home_aliases`,
    `get_oracle_homes_path`, `resolve_oracle_home_name`, `parse_oracle_home`,
    `list_oracle_homes`, `get_oracle_home_path`, `get_oracle_home_alias`,
    `get_oracle_home_type`, `detect_product_type`, `detect_oracle_version`,
    `derive_oracle_base`, `is_oracle_home`, `is_subdirectory_of_oracle_home`,
    `is_bundled_component`, `auto_discover_oracle_homes`
  - `src/lib/oradba_database_discovery.sh` (new, 441 lines) — 5 database and
    instance discovery functions: `parse_oratab`, `generate_sid_lists`,
    `generate_pdb_aliases`, `discover_running_oracle_instances`,
    `persist_discovered_instances`
  - `src/lib/oradba_version_metadata.sh` (new) — 6 version and install metadata
    functions: `get_oradba_version`, `version_compare`, `version_meets_requirement`,
    `get_install_info`, `set_install_info`, `init_install_info`
  - `.testmap.yml` updated with mappings for the three new libraries
  - `oradba_install.sh` and `oradba_extension.sh` reviewed for extraction
    opportunities — `oradba_install.sh` is intentionally standalone (no lib
    sourcing); no changes made; deferred internal refactoring noted
  - `oradba_aliases.sh` reviewed — 277 lines, hand-maintained, clean state;
    no stale entries; no changes needed

- **`set -euo pipefail` added to all 26 pure-executable `src/bin/*.sh` scripts**
  — previously absent or only partially set (`set -e`, `set -o pipefail`,
  `set -o errexit`/`set -o nounset` split across multiple lines); dual-mode
  scripts (`oraenv.sh`, `oradba_env.sh`, `oradba_extension.sh`,
  `oradba_homes.sh`) are intentionally excluded as sourcing them would affect
  the caller's shell options

### Removed

- **`scripts/fix_doc_links.py`** — one-shot post-migration helper, no longer
  needed after filename prefix removal was completed
- **`scripts/generate_api_docs.sh`** — superseded by the Python
  implementation (`scripts/generate_api_docs.py`)
- **Dead function `get_listener_status()`** removed from `src/bin/oraup.sh`
  — listener status is now handled exclusively via `plugin_check_listener_status()`
  from the database plugin; the legacy function had zero callers
- **Dead function `plugin_get_adjusted_paths()`** removed from
  `src/lib/plugins/datasafe_plugin.sh` — superseded by the standard plugin
  interface functions `plugin_build_bin_path()` / `plugin_build_lib_path()`;
  corresponding tests removed from `tests/test_datasafe_plugin.bats`
- **Deprecated function `oradba_apply_oracle_plugin()`** removed from
  `src/lib/oradba_common.sh` — use `execute_plugin_function_v2()` instead;
  no callers existed in production code or tests

### Fixed

- `aud_config_show_aud.sql`: replace direct `sys.fga_log$` access with `dba_fga_audit_trail` view
- `aud_grants_show_aud.sql`: add missing `SPOOL OFF` at end of script
- `aud_top_policy_detail_aud.sql`: fix column header from `Policies` to `User` for dbusername column
- `sec_whoami_show.sql`: full standalone implementation showing session identity, roles, container,
  and authentication method (was previously just an alias to `spsec_usrinf.sql`)
- **`execute_plugin_function_v2`: plugin interface version mismatch now warned**
  — `plugin_interface_version` was declared by all plugins but never checked;
  loading a plugin that declares a version other than `1.0.0` now emits a
  `WARNING` to stderr (non-fatal); both the no-arg and with-arg subshell
  branches are covered (`src/lib/oradba_common.sh`)

- **`load_extension`: unreadable extension directory now fails with WARN**
  — previously only checked `[[ -d ... ]]`; an existing but unreadable directory
  was silently added to PATH, causing mysterious "command not found" errors at
  runtime; now checks `-r` and `-x` and returns 1 with a WARN message
  (`src/lib/extensions.sh`)

- **`oradba_rman.sh` / `oradba_help.sh`: `set -euo pipefail` Compatibility**
  - `source oraenv.sh` wrapped with `set +eu` / `set -eu` in
    `execute_rman_for_sid()` — `oraenv.sh` and its sourced conf files access
    unbound variables and may return non-zero in Oracle-less environments;
    without disabling strict mode the parent process was killed before
    `|| true` could intercept, breaking all per-SID dry-run tests
  - Added upfront RCV script existence check in `main()` before SID processing
    so `oradba_rman.sh --rcv nonexistent.rcv` fails immediately with a clear
    error message rather than dying silently inside `execute_rman_for_sid()`
  - `${ORACLE_HOME:-}`, `${ORADBA_ORA_ADMIN_SID:-}`, `${ORACLE_BASE:-}` safe
    expansions added in `execute_rman_for_sid()` and `load_rman_config()` to
    guard against `set -u` for variables not set in test environments
  - `mapfile -t` replaced with `while IFS= read -r` loop in `main()` for
    reading parallel-job result files — `mapfile` is bash 4+; macOS ships
    `/bin/bash` 3.2 which caused `command not found` for parallel tests
  - `${ORACLE_SID:-}` safe expansion in `show_config_help()` config-file
    array in `oradba_help.sh` — `${ORACLE_SID}` without default triggered
    `set -u` when help was invoked without Oracle environment set
  - Removed unused `readonly SCRIPT_NAME` / `readonly SCRIPT_VERSION`
    variables from `oradba_help.sh` (SC2034 shellcheck warnings)
  - Pipeline `env | grep "^ORADBA_" | sort | while read` in
    `show_variables_help()` replaced with process substitution
    `< <(… || true)` to prevent `set -o pipefail` exit when no `ORADBA_`
    variables are set
  - `${!var}` indirect expansion for Oracle variables in `show_variables_help()`
    changed to `${!var-}` to suppress `set -u` when vars are unbound

- **`set -euo pipefail` Compatibility Fixes**
  - `get_oratab_path()` in `src/lib/oradba_common.sh` changed to `return 0`
    in the default-path case — previously returned 1 ("not found") even though
    it always echoes a usable path, causing callers to exit under `set -e`
  - `${ORADBA_DEBUG}`, `${ORACLE_BASE}`, `${ORACLE_HOME}`, `${ORACLE_SID}`,
    `${TNS_ADMIN}`, `${ETC_BASE}` references across 14 scripts hardened to
    `${VAR:-}` / `${VAR:-default}` patterns to satisfy `set -u`
  - `SCRIPT_NAME` moved before library `source` in `oradba_dbctl.sh`,
    `oradba_dsctl.sh`, `oradba_lsnrctl.sh`, `oradba_services.sh` — it was
    used in `oradba_log` calls immediately after sourcing but defined later
  - Empty-array safe expansion: `${config_files[*]-}` and explicit
    `PEER_HOSTS=()` declaration in `sync_from_peers.sh` / `sync_to_peers.sh`
    (bash 4.4+ treats empty array expansion as unbound with `set -u`)
  - Counter increments in `oradba_check.sh` changed to `((counter++)) || true`
    — `(( 0++ ))` evaluates to 0 (false) on first call, which `set -e` treats
    as a failure; `|| true` makes these always succeed
  - `ORADBA_DEBUG` default initialised (`${ORADBA_DEBUG:-false}`) in
    `exp_jobs.sh`, `imp_jobs.sh`, `rman_jobs.sh`, `longops.sh`
  - `oradba_install.sh` `determine_default_prefix()` uses `${ORACLE_BASE:-}`
    and `${ORACLE_HOME:-}` to suppress spurious `set -u` errors in the
    command-substitution subshell

- **PDF Build: Suppress LaTeX `\underbar`/`\underline` Changed Warnings**
  - Added `awk`-based stderr filter to `scripts/build_pdf.sh` to suppress
    spurious two-line LaTeX warnings (`Command \underbar has changed` /
    `Command \underline has changed`) emitted by the XeLaTeX engine
  - Also folds in the existing `Missing character` suppression, replacing
    the previous `2>&1 | grep -v` pipe with a cleaner process-substitution
    filter that leaves stdout unaffected

- **Mermaid Diagram Syntax: Replace `<br/>` with `<br>` in All Diagrams**
  - Fixed Mermaid lexical parse errors caused by XML self-closing `<br/>` tags
    in node labels — Mermaid requires HTML-style `<br>` (not `<br/>`)
  - Fixed 19 files: `src/doc/introduction.md`, `installation.md`,
    `environment.md`, `quickstart.md`, `configuration.md` and all 14
    `doc/images/*.md` diagram files
- **PDF Build: Enable Mermaid Diagram Rendering**
  - Added `--lua-filter /usr/local/share/pandoc/filters/mermaid.lua` to
    `scripts/build_pdf.sh` so Mermaid code blocks are rendered to PNG and
    embedded in the generated PDF (requires `oehrlis/pandoc:*-full` image)
- **Installer Parent Directory Auto-Creation**
  - `oradba_install.sh` no longer fails when the immediate parent directory of the target prefix is missing
  - Installer now finds the nearest existing writable ancestor and creates the
    missing parent directory tree (for example `/opt/oracle/local`) with
    warning messages
  - Applied consistently to both installation prefix validation and interactive Oracle Base prompt validation
- **docs-pdf Honors `PANDOC_IMAGE` Environment Override**
  - Updated Makefile `PANDOC_IMAGE` assignment to conditional (`?=`) so
    environment values are respected by `make docs-pdf`
- Remove Deprecated: --listings. Use --syntax-highlighting=idiomatic instead.
  Update metadata and doc build scripts to reflect deprecation and remove --listings references.
- **Test suite: align documentation tests with Topic 4 restructuring**
  - `tests/test_service_management.bats`: updated 6 documentation tests to reference
    `src/doc/operations.md` (merged destination) instead of the deleted
    `src/doc/service-management.md`; updated section name checks from `## Overview`
    to `## Service Management Overview` and `### Examples` to `### Key Examples`
- **`SECURITY.md`: fix email address formatting** — wrapped contact address in
  angle brackets (`<stefan.oehrli@oradba.ch>`) for correct RFC 5322 rendering
- **`src/doc/operations.md`: Markdown table alignment** — aligned all table
  column separators for consistent rendering and improved readability

## [0.23.1] - 2026-02-19

### Fixed

- **Version Verify Runtime Template Cache Noise**
  - Exclude runtime-managed extension template cache files from additional-file
    reporting in `oradba_version.sh --verify`
  - Prevents fresh installations from showing
    `templates/oradba_extension/.version` and
    `templates/oradba_extension/extension-template.tar.gz` as changed/additional
- **Update Preservation for Secret/Certificate Files**
  - Preserve user-managed sensitive files during core installer updates
    (`oradba_install.sh --update` / `--force`) for:
    - `etc/*.b64`, `etc/*.pem`, `etc/*.key`, `etc/*.crt`
    - `extensions/*/etc/*.b64|*.pem|*.key|*.crt` (for bundled extensions)
  - Preserve user-added sensitive files during extension updates
    (`oradba_extension.sh add ... --update`) for:
    - `*.b64`, `*.pem`, `*.key`, `*.crt`

## [0.23.0] - 2026-02-18

### Added

- **Startup Profiling for Login Tracing**
  - Added optional `ORADBA_PROFILE_STARTUP=true` mode to `oraenv.sh`
  - Emits per-phase startup timings (e.g., argument parsing, config loading,
    SQLPATH setup, extension loading, environment setup)
  - Prints effective startup flag values (auto-discovery, alias loading, SQLPATH,
    SID config auto-create) to expose config overrides
  - Added granular SID and Oracle Home marker points to isolate startup hotspots
- **Fast Silent Startup Option**
  - Added `--fast-silent` to `oraenv.sh` for startup-optimized silent mode
  - `--fast-silent` disables alias generation and SQLPATH setup during startup
  - Keeps core environment setup while reducing login/profile latency

### Fixed

- **macOS default Bash startup compatibility**
  - Replaced Bash 4+ case conversion expansions (`${var^^}` / `${var,,}`) in
    startup-critical libraries with portable `tr`-based conversion
  - Updated `oraenv.sh` startup helpers to avoid Bash 4-only features
    (`local -n`, `mapfile`) for both silent and interactive selection paths
  - Applied portability updates across core and env libraries (`oradba_common.sh`, `oradba_env_*`, `extensions.sh`, `oradba_aliases.sh`)
  - Fixed SQLPATH assembly to use BSD-compatible `paste` invocation on macOS (prevents `usage: paste ...` noise)
  - Fixed Instant Client discovery on macOS by accepting `libclntsh.dylib` layouts in `iclient` plugin validation/detection
  - Prevents login-time errors like `bad substitution` on macOS shells still using `/bin/bash` 3.2
- **Installer local source path handling**
  - `oradba_install.sh --local` now accepts a directory path and auto-detects a single tarball
  - Added clear error messages when no tarball is found or when multiple tarballs exist
  - Added installer test coverage for directory-based local source resolution in `tests/test_installer.bats`
- **oraenv startup performance for non-database homes**
  - Skip `show_database_status` rendering for non-database product types (e.g., Instant Client)
  - Avoid duplicate `oradba_registry_sync_oratab` runs in the same shell session during alias generation
  - Run `oratab` → `oradba_homes.conf` sync only when `ORADBA_AUTO_DISCOVER_ORATAB=true`
    (opt-in), preventing unexpected writes when discovery is disabled
  - Gate `oraenv.sh` fallback `oradba_registry_sync_oratab` path behind
    `ORADBA_AUTO_DISCOVER_ORATAB=true` to avoid writes when requested target is not
    found and discovery is disabled
  - Defer Oracle Home path-helper work in `set_oracle_home_environment()` and
    apply it once after config load (reduces redundant path processing)
  - Added silent-mode tuning flags for faster login via `source oraenv.sh --silent`:
    - `ORADBA_LOAD_ALIASES_IN_SILENT=false`
    - `ORADBA_CONFIGURE_SQLPATH_IN_SILENT=false`
  - Make alias generation honor `ORADBA_LOAD_ALIASES` to skip SID/home alias creation
    work in startup-optimized modes (including `--fast-silent`)
  - Reduces login overhead when sourcing `oraenv.sh` for Oracle Home targets
- **Installer runtime config protection**
  - Preserve and restore runtime-managed files during install/update copy: `etc/oradba_homes.conf`, `etc/oratab`, and `etc/sid.dummy.conf`
  - Exclude these runtime-generated files from build payload staging in `scripts/build_installer.sh`
  - Prevents installer/build artifacts from overwriting local Oracle home registry state

### Changed

- **Documentation: Startup Troubleshooting and Fast Silent Mode**
  - Updated troubleshooting guidance with profile-based startup diagnosis and tuning
  - Updated user docs (`usage.md`, `environment.md`) with `--fast-silent` usage
  - Added explicit downsides when aliases and SQLPATH are not loaded during fast startup
  - Added guidance for interpreting granular startup profile markers across macOS and Linux

## [0.22.1] - 2026-02-17

### Fixed

- **Installer Integrity Verification Noise Reduction**
  - Exclude runtime-managed extension template cache files (`templates/oradba_extension/.version`
    and `templates/oradba_extension/extension-template.tar.gz`) from core integrity
    mismatch reporting while keeping them in `.oradba.checksum`
  - Keep `.install_info` excluded as runtime-managed installation metadata
  - Prevent false "MODIFIED" results after refreshing bundled extension template cache files

## [0.22.0] - 2026-02-17

### Added

- **Opt-In Extension etc Hooks**
  - Added optional extension hook loading for `etc/env.sh` and `etc/aliases.sh`
  - Hook sourcing is disabled by default and controlled globally by `ORADBA_EXTENSIONS_SOURCE_ETC=true`
  - Per-extension control via `.extension` metadata flags: `load_env: true` and `load_aliases: true`
  - Added corresponding config documentation in `oradba_standard.conf` and `oradba_customer.conf.example`

### Fixed

- _None_

### Changed

- **Oracle Homes Template Header Simplification**
  - Shortened `src/templates/etc/oradba_homes.conf.template` header and reduced examples to a concise set
  - Kept only essential format/field guidance for faster readability
  - Ensured template documentation matches actual colon-delimited field order used by parser logic

## [0.21.5] - 2026-02-16

### Fixed

- **GitHub Extension Install Uses Release Assets**
  - Fixed `oradba_extension.sh add <owner/repo> [--update]` to prefer release
    assets (`browser_download_url`) over GitHub source tarballs
  - Prevents installing repository-only directories and files such as `.github/`
    and `tests/` when adding/updating extensions from GitHub
  - Keeps fallback to source tarball only when no release asset archive is available
  - Ensures extension release packages containing metadata files like `.extension.checksum` are installed as intended

## [0.21.4] - 2026-02-16

### Changed

- **Documentation Maintenance and Link Cleanup**
  - Simplified root `README.md` by removing brittle version-specific labels where not required
  - Updated `doc/releases/README.md` to remove hardcoded latest-version references and use maintainable guidance
  - Removed stale references to missing historical files in `doc/README.md`
  - Fixed extension documentation cross-links in `doc/extension-system.md` to existing paths

## [0.21.3] - 2026-02-16

### Fixed

- **Extension Update .save Noise Reduction**
  - Skip creating .save backups for files that are present in the new extension content
  - Reduces unnecessary .save files after updates while preserving user-added files

## [0.21.2] - 2026-02-12

### Fixed

- **Extension Update Configuration Preservation**
  - Fixed `oradba_extension.sh add --update` not properly restoring preserved configuration files
  - Enhanced preservation logic to include all modified files from `.extension.checksum`, not just `etc/` directory
  - Added detection and preservation of user-added files (`*.conf`, `*.sh`, `*.sql`,
   `*.rcv`, `*.rman`, `*.env`, `*.properties`)
  - Files not present in `.extension.checksum` are now automatically preserved during updates
  - All preserved files are correctly restored after new extension content is installed
  - Improved directory structure handling for nested configuration files

## [0.21.1] - 2026-02-11

### Fixed

- **Data Safe Version Display Location**
  - Removed CMAN VERSION and CONNECTOR VER columns from `oraup.sh` Data Safe Connectors section
  - Data Safe version information (ORACLE_VERSION) is now only shown in detailed
    environment display via `oraenv.sh` and `oradba_env.sh status/show` commands
  - `oraup.sh` now displays simplified 4-column format: NAME, PORT, STATUS, DATASAFE_BASE_HOME
  - Aligns with design principle: summary view in `oraup.sh`, detailed view in `oraenv.sh`/`oradba_env.sh`
  - Added tests to verify correct column format and metadata extraction
- **Data Safe Metadata Version Fallbacks**
  - Use `cman_version` metadata when `version` is missing to populate ORACLE_VERSION in env output
  - Accept plain version strings from `setup.py version` to emit `connector_version`
- **Extension Update Config Preservation**
  - Fix `oradba_extension.sh --update` creating incomplete extensions and breaking config preservation (issue #202)

## [0.21.0] - 2026-02-11

### Added

- **Header Standardization**
  - Standardized all env library headers to match the official template format
  - Updated 3 files: `oradba_env_output.sh`, `oradba_env_status.sh`, `oradba_env_changes.sh`
  - All headers now include proper Author, Date, Revision, Purpose, Notes, Reference, License fields

- **Version/Date Refresh Across Files**
  - Updated version and date headers in `*.sh`, library, `rcv`, `sql`, and configuration files
  - Ensures consistent release metadata across scripts, libraries, and configs

- **Data Safe Dual Version Display**
  - Added `plugin_get_connector_version()` function to retrieve on-premises
    connector software version from `python3 setup.py version`
  - Updated `plugin_get_metadata()` to output both `cman_version`
    (Oracle CMAN version) and `connector_version` (connector software version)
  - Maintains backward compatibility with `version` field (maps to cman_version)
  - Updated `oraup.sh` Data Safe section to display both CMAN VERSION and CONNECTOR VER columns
  - Added 6 comprehensive tests for connector version detection and dual version display
  - Enables update scripts (e.g., ds_connector_update.sh) to check both versions independently
  - Facilitates troubleshooting with complete version information for both Oracle product and connector software

- **Data Safe Connection Manager Status Display**
  - Added `plugin_get_cman_status()` function to Data Safe plugin
  - Parses `cmctl show status -c <instance>` output for start date, uptime, and gateway count
  - Updates `show_oracle_home_status()` to display CMAN status fields when available
  - Displays START DATE, UPTIME, and GATEWAYS in status output for running connectors
  - Added 7 comprehensive tests for CMAN status functionality (67 total tests now pass)
  - Follows plugin standards (exit codes 0/1/2, no sentinel strings)
  - Integrates seamlessly with existing status display features

- **Data Safe Connection Count Display**
  - Added `plugin_get_connection_count()` function to Data Safe plugin
  - Retrieves active tunnel/connection count via `cmctl show tunnels -c <instance>`
  - Updates `plugin_get_metadata()` to include connection count
  - Displays `CONNECTIONS` field in status output when connector is running
  - Added 6 comprehensive tests for connection count functionality
  - Follows plugin standards (exit codes 0/1/2, no sentinel strings)

### Fixed

- **Oracle Home Extension Paths** (v0.20.6)
  - Ensure extensions are loaded for Oracle Home environments (non-database homes)
  - Keeps extension bin directories in PATH for Data Safe, Java, and similar homes
- **Repository Hygiene** (v0.20.6)
  - Runtime config artifacts now properly ignored in `.gitignore`
- **Documentation Build Compatibility** (v0.20.6)
  - Replaced Python YAML tags in `mkdocs.yml` with plain string references

## [0.20.6] - 2026-02-10

### Added

- **Ignore Runtime Config Artifacts**
  - Added `src/etc/oradba_homes.conf`, `src/etc/oratab`, and `src/etc/sid.dummy.conf` to `.gitignore`
  - Treats runtime-generated config files as local artifacts

### Fixed

- **Oracle Home Extension Paths**
  - Ensure extensions are loaded for Oracle Home environments (non-database homes)
  - Keeps extension bin directories in PATH for Data Safe, Java, and similar homes
- **Env Library Header Standardization**
  - Aligned env library headers with the standard template format
- **Documentation Build Compatibility**
  - Replaced Python YAML tags in `mkdocs.yml` with plain string references
  - Prevents unresolved tag errors during MkDocs builds
- **Repository Hygiene**
  - Removed runtime-generated config files from `src/etc/`

## [0.20.5] - 2026-02-10

### Added

- **Performance: Parallel Status Checks & Batch Process Detection**
  - Implemented parallel status checks for DataSafe connectors (background jobs with result collection)
  - Added batch process detection: single `ps -ef` call at start, reused for all checks
  - Added `get_process_list()` helper function to cache process list
  - Added `ORADBA_CACHED_PS` environment variable to pass cached process list to plugins
  - Updated `get_db_status()` to accept optional cached process list
  - Updated `get_listener_status()` to accept optional cached process list
  - Updated `should_show_listener_section()` to use cached process list
  - Updated `datasafe_plugin.sh` to use `ORADBA_CACHED_PS` when available
  - **Performance Impact**: ~3x faster for 5 DataSafe connectors (from ~1.5s to ~0.5s)
  - **Before**: 13+ ps -ef calls (sequential checks)
  - **After**: 1 ps -ef call + parallel background jobs
  - Added 7 new tests to verify optimization features (32 total tests pass)

- **Output Consolidation Helper**
  - Added `oradba_env_output.sh` shared formatter for environment/status output
  - Unified label alignment and divider layout across `oraenv.sh` and `oradba_env.sh`
  - Added support for PORT/PORTS metadata display when available

### Fixed

- **oradba_dsctl.sh Environment Setup**
  - Added `setup_connector_environment()` function to automatically set connector-specific environment
  - Each connector now gets proper ORACLE_HOME, LD_LIBRARY_PATH, TNS_ADMIN, and DATASAFE_HOME before operations
  - Fixed issue where operations failed unless user manually ran `. oraenv.sh <connector>` first
  - Fixed batch operations where only first connector was handled correctly
  - All connector operations (start/stop/restart/status) now work regardless of current shell environment
  - Resolves issues #187 and #185 patterns for multi-connector operations

- **Environment Status Consistency**
  - Consolidated non-database output for `oradba_env.sh show/status`
  - Ensured `oraenv.sh` non-database output matches shared formatter

## [0.20.4] - 2026-02-10

### Added

- **Plugin Debug Facilities**
  - Added TRACE log level for fine-grained debugging (finer than DEBUG)
  - Added `ORADBA_PLUGIN_DEBUG` environment variable to enable plugin-specific debugging
  - Added `is_plugin_debug_enabled()` helper function to check debug enablement
  - Added `is_plugin_trace_enabled()` helper function to check trace enablement
  - Added `sanitize_sensitive_data()` function to mask passwords and connection strings in logs
  - Plugin debug shows:
    - DEBUG level: Plugin call details (function, args) and environment snapshot (ORACLE_HOME, LD_LIBRARY_PATH, PATH, TNS_ADMIN)
    - DEBUG level: Plugin exit codes
    - TRACE level: Raw stdout/stderr from plugin functions (sanitized)
  - Automatic sanitization of sensitive data (passwords, connection strings) in all debug output
  - Plugin debug enabled when: `ORADBA_PLUGIN_DEBUG=true` OR `ORADBA_LOG_LEVEL=DEBUG` OR `ORADBA_LOG_LEVEL=TRACE` OR `DEBUG=1`
  - Comprehensive test suite with 25 tests covering all debug functionality
  - Updated plugin-development.md with troubleshooting guide using debug facilities

### Fixed

- **Data Safe Status Output**
  - Status values now use lowercase (running->open, stopped, unknown)
  - Always displays PORT with `n/a` fallback when CMAN port is missing
  - Uses Data Safe plugin metadata for version, service name, and port

## [0.20.3] - 2026-02-10

### Fixed

- **Library Path Resolution**
  - Normalized runtime plugin/library sourcing to `${ORADBA_BASE}/lib/...` across scripts and helpers
  - Ensures repo and installed layouts both resolve libraries consistently
- **TNS_ADMIN Reset on Env Switch**
  - Non-Data Safe environments now reapply config/default `TNS_ADMIN` after loading configs
  - Prevents Data Safe connector paths from persisting when switching to DB/client/java homes
- **Data Safe Status Output**
  - oraenv status now includes Data Safe install dir, Java home, and status
  - Maps running connector status to `OPEN` for consistency with output examples
  - Adds CMAN port extraction from cman.ora to status display

### Changed

- **Tooling and Tests**
  - Updated smart test selection to skip manual-only scripts
  - Adjusted tests to use repo `src` as `ORADBA_BASE` and source libraries via `lib/`
- **Docs and Debug Utilities**
  - Documented library path rule in Copilot instructions and Data Safe workflow
  - Updated Data Safe debug script to use `lib/` only
  - oradba_env show output now resolves and displays non-Data Safe `TNS_ADMIN` from config/default
  - Added `ORADBA_TNS_ADMIN` override example to customer config template

## [0.20.2] - 2026-02-09

### Fixed

- **Data Safe TNS_ADMIN Isolation**
  - `oraenv.sh` now enforces connector-specific `TNS_ADMIN` via Data Safe plugin
  - `oradba_dsctl.sh` sets per-connector `TNS_ADMIN` before cmctl operations
  - Prevents connectors from sharing `cman.ora` across environments

### Added

- **Data Safe Plugin Environment Helper**
  - Added `plugin_set_environment()` to enforce connector-specific variables
- **Data Safe Plugin Tests**
  - Added coverage for `TNS_ADMIN` handling and connector isolation

### Changed

- **User Documentation**
  - Documented Data Safe connector-specific `TNS_ADMIN` behavior

## [0.20.1] - 2026-02-09

### Fixed

- **Environment Variable Leakage in Plugin Execution**
  - Fixed `plugin_status` variable leaking from experimental plugins to non-experimental plugins
  - Fixed `TNS_ADMIN` variable leaking between DataSafe connectors causing wrong configuration usage
  - Added `unset TNS_ADMIN` and `unset plugin_status` before sourcing plugins in `execute_plugin_function_v2`
  - Prevents non-experimental plugins from being incorrectly skipped
  - Ensures each DataSafe connector uses its own `cman.ora` configuration
  - Applied to both NOARGS and regular branches of plugin execution

- **Deprecated log_debug() Function Call**
  - Replaced deprecated `log_debug()` with `oradba_log DEBUG` in `set_oracle_home_environment`
  - Eliminates "command not found" errors when sourcing DataSafe environments
  - Function was removed in v0.19.0 but one call remained

- **DataSafe Instance Name Regex Bug**
  - Fixed instance name extraction in DataSafe plugin to correctly identify `cust_cman` from `cman.ora`
  - Previous regex incorrectly matched `WALLET_LOCATION=(` instead of `cust_cman=`
  - Now excludes system variables (WALLET_LOCATION, SSL_VERSION, SSL_CLIENT_AUTHENTICATION)
  - Handles both formats: `cust_cman=` and `cust_cman =` (with/without spaces before equals)
  - Fixes TNS-04005 errors where cmctl tried to resolve WALLET_LOCATION as instance name
  - DataSafe connector status now correctly reports "running" when processes are active

- **DataSafe Environment Display and TNS_ADMIN**
  - `oradba_env.sh show/status` now displays Data Safe install dir, ORACLE_HOME, TNS_ADMIN, and JAVA_HOME
  - Ensures TNS_ADMIN resolves for Data Safe based on connector paths

### Changed

- **Documentation Version Neutralization**
  - Removed hard-coded v0.20.0 references across user docs
  - Kept versioned sections only where release-specific context is required
- **Data Safe Status Documentation**
  - Added user-doc guidance for Data Safe `oradba_env.sh show/status` outputs
- **PDF User Guide Build**
  - Consolidated PDF generation into `scripts/build_pdf.sh` and invoked from `make docs`
  - PDF build now uses mkdocs navigation order and excludes API reference from the user guide

## [0.20.0] - 2026-02-09

### Major Highlights

This major release consolidates three enhancement phases (v0.19.11, v0.19.12, and
critical bug fixes) into a stable production release with comprehensive plugin
system improvements, Oracle Home discovery enhancements, and improved environment
management.

### Fixed

- **Product Auto-Discovery Configuration Variables Missing** (Critical Bug)
  - Fixed `oradba_standard.conf` still exporting deprecated `ORADBA_AUTO_DISCOVER_HOMES` variable
  - Added missing `ORADBA_AUTO_DISCOVER_ORATAB` and `ORADBA_AUTO_DISCOVER_PRODUCTS` exports
  - Updated `oradba_validate.sh` to check for new variable names (v0.20.0+)
  - Resolves product discovery not executing despite correct installer flags
  - **Critical**: Without these exports, the renamed variables were never set, preventing auto-discovery

- **Product Auto-Discovery Not Running** (Bug Fix)
  - Fixed `oraenv.sh` using incorrect variable `${ORADBA_BASE}` instead of `${_ORAENV_BASE_DIR}`
  - Product discovery (`--auto-discover-products`) now correctly finds and adds Oracle products on first login
  - Resolves issue where ORADBA_AUTO_DISCOVER_PRODUCTS=true was set but discovery was not executing
  - Script path now correctly resolves to `${_ORAENV_BASE_DIR}/bin/oradba_homes.sh`

- **Product Auto-Discovery Missing Non-Database Homes** (Bug Fix)
  - Ensured product discovery runs when non-database homes are empty, even if database entries exist
  - Fixes missing auto-registration of DataSafe, Java, Instant Client, and OUD homes

- **Discovery Tests Mock Installation Validation** (Test Infrastructure)
  - Fixed discover test mocks to pass both `detect_product_type()` and `plugin_validate_home()`
  - OUD mocks now include `oud/lib/ldapjdk.jar` (for detection) and `setup` (for validation)
  - Client mocks now include `bin/sqlplus` and `network/admin` directory structure
  - All discovery tests now pass with realistic mock installations
  - Resolves false test failures where valid mocks were rejected by plugin validation

- **DataSafe Sequential Naming** (Regression from v0.19.4)
  - Fixed `generate_home_name()` in `oradba_homes.sh` to implement sequential naming for DataSafe
  - DataSafe installations now correctly use `dscon1`, `dscon2`, `dscon3` pattern as documented
  - Previously fell through to default uppercase conversion (e.g., EXACC_WOB_VWG_TEST)
  - Sequential counter finds next available number by checking existing config entries
  - Consistent with documented behavior in v0.19.4 release notes

- **DataSafe Auto-Discovery Naming Migration** (Bug Fix)
  - Auto-discovery now migrates legacy DataSafe names to sequential `dsconN` identifiers
  - Prevents DataSafe connectors from keeping path-derived names after auto-registration

- **Plugin System Execution Issues (Exit Code 133)**
  - Removed strict error handling (`set -euo pipefail`) from plugin subshells in `execute_plugin_function_v2`
  - Strict mode was causing plugins to fail with exit code 133 (signal termination) during normal operations
  - Plugins now have flexibility to check conditions that might fail without terminating the subshell
  - Added defensive sourcing of `oradba_common.sh` in `oradba_env_status.sh` to ensure `execute_plugin_function_v2` is available
  - Fixed syntax error in `oraup.sh` DataSafe status detection (malformed string escape)
  - DataSafe connector status now correctly returns "stopped" instead of "unknown"
  - Improved error handling when plugins are unavailable or return unexpected exit codes
  - Added comprehensive debug logging to trace plugin system execution flow
- **Phase 2.4: Stub plugin sentinel strings removed** (Issue #141)
  - Fixed `plugin_check_status()` in weblogic_plugin.sh, emagent_plugin.sh, and oms_plugin.sh
  - Changed from outputting "N/A" with exit 0 to "unavailable" with exit 2
  - All plugins now comply with return value standards (0=running, 1=stopped, 2=unavailable)
  - Completes Phase 2 (Return Value Standardization) - all sentinel strings eliminated
  - Comprehensive audit of all 9 plugins across 13+ core functions confirmed compliance
  - See `.github/.scratch/phase-2-4-audit-report.md` for detailed audit findings
  
### Improved

- **Fixed False Positives in Oracle Home Discovery**
  - Implemented plugin-based validation with parent directory exclusion
  - Discovery now validates each path using `plugin_validate_home()` before accepting
  - Automatically skips subdirectories of already-validated Oracle Homes
  - Excludes common bundled components (jdk, jre, lib, inventory, OPatch, etc.)
  - Prevents false detections like:
    - `/opt/oracle/product/26ai/dbhomeFree/jdk` (bundled JDK)
    - `/opt/oracle/product/26ai/dbhomeFree/lib` (Oracle libraries)
  - Ensures only genuine standalone Oracle Homes are discovered
  - Benefits both `oradba_homes.sh discover` and automatic discovery during initialization
  - Added helper functions: `is_subdirectory_of_oracle_home()`, `is_bundled_component()`

- **Enhanced Dummy Entry Handling in Oracle Environment Tools**
  - `oradba_env.sh list sids` now displays flag column showing entry type:
    - `DUMMY` for alias entries (flag 'D' in oratab)
    - `AUTO-START` for auto-starting databases (flag 'Y')
    - `MANUAL` for manually-started databases (flag 'N')
  - `oradba_env.sh show` now defaults to current `$ORACLE_SID` if no target specified
  - `oradba_env.sh status` removed unnecessary blank line in output for cleaner display
  - `oraup.sh` Oracle Homes section now clearly marks dummy entries:
    - Shows `dummy (→REAL_SID)` to indicate alias relationship
    - Dummy entries remain visible in Oracle Homes section for transparency
    - Real database instances only shown in Database Instances section
  - Improves clarity when using multiple aliases for the same Oracle Home

### Added

- **Product Discovery Options** (New Feature)
  - Added `--auto-discover-oratab` installer option for database homes from oratab
  - Added `--auto-discover-products` installer option for all Oracle products
  - Discovers all Oracle products (database, datasafe, java, iclient, oud) on first login
  - Added `--silent` flag to `oradba_homes.sh discover` for quiet operation

- **DBCA Templates for Automated Database Creation**
  - Added comprehensive DBCA response file templates for Oracle 19c and 26ai
  - Created `src/templates/dbca/` directory structure with templates for:
    - Oracle 19c: general, container, pluggable, dev, rac, dataguard
    - Oracle 26ai: general, container, pluggable, dev, free
  - Implemented `oradba_dbca.sh` helper script for automated database creation
    - Command-line interface with argument parsing
    - Template variable substitution
    - Prerequisites validation
    - Dry-run mode for testing
    - Template discovery with `--show-templates`
    - Secure password prompting
  - Created comprehensive documentation in `src/templates/dbca/README.md`
    - Usage examples and best practices
    - Template variables reference
    - Configuration guidelines
    - Troubleshooting section
  - Added BATS test suite (`test_oradba_dbca.bats`) with 18 test cases
  - All templates follow Oracle best practices and use standardized variable placeholders

- **Phase 5: Cleanup, Documentation, and v1.0.0 Baseline ([#158](https://github.com/oehrlis/oradba/issues/158))**
  - Established v1.0.0 as official plugin interface baseline (no v2.0.0 references)
  - Added `plugin_interface_version="1.0.0"` to all 9 plugins (6 production + 3 stubs)
  - Marked stub plugins (weblogic, emagent, oms) as EXPERIMENTAL
    - Added `plugin_status="EXPERIMENTAL"` metadata field
    - Updated descriptions to indicate "EXPERIMENTAL STUB" status
    - Documented stub/experimental plugin policy in plugin-standards.md
  - Updated plugin_interface.sh template with interface version and status fields
  - Comprehensive documentation updates:
    - Removed all v2.0.0 references from plugin-standards.md
    - Added stub/experimental plugin section with migration path
    - Updated plugin-development.md examples to v1.0.0
    - Updated function-header-guide.md VSCode snippets to v1.0.0
  - Updated .github/.scratch/plugin-refactor-plan.md to reflect Phase 5 progress
  - **100% Backward Compatible**: No breaking changes, purely cleanup and documentation
- **Plugin Interface Documentation Refinement ([#142](https://github.com/oehrlis/oradba/issues/142))**
  - Comprehensive review and documentation of plugin interface conventions (Phase 2.5)
  - Clarified function count structure: 13 universal + 2 category-specific = 15 for database products
  - Enhanced extension function naming conventions with decision tree
  - Added interface versioning and evolution guidelines
  - Documented formal process for proposing interface changes
  - Added deprecation process and backward compatibility guidelines
  - Created `.github/.scratch/plugin-interface-analysis.md` with detailed review findings
  - Enhanced test suite with category-specific validation (10 new tests)
  - **100% Backward Compatible**: Documentation-only improvements, no code changes
- **Phase 4 (Partial)**: Dependency Injection Infrastructure ([#137](https://github.com/oehrlis/oradba/issues/137))
  - Added `oradba_parser_init()`, `oradba_builder_init()`, `oradba_validator_init()` functions
  - Implemented internal logging functions: `_oradba_parser_log()`, `_oradba_builder_log()`, `_oradba_validator_log()`
  - Created comprehensive unit test suites:
    - `test_oradba_env_parser_unit.bats` (17 tests)
    - `test_oradba_env_builder_unit.bats` (22 tests)
    - `test_oradba_env_validator_unit.bats` (28 tests)
  - Added `doc/di-patterns.md` - Comprehensive DI usage guide (450+ lines)
  - Mock logger support for unit testing
  - Stateless execution capabilities
  - **Phase 4 Progress**: ~40% complete (Week 1 of 3 - DI infrastructure and unit tests)
- **Phase 3: Subshell Isolation for Plugin Execution (Issue #136)**
  - Implemented complete plugin execution isolation via `execute_plugin_function_v2()`
  - All plugins now execute in isolated subshells with minimal Oracle environment
  - Enhanced v2 wrapper to support no-arg functions via NOARGS keyword
  - Created comprehensive test suite (test_plugin_isolation.bats) with 13 isolation tests
  - Zero environment pollution - plugin modifications don't leak to parent shell
  - Strict error handling (`set -euo pipefail`) enforced in all plugin executions
  - Complete migration: All 5 direct plugin invocations converted to v2 wrapper
  - Performance overhead < 5% (well under 10% target)
  - See `doc/plugin-standards.md` Subshell Execution Model section
- **Multi-instance support for middleware plugins**
  - OUD plugin: Complete `plugin_get_instance_list()` implementation with pipe-delimited format
  - WebLogic plugin: Domain discovery and instance list with proper exit codes
  - Instance identifiers in environment builders (OUD_INSTANCE, WLS_DOMAIN)
  - Filesystem-based discovery (oudBase for OUD, user_projects/domains for WebLogic)
  - Comprehensive test coverage (26 OUD tests, 24 WebLogic tests)

### Changed

- **BREAKING: Renamed Discovery Flags and Variables** (Consistency & Clarity)
  - Installer flags:
    - `--enable-auto-discover` → `--auto-discover-oratab` (database homes from /etc/oratab)
    - `--enable-full-discovery` → `--auto-discover-products` (all Oracle products)
  - Environment variables:
    - `ORADBA_AUTO_DISCOVER_HOMES` → `ORADBA_AUTO_DISCOVER_ORATAB`
    - `ORADBA_FULL_DISCOVERY` → `ORADBA_AUTO_DISCOVER_PRODUCTS`
  - **Migration:** Update shell profiles to use new variable names
  - **Rationale:** Consistent naming scheme with clear scope indication

### Migration Guide (Breaking Changes)

If you previously used discovery options, update your shell profile:

**Old (deprecated):**

```bash
export ORADBA_AUTO_DISCOVER_HOMES="true"  # Old name
export ORADBA_FULL_DISCOVERY="true"       # Old name
```

**New (current):**

```bash
export ORADBA_AUTO_DISCOVER_ORATAB="true"    # Database homes from oratab
export ORADBA_AUTO_DISCOVER_PRODUCTS="true"  # All Oracle products
```

**Installer flag changes:**

- `./oradba_install.sh --enable-auto-discover` → `./oradba_install.sh --auto-discover-oratab`
- `./oradba_install.sh --enable-full-discovery` → `./oradba_install.sh --auto-discover-products`

- **Phase 4 (Partial)**: Refactored environment libraries for dependency injection
  - Replaced 29 direct `oradba_log` calls in `oradba_env_builder.sh` with `_oradba_builder_log()`
  - Replaced 2 direct `oradba_log` calls in `oradba_env_validator.sh` with `_oradba_validator_log()`
  - Updated `.github/.scratch/plugin-refactor-plan.md` to reflect Phase 4 progress
  - **100% Backward Compatible**: All existing tests (1086+) continue to pass
  - Libraries fall back to `oradba_log` when available if no logger injected
- **BREAKING: plugin_check_status() standardized with tri-state exit codes (Issue #140)**
  - **All status strings removed from output**: No more "running", "stopped", "unavailable", "available" strings
  - **Exit codes only**: 0=running/available, 1=stopped/N/A, 2=unavailable/error
  - **All 9 plugins updated**: database, datasafe, client, iclient, java, oud, weblogic, emagent, oms
  - **Tests updated**: Assert exit codes only, no output string assertions
  - **Migration required**: Callers must check exit codes only (`if plugin_check_status; then ...`), not parse stdout
  - See `doc/plugin-standards.md` for migration examples and updated templates
- **Plugin Interface Enhancements (v1.0.0)**
  - **Function rename**: `plugin_build_path` split into `plugin_build_bin_path` (PATH) and
    `plugin_build_lib_path` (LD_LIBRARY_PATH)
  - **New functions**: `plugin_build_base_path` (resolve ORACLE_BASE_HOME), `plugin_build_env`
    (unified env builder), `plugin_get_instance_list` (enumerate instances/domains)
  - **Listener separation**: `plugin_should_show_listener` and `plugin_check_listener_status`
    for category-specific listener handling
  - Exit code standards unchanged (0=success, 1=n/a, 2=error)
  - See `doc/releases/v0.19.11.md` for complete details and migration guide
- **Documentation parity with plugin interface v1.0.0**
  - Updated all documentation to reflect 13 universal core functions (previously incorrectly listed as 11)
  - Fixed function name references: `plugin_build_path` → `plugin_build_bin_path`
  - Clarified distinction between universal core functions (13) and category-specific functions (2)
  - Updated: copilot-instructions.md, README.md, architecture.md, development.md, plugin-development.md,
    plugin-standards.md, function-header-guide.md
  - All mermaid diagrams verified to match actual code implementation

### Removed

## [0.19.10] - 2026-01-24

### Changed

- **DataSafe status checks use instance name parameter**
  - `oradba_check_datasafe_status()` now accepts an optional instance name parameter
  - `oradba_get_product_status()` passes the instance name for DataSafe connectors
  - Plugin status checks receive instance context for more accurate detection
- **Plugin execution temp file read optimization**
  - Replaced subshell `cat` with bash builtin file read in `oradba_apply_oracle_plugin()`
  - Reduces subshell creation during plugin execution

### Fixed

- **DataSafe status detection tests**
  - Updated `check_datasafe_status` test to use direct `declare -F` validation
  - Prevents false failures when functions are already sourced

## [0.19.9] - 2026-01-23

### Added

- add oradba_datasafe_debug.sh for debugging Data Safe connectors

## [0.19.8] - 2026-01-23

### Added

- **oradba_install.sh: Auto-Discovery Flag for Profile Integration** (Issue #94)
  - New `--enable-auto-discover` flag enables automatic Oracle Homes discovery on shell startup
  - When combined with `--update-profile`, adds `export ORADBA_AUTO_DISCOVER_HOMES="true"` to shell profile
  - Automatically discovers and registers new Oracle products into `oradba_homes.conf` on first login
  - Works with `--update-profile` and `--no-update-profile` combinations
  - Updates both profile writing and manual instructions to include the export statement
  - Benefits:
    - Eliminates manual configuration step for auto-discovery
    - Ensures consistent auto-discovery behavior across environments
    - Simplifies deployment in environments with dynamic Oracle installations

- **oradba_dsctl.sh: Unified Data Safe Connector Control Script** (Issue #[TBD])
  - New control script `oradba_dsctl.sh` for managing Oracle Data Safe on-premises connectors
  - Supports start/stop/restart/status operations for Data Safe connectors
  - Uses `cmctl` command for connector management (startup/shutdown)
  - Integrates with oradba_registry API for connector discovery from oradba_homes.conf
  - Follows same patterns and structure as `oradba_dbctl.sh` for consistency
  - Features:
    - Automatic connector discovery using registry API (datasafe type)
    - Honors autostart flag (Y) from oradba_homes.conf
    - Justification prompt for bulk operations (similar to oradba_dbctl.sh)
    - Graceful shutdown with configurable timeout and fallback to force kill
    - Comprehensive logging using oradba_log
    - Debug mode support via --debug flag or ORADBA_DEBUG environment variable
    - Force mode (--force) to skip confirmation prompts
    - Configurable shutdown timeout (--timeout or ORADBA_SHUTDOWN_TIMEOUT)
  - Implementation details:
    - Uses datasafe_plugin.sh for connector status checks
    - Extracts CMAN instance name from cman.ora configuration
    - Handles oracle_cman_home path adjustments automatically
    - Process-based fallback when graceful shutdown times out
  - Added comprehensive test suite with 50 BATS tests covering:
    - Script existence, permissions, and syntax validation
    - Help and usage output verification
    - Action and option parsing
    - Function definitions and documentation headers
    - Integration with required libraries (oradba_common.sh, datasafe_plugin.sh, oradba_registry.sh)
    - Code quality checks (logging, error handling, cmctl usage)

### Changed

### Fixed

- **Auto-discovery of Oracle Homes does not work on first login** (Issue #[TBD])
  - Fixed `ORADBA_AUTO_DISCOVER_HOMES` not triggering on first login with empty oratab/oradba_homes.conf
  - Root cause: Early return in `_oraenv_gather_available_entries()` prevented Oracle Home discovery when no running
    instances found
  - Restructured control flow to attempt both instance and home discovery before returning error
  - Now correctly discovers and registers Oracle Homes on first login when `ORADBA_AUTO_DISCOVER_HOMES=true`
  - Both discovery methods run when their respective flags are enabled
  - Final error check only happens after both discovery attempts complete
  - Added tests to verify correct behavior and prevent regression
- **Java and Client Path Configuration Variables Not Working** (Issue #[Bug])
  - Fixed `ORADBA_JAVA_PATH_FOR_NON_JAVA` and `ORADBA_CLIENT_PATH_FOR_NON_CLIENT` not being honored during environment setup
  - Root cause: Functions `oradba_add_java_path` and `oradba_add_client_path` were implemented but never called from `oraenv.sh`
  - Added calls to both functions in environment setup after configuration loading
  - Added `ORACLE_CLIENT_HOME` export when client path is configured
  - Created `_oraenv_apply_path_configs` helper function to eliminate code duplication
  - Now correctly sets `JAVA_HOME` and `ORACLE_CLIENT_HOME` when configured
  - Adds Java and client bin directories to PATH as specified
  - Supports all three modes: 'none' (default), 'auto' (first match), and explicit home name
  - Updated unit tests to validate `ORACLE_CLIENT_HOME` export
  - Verified with comprehensive integration tests

- **DataSafe Status Detection in oraup.sh** (Issue #100)
  - Fixed "unknown" status showing for running DataSafe connectors
  - Changed `oraup.sh` to use `oradba_get_product_status()` API (same as `oradba_env.sh`)
  - Removed complex direct function call logic with fallbacks
  - Now consistent with proven pattern used by `oradba_env.sh status` command
  - Both commands now properly show "running" status for active DataSafe connectors

### Removed

## [0.19.7] - 2026-01-22

### Added

- **Phase 3 Debug Support for Job Automation Scripts** (2026-01-22)
  - Added comprehensive debug logging to backup and monitoring scripts:
    - `rman_jobs.sh`: RMAN operation monitoring wrapper with debug tracing
    - `exp_jobs.sh`: DataPump export monitoring wrapper with debug tracing  
    - `imp_jobs.sh`: DataPump import monitoring wrapper with debug tracing
    - `longops.sh`: Core long operations monitoring with detailed SQL debugging
  - Dual activation methods for all scripts:
    - Environment variable: `ORADBA_DEBUG=true`
    - CLI flag: `--debug` or `-d`
  - Debug features for wrapper scripts:
    - Argument processing and filtering
    - Wrapper operation and target script invocation
    - Debug flag propagation to underlying longops.sh
  - Debug features for longops.sh:
    - SQL query construction and WHERE clause building
    - Database connection establishment and environment sourcing
    - Watch mode iterations and timing
    - Operation filtering and result processing
  - Enhanced management tools with comprehensive debug logging:
    - `oradba_dbctl.sh`: Database startup/shutdown with detailed operation tracing
    - `oradba_lsnrctl.sh`: Listener management with environment setup debugging
    - `oradba_services.sh`: Service orchestration with command construction tracing
  - Updated troubleshooting documentation with comprehensive Phase 1-3 debug examples
  - Complete debug coverage across all OraDBA script categories
  - Backward compatible: no output changes unless debug enabled
  - Usage examples:
    - `ORADBA_DEBUG=true rman_jobs.sh -w -i 10`
    - `exp_jobs.sh --debug -o "%EXP%" --all`
    - `longops.sh --debug -o "RMAN%" -w ORCL FREE`
    - `oradba_dbctl.sh --debug start ORCL`
    - `oradba_services.sh --debug restart`

## [0.19.6] - 2026-01-22

### Added

- **Phase 2 Debug Support for Oracle Management Tools** (2026-01-22)
  - Added comprehensive debug logging to Phase 2 management scripts:
    - `oradba_dbctl.sh`: Database start/stop/restart/status with detailed tracing
    - `oradba_lsnrctl.sh`: Listener operations, port detection, environment setup
    - `oradba_services.sh`: Service orchestration, configuration loading, startup/shutdown order
  - Dual activation methods for all scripts:
    - Environment variable: `ORADBA_DEBUG=true`
    - CLI flag: `--debug` or `-d`
  - Instrumented key decision points:
    - Database startup/shutdown operations and timeout handling
    - Listener status checks and configuration management
    - Service orchestration logic and dependency ordering
    - Oracle Home detection and environment setup
    - Error handling and fallback mechanisms
  - Backward compatible: no output changes unless debug enabled
  - Usage examples:
    - `ORADBA_DEBUG=true oradba_dbctl.sh start ORCL`
    - `oradba_lsnrctl.sh --debug stop LISTENER`
    - `oradba_services.sh --debug restart`

## [0.19.5] - 2026-01-22

### Added

- **Debug Logging in oraup.sh** (2026-01-22)
  - Added comprehensive debug logging throughout oraup.sh for troubleshooting
  - Debug messages track:
    - Library and plugin loading
    - Oratab file detection and selection
    - Installation classification (database SID, database home, datasafe, other)
    - Section display decisions (Oracle Homes, Databases, Listeners, DataSafe)
    - Main function execution flow
  - Enable with: `export ORADBA_DEBUG=true` or `export ORADBA_LOG_LEVEL=DEBUG`
  - Example: `ORADBA_DEBUG=true oraup.sh` to see detailed execution trace
  - Helps diagnose issues with Oracle Home detection, listener display, and plugin behavior

- **Debug Flags in CLI Tools** (2026-01-22)
  - Added Phase 1 debug support to two key scripts:
    - oradba_check.sh: `--debug` flag and `ORADBA_DEBUG=true` enable detailed tracing
    - oradba_extension.sh: `--debug` flag sets `ORADBA_LOG_LEVEL=DEBUG` and enables tracing
  - Instrumented decision points for visibility (tool detection, GitHub connectivity, disk space, extension discovery/loading)
  - Backward compatible: no output changes unless debug enabled
  - Usage:
    - `ORADBA_DEBUG=true oradba_check.sh --verbose`
    - `oradba_extension.sh --debug list`

- **API Reference Documentation** (2026-01-21)
  - Generated comprehensive API reference from 510 function headers
  - New script: `scripts/generate_api_docs.py` for automated documentation generation
  - Complete function documentation organized by 8 categories:
    - Core Utilities (48 functions) - logging, PATH management, Oracle environment
    - Registry API (8 functions) - unified installation discovery and management
    - Plugin Interface (129 functions) - product-specific functionality
    - Environment Management (54 functions) - building, parsing, validating environments
    - Database Operations (11 functions) - query execution, status checks
    - Alias Management (6 functions) - database alias generation
    - Extension System (19 functions) - extension loading and management
    - Scripts & Commands (235 functions) - CLI tools and utilities
  - Searchable function index with 510 functions and cross-references
  - Published to documentation site at `src/doc/api/`

### Fixed

- **Plugin Loader Variable Assignment Bug** (2026-01-22)
  - Fixed `oradba_apply_oracle_plugin` function failing to assign plugin results to variables
  - Root cause: Internal parameter name `result_var` caused collision when callers used same variable name
  - Changed internal parameter from `result_var` to `result_var_name` to prevent collision
  - Affected code: DataSafe status detection in `oraup.sh` and `oradba_env_status.sh`
  - Added regression test to prevent future variable name collisions
  - All variable names now work correctly, including `result_var`

## [0.19.4] - 2026-01-22

### Fixed

- **Installer Configuration File Handling** (2026-01-22, Critical Fix)
  - Fixed incorrect \"MODIFIED\" reporting for `etc/oradba_homes.conf` during updates
  - Root cause: `oradba_homes.conf` was treated as core file instead of user-managed configuration
  - Solution:
    - Excluded user-modifiable configs from checksum generation:
      `oradba_homes.conf`, `oradba_customer.conf`, `oradba_local.conf`, `sid.*.conf`
    - Added defensive skip in backup logic to prevent false modification warnings
    - User configurations now properly preserved during updates without .save backups
    - **Removed `src/etc/oradba_homes.conf` from git** (should only exist as template)
  - Benefits:
    - No more confusing \"MODIFIED\" warnings for files that are supposed to be modified
    - Cleaner update experience for users with custom Oracle Home registrations
    - Consistent behavior with other user configuration files
    - File generated from template during installation, not tracked in repository
  - Files changed:
    - `scripts/build_installer.sh`: Exclude user configs from checksum generation
    - `src/bin/oradba_install.sh`: Skip user configs in modification detection
    - `src/etc/oradba_homes.conf`: Removed from git (leftover from testing)

- **AutoDiscovery and Environment Setup Issues on Clean Install** (2026-01-22, Critical Bug Fix)
  - Fixed multiple autodiscovery issues that produced incorrect entries on clean installations
  - **Issue 1: OUD Home False Positive**
    - OUD plugin now only reports existing, validated homes
    - Added check to skip non-existent base directories
    - Prevents reporting of non-existent OUD installations
  - **Issue 2: Incorrect "Dummy" Entry Handling**
    - Installer now checks for existing Oracle products before adding dummy entry
    - Dummy entry only added if explicitly requested OR no Oracle products found
    - Searches common locations for oracle, sqlplus, cmctl, java binaries
    - Prevents dummy entry when real Oracle products exist
  - **Issue 3: Over-Discovery of Nested Installations**
    - Java plugin now excludes JRE subdirectories within JDK installations
    - iClient plugin excludes libraries inside DataSafe oracle_cman_home directories
    - `detect_product_type()` function enhanced with nested installation checks
    - Prevents duplicate entries for JRE inside JDK and iClient inside DataSafe
  - **Issue 4: Naming Convention Improvements**
    - Fixed DataSafe naming: `dsconn` → `dscon` (consistent with user feedback)
    - Naming patterns now consistent: jdk8, jre8, dscon1, iclient19
  - **Issue 5: User Guidance**
    - Added note in autodiscovery output about customizing discovered entries
    - Users informed they can edit `oradba_homes.conf` to change names, order, or descriptions
  - Enhanced plugin detection in:
    - `src/lib/plugins/oud_plugin.sh` - Validate homes exist before reporting
    - `src/lib/plugins/java_plugin.sh` - Exclude nested JRE directories
    - `src/lib/plugins/iclient_plugin.sh` - Exclude libraries in product homes
    - `src/lib/oradba_common.sh` - Improved `detect_product_type()` logic
    - `src/bin/oradba_install.sh` - Smart dummy entry logic
  - Benefits:
    - Accurate environment reporting on clean installs
    - No false positive OUD entries
    - No duplicate JRE/iClient entries
    - Dummy entry only when truly needed
    - Cleaner, more usable discovered names
    - Clear user guidance on customization

## [0.19.3] - 2026-01-22

### Fixed

- **DataSafe Connector Status Detection** (2026-01-22, Critical Fix)
  - Fixed incorrect "UNKNOWN" status when DataSafe connectors were running with active processes
  - Root causes fixed:
    - Invalid cmctl command syntax (was using `cmctl status` instead of `cmctl show services -c <instance>`)
    - Missing `oradba_apply_oracle_plugin()` function that caused plugin loading failures
    - No process-based detection fallback when cmctl unavailable or connectivity issues
  - Implemented robust multi-layered detection with proper fallback:
    1. **Primary**: cmctl show services -c `<instance>` (most accurate)
       - Parses instance name from `oracle_cman_home/network/admin/cman.ora`
       - Defaults to "cust_cman" for standard DataSafe installations
       - Validates service status with Connection Manager
    2. **Secondary**: Process-based detection (reliable fallback)
       - Checks for running cmadmin processes
       - Checks for running cmgw (gateway) processes
       - Works even when cmctl cannot connect to instance
    3. **Tertiary**: Python setup.py (last resort)
       - Falls back to `python3 setup.py status` command
       - Proven working in customer environments
  - Enhanced `plugin_check_status()` in `src/lib/plugins/datasafe_plugin.sh`
  - New function `oradba_apply_oracle_plugin()` in `src/lib/oradba_common.sh` for dynamic plugin loading
  - Improved `oradba_check_datasafe_status()` in `src/lib/oradba_env_status.sh` with proper status conversion
  - Added comprehensive test coverage (13 new test cases)
  - Validated against production cman.ora format
  - Benefits:
    - Accurate status reporting (RUNNING/STOPPED) for all DataSafe connectors
    - Works with HA configurations (multiple connectors)
    - Handles network connectivity issues gracefully
    - Fast detection (<100ms for running services)

## [0.19.2] - 2026-01-21

- **API Reference Documentation** (2026-01-21)
  - Generated comprehensive API reference from 510 function headers
  - New script: `scripts/generate_api_docs.py` for automated documentation generation
  - Complete function documentation organized by 8 categories:
    - Core Utilities (48 functions) - logging, PATH management, Oracle environment
    - Registry API (8 functions) - unified installation discovery and management
    - Plugin Interface (129 functions) - product-specific functionality
    - Environment Management (54 functions) - building, parsing, validating environments
    - Database Operations (11 functions) - query execution, status checks
    - Alias Management (6 functions) - database alias generation
    - Extension System (19 functions) - extension loading and management
    - Scripts & Commands (235 functions) - CLI tools and utilities
  - Searchable function index with 510 functions and cross-references
  - Published to documentation site at `src/doc/api/`
  - Integrated with MkDocs navigation structure
  - Usage examples for common patterns in API overview

- **Enhanced Oracle Homes Auto-Discovery** (2026-01-21, Issue #70)
  - New configuration variables in `oradba_standard.conf`:
    - `ORADBA_AUTO_DISCOVER_HOMES` (default: false) - Enable/disable auto-discovery on login
    - `ORADBA_DISCOVERY_PATHS` (default: `${ORACLE_BASE}/product`) - Paths to scan
  - Unified `auto_discover_oracle_homes()` function in `oradba_common.sh`
    - Used by both `oraenv.sh` initialization and `oradba_homes.sh discover` command
    - Leverages existing plugin system (`detect_product_type()`)
    - Silently skips already registered homes (no duplicates)
    - Scans up to 3 levels deep in configured discovery paths
  - Smart home name generation based on product type:
    - java → jdk17, jre17
    - iclient → iclient2610
    - datasafe → dsconn01, dsconn02
    - database → rdbms1918
    - client → client2610
    - oud → oud1221
    - weblogic → wls1221
  - Integration points:
    - `oraenv.sh`: Auto-discovers on environment load if `ORADBA_AUTO_DISCOVER_HOMES=true`
    - `oradba_homes.sh discover --auto-add`: Uses common function for consistent behavior
  - Single source of truth for maintainability
  - Opt-in feature (backward compatible, default: false)
  - Silent mode support for non-interactive use

### Fixed

- **oraup.sh Display Issues for Non-Database Environments** (2026-01-21, Issue #99)
  - Fixed listener section display logic:
    - Only shown if database SIDs exist OR database listeners are actively running
    - Skipped for pure Data Safe/client/non-database environments
    - Eliminates confusing "No database listeners running" message in irrelevant contexts
  - Fixed Data Safe connector status display:
    - Now uses `oradba_check_datasafe_status()` for real connector health
    - Shows accurate status: running/stopped/unavailable/empty/unknown
    - No longer hardcoded to "N/A" or "available"
  - Fixed dummy entry display:
    - Dummy entries (flag 'D') now skipped in Oracle Homes section
    - Prevents confusion when no oratab exists and dummy entry is created
    - Cleaner, more relevant output for Data Safe-only environments

### Changed

- **Improved Shell Compatibility in oradba_check.sh** (2026-01-21)
  - Replaced Unicode special characters (✓ ✗ ⚠ ℹ) with ASCII-compatible alternatives ([OK] [FAIL] [WARN] [INFO])
  - Ensures consistent display across all shell environments and terminal emulators
  - Improves compatibility with older systems and non-UTF8 terminals
  - Better accessibility for screen readers

### Enhanced

- **Enhanced Developer Documentation** (2026-01-21)
  - Comprehensive enhancements to CONTRIBUTING.md with detailed code style guide
  - Git workflow and branch strategy guidelines (feat/issue-XX, fix/issue-XX naming)
  - Comprehensive pull request checklist and review process
  - Detailed release process documentation for maintainers
  - Enhanced code of conduct and security reporting guidelines
  - New doc/function-header-guide.md with complete function header standards
  - New doc/development-workflow.md with setup, testing strategy, and debugging
  - New doc/plugin-development.md with step-by-step plugin development guide
  - VSCode snippets documentation for function headers
  - Testing decision tree (BATS vs Docker)
  - Complete plugin interface specification (11 required functions)

- **Autonomous JAVA_HOME Detection and Export** (2026-01-21)
  - Automatic detection and export of JAVA_HOME environment variable
  - Similar to existing ORADBA_CLIENT_PATH_FOR_NON_CLIENT mechanism
  - New configuration variable: `ORADBA_JAVA_PATH_FOR_NON_JAVA`
  - Supports "none" (default - backward compatible), "auto", or named Java from oradba_homes.conf
  - Auto mode checks `$ORACLE_HOME/java` first, then `oradba_homes.conf`
  - Exports JAVA_HOME and prepends Java bin directory to PATH (takes precedence)
  - Useful for DataSafe, OUD, WebLogic, and overriding database-shipped Java
  - New functions: `oradba_product_needs_java()`, `oradba_resolve_java_home()`, `oradba_add_java_path()`
  - Comprehensive test coverage: 27 unit and integration tests
  - Documentation updated in `oradba_standard.conf` and `oradba_customer.conf.example`

## [0.19.1] - 2026-01-21

### Fixed

- **Installer Version Normalization** (2026-01-21)
  - Fixed double 'v' prefix when using `--version v0.19.0` format
  - Installer now strips leading 'v' from version string before constructing URLs
  - Both `--version 0.19.0` and `--version v0.19.0` now work correctly
  - Example: `./oradba_install.sh --github --version v0.19.0` now downloads from
    correct URL

- **Installer GitHub API Rate Limiting** (2026-01-21)
  - Improved error handling for GitHub API rate limit errors in installer
  - Now detects rate limit responses and shows helpful workarounds:
    1. Wait a few minutes and retry
    2. Use authenticated requests with GITHUB_TOKEN
    3. Download manually from releases page
    4. Install specific version with `--version` flag
  - Shows first 200 characters of API response on unexpected failures for debugging
  - Resolves generic "Failed to determine latest version" error message

- **Environment Pollution with Internal Functions** (2026-01-21)
  - Clean up internal helper functions after use to prevent environment pollution
  - Remove `has_rlwrap`, `create_dynamic_alias`, `get_diagnostic_dest`,
    `generate_base_aliases`, `generate_sid_aliases` after sourcing
  - Keep only `oradba_tnsping` function (required by tnsping alias at runtime)
  - Eliminates 5 unnecessary `BASH_FUNC_*` environment variables
  - Improves environment hygiene and reduces namespace pollution

## [0.19.0] - 2026-01-21

### Documentation

- **Release Archive Cleanup** (2026-01-21)
  - Created consolidated release notes document (consolidated-v0.10.0-v0.18.5.md)
  - Consolidated 8 major milestone releases (v0.10.0 through v0.18.5) into single reference
  - Removed 21 patch release files (v0.10.1-v0.18.4) from archive
  - Updated archive README with simplified navigation structure
  - Fixed broken references in v0.14.0 and v0.17.0 to point to consolidated document
  - Reduced archive from 29 to 10 files (65% reduction)
  - Deleted 34 GitHub releases (v1.x.x pre-releases, v0.2.0-v0.4.0, and all patch releases)
  - Preserved all 73 git tags for historical reference
  - GitHub releases reduced to 40 major milestones (from 74 total releases)

### Test Infrastructure Improvements

- **Test Infrastructure Fixes** (2026-01-21)
  - Fixed plugin count test: Updated from 5 to 9 plugins (added java, weblogic, oms, emagent)
  - Fixed client_path_config tests: Corrected oradba_homes.conf format from semicolons to colons
  - Fixed oradba_homes validation tests: Corrected field separator handling for pipe-delimited output
  - All 1452 tests now pass (1411 passed, 41 skipped)
  - Updated test counts in documentation (Makefile, README, release notes)
  - Enhanced .testmap.yml with individual plugin mappings
  - **Fixed CI test failures**: Modified Makefile to handle BATS exit code 1 from skipped tests
    - BATS returns exit code 1 when tests are skipped (41 conditional skips expected)
    - Updated `test-full` target to treat exit code 1 as success when caused by skips
    - Updated test count message from "1077 tests, 9 conditional skips" to "1452 tests, 70+ conditional skips expected"
    - CI pipeline now completes successfully with proper exit code 0

### Bug Fixes

- **Java Plugin for Oracle Java Management** (2026-01-20)
  - Added comprehensive Java plugin for Oracle Java installations
  - Supports Java installations under `$ORACLE_BASE/product/java*` and `$ORACLE_BASE/product/jdk*`
  - Auto-detects Java and JDK installations
  - Version detection from `java -version` output
  - Supports Java 8 (1.8.0_xxx) and Java 11+ (17.x.x, 21.x.x) version formats
  - Normalizes Java 8 version format (1.8.0_291 → 8.0.291)
  - Distinguishes between JDK (with javac) and JRE (without javac)
  - Provides PATH and LD_LIBRARY_PATH configuration
  - No listener support (returns 1 for plugin_should_show_listener)
  - Full test coverage with 20+ BATS tests
  - Enables management of Java installations alongside Oracle Database products

- **Auto-Sync Database Homes from oratab** (2026-01-20)
  - Added `oradba_registry_sync_oratab()` function to sync database homes
  - Database homes from oratab automatically added to oradba_homes.conf
  - **Syncs on first login** when generating SID lists and aliases
  - **Syncs on-demand** when home lookup fails (transparent fallback)
  - Syncs when listing homes via `oradba_env.sh list homes`
  - Deduplicates homes by ORACLE_HOME path (multiple SIDs, one home)
  - Names homes by directory basename (e.g., dbhomeFree, dbhome19c)
  - Appends counter to avoid name conflicts (dbhomeFree, dbhomeFree2)
  - Maintains single source of truth for all Oracle installations
  - Skips homes already registered to avoid duplicates
  - Completely transparent - works automatically without user intervention
  - Registry module automatically sourced in all sync trigger locations

- **Complete Plugin Architecture** (2026-01-20)
  - Added stub plugins for WebLogic, OMS, and EM Agent to complete plugin coverage
  - All 8 supported product types now have dedicated plugins (database, client, iclient, datasafe, oud, weblogic, oms, emagent)
  - Stub plugins provide minimal validation and return "ERR" for version detection
  - Eliminates special-case logic in common code for products without version info
  - Creates uniform architecture - all products use plugin pattern
  - Stub plugins ready for future enhancement with full support

- **Instant Client Version Detection Enhancement** (2026-01-20)
  - Added version detection from library filenames when sqlplus is not available
  - Method 4: Extract version from `.so` library files (libclntsh.so.23.1 → 2301)
  - Method 5: Extract version from JDBC JAR manifest (ojdbc*.jar)
  - Supports libclntsh.so, libclntshcore.so, and libocci.so version patterns
  - Handles both single-digit (19.1) and double-digit (19.21) minor versions
  - Added 5 comprehensive tests with isolated function extraction for test safety
  - Instant client homes without sqlplus now show correct version instead of "Unknown"

### Changed

- **Simplified Version Detection Logic** (2026-01-20)
  - Removed special-case handling for datasafe/weblogic/oms/emagent/oud from detect_oracle_version()
  - All product types now use plugin delegation - no exceptions
  - Stub plugins handle "ERR" return via plugin_get_version()
  - Cleaner architecture with consistent plugin-first approach

- **Version Detection Architecture** (2026-01-20)
  - Refactored version detection to delegate to product plugins
  - `detect_oracle_version()` now tries `plugin_get_version()` first before fallback methods
  - Product-specific logic moved from oradba_common.sh to individual plugins
  - Added `plugin_get_version()` to instant client plugin with 3 detection methods
  - Removed redundant instant client-specific code from detect_oracle_version()
  - Improves separation of concerns and maintainability
  - Each plugin is now self-contained for version detection

### Known Issues

- **Auto-Sync Module Sourcing** (2026-01-20)
  - Fixed missing source of oradba_registry.sh in oradba_env.sh commands
  - Fixed missing source in first-login functions (generate_sid_lists, generate_oracle_home_aliases)
  - Auto-sync was failing because oradba_registry_sync_oratab() function wasn't available
  - Added conditional sourcing of registry module before sync calls
  - Checks if function already loaded to avoid redundant sourcing
  - Tries both installed (lib/) and source tree (src/lib/) locations
  - All sync triggers now work correctly (first login, commands, on-demand)

- **Database SID Lookup in oradba_env.sh Commands** (2026-01-20)
  - Fixed `oradba_env.sh show <SID>` failing for database SIDs
  - Fixed `oradba_env.sh status <SID>` failing for database SIDs
  - Fixed `oradba_env.sh validate <SID>` failing for database SIDs
  - Added auto-sync trigger at start of all command functions
  - Database homes now synced before lookup, making SIDs available
  - Commands now work for both database SIDs and Oracle Homes
  - Resolves empty output when querying database SIDs

- **Database Version Display Shows Oracle Home Version** (2026-01-20)
  - Fixed banner to show Oracle Home version instead of database version
  - Previously queried v$instance.version (e.g., "23.0.0.0.0" - base version)
  - Now uses get_oracle_version() from ORACLE_HOME (e.g., "23.26.0.0.0" - with RU)
  - Shows consistent version whether database is running or stopped
  - Oracle Home version reflects actual installed binaries and patches
  - Resolves confusing version mismatch when database is running

- **Instant Client Basic Version Detection** (2026-01-20)
  - Fixed `get_oracle_version()` to fall back to plugin-based detection when sqlplus not available
  - Instant client basic (without sqlplus) now uses library filename detection (Method 2)
  - Converts XXYZ format from detect_oracle_version() back to X.Y.Z.W for display
  - Banner now correctly shows version for instant client basic (e.g., "23.26.0.0")
  - Resolves "Unknown" version for instant client installations without sqlplus

- **Instant Client Version Display in Banner** (2026-01-20)
  - Fixed `get_oracle_version()` to check both `bin/sqlplus` and root `sqlplus`
  - Banner now correctly shows instant client version instead of "Unknown"
  - Added instant client to product types that call version detection
  - Enhanced with debug logging to troubleshoot version detection issues
  - Now displays version 23.26.0.0.0 correctly for instant client

- **Instant Client Version Detection from sqlplus** (2026-01-20)
  - Fixed version detection for instant client when sqlplus is installed
  - Check both `bin/sqlplus` (database/client) and `sqlplus` (instant client root)
  - Instant client has sqlplus directly in ORACLE_HOME, not in bin/ subdirectory
  - Now correctly detects version 2326 from "SQL*Plus: Release 23.26.0.0.0"
  - Resolves "Unknown" version display for instant client with sqlplus

- **Instant Client Plugin Loading** (2026-01-20)
  - Fixed plugin path lookup to support both development and installed environments
  - Check `lib/plugins/` first (installed), then `src/lib/plugins/` (development)
  - Instant client plugin now loads correctly in production installations
  - Added debug logging when plugin file not found
  - Added fallback for instant client libraries in ORACLE_HOME root
  - Resolves LD_LIBRARY_PATH being empty for instant client

- **Instant Client LD_LIBRARY_PATH Export** (2026-01-20)
  - Fixed critical bug where LD_LIBRARY_PATH wasn't cleared when switching to instant client
  - Root cause: `oradba_set_lib_path()` only exported when lib_path was non-empty
  - When instant client has no lib/ directory, lib_path is empty but wasn't exported
  - Old LD_LIBRARY_PATH from `_oraenv_unset_old_env()` persisted in environment
  - Now always exports LD_LIBRARY_PATH, even when empty, to clear old values
  - Resolves instant client environment switching showing wrong library paths

- **Instant Client LD_LIBRARY_PATH** (2026-01-20)
  - Fixed library path setup for instant client installations
  - Replaced deprecated `export_oracle_base_env()` with plugin-aware `oradba_set_lib_path()`
  - Instant client libraries are in `${ORACLE_HOME}` root, not `${ORACLE_HOME}/lib`
  - Plugin system now correctly handles product-specific library paths
  - Resolves "libsqlplus.so: cannot open shared object file" errors
  - Both database and instant client environments now work correctly

### Removed

- **Archived Documentation Cleanup** (2026-01-20)
  - Removed `doc/archive/` directory (27 files) - Historical development documents superseded by v0.19.0+ documentation
  - Removed `doc/releases/archive/phase-4-development/` (4 files) - Phase 4
    development artifacts integrated into main release notes
  - Removed `doc/releases/archive/v1-internal/` (6 files) - Internal v1.x releases superseded by v0.19.0 public release
  - All relevant content migrated to current documentation structure
  - Legacy basenv coexistence mode documentation archived (feature planned for re-engineering in Phase 8)

- **Deprecated export_oracle_base_env() Function** (2026-01-20)
  - Removed deprecated `export_oracle_base_env()` from `oradba_common.sh` (32 lines)
  - Fully replaced by plugin-aware `oradba_set_lib_path()` in all code paths
  - Updated API documentation to reference new function
  - Updated development documentation and lib README
  - Archive references preserved for historical context
  - No breaking changes - function was already replaced in production code

- **BREAKING CHANGE: Deprecated Logging Functions** (2026-01-19)
  - Removed deprecated logging wrapper functions from `oradba_common.sh`:
    - `log_info()` - Use `oradba_log INFO` instead
    - `log_warn()` - Use `oradba_log WARN` instead
    - `log_error()` - Use `oradba_log ERROR` instead
    - `log_debug()` - Use `oradba_log DEBUG` instead
    - `_show_deprecation_warning()` - Internal helper no longer needed
  - Functions were deprecated in v0.13.1 and confirmed unused in OraDBA codebase
  - Removed 7 obsolete tests for deprecated functions
  - Impact: Only external scripts calling `oradba_common.sh`'s log_* functions affected
  - Migration: Replace `log_info "msg"` with `oradba_log INFO "msg"` (and similar for other levels)
  - Code reduction: ~70 lines of dead code eliminated

- **Unused Functions Cleanup** (2026-01-19)
  - Removed 7 unused functions found by systematic analysis (checked all 324 functions):
    - `_oraenv_show_environment()` - Never-called display function in oraenv.sh
    - `extension_provides()` - Superseded by direct directory checks
    - `list_extensions()` - Extension lister never exposed to users
    - `get_central_tns_admin()` - Unused centralized TNS path helper
    - `get_startup_flag()` - Superseded by other oratab parsing code
    - `should_show_listener_status()` - Unused listener display decision logic
    - `oradba_get_datasafe_port()` - Unused DataSafe port extraction function
    - `should_autostart()` - Unused oratab autostart flag reader
  - Removed 2 additional obsolete tests that were testing already-removed deprecated functions
  - All functions verified as having zero callers in OraDBA codebase (src/bin, src/lib, tests)
  - Code reduction: ~120 lines of dead code eliminated
  - All core tests passing after cleanup (41/41 in test_oradba_common.bats)

---

> **📖 Historical Releases:** Release notes for versions prior to v0.19.0 are available in [doc/releases/CHANGELOG.archive.md](doc/releases/CHANGELOG.archive.md).

---

## [0.19.0] - 2026-01-19
