# Database Lifecycle

Four scripts cover the database lifecycle on every platform - a container, an OCI host, a VM
configured by Ansible. The platform only provides the glue (entrypoint, locks, signals,
healthcheck) and calls them.

| Script                | Purpose                                                                 |
|-----------------------|-------------------------------------------------------------------------|
| `oradba_dbca.sh`      | Create a database: seed template, template without seed, or clone       |
| `oradba_dbclone.sh`   | Write an RMAN backup for cloning, create a database from it (DUPLICATE) |
| `oradba_datapatch.sh` | Compare home patches with the SQL patch state, run datapatch            |
| `oradba_dbctl.sh`     | Start/stop, health probe `status --check` with Oracle exit codes        |

All of them run as `oracle` without a terminal and without systemd, take passwords from a file
or stdin (never from the command line, which `ps` shows), support `--dry-run` and return exit
codes a caller can act on. Paths are not fixed to `/u00`/`/u01`: `ORACLE_BASE=/opt/oracle` with
data below `/opt/oracle/oradata` works the same.

## Create a Database

`oradba_dbca.sh --template-type` chooses how the database is built:

| Type    | What dbca does                                             | First start | RU fit                         |
|---------|------------------------------------------------------------|-------------|--------------------------------|
| `seed`  | Seed template (`General_Purpose.dbc`), default             | short       | datapatch if the seed is older |
| `dbt`   | `CREATE DATABASE` plus catalog from `oradba_<release>.dbt` | long        | always matches the home        |
| `clone` | `oradba_dbclone.sh duplicate` from an RMAN backup          | short       | datapatch if backup is older   |

### Template Without Seed (dbt)

The templates below `templates/dbca/<release>/dbt/` derive from `New_Database.dbt` of
[oradba_init](https://github.com/oehrlis/oradba_init). Every option is off in the template; the
component profile switches them on through `dbOptions`:

| Profile             | Components                                                              |
|---------------------|-------------------------------------------------------------------------|
| `minimal` (default) | Catalog, catproc, XDB, OWM                                              |
| `security`          | `minimal` plus Oracle Label Security and Database Vault                 |
| `full`              | `security` plus JVM, Oracle Text, Spatial, OLAP (and Multimedia on 19c) |

Database Vault is installed, not configured: `DBMS_MACADM.CONFIGURE_DV` and `ENABLE_DV` stay a
deliberate step, because an enabled realm changes what `SYS` may do.

```bash
oradba_dbca.sh --sid CDB19 --template-type dbt --components minimal \
    --data-dir /opt/oracle/oradata/CDB19 --fra-dir /opt/oracle/fast_recovery_area/CDB19 \
    --password-file /run/secrets/oracle_pwd --post-config
```

The release is taken from `oraversion -majorVersion` of the home when `--version` is missing
(19 -> `19c`, 23 -> `26ai`).

### Settings and the Oracle Image Environment

The environment names of the Oracle container images are read as defaults; a command-line
option wins.

| Environment            | Option                                | Default              |
|------------------------|---------------------------------------|----------------------|
| `ORACLE_PDB`           | `--pdb-name`                          | `PDB1`               |
| `ORACLE_CHARACTERSET`  | `--charset`                           | `AL32UTF8`           |
| `ENABLE_ARCHIVELOG`    | `--archivelog`                        | `false`              |
| `ENABLE_FORCE_LOGGING` | `--force-logging`                     | `false`              |
| `INIT_SGA_SIZE` (MB)   | `--sga`                               | dbca                 |
| `INIT_PGA_SIZE` (MB)   | `--pga`                               | dbca                 |
| -                      | `--password-file`, `--password-stdin` | prompt on a terminal |

`ENABLE_ARCHIVELOG` and `ENABLE_FORCE_LOGGING` accept `true|false|yes|no|1|0` in any case;
any other value is an error, never a silent default. `ORACLE_PWD` is not read - put the
password into a file (`/run/secrets/oracle_pwd`) instead. `--sys-password` and
`--system-password` still work but warn that the value shows in the process list.

### Post Configuration

`--post-config` repeats what the Oracle images do after dbca: `local_listener=''` (register with
the default listener on port 1521), open all PDBs and `SAVE STATE`, and add tnsnames aliases for
the SID and the PDB to the `TNS_ADMIN` of the home (`orabasehome` for a read-only home).

After dbca the script checks that the instance is OPEN and that every component in
`DBA_REGISTRY` is VALID - dbca's exit code alone is not the evidence. dbca reports success with
CATPROC INVALID; the script then names the component and the invalid SYS objects, returns 1 and
leaves the database in place for inspection.

## Clone From an RMAN Backup

A clone needs a backup written by `oradba_dbclone.sh backup`. It puts the backup pieces and
`oradba_clone.info` (name, DBID, release, compatible, PDBs, every file name) into one directory.
The duplicate reads the information file - it is parsed, never sourced.

### Write the Backup

Run it once on a source database, for example the result of a `dbt` create:

```bash
# Source in ARCHIVELOG mode: online backup plus archived logs
oradba_dbclone.sh backup --sid CDB19 --backup-location /opt/oracle/templates/CDB19

# Source in NOARCHIVELOG mode: consistent backup, the source is shut down and mounted
oradba_dbclone.sh backup --sid CDB19 --backup-location /opt/oracle/templates/CDB19 --offline
```

The backup location must be empty or missing - one backup per directory. Without `--offline` a
NOARCHIVELOG source is refused, because an online backup of it cannot be restored consistently.
Copy the whole directory to the target host (or mount it at `/opt/oracle/templates`); the
release of the target home must have the same major version.

### Create the Clone

```bash
oradba_dbclone.sh duplicate --sid CLONE1 --backup-location /opt/oracle/templates/CDB19 \
    --pdb-name APP1 --password-file /run/secrets/oracle_pwd

# the same through dbca
oradba_dbca.sh --sid CLONE1 --template-type clone \
    --backup-location /opt/oracle/templates/CDB19 --password-file /run/secrets/oracle_pwd
```

The duplicate:

1. refuses when the SID is in oratab, a parameter file exists, the data or FRA directory is
   not empty, or a source file lies outside the source data directory
2. writes a parameter file with `db_file_name_convert` / `log_file_name_convert` from the
   source data directory to `--data-dir`, creates the password file (password over stdin) and
   starts the instance NOMOUNT
3. runs `DUPLICATE DATABASE '<SRC>' DBID <dbid> TO '<NEW>' BACKUP LOCATION '...' NOFILENAMECHECK`
   - no connection to the source, a new DBID
4. sets the SYS and SYSTEM password, renames the single PDB with `--pdb-name`, saves the PDB
   state, adds the SID to oratab and checks READ WRITE and the new DBID

## Patch State and datapatch

```bash
oradba_datapatch.sh --check --sid CDB19   # report, exit 2 when work is left
oradba_datapatch.sh --apply --sid CDB19   # datapatch -verbose + utlrp when work is left
```

The verdict comes from `datapatch -prereq`. Its installation queue lists, per kind, either
`No <kind> patches need to be <verb>` or the patches to install; every other queue line is
work. When the queue is missing in the output, the state is reported as unknown (exit 5) and
not as clean. `opatch lspatches` against `DBA_REGISTRY_SQLPATCH` is printed for information -
not every home patch has a SQL part.

A different major release between home and dictionary (`CATPROC`) is an upgrade and refused.

| Exit code | Meaning                                                                   |
|-----------|---------------------------------------------------------------------------|
| 0         | Nothing to do, or datapatch applied and the queue is empty                |
| 1         | Invalid call or environment (no home, no datapatch, no SID)               |
| 2         | `--check`: datapatch has work left                                        |
| 3         | Database not available (sqlplus error, instance not OPEN)                 |
| 4         | Major release of home and dictionary differ - upgrade, refused            |
| 5         | datapatch or utlrp failed, queue unreadable, or work left after `--apply` |

`--apply` opens PDBs that are not READ WRITE first, because datapatch only patches open PDBs.

After a clone or a home switch the directory objects `OPATCH_INST_DIR`, `OPATCH_LOG_DIR` and
`OPATCH_SCRIPT_DIR` still point to the old home, and `datapatch -prereq` fails with ORA-20013
("DBMS_QOPATCH ran mostly in non install area"). `--check` names them and returns 2, `--apply`
re-points them to the current home before it runs datapatch. In a CDB they are Oracle-maintained
common objects: they are replaced once in CDB$ROOT (a change inside a PDB fails with ORA-65040).

A database created on a higher RU than the home cannot be patched by it: datapatch fails with
ORA-01804 because the database uses a newer time zone file. The script says so and returns 5.

## Health Probe

`oradba_dbctl.sh status --check <SID>` returns the exit codes of Oracle's `checkDBStatus.sh`
(0 healthy, 1 role, 2 not open as the role requires, 3 sqlplus, 5 instance or PDB MOUNTED), plus
6 for an open instance whose archiver is stuck (SUSPENDED, archiver FAILED, destination ERROR,
recovery area full); see
[Service and Log Operations](operations.md#health-probe). `start` opens an instance that is
MOUNTED or STARTED instead of failing with ORA-01081, and `-p` opens the PDBs also when the
instance was already open.

## Container Requirement: PID 1 Must Reap Zombies

An Oracle instance in a container needs a PID 1 that reaps orphaned processes (`tini`,
`docker run --init`, or a shell entrypoint that waits). With `sleep infinity` as PID 1 every
background process killed at shutdown stays a zombie, `kill(pid, 0)` still succeeds, and Oracle
waits for it: SHUTDOWN IMMEDIATE ends in ORA-00600 `[ksb_shut_detached_process3] [SMCO]` after
300 seconds and dbca's restart step fails with ORA-01081 (measured 2026-12-02 on 19.27, twice;
with `--init` the same create completed in 22 minutes).

## Container Start in Short

```bash
# empty data directory
oradba_dbca.sh --sid "${ORACLE_SID}" --template-type dbt --password-file /run/secrets/oracle_pwd --post-config
# existing database
oradba_dbctl.sh start -p "${ORACLE_SID}"
oradba_datapatch.sh --apply --sid "${ORACLE_SID}"
# healthcheck
oradba_dbctl.sh status --check "${ORACLE_SID}"
```
