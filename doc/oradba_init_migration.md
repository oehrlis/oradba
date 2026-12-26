# oradba_init - Migration Map

The public repository [oradba_init](https://github.com/oehrlis/oradba_init) is archived. This page assigns
each of its scripts, response files and SQL files to its successor: oradba, oradba-ansible, odb_autoupgrade,
oradba-docker - or to "not needed any more".

- Basis: `main` of oradba_init, last commit 2025-06-02 (`8603487`), read only. Nothing was executed and no
  code was taken over.
- Scope: 31 scripts and a notes file in `bin/`, 32 response and template files in `rsp/`, 1 SQL file in `sql/`.
- Repo split: see the asset decision in `CLAUDE.md` (oradba owns text assets, AutoUpgrade configuration
  belongs to odb_autoupgrade).

## Scripts (`bin/`)

| oradba_init | Purpose | Verdict | Where / why |
| --- | --- | --- | --- |
| `00_setup_oradba_init.sh` | Defaults (`/u00`, `/u01`, `/u02`), `gen_password`, `get_software` curl fallback | Covered | Layout: oradba-ansible role `oracle_layout`. Installation: `src/bin/oradba_install.sh`. Passwords: `oradba_dbca.sh --password-file` / `--password-stdin` (no generator, no argv). Software download: patch roles in oradba-ansible, binaries from the object store |
| `01_setup_os_db.sh` | OS groups and user | Covered | oradba-ansible `oracle_user` (GIDs compatible with the preinstall RPM) |
| `01_setup_os_db.sh` | Directories, yum/EPEL setup, `yum update`, limits | Gap | oradba-ansible has no role for preinstall RPM, kernel parameters, limits, HugePages (gap 1) |
| `01_setup_os_db.sh` | Fixed password for `oracle`, copy of `authorized_keys`, sudoers `NOPASSWD` | Not needed | Hard-coded password and passwordless sudo are not wanted; keys and sudo are host matters (oradba-ansible `host_ssh`) |
| `01_setup_os_docker.sh` | Installs `docker-engine`, `docker-compose` | Not needed | Host tooling, not Oracle; the image build is oradba-docker |
| `01_setup_os_java.sh` | Server JRE | Not needed | Only used for OUD / WebLogic; AutoUpgrade brings its own JDK handling (odb_autoupgrade `au_update_jar.sh`) |
| `01_setup_os_oud.sh`, `10_setup_oud.sh`, `11_setup_oud_patch.sh`, `20_setup_oudbase.sh` | OUD host, install, patch, OUD Base | Not needed | Directory server topic, owned by [oudbase](https://github.com/oehrlis/oudbase); not part of oradba |
| `10_setup_wls.sh`, `11_setup_wls_patch.sh` | WebLogic install and patch | Not needed | No WebLogic scope in oradba |
| `02_setup_oracle_volume.sh` | LVM volume group, `mkfs.ext4`, fstab for `/u00`-`/u02` | Gap | Layout role creates directories only, no volumes (gap 2, low priority) |
| `10_setup_db.sh` | `runInstaller -silent` with a response file, free-space check, optional examples | Covered | Home creation through the AutoUpgrade engine: oradba-ansible `oracle_home_create` (calls `au_run.sh`), gold image in odb_autoupgrade `au_goldimage.sh`, check in `au_home_verify.sh` |
| `11_setup_db_patch.sh` | `opatch apply`, clean-up of patch storage and logs | Covered | odb_autoupgrade (`au_patch_pin.sh`, `au_run.sh`), oradba-ansible `patch_apply.yml`, `patch_rollback.yml`; SQL state: `src/bin/oradba_datapatch.sh` |
| `20_setup_basenv.sh` | TVD-Basenv install from a package | Not needed | oradba replaces it; coexistence with an existing BasEnv: `doc/basenv_coexist.md`, installer `oradba_install.sh --coexist-mode` |
| `50_run_database.sh` | Container entry: link config to the volume, start, trap SIGTERM/SIGINT with clean shutdown | Covered | oradba-docker `database/runtime/runOracle.sh`, `startUp.sh`, `shutDown.sh`; on a host: `src/bin/oradba_dbctl.sh start` / `stop` |
| `51_start_database.sh` | Start the database | Covered | `src/bin/oradba_dbctl.sh start`, services: `oradba_services.sh` |
| `52_create_database.sh` | `dbca` with a rendered template, password file | Covered | `src/bin/oradba_dbca.sh` (`--template-type` seed, dbt or clone), templates in `src/templates/dbca/` |
| `53_config_database.sh` | Run `*.sh` and `*.sql` from a folder after creation | Covered | oradba-docker `runUserScripts.sh` and the `setup` / `startup` hooks in `runOracle.sh` |
| `54_check_database.sh` | Healthcheck (open mode and role) | Covered | `src/bin/oradba_dbctl.sh status --check SID` (exit codes), oradba-docker `checkDBStatus.sh` |
| `55_create_database_env.sh` | oratab, tnsnames, rman.conf, BasEnv sidtab for a new SID | Covered | `oradba_dbca.sh` writes the tnsnames aliases for SID and PDB (`add_tns_alias`), oratab and homes: `oradba_homes.sh`; `rman.conf`: `src/templates/etc/oradba_rman.conf.example`; BasEnv sidtab not needed |
| `56_clone_database.sh` | Clone from an RMAN backup (`DUPLICATE`), new password file | Covered | `src/bin/oradba_dbclone.sh backup` / `duplicate` |
| `57_delete_database_env.sh` | Remove database, oratab, tnsnames and sidtab entries | Gap | No delete function in oradba (gap 3) |
| `60_start_oud_instance.sh`, `62`-`64`, `70`, `72` (sh, py), `74` | OUD instance and OUDSM domain in Docker | Not needed | See OUD above (oudbase) |
| `80_setPassword.sh` | `ALTER USER` for SYS, SYSTEM, PDBADMIN; PDB name from a directory listing | Covered | oradba-docker `runtime/setPassword.sh` for containers; on a host the DBA runs `ALTER USER` (script parsed `ls` output and was Docker-only) |

## Response files and SQL

| oradba_init | Verdict | Where / why |
| --- | --- | --- |
| `dbca19.0.0.rsp.tmpl`, `dbca19.0.0.dbc.tmpl`, `custom_dbca19.0.0.dbc.tmpl` | Covered | `src/templates/dbca/19c/` (rsp and `dbt/`) |
| `dbca23.0.0.rsp.tmpl`, `dbca23.0.0.dbc.tmpl`, `custom_dbca23.0.0.dbc.tmpl` | Covered | `src/templates/dbca/26ai/` (23ai successor naming) |
| `New_Database.dbt` | Covered | `src/templates/dbca/<release>/dbt/` (already noted in the asset decision) |
| `db_install.rsp.tmpl`, `db_examples_install.rsp.tmpl` | Not needed | Home creation runs through the AutoUpgrade engine (see `10_setup_db.sh`) |
| `dbca11.2.0`, `dbca12.1.0`, `dbca12.2.0`, `dbca18.0.0`, `dbca20.0.0`, `dbca21.0.0` (rsp, dbc, custom) | Not needed | Releases out of scope; oradba targets 19c and 26ai |
| `base_install.rsp.tmpl` | Not needed | BasEnv installation (see `20_setup_basenv.sh`) |
| `oud_install.rsp.tmpl`, `wls_install.rsp.tmpl`, `ocm.rsp.tmpl`, `java.security.tmpl` | Not needed | OUD / WebLogic / OCM; not in scope |
| `sql/81_create_tvd_hr.sql` | Not needed | Demo schema for training (`TVD_HR`); demo and lab data belong in oradba-labs, not in the base environment |

## Gaps - issue texts

Prepared for release by the maintainer. Nothing has been filed.

### Gap 1 - target repo oradba-ansible

Title: Role for OS preparation of a database host (preinstall RPM, kernel parameters, limits, HugePages)

Text: oradba_init `01_setup_os_db.sh` prepared the host: package repositories, the preinstall RPM, `yum update`,
limits, kernel parameters. oradba-ansible has `oracle_user` and `oracle_layout`, but nothing that installs
`oracle-database-preinstall-*` or sets `sysctl`, `limits.d` and HugePages / Transparent HugePages. Proposal: a
role `oracle_os_prepare` with variables for the release (19c / 26ai), HugePages sizing from an SGA value and a
check mode that only reports deviations. Acceptance: runs idempotently on Oracle Linux 8 and 9, a second run
reports no change, `--check` shows deviations without writing.

### Gap 2 - target repo oradba-ansible (low priority)

Title: Optional role for the volume layout of `/u00`, `/u01`, `/u02`

Text: oradba_init `02_setup_oracle_volume.sh` created volume group, logical volumes, file systems and fstab
entries. `oracle_layout` creates only directories. Decide first whether this is wanted at all: on cloud hosts the
block volumes are provisioned elsewhere and only formatting and mounting remain. If yes: a role that formats and
mounts given devices, refuses to touch a device that already carries a file system, and has no default device.
If no: close the issue with that statement.

### Gap 3 - target repo oradba

Title: Delete a database cleanly (`oradba_dbca.sh delete` or `oradba_dbctl.sh drop`)

Text: oradba_init `57_delete_database_env.sh` removed a database and its oratab, tnsnames and sidtab entries.
oradba creates databases (`oradba_dbca.sh`, `oradba_dbclone.sh`) but has no counterpart; labs and clone tests
leave instances behind. Proposal: `dbca -silent -deleteDatabase` plus removal of the oratab line and the
tnsnames aliases that `oradba_dbca.sh` wrote. Requirements: `--dry-run` as default behaviour for a first call,
`--yes` required for the real run, refuse when the SID is not in oratab, print what was removed. Tests with a
mock `dbca` in BATS.

## Session decisions (reversible)

- The password reset (`80_setPassword.sh`) is classified as covered by oradba-docker and as not needed on a host,
  not as a gap. If a host-side helper is wanted, it is a small addition to `oradba_setup.sh`.
- The dbca templates of releases before 19c are not carried over.

## What this page does not claim

The classification is based on reading the scripts and the successor repositories as of 2026-12-26. Whether
each successor behaves the same at runtime (for example the shutdown order in a container) was not tested here.
