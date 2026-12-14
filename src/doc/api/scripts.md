# Scripts and Commands

Command-line scripts and tools for OraDBA operations.

<!-- markdownlint-disable MD024 -->

---

## Functions

### `_oradba_path_contains` {: #-oradba-path-contains }

Check whether a directory is present in a colon-separated path variable

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Directory to search for
- $2 - Name of the path variable to inspect (default: PATH)

**Returns:** 0 if directory is found in the path variable, 1 otherwise

**Output:** None

!!! info "Notes"
    Uses indirect variable expansion (${!pathvar}) to avoid subshells.
    Used by SQLPATH guard in basenv coexistence mode.

---

### `_oraenv_apply_path_configs` {: #-oraenv-apply-path-configs }

Apply Java and client path configurations after environment setup

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Product type (DATABASE, DATASAFE, OUD, etc.)
- $2 - ORACLE_HOME path (optional, for Java auto-detection)

**Returns:** None (modifies PATH, exports JAVA_HOME and ORACLE_CLIENT_HOME)

**Output:** Applies Java and client path settings based on user configuration

!!! info "Notes"
    Should be called AFTER config files are loaded to honor user settings.
    Handles both ORADBA_JAVA_PATH_FOR_NON_JAVA and
    ORADBA_CLIENT_PATH_FOR_NON_CLIENT settings.

---

### `_oraenv_apply_product_adjustments` {: #-oraenv-apply-product-adjustments }

Apply product-specific path adjustments (e.g., DataSafe plugin)

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Oracle Home path from oratab

**Returns:** None (outputs via echo)

**Output:** Echoes "adjusted_home|datasafe_install_dir" pipe-delimited values

!!! info "Notes"
    Detects DataSafe installations by oracle_cman_home subdirectory,
    sources datasafe_plugin.sh, and calls plugin_adjust_environment().
    Returns original path if no adjustments needed. Plugin system allows
    extensible product-specific environment handling.

---

### `_oraenv_apply_tns_admin` {: #-oraenv-apply-tns-admin }

Set TNS_ADMIN for non-DataSafe products

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Product type

**Returns:** 0 on success

**Output:** None (exports TNS_ADMIN)

!!! info "Notes"
    Uses ORADBA_TNS_ADMIN if configured, otherwise defaults to
    ORACLE_BASE/network/admin or ORACLE_HOME/network/admin.

---

### `_oraenv_auto_discover_instances` {: #-oraenv-auto-discover-instances }

Auto-discover running Oracle instances when oratab is empty

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Requested SID name (optional, for targeted discovery)
- $2 - Path to oratab file

**Returns:** None (outputs via echo)

**Output:** Echoes discovered oratab entry in format "SID:HOME:FLAGS"

!!! info "Notes"
    Only runs if ORADBA_AUTO_DISCOVER_INSTANCES=true and oratab is empty.
    Uses discover_running_oracle_instances() to find running processes.
    Case-insensitive SID matching with awk. Optionally persists discoveries
    to oratab via persist_discovered_instances().

---

### `_oraenv_display_selection_menu` {: #-oraenv-display-selection-menu }

Display interactive selection menu for SIDs and Oracle Homes

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Name reference to SIDs array
- $2 - Name reference to Homes array

**Returns:** None (outputs to stderr)

**Output:** Formatted menu with numbered entries showing Oracle Homes (with type)

!!! info "Notes"
    Oracle Homes are listed first, then database SIDs. Each entry is
    numbered sequentially for user selection.

---

### `_oraenv_ensure_lib` {: #-oraenv-ensure-lib }

Source a library file exactly once, guarded by a loaded flag.

**Source:** `oraenv.sh`

**Arguments:**

- $1 - flag variable name (e.g. _ORAENV_ENV_PARSER_LOADED)
- $2 - library file path

**Returns:** 0 on success, 1 if file not found

!!! info "Notes"
    Called lazily from the function that first needs the library.

---

### `_oraenv_find_oratab` {: #-oraenv-find-oratab }

Locate the oratab file using standard search paths

**Source:** `oraenv.sh`

**Arguments:**

- None

**Returns:** 0 on success (oratab found), 1 on error (not found)

**Output:** Echoes path to oratab file if found

!!! info "Notes"
    Checks ORATAB_FILE variable first, then uses get_oratab_path(),
    finally falls back to ORATAB_ALTERNATIVES array. Sets ORATAB_FILE
    environment variable when found.

---

### `_oraenv_gather_available_entries` {: #-oraenv-gather-available-entries }

Gather available database SIDs and Oracle Homes from registry

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Path to oratab file
- $2 - Name reference to SIDs array
- $3 - Name reference to Homes array

**Returns:** 0 on success, 1 if no entries found

**Output:** Populates referenced arrays with available entries

!!! info "Notes"
    Uses registry API (Phase 1) first, falls back to auto-discovery
    if enabled. Separates database SIDs from non-database Oracle Homes.

---

### `_oraenv_handle_oracle_home` {: #-oraenv-handle-oracle-home }

Setup environment for an Oracle Home (non-database installation)

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Oracle Home name from oradba_homes.conf

**Returns:** 0 on success, 1 on error

**Output:** Exports ORACLE_HOME, ORACLE_BASE, ORACLE_SID (empty for non-DB),

!!! info "Notes"
    Delegates environment construction to oradba_build_environment
    (oradba_env_builder.sh); falls back to set_oracle_home_environment
    when env-builder is not loaded. oraenv-specific config loading,
    TNS_ADMIN, and path configs are applied after environment building.
    CF-017 / DECISION 1

---

### `_oraenv_load_configurations` {: #-oraenv-load-configurations }

Load hierarchical configurations and extensions for environment

**Source:** `oraenv.sh`

**Arguments:**

- $1 - SID or Oracle Home name identifier

**Returns:** None (modifies environment)

**Output:** Loads configuration hierarchy: core → standard → customer → default

!!! info "Notes"
    Calls load_config() for hierarchical config merging. Later configs
    override earlier ones including aliases. Configures SQLPATH unless
    ORADBA_CONFIGURE_SQLPATH=false. Loads extensions via load_extensions()
    unless in basenv coexistence mode (unless ORADBA_EXTENSIONS_IN_COEXIST=true).

---

### `_oraenv_lookup_oratab_entry` {: #-oraenv-lookup-oratab-entry }

Lookup database entry from registry or oratab file

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Requested SID name
- $2 - Path to oratab file

**Returns:** None (outputs via echo)

**Output:** Echoes oratab entry in format "SID:HOME:FLAGS" if found, empty if not

!!! info "Notes"
    Uses registry API (Phase 1) first via oradba_registry_get_by_name(),
    falls back to direct oratab parsing with parse_oratab(). Converts
    registry format to oratab format for compatibility.

---

### `_oraenv_main` {: #-oraenv-main }

Main orchestration function for oraenv.sh

**Source:** `oraenv.sh`

**Arguments:**

- $@ - All command line arguments

**Returns:** 0 on success, 1 on error

**Output:** Sets Oracle environment, optionally displays status and environment

!!! info "Notes"
    Workflow: 1) Parse arguments, 2) Find oratab, 3) Get/prompt for SID,
    4) Set environment, 5) Show environment (if SHOW_ENV=true),
    6) Show database status (if SHOW_STATUS=true and available).
    Handles no-Oracle mode when oratab not found. Must be sourced, not executed.

---

### `_oraenv_main` {: #-oraenv-main }

Main orchestration function for oraenv.sh

**Source:** `oraenv.sh`

**Arguments:**

- $@ - All command line arguments

**Returns:** 0 on success, 1 on error

**Output:** Sets Oracle environment, optionally displays status and environment

!!! info "Notes"
    Workflow: 1) Parse arguments, 2) Find oratab, 3) Get/prompt for SID,
    4) Set environment, 5) Show environment (if SHOW_ENV=true),
    6) Show database status (if SHOW_STATUS=true and available).
    Handles no-Oracle mode when oratab not found. Must be sourced, not executed.

---

### `_oraenv_now_ms` {: #-oraenv-now-ms }

Get current timestamp in milliseconds (portable fallback chain)

**Source:** `oraenv.sh`

**Arguments:**

- None

**Returns:** 0 on success

**Output:** Milliseconds since epoch

!!! info "Notes"
    Uses python3 first, then perl Time::HiRes, then date seconds fallback

---

### `_oraenv_parse_args` {: #-oraenv-parse-args }

Parse command line arguments for oraenv.sh

**Source:** `oraenv.sh`

**Arguments:**

- $@ - All command line arguments

**Returns:** 0 on success, 1 on error

**Output:** Sets global variables: REQUESTED_SID, SHOW_ENV, SHOW_STATUS,

!!! info "Notes"
    Detects TTY for interactive mode, processes --silent, --fast-silent,
    --status, --force, and --help flags

---

### `_oraenv_parse_user_selection` {: #-oraenv-parse-user-selection }

Parse and validate user selection from interactive prompt

**Source:** `oraenv.sh`

**Arguments:**

- $1 - User selection (number or name)
- $2 - Total number of available entries
- $3 - Name reference to SIDs array
- $4 - Name reference to Homes array

**Returns:** 0 on success, 1 if no selection made

**Output:** Echoes selected SID or Oracle Home name

!!! info "Notes"
    Accepts either numeric selection (1-N) or direct name entry.
    Numeric selection maps to arrays (Homes first, then SIDs).

---

### `_oraenv_profile_dump_effective_flags` {: #-oraenv-profile-dump-effective-flags }

Print effective startup-related flags when profiling is enabled

**Source:** `oraenv.sh`

**Arguments:**

- None

**Returns:** 0 always

**Output:** One profile line with key effective flag values

---

### `_oraenv_profile_mark` {: #-oraenv-profile-mark }

Record elapsed startup time for a named phase

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Phase label

**Returns:** 0 always

**Output:** Profile timing line to stderr when enabled

---

### `_oraenv_profile_start` {: #-oraenv-profile-start }

Initialize startup profiling if enabled

**Source:** `oraenv.sh`

**Arguments:**

- None

**Returns:** 0 always

**Output:** Optional profile header to stderr

---

### `_oraenv_prompt_sid` {: #-oraenv-prompt-sid }

Get SID from user (interactive) or first entry (non-interactive)

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Path to oratab file

**Returns:** 0 on success, 1 on error

**Output:** Selected SID or Oracle Home name

---

### `_oraenv_set_environment` {: #-oraenv-set-environment }

Set Oracle environment for a database SID or Oracle Home

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Requested SID or Oracle Home name
- $2 - Path to oratab file

**Returns:** 0 on success, 1 on error

---

### `_oraenv_setup_environment_variables` {: #-oraenv-setup-environment-variables }

Setup Oracle environment variables for database instance

**Source:** `oraenv.sh`

**Arguments:**

- $1 - Actual SID from oratab (preserves case)
- $2 - Oracle Home path (after product adjustments)
- $3 - Complete oratab entry (SID:HOME:FLAGS)
- $4 - DataSafe install directory (optional, empty if not DataSafe)

**Returns:** None (exports environment variables)

**Output:** Exports ORACLE_SID, ORACLE_HOME, ORACLE_BASE, ORACLE_STARTUP,

!!! info "Notes"
    Uses oradba_set_lib_path() with plugin system for library paths.
    Startup flag (Y/N) extracted from oratab entry field 3.

---

### `_oraenv_unset_old_env` {: #-oraenv-unset-old-env }

Unset previous Oracle environment variables before setting new ones

**Source:** `oraenv.sh`

**Arguments:**

- None

**Returns:** None (modifies environment)

**Output:** Removes old ORACLE_HOME paths from PATH and LD_LIBRARY_PATH

!!! info "Notes"
    Uses sed to remove both "$ORACLE_HOME/bin:" and ":$ORACLE_HOME/bin"
    patterns to handle paths at beginning, middle, or end of PATH/LD_LIBRARY_PATH.
    Prevents PATH pollution when switching between Oracle environments.

---

### `_oraenv_usage` {: #-oraenv-usage }

Display usage information for oraenv.sh

**Source:** `oraenv.sh`

**Arguments:**

- None

**Returns:** None (outputs to stderr)

**Output:** Usage message with arguments, options, examples, and environment

!!! info "Notes"
    Output goes to stderr so it's visible when script is sourced

---

### `add_home` {: #add-home }

Add a new Oracle Home

**Source:** `oradba_homes.sh`

---

### `add_tns_alias` {: #add-tns-alias }

Append a tnsnames.ora alias when it is not defined yet

**Source:** `oradba_dbca.sh`

**Arguments:**

- $1 - tnsnames.ora path
- $2 - Alias
- $3 - Service name

**Returns:** 0

**Output:** Status messages to log

---

### `apply_force_logging` {: #apply-force-logging }

Switch the new database to FORCE LOGGING

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** Status messages to log

---

### `apply_patches` {: #apply-patches }

Run datapatch -verbose and utlrp

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** 0 on success, RC_FAILED on error

**Output:** datapatch output to stdout

---

### `ask_justification` {: #ask-justification }

Prompt for justification when operating on multiple databases

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Action name (start/stop/restart), $2 - Database count

**Returns:** 0 if confirmed, 1 if cancelled, no justification, or stdin is not a

**Output:** Warning banner, prompts for justification and confirmation to stdout

!!! info "Notes"
    Skipped if FORCE_MODE=true; logs justification; requires 'yes' to
    proceed. On a non-interactive stdin it fails with a message naming
    --force rather than reading from a stream that cannot answer.

---

### `ask_justification` {: #ask-justification }

Prompt for justification when operating on all listeners (safety check)

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- $1 - Action name (start/stop/restart), $2 - Count of affected listeners

**Returns:** 0 if user confirms, 1 if cancelled, no justification, or stdin

**Output:** Warning banner, prompts for justification and confirmation

!!! info "Notes"
    Skipped if FORCE_MODE=true; requires "yes" confirmation to proceed

---

### `ask_justification` {: #ask-justification }

Prompt for justification when operating on multiple connectors

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Action name (start/stop/restart), $2 - Connector count

**Returns:** 0 if confirmed, 1 if cancelled, no justification, or stdin is

**Output:** Warning banner, prompts for justification and confirmation to stdout

!!! info "Notes"
    Skipped if FORCE_MODE=true; logs justification; requires 'yes' to proceed

---

### `auto_discover_oracle_homes` {: #auto-discover-oracle-homes }

Auto-discover Oracle Homes and add to oradba_homes.conf

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Discovery paths (optional, defaults to ORADBA_DISCOVERY_PATHS)
- $2 - Silent mode flag (optional, "true" for silent, default: false)

**Returns:** 0 on success, 1 on error

**Output:** Discovery summary (unless silent)

!!! info "Notes"
    Issue #70 - Unified auto-discovery function
    Used by both oraenv.sh initialization and oradba_homes.sh discover
    Silently skips already registered homes (no duplicates)
    Uses plugin system's detect_product_type() and plugin_validate_home()
    Excludes subdirectories of validated Oracle Homes (fixes false positives)
    Generates home names using generate_home_name() logic
    Only adds homes if not already in oradba_homes.conf

---

### `backup_config` {: #backup-config }

Backup all SQL\*Net configuration files with timestamps

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if no files found

**Output:** Backup confirmations for each file, final count

!!! info "Notes"
    Backs up sqlnet.ora, tnsnames.ora, ldap.ora using backup_file function

---

### `backup_file` {: #backup-file }

Create timestamped backup copy of file

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - File path to backup

**Returns:** 0 if file backed up, 1 if file doesn't exist

**Output:** Success message with backup filename

!!! info "Notes"
    Backup format: \<filename\>.YYYYMMDD_HHMMSS.bak, preserves original file

---

### `backup_installation` {: #backup-installation }

Create timestamped backup of existing installation

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path

**Returns:** 0 on success, 1 on failure

**Output:** Backup directory path to stdout, status to stderr

!!! info "Notes"
    Creates .backup.YYYYMMDD_HHMMSS directory
    Full recursive copy of entire installation
    Used before updates to enable rollback

---

### `backup_modified_files` {: #backup-modified-files }

Backup modified configuration files before update

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation prefix directory

**Returns:** 0

**Output:** Backup status messages to stdout

!!! info "Notes"
    Similar to RPM behavior - saves modified files with .save extension
    Compares checksums from .oradba.checksum file
    Only backs up etc/ files and .conf files
    Skips backup if .oradba.checksum doesn't exist (fresh install)

---

### `br_arc_sql` {: #br-arc-sql }

SQL for the backed-up archivelog sequences (spec 9.2)

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - controlfile | catalog
- $2 - DBID (catalog only)
- $3 - RESETLOGS_CHANGE# of the current incarnation

**Returns:** 0

**Output:** Sets BR_RET; rows are BR_ARC|thread|sequence|first_time|next_time

!!! info "Notes"
    Filtered on NEXT_TIME (the spec names COMPLETION_TIME) and on
    the current incarnation, so sequences restarted by a RESETLOGS
    never show up as a gap.

---

### `br_archivelog_json` {: #br-archivelog-json }

Condense the BR_ARC and BR_CUR rows into the archivelog object

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Rows (BR_ARC / BR_CUR lines, other lines are ignored)

**Returns:** 0

**Output:** Sets BR_JSON_ARC (JSON object, indented for the fragment) and

!!! info "Notes"
    Per thread: distinct backed-up sequences; every missing run
    between the lowest and highest one is a gap, gap_after_time is the
    next_time of the sequence before the hole. backup_lag = current
    sequence - highest backed-up sequence; null when either side is
    missing. sort + awk, no jq.

---

### `br_catalog_connect` {: #br-catalog-connect }

Read the RMAN catalog connect of a SID from its RMAN config file

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Oracle base

**Returns:** 0 when a catalog connect was found, 1 for nocatalog, 2 when the

**Output:** Sets BR_CATALOG (connect string, never logged), BR_RMAN_CONF (file

!!! info "Notes"
    Files, first found wins: \<base\>/admin/\<sid\>/etc/rman.conf
    (tvdbackup), then oradba_rman.conf (oradba_rman.sh). The file is
    read line by line, never sourced; the keys come from
    ORADBA_BR_CATALOG_KEYS. Empty or "nocatalog" = no catalog.

---

### `br_civil_from_days` {: #br-civil-from-days }

Calendar date and weekday of a day number

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Days since 1970-01-01

**Returns:** 0

**Output:** Sets BR_Y, BR_M, BR_D and BR_WD (0 = Sunday)

---

### `br_classify_incr` {: #br-classify-incr }

Class of a DB INCR job from the nearest inc0/inc1 crontab slot

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Job start (YYYY-MM-DDTHH:MI:SS)

**Returns:** 0

**Output:** Sets BR_RET to inc0 | inc1 | incr_unknown and BR_WHY (empty, or

!!! info "Notes"
    Candidates are the nominal starts of every inc0/inc1 slot of the
    SID on the days around the job, as far as the tolerance
    (ORADBA_BR_SLOT_TOLERANCE_MIN) reaches. The nearest slot within the
    tolerance wins; equally near slots of different type leave the job
    incr_unknown, never a guess.

---

### `br_collect_sid` {: #br-collect-sid }

Collect one SID and write its fragment

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Host
- $3 - File time stamp (YYYYMMDD_HHMMSS)
- $4 - generated_at

**Returns:** 0 when a fragment was written, 1 otherwise (reason logged)

**Output:** Fragment file in ORADBA_BR_REPORT_DIR

!!! info "Notes"
    Source per spec section 4: catalog when the RMAN config names one
    and it answers; else the controlfile, flagged source_degraded when
    a catalog was intended.

---

### `br_cron_day_matches` {: #br-cron-day-matches }

Test whether a cron schedule runs on a day

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - dom list or `*`, $2 - month list or `*`, $3 - dow list or `*`
- $4 - Day number (days since 1970-01-01)

**Returns:** 0 when the schedule runs that day, 1 otherwise

!!! info "Notes"
    cron semantics: when both dom and dow are restricted, either one
    matching is enough; month must always match.

---

### `br_cron_expand` {: #br-cron-expand }

Expand one cron field into a sorted list of values

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Field (lists, ranges, steps, *, names)
- $2 - Lowest value of the field
- $3 - Highest value of the field
- $4 - Field kind: minute | hour | dom | month | dow

**Returns:** 0 on success, 1 when the field is not valid

**Output:** Sets BR_RET to the comma separated values (e.g. 1,2,3,4,5)

!!! info "Notes"
    dow accepts 7 as Sunday and stores it as 0. "a/n" means from a to
    the highest value in steps of n (vixie cron).

---

### `br_cron_value` {: #br-cron-value }

Convert one cron value (number or month/day name) to a number

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Value (e.g. 5, 07, mon, jan)
- $2 - Field kind: minute | hour | dom | month | dow

**Returns:** 0 on success, 1 when the value is not valid for the field

**Output:** Sets BR_VAL

---

### `br_cur_sql` {: #br-cur-sql }

SQL for the current archived sequence per thread (spec 9.3)

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Sets BR_RET; rows are BR_CUR|thread|max_sequence

!!! info "Notes"
    Always from the local controlfile (V$ARCHIVED_LOG, current
    incarnation) - decision 3 of the spec, also with a catalog source.

---

### `br_days_from_civil` {: #br-days-from-civil }

Day number of a calendar date (days since 1970-01-01)

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Year, $2 - Month (1-12), $3 - Day (1-31)

**Returns:** 0

**Output:** Sets BR_VAL

!!! info "Notes"
    Pure integer arithmetic (H. Hinnant, days_from_civil) - no GNU or
    BSD date needed, the same result on Linux, AIX and macOS.

---

### `br_detect_basenv_mode` {: #br-detect-basenv-mode }

Determine how the Oracle environment is owned on this host

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Sets BASENV_MODE (standalone | basenv | basenv-maximal)

!!! info "Notes"
    ORADBA_COEXIST_MODE wins when set (oraenv sets it); otherwise
    detect_basenv decides. The mode is only recorded (meta.basenv_mode)
    - this script never sets ORACLE_SID/HOME/BASE/TNS_ADMIN.

---

### `br_fragment_json` {: #br-fragment-json }

Build the JSON fragment of one SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Host
- $3 - generated_at (ISO 8601 with offset)
- $4 - Source (controlfile | catalog)
- $5 - Degraded reason (empty = not degraded)

**Returns:** 0

**Output:** Sets BR_JSON, BR_ARC_SUMMARY; reads BR_SCHED, BR_ROWS, BR_DB_NAME

---

### `br_fragment_meta` {: #br-fragment-meta }

Read host, sid and generated_at of a fragment file

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Fragment file

**Returns:** 0 for a schema 1.0 fragment, 1 otherwise (reason in BR_RET)

**Output:** Sets BR_F_HOST, BR_F_SID, BR_F_GEN

!!! info "Notes"
    Reads the line layout this tool writes (one key per line in
    "meta") - jq is not assumed (spec decision 4). A merged file is
    not a fragment.

---

### `br_job_class` {: #br-job-class }

Backup class of a job from its input type (spec section 7)

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - INPUT_TYPE

**Returns:** 0

**Output:** Sets BR_RET: arc | inc0 | incr_unknown | other

!!! info "Notes"
    DB INCR is incr_unknown here; br_classify_incr matches it to the
    crontab slots. Types outside the spec (DATAFILE FULL, CONTROLFILE,
    SPFILE, ...) become "other" so they stay visible.

---

### `br_jobs_sql` {: #br-jobs-sql }

SQL for the backup job runtimes (spec 9.1)

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - controlfile | catalog
- $2 - DBID (catalog only)

**Returns:** 0

**Output:** Sets BR_RET; rows are BR_JOB|input_type|start|end|elapsed_s|

!!! info "Notes"
    The window is a literal (ORADBA_BR_DAYS is validated as a whole
    number): a bind needs EXECUTE (PL/SQL), which a MOUNTED instance
    does not run. The catalog rows are filtered by DBID, not by name.

---

### `br_json_num` {: #br-json-num }

A number for JSON, null when the value is not a number

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Value

**Returns:** 0

**Output:** Sets BR_RET

---

### `br_json_str` {: #br-json-str }

Quote a value as a JSON string

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Value

**Returns:** 0

**Output:** Sets BR_RET to the quoted string

---

### `br_load_config` {: #br-load-config }

Apply the config cascade: code defaults -\> environment -\> config

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0 on success, RC_USAGE when an explicit --config file is missing

**Output:** Sets the ORADBA_BR_\* variables; debug messages to log

!!! info "Notes"
    The environment counts as the layer above the code defaults (the
    standard oradba env exports its settings). The config file is
    optional unless given with --config.

---

### `br_log_archivelog` {: #br-log-archivelog }

Report the archivelog backup state of a SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID

**Returns:** 0

**Output:** INFO per thread; WARN for a thread without backed-up sequence or

---

### `br_log_settings` {: #br-log-settings }

Show the effective settings of this run

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Log level (INFO for --dry-run, DEBUG otherwise)

**Returns:** 0

**Output:** Settings to log

---

### `br_need_value` {: #br-need-value }

Check that an option has a value

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Option name
- $2 - Number of remaining arguments (including the option)
- $3 - Next argument (may be empty)

**Returns:** 0 when a value follows, exits with RC_USAGE otherwise

**Output:** Error to log

---

### `br_not_implemented` {: #br-not-implemented }

Fail a subcommand that is not built yet, naming its phase

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** RC_FAILED

**Output:** Error to log

---

### `br_parse_cron_line` {: #br-parse-cron-line }

Parse one crontab line that mentions a backup service

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Crontab line (leading blanks removed)

**Returns:** 0 when schedule records were added, 1 when the line is skipped

**Output:** Appends to BR_SCHED: sid TAB type TAB service TAB minute TAB hour

!!! info "Notes"
    A line counts when it calls rman_exec.ksh, oradba_backup.sh or
    oradba_rman.sh with a \<name\>_bck_inc0|inc1c|arc service and names
    its SID with -t SID or --sid SID[,SID...] (also -t=, --sid=).

---

### `br_parse_crontab` {: #br-parse-crontab }

Parse crontab text into schedule records

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Crontab text

**Returns:** 0

**Output:** Fills BR_SCHED (see br_parse_cron_line); summary to log

!!! info "Notes"
    Only lines that mention _bck_ are looked at - foreign entries never
    reach a fragment. Every backup line that cannot be used is named in
    a WARN; lines of another service prefix are counted.

---

### `br_probe_instance` {: #br-probe-instance }

Check that the instance of a SID is at least MOUNTED

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Oracle home

**Returns:** 0 when MOUNTED or OPEN, 1 otherwise (reason in BR_RET)

**Output:** Sets BR_DB_NAME, BR_DBID, BR_RESETLOGS

---

### `br_query_source` {: #br-query-source }

Run the data queries of one source and keep the BR_ rows

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Oracle home
- $3 - controlfile | catalog
- $4 - Queries to run: any of jobs arc cur (cur: controlfile only)

**Returns:** 0 when the script ran to its end marker, 1 otherwise (reason in

**Output:** Appends the BR_\* lines of the output to BR_ROWS

!!! info "Notes"
    The catalog connect goes to sqlplus on stdin, never on the command
    line, and is never logged. The end marker proves that every query
    ran: a failed CONNECT leaves it out even when sqlplus exits 0.

---

### `br_read_crontab` {: #br-read-crontab }

Read the crontab of the executing user

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0 (an unreadable crontab means an empty schedule, not a failure)

**Output:** Sets BR_RET to the crontab text; WARN when it cannot be read

---

### `br_read_oratab` {: #br-read-oratab }

Read the database SIDs and their Oracle homes from oratab

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Fills BR_ORATAB_SIDS (in oratab order) and BR_ORATAB_HOME[sid]

!!! info "Notes"
    Skips comments, ASM (+), -MGMTDB, '*' and dummy entries (flag D).
    A SID that does not match SID_REGEX is named in a WARN.

---

### `br_select_fragments` {: #br-select-fragments }

Pick the newest fragment per (host, sid) from a directory

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Directory

**Returns:** 0 when at least one fragment was picked, 1 otherwise

**Output:** Sets BR_FILES (sorted by host, sid) and BR_SKIPPED (count of files

!!! info "Notes"
    Newest = highest generated_at; a host writes its own offset, so
    the string order is the time order per (host, sid). Older
    fragments are counted at DEBUG level.

---

### `br_service_type` {: #br-service-type }

Map a backup service name to its schedule type

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Token from a crontab line

**Returns:** 0 when the token is a backup service of the configured prefix,

**Output:** Sets BR_RET to inc0 | inc1 | arc

!!! info "Notes"
    \<prefix\>inc0 -\> inc0, \<prefix\>inc1c (or inc1) -\> inc1,
    \<prefix\>arc -\> arc. Empty ORADBA_BR_SERVICE_PREFIX = any
    \<name\>_bck_ prefix.

---

### `br_show_text` {: #br-show-text }

Text summary of fragment or merged JSON

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID filter (empty = all)
- stdin - fragment or merged JSON in the layout this tool writes

**Returns:** Exit code of awk

**Output:** Report text to stdout; the line "BR_SHOWN \<n\>" at the end

!!! info "Notes"
    Per database: schedule grouped by class/service/days, runtime per
    class over COMPLETED jobs (median, min, max), archivelog lag per
    thread. No column padding.

---

### `br_sid_base` {: #br-sid-base }

Find the ORACLE_BASE of a SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Oracle home

**Returns:** 0

**Output:** Sets BR_RET to the Oracle base

!!! info "Notes"
    orabase of the home when it runs, else ORACLE_BASE from the
    environment, else the oradba convention default (with WARN).

---

### `br_sid_home` {: #br-sid-home }

Find the Oracle home of a SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID

**Returns:** 0 when found, 1 otherwise

**Output:** Sets BR_RET to the Oracle home

!!! info "Notes"
    oratab first; the current environment (ORACLE_SID/ORACLE_HOME,
    read only) for a SID that is not in oratab.

---

### `br_sql_error` {: #br-sql-error }

First Oracle/SQL\*Plus error line of an output

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SQL\*Plus output

**Returns:** 0

**Output:** Sets BR_RET (at most 200 characters, "no error line" when none)

---

### `br_sql_header` {: #br-sql-header }

SQL\*Plus settings for machine-readable output

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Sets BR_RET

---

### `br_sqlplus` {: #br-sqlplus }

Run a SQL\*Plus script for one SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - SID
- $2 - Oracle home
- stdin - SQL\*Plus script (connects itself, /nolog)

**Returns:** Exit code of sqlplus, 127 when the binary is missing

**Output:** SQL\*Plus output (stdout and stderr)

!!! info "Notes"
    ORACLE_SID/ORACLE_HOME are given to the child process only - the
    environment of this script stays untouched (BasEnv).

---

### `br_validate_config` {: #br-validate-config }

Check the effective settings after the cascade

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0 when valid, RC_USAGE otherwise

**Output:** One error per invalid value, naming the variable

!!! info "Notes"
    A value the script does not know is an error, never a silent
    default - it may come from the environment or the config file.

---

### `br_validate_options` {: #br-validate-options }

Check the subcommand options that are not part of the cascade

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None

**Returns:** 0 when valid, RC_USAGE otherwise

**Output:** One error per invalid option

---

### `br_write_fragment` {: #br-write-fragment }

Write a fragment file atomically

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Target file
- $2 - JSON text

**Returns:** 0 on success, 1 on failure (logged)

**Output:** The file; ERROR to log

!!! info "Notes"
    jq validates the JSON when installed (optional dependency). An
    existing file is replaced only with --yes.

---

### `br_write_output` {: #br-write-output }

Write text to a file (atomically) or to stdout

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Target file, empty or "-" = stdout
- $2 - Text

**Returns:** 0 on success, 1 on failure (logged)

**Output:** The file or stdout

!!! info "Notes"
    An existing file is replaced only with --yes.

---

### `build_init_params` {: #build-init-params }

Assemble the initParams value for the dbt response file

**Source:** `oradba_dbca.sh`

**Arguments:**

- None (uses SGA_MB, PGA_MB, DB_DOMAIN, DB_UNIQUE_NAME, DB_SID)

**Returns:** 0

**Output:** Comma separated init parameters to stdout

---

### `check_additional_files` {: #check-additional-files }

Detect user-added files not in official checksum (customizations)

**Source:** `oradba_version.sh`

**Arguments:**

- None (uses ${BASE_DIR})

**Returns:** None (always succeeds, informational)

**Output:** Warning list of additional files in managed directories (bin, doc, etc, lib, rcv, sql, templates)

!!! info "Notes"
    Helps identify user customizations before updates; shows backup commands if SHOW_BACKUP=true

---

### `check_archived_version` {: #check-archived-version }

Check if version is pre-1.0 archived release and display notice

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Version string (e.g., "0.16.0")

**Returns:** 0 if archived (pre-1.0), 1 otherwise

**Output:** Archived version notice to stdout

!!! info "Notes"
    All 0.x.x versions are considered archived
    Displays upgrade recommendation for production use

---

### `check_database` {: #check-database }

Confirm the instance is OPEN and read the dictionary release

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** 0 when OPEN, RC_DB otherwise

**Output:** None (sets DICT_VERSION, IS_CDB, CLOSED_PDBS)

---

### `check_database_connectivity` {: #check-database-connectivity }

Test database connectivity and process availability

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds, informational)

**Output:** Process status, connection test results, DB version in verbose mode

!!! info "Notes"
    Skipped if ORACLE_HOME/ORACLE_SID not set; checks pmon process, tests sqlplus connection with 5s timeout

---

### `check_disk_space` {: #check-disk-space }

Verify sufficient disk space for installation

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path

**Returns:** 0 if sufficient space, 1 otherwise

**Output:** Disk space check results to stdout

!!! info "Notes"
    Requires 100MB free space
    Checks parent directories if target doesn't exist
    Warns if unable to determine space (continues anyway)

---

### `check_disk_space` {: #check-disk-space }

Verify sufficient disk space for OraDBA installation (100 MB required)

**Source:** `oradba_check.sh`

**Arguments:**

- None (uses $CHECK_DIR from command-line or default)

**Returns:** 0 if sufficient space, 1 if insufficient

**Output:** Checking directory, available space, required space, pass/fail status

!!! info "Notes"
    Critical check; finds existing parent if target doesn't exist; uses df -Pm

---

### `check_existing_installation` {: #check-existing-installation }

Check if OraDBA is already installed at target location

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path

**Returns:** 0 if installed, 1 otherwise

**Output:** None

!!! info "Notes"
    Verifies directory exists and contains VERSION file and bin/ directory
    Used to determine if doing fresh install or update

---

### `check_extension_checksums` {: #check-extension-checksums }

Verify integrity of all enabled extensions using their .extension.checksum files

**Source:** `oradba_version.sh`

**Arguments:**

- None (scans ${BASE_DIR}/extensions and ${ORADBA_LOCAL_BASE})

**Returns:** 0 if all extensions verified, 1 if any failures

**Output:** Success/failure status for each enabled extension, verbose details in VERBOSE mode

!!! info "Notes"
    Checks only enabled extensions; respects .checksumignore; verifies managed dirs (bin,sql,rcv,etc,lib)

---

### `check_file_mapping` {: #check-file-mapping }

Refuse files outside the source data directory

**Source:** `oradba_dbclone.sh`

**Arguments:**

- $1 - Source data directory

**Returns:** 0 when every file maps, 1 otherwise

**Output:** Messages to log

!!! info "Notes"
    Control files are set explicitly, they are not checked here.

---

### `check_github_connectivity` {: #check-github-connectivity }

Test connectivity to GitHub API for update/installation features

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** None (always succeeds, informational)

**Output:** Pass/warn for GitHub API accessibility with workaround suggestions

!!! info "Notes"
    Tests api.github.com with 5s timeout; informational only, tarball fallback available

---

### `check_integrity` {: #check-integrity }

Verify OraDBA installation integrity using SHA256 checksums

**Source:** `oradba_version.sh`

**Arguments:**

- $1 - skip_extensions (optional, defaults to "false"; if "true", skip extension verification)

**Returns:** 0 if all files verified, 1 if any mismatches or missing files

**Output:** Success/failure status, file counts, detailed error list for failures

!!! info "Notes"
    Reads .oradba.checksum; excludes .install_info; calls check_additional_files and check_extension_checksums

---

### `check_major` {: #check-major }

Refuse a major release change between home and dictionary

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None (uses ORACLE_HOME, DICT_VERSION)

**Returns:** 0 when equal, RC_MAJOR when different, RC_FAILED when unknown

**Output:** Messages to log

---

### `check_optional_tools` {: #check-optional-tools }

Check for optional tools and warn if missing

**Source:** `oradba_install.sh`

**Arguments:**

- None

**Returns:** 0 (always successful, warnings only)

**Output:** Optional tool status and installation hints to stdout

!!! info "Notes"
    Checks: rlwrap, less, crontab
    Installation continues even if optional tools missing
    Provides installation commands for missing tools

---

### `check_optional_tools` {: #check-optional-tools }

Check availability of optional but recommended tools

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** None (always succeeds, warnings only)

**Output:** Pass/warn for rlwrap, less, curl, wget with installation suggestions

!!! info "Notes"
    Informational; missing tools reduce user experience but don't block installation

---

### `check_oracle_environment` {: #check-oracle-environment }

Check Oracle environment variables (ORACLE_HOME, ORACLE_BASE, ORACLE_SID, TNS_ADMIN)

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds, informational)

**Output:** Pass/warn/info for each env var with paths and existence checks

!!! info "Notes"
    Informational only; validates directory existence for set variables; not required for installation

---

### `check_oracle_tools` {: #check-oracle-tools }

Check availability of Oracle tools (sqlplus, rman, lsnrctl, tnsping)

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds, informational)

**Output:** Pass/warn for each tool with paths in verbose mode

!!! info "Notes"
    Skipped if ORACLE_HOME not set; informational only; warns if tools missing

---

### `check_oracle_user` {: #check-oracle-user }

Verify Oracle OS user exists on system

**Source:** `oradba_services_root.sh`

**Arguments:**

- None (uses global ORACLE_USER)

**Returns:** Exits with code 1 if user doesn't exist

**Output:** Error message via oradba_log if user missing

!!! info "Notes"
    Checks user defined by ${ORACLE_USER} environment variable

---

### `check_oracle_versions` {: #check-oracle-versions }

Scan Oracle Inventory and common locations for installed Oracle Homes

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds, informational)

**Output:** Inventory path, Oracle Homes found with versions in verbose mode

!!! info "Notes"
    Reads /etc/oraInst.loc or /var/opt/oracle/oraInst.loc; parses inventory.xml; falls back to common locations

---

### `check_oradba_installation` {: #check-oradba-installation }

Verify OraDBA installation completeness and display installation info

**Source:** `oradba_check.sh`

**Arguments:**

- None (uses $CHECK_DIR)

**Returns:** 0 (always succeeds, informational)

**Output:** Directory existence, .install_info details, key directories (bin, lib, sql, etc)

!!! info "Notes"
    Informational; shows install metadata in verbose mode; warns if directories missing

---

### `check_parallel_method` {: #check-parallel-method }

Determine and validate parallel execution method

**Source:** `oradba_rman.sh`

**Arguments:**

- None (uses global OPT_PARALLEL)

**Returns:** 0

**Output:** Method selection to log

!!! info "Notes"
    Sets PARALLEL_METHOD to "gnu_parallel" or "background"
    Falls back to background if GNU parallel not available

---

### `check_permissions` {: #check-permissions }

Verify write permissions for installation directory

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path

**Returns:** 0 if writable, 1 otherwise

**Output:** Permission check results to stdout

!!! info "Notes"
    Checks target directory or creates test file in parent
    Suggests sudo if permissions insufficient

---

### `check_qopatch_dirs` {: #check-qopatch-dirs }

Find OPATCH_\* directory objects that point outside ORACLE_HOME

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** None (sets STALE_DIRS, one "con_name directory path" per line)

!!! info "Notes"
    After a clone or home switch OPATCH_INST_DIR, OPATCH_LOG_DIR and
    OPATCH_SCRIPT_DIR still point to the old home, and datapatch
    -prereq fails with ORA-20013 "DBMS_QOPATCH ran mostly in non
    install area" (seen 2026-12-02: clone from a 19.27 home below /u00
    into a 19.19 home below /opt/oracle). OPATCH_TEMP_DIR is
    recreated by datapatch itself.

---

### `check_required_tools` {: #check-required-tools }

Verify required system tools are available

**Source:** `oradba_install.sh`

**Arguments:**

- None

**Returns:** 0 if all required tools present, 1 otherwise

**Output:** Tool check results to stdout

!!! info "Notes"
    Checks: bash, tar, awk, sed, grep, sha256sum/shasum
    Mode-specific: base64 (embedded), curl/wget (github)
    Installation cannot proceed if required tools missing

---

### `check_root` {: #check-root }

Verify script is running as root (EUID 0)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- $1 - Operation name for error message (e.g., "--install")

**Returns:** 0 if root, 1 if not root

**Output:** Error message with sudo suggestion if not root

!!! info "Notes"
    Checks EUID; required for system-wide operations (/etc/logrotate.d)

---

### `check_root` {: #check-root }

Verify script is running with root privileges

**Source:** `oradba_services_root.sh`

**Arguments:**

- None

**Returns:** Exits with code 1 if not root

**Output:** Error message via oradba_log if not root

!!! info "Notes"
    Required for systemd/init.d service management

---

### `check_services_script` {: #check-services-script }

Validate oradba_services.sh exists and is executable

**Source:** `oradba_services_root.sh`

**Arguments:**

- None (uses global SERVICES_SCRIPT)

**Returns:** Exits with code 1 if script missing or not executable

**Output:** Error messages via oradba_log

!!! info "Notes"
    Checks ${ORADBA_BASE}/bin/oradba_services.sh

---

### `check_sql` {: #check-sql }

Run one SQL script as SYSDBA for the health probe, time limited

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - SQL text (sqlplus stdin)

**Returns:** sqlplus exit code, 124 when CHECK_TIMEOUT expired

**Output:** sqlplus output

!!! info "Notes"
    While the instance is SUSPENDED even a SYSDBA query hangs (19.27,
    measured 2026-12-14) - a probe without a limit never answers.
    CHECK_TIMEOUT 0: no limit (main sets it when there is no timeout
    command, with a WARN).

---

### `check_status` {: #check-status }

Health probe for one instance, result as exit code

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Database SID

**Returns:** 0 healthy: PRIMARY / SNAPSHOT STANDBY READ WRITE with every PDB

**Output:** One status line to stdout, reasons of 6 after "STUCK:"

!!! info "Notes"
    Codes of Oracle's checkDBStatus.sh (4 is its Data Guard observer
    check, not used here; 6 is OraDBA's own). Stricter than Oracle:
    every PDB must be open as the role requires, not just one, and
    NOMOUNT is 2. Precedence: 3, 2 (NOMOUNT), 1, 5 (instance), 6,
    5 (PDB), 2. Connects with / as sysdba - no OPS$ account, no
    password.

---

### `check_stuck_reasons` {: #check-stuck-reasons }

Reasons why an OPEN instance cannot work although it is open

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Database role (v$database.database_role)
- $2 - STUCK row: database_status|archiver|log_mode|dest_errors|fra_full

**Returns:** 0 always

**Output:** Comma separated reasons, empty when the instance is not stuck

!!! info "Notes"
    A PHYSICAL STANDBY gets only SUSPENDED and recovery area full -
    its archiver and local destinations follow redo apply, not the
    primary's log switches. A missing row (query not answered) is a
    reason itself: the probe must not pass on what it did not see.
    Archiver, destination and recovery area count only in ARCHIVELOG
    mode (SE2 and EE alike, the views are the same).

---

### `check_system_info` {: #check-system-info }

Display system information (OS, version, hostname, user, shell)

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** None (always succeeds)

**Output:** Formatted system information messages

!!! info "Notes"
    Informational only; uses uname, /etc/os-release, sw_vers (macOS)

---

### `check_system_tools` {: #check-system-tools }

Verify availability of critical system tools required for OraDBA

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** 0 if all tools found, 1 if any missing

**Output:** Pass/fail for each tool: bash, tar, awk, sed, grep, find, sort, sha256sum/shasum, base64

!!! info "Notes"
    Critical check; missing tools prevent installation; shows versions in verbose mode

---

### `check_update_version` {: #check-update-version }

Compare the version to install against the installed version

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - New version
- $2 - Installed version

**Returns:** 0 when the update should proceed

**Output:** Decision via log_info/log_warn/log_error

!!! info "Notes"
    Exits 0 for the same version and 1 for a downgrade unless
    FORCE_UPDATE=true. Called from perform_update when the version is
    known up front (embedded payload) and after extraction otherwise
    (--github, --local), so both paths apply the same rule.

---

### `check_updates` {: #check-updates }

Query GitHub API for latest OraDBA release and compare with installed version

**Source:** `oradba_version.sh`

**Arguments:**

- None

**Returns:** 0 if up-to-date, 1 if check failed, 2 if update available

**Output:** Current vs latest version, download instructions if update available

!!! info "Notes"
    Uses curl with 10s timeout; queries api.github.com/repos/oehrlis/oradba/releases/latest

---

### `check_version` {: #check-version }

Read and return OraDBA version from VERSION file

**Source:** `oradba_version.sh`

**Arguments:**

- None

**Returns:** 0 if version found, 1 if VERSION file missing

**Output:** Version string (e.g., "1.2.3") or "Unknown"

!!! info "Notes"
    Reads ${BASE_DIR}/VERSION; fallback for missing file

---

### `classify_prereq` {: #classify-prereq }

Extract the outstanding work from datapatch -prereq output

**Source:** `oradba_datapatch.sh`

**Arguments:**

- $1 - datapatch -prereq output

**Returns:** 0 when the queue was found, 1 when it is missing

**Output:** One line per outstanding queue entry to stdout (empty = none)

!!! info "Notes"
    Inside "Installation queue:" a line is work unless it is a
    "For the following PDBs" header or starts with "No ". Lines with
    "need to be" that do not start with "No" (the oci-labs rule) count
    as work as well. Fixed phrases like "nothing to apply" are not
    used - datapatch never prints them (false FAIL 2026-08-21).

---

### `cleanup` {: #cleanup }

Remove temporary directory on script exit

**Source:** `oradba_install.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** None

!!! info "Notes"
    Called automatically via trap EXIT
    Removes TEMP_DIR if set and exists
    Update mode: on a non-zero exit while a backup exists (BACKUP_DIR,
    cleared once the update is verified), restores the previous
    installation so a failed update never leaves a broken prefix (#224)

---

### `cmd_add` {: #cmd-add }

Add/install extension from source

**Source:** `oradba_extension.sh`

**Arguments:**

- $@ - Source and command-line options

**Returns:** 0 on success, 1 on failure

**Output:** Installation status to stdout

!!! info "Notes"
    Supports: GitHub repos (owner/repo[@version]), URLs, local tarballs
    Validates structure, handles updates with --update flag
    Creates ORADBA_LOCAL_BASE if needed
    Extracts to target directory

---

### `cmd_changes` {: #cmd-changes }

Check for configuration file changes

**Source:** `oradba_env.sh`

---

### `cmd_check` {: #cmd-check }

Validate OraDBA installation health and requirements

**Source:** `oradba_setup.sh`

**Arguments:**

- None

**Returns:** 0 if all checks pass, 1 if any check fails

**Output:** Check results (✓/✗) with status messages via oradba_log

!!! info "Notes"
    Checks OraDBA installation, oratab, Oracle Homes, directories, configuration files

---

### `cmd_collect` {: #cmd-collect }

collect subcommand - one fragment per local SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None (OPT_SID, ORADBA_BR_\*)

**Returns:** RC_OK all SIDs written, RC_PARTIAL some without datapoint,

**Output:** Fragment files; progress to log

---

### `cmd_create` {: #cmd-create }

Create new extension from template

**Source:** `oradba_extension.sh`

**Arguments:**

- $@ - Command-line options (--path, --template, --from-github)

**Returns:** 0 on success, 1 on failure

**Output:** Creation status and instructions to stdout

!!! info "Notes"
    Supports custom templates, GitHub templates, or embedded templates
    Interactive name prompting if not provided
    Validates name and target path
    Extracts and renames template files

---

### `cmd_disable` {: #cmd-disable }

Disable a specific extension by updating its .extension metadata

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension name

**Returns:** 0 on success, 1 on error

**Output:** Success/error message to stdout/stderr

!!! info "Notes"
    Updates enabled: false in .extension file
    Creates .extension file if missing
    Prompts user to reload environment

---

### `cmd_disabled` {: #cmd-disabled }

List only disabled extensions

**Source:** `oradba_extension.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Formatted table of disabled extensions to stdout

!!! info "Notes"
    Filters extensions by disabled status
    Shows: name, version
    Useful for identifying inactive extensions

---

### `cmd_discover` {: #cmd-discover }

Discover and list all extensions in search paths

**Source:** `oradba_extension.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Discovered extensions with paths to stdout

!!! info "Notes"
    Searches in ORADBA_LOCAL_BASE and configured paths
    Shows discovery process and results
    Uses extension auto-discovery mechanism

---

### `cmd_enable` {: #cmd-enable }

Enable a specific extension by updating its .extension metadata

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension name

**Returns:** 0 on success, 1 on error

**Output:** Success/error message to stdout/stderr

!!! info "Notes"
    Updates enabled: true in .extension file
    Creates .extension file if missing
    Prompts user to reload environment

---

### `cmd_enabled` {: #cmd-enabled }

List only enabled extensions

**Source:** `oradba_extension.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Formatted table of enabled extensions to stdout

!!! info "Notes"
    Filters extensions by enabled status
    Shows: name, version, priority
    Uses is_extension_enabled() check

---

### `cmd_info` {: #cmd-info }

Display detailed information about specific extension

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension name

**Returns:** 0 on success, 1 if not found

**Output:** Extension metadata to stdout

!!! info "Notes"
    Shows: name, version, description, author, status, provides, path
    Reads from .extension file if available
    Falls back to directory structure analysis

---

### `cmd_link_oratab` {: #cmd-link-oratab }

Replace temp oratab with symlink to system /etc/oratab

**Source:** `oradba_setup.sh`

**Arguments:**

- $1 - Force mode (true|false, default: false)

**Returns:** 0 on success, 1 on failure

**Output:** Status messages via oradba_log

!!! info "Notes"
    Creates symlink ${ORADBA_BASE}/etc/oratab → /etc/oratab; requires system oratab exists

---

### `cmd_list` {: #cmd-list }

List available SIDs and/or Homes

**Source:** `oradba_env.sh`

---

### `cmd_list` {: #cmd-list }

List all installed extensions with details

**Source:** `oradba_extension.sh`

**Arguments:**

- $@ - Command-line options (--verbose, -v)

**Returns:** 0

**Output:** Formatted table of extensions to stdout

!!! info "Notes"
    Shows: name, version, priority, status (enabled/disabled)
    Verbose mode adds: provides (bin/sql/rcv/etc/doc), path
    Uses get_all_extensions() from extensions.sh library

---

### `cmd_merge` {: #cmd-merge }

merge subcommand - newest fragment per (host, sid) into one file

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None (OPT_IN directory, OPT_OUT file or stdout)

**Returns:** RC_OK, RC_PARTIAL when files were skipped, RC_FAILED when no

**Output:** Merged JSON: meta (schema, type merged, merged_at, fragments),

---

### `cmd_paths` {: #cmd-paths }

Display extension search paths

**Source:** `oradba_extension.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** List of extension search paths to stdout

!!! info "Notes"
    Shows configured ORADBA_LOCAL_BASE and extension directories
    Indicates which paths are active/available
    Useful for troubleshooting extension loading

---

### `cmd_render / cmd_gaps` {: #cmd-render / cmd-gaps }

Subcommand handlers that are not built yet

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None (options are parsed into OPT_\* and ORADBA_BR_\*)

**Returns:** RC_FAILED (br_not_implemented)

**Output:** Error to log

---

### `cmd_show` {: #cmd-show }

Show detailed information about SID or Home

**Source:** `oradba_env.sh`

---

### `cmd_show` {: #cmd-show }

show subcommand - text summary per SID

**Source:** `oradba_backup_report.sh`

**Arguments:**

- None (OPT_SID, OPT_IN; default input: newest fragments in
- ORADBA_BR_REPORT_DIR)

**Returns:** RC_OK, RC_FAILED when there is no input or the SID is not in it

**Output:** Report text to stdout

---

### `cmd_show_config` {: #cmd-show-config }

Display current OraDBA configuration and environment

**Source:** `oradba_setup.sh`

**Arguments:**

- None

**Returns:** None (always succeeds)

**Output:** Formatted configuration details (paths, variables, hosts, databases) to stdout

!!! info "Notes"
    Shows OraDBA_BASE, PREFIX, config hierarchy, Oracle Homes, SIDs, key environment vars

---

### `cmd_status` {: #cmd-status }

Check status of Oracle instance/service

**Source:** `oradba_env.sh`

---

### `cmd_validate` {: #cmd-validate }

Validate current Oracle environment or specified target

**Source:** `oradba_env.sh`

---

### `cmd_validate` {: #cmd-validate }

Validate specific extension structure and metadata

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension name

**Returns:** 0 if valid, 1 if invalid

**Output:** Validation results to stdout

!!! info "Notes"
    Checks: directory exists, .extension file, required fields, structure
    Uses get_extension_path() and validate_extension_structure()
    Provides detailed validation report

---

### `cmd_validate_all` {: #cmd-validate-all }

Validate all installed extensions

**Source:** `oradba_extension.sh`

**Arguments:**

- None

**Returns:** 0 if all valid, 1 if any invalid

**Output:** Validation summary for all extensions to stdout

!!! info "Notes"
    Iterates through all extensions found by get_all_extensions()
    Reports count of valid/invalid extensions
    Shows validation status per extension

---

### `cmd_version` {: #cmd-version }

Display version information

**Source:** `oradba_env.sh`

---

### `component_options` {: #component-options }

Map a component profile to the dbca dbOptions string

**Source:** `oradba_dbca.sh`

**Arguments:**

- $1 - Release (19c|26ai)
- $2 - Profile (minimal|security|full)

**Returns:** 0 on a known profile, 1 otherwise

**Output:** dbOptions value to stdout

!!! info "Notes"
    OMS is Oracle Label Security in dbca terms. XDB, catalog and
    catproc are always installed. Multimedia (IMEDIA) exists in 19c
    only. DV is installed, not configured - enabling Database Vault
    (DBMS_MACADM.CONFIGURE_DV, ENABLE_DV) stays a deliberate step.

---

### `create_directories` {: #create-directories }

Create database directories if they don't exist

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** Directory creation messages to log

---

### `create_symlinks` {: #create-symlinks }

Create symlinks in ORACLE_HOME/network/admin pointing to centralized config files

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - Oracle Home path, $2 - Centralized admin directory path

**Returns:** 0 on success, 1 if ORACLE_HOME invalid

**Output:** Success messages for each symlink created, final count

!!! info "Notes"
    Handles read-only homes gracefully; skips if admin dir creation fails

---

### `create_temp_oratab` {: #create-temp-oratab }

Create temporary oratab for pre-Oracle installations

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation prefix directory

**Returns:** 0

**Output:** Oratab creation status and symlink instructions to stdout

!!! info "Notes"
    Creates etc/oratab in OraDBA directory if /etc/oratab missing
    Adds dummy entry if --dummy-home specified
    Provides instructions for symlinking after Oracle install
    Supports air-gapped and pre-Oracle environments

---

### `create_tns_structure` {: #create-tns-structure }

Create directory structure for centralized TNS_ADMIN (admin/log/trace)

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - ORACLE_SID (defaults to ORACLE_SID env var)

**Returns:** 0 on success, 1 if admin directory creation fails

**Output:** Success messages for created directories, final admin path to stdout

!!! info "Notes"
    Creates ${ORACLE_BASE}/network/${SID}/{admin,log,trace} with 755 permissions

---

### `create_tns_structure` {: #create-tns-structure }

Create directory structure for centralized TNS_ADMIN (admin/log/trace)

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - ORACLE_SID (defaults to ORACLE_SID env var)

**Returns:** 0 on success, 1 if admin directory creation fails

**Output:** Success messages for created directories, final admin path to stdout

!!! info "Notes"
    Creates ${ORACLE_BASE}/network/${SID}/{admin,log,trace} with 755 permissions

---

### `customize_logrotate` {: #customize-logrotate }

Generate customized logrotate configurations in ~/.oradba/logrotate/

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** Environment detection, database list from oratab, generated configs, next steps

!!! info "Notes"
    Creates oracle-alert-custom.logrotate and oracle-trace-custom.logrotate with paths customized to ORACLE_BASE

---

### `dedupe_homes` {: #dedupe-homes }

Remove duplicate entries from configuration

**Source:** `oradba_homes.sh`

---

### `derive_oracle_base` {: #derive-oracle-base }

Derive ORACLE_BASE from ORACLE_HOME by searching upward

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - ORACLE_HOME path

**Returns:** 0 on success, 1 if unable to derive

**Output:** Derived ORACLE_BASE path

!!! info "Notes"
    Searches upward for directory containing "product", "oradata",
    "oraInventory", or "admin" (max 5 levels)

---

### `detect_domain` {: #detect-domain }

Auto-detect database domain from hostname

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success

**Output:** Domain name to stdout

---

### `detect_oracle_version` {: #detect-oracle-version }

Detect Oracle version from ORACLE_HOME path

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - ORACLE_HOME path
- $2 - Product type (optional, will detect if not provided)

**Returns:** 0 on success, 1 on error (no version detected)

**Output:** Oracle version in format XXYZ (e.g., 1920 for 19.2.0, 2301 for 23.1)

!!! info "Notes"
    Delegates to product plugin if available, otherwise uses fallback methods
    Plugin detection via plugin_get_version() (returns X.Y.Z.W format)
    Fallback methods: sqlplus, OPatch, inventory XML, path parsing

---

### `detect_product_type` {: #detect-product-type }

Detect Oracle product type from ORACLE_HOME path

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - ORACLE_HOME path

**Returns:** 0 on success, 1 if unable to detect

**Output:** Product type: database, client, iclient, java, oud, weblogic, oms,

!!! info "Notes"
    Checks for specific files/directories to identify product type

---

### `detect_profile_file` {: #detect-profile-file }

Detect appropriate shell profile file for current user

**Source:** `oradba_install.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Profile file path to stdout

!!! info "Notes"
    Priority: ~/.bash_profile \> ~/.profile \> ~/.zshrc \> create ~/.bash_profile
    .bashrc intentionally skipped (non-login shells)
    Creates .bash_profile if no profile exists

---

### `detect_version` {: #detect-version }

Derive the template release from the Oracle Home

**Source:** `oradba_dbca.sh`

**Arguments:**

- None (uses ORACLE_HOME)

**Returns:** 0 when detected, 1 otherwise

**Output:** 19c or 26ai to stdout

!!! info "Notes"
    oraversion -majorVersion: 19 -\> 19c, 23 -\> 26ai

---

### `determine_default_prefix` {: #determine-default-prefix }

Auto-detect default OraDBA installation prefix from Oracle environment

**Source:** `oradba_install.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if detection failed

**Output:** Installation prefix path to stdout (e.g., /opt/oracle/local/oradba)

!!! info "Notes"
    Priority: ORACLE_BASE \> ORACLE_HOME \> oratab \> /opt/oracle \> fail
    Checks orabasetab, envVars.properties for ORACLE_BASE
    Falls back to path derivation and common locations

---

### `discover_homes` {: #discover-homes }

Auto-discover Oracle Homes

**Source:** `oradba_homes.sh`

!!! info "Notes"
    Wrapper around auto_discover_oracle_homes() in oradba_common.sh
    Supports legacy options for backward compatibility

---

### `discover_running_oracle_instances` {: #discover-running-oracle-instances }

Auto-discover running Oracle instances when oratab is empty

**Source:** `oradba_database_discovery.sh`

**Arguments:**

- None

**Returns:** 0 if instances discovered, 1 if none found

**Output:** Prints discovered instances in oratab format (SID:ORACLE_HOME:N)

!!! info "Notes"
    - Only checks processes owned by current user
    - Detects db_smon_\*, ora_pmon_\*, asm_smon_\* processes
    - Extracts ORACLE_HOME from /proc/\<pid\>/exe
    - Adds temporary entries with startup flag 'N'
    - Shows warning if Oracle processes run as different user

---

### `display_header` {: #display-header }

Display formatted header with timestamp and database info

**Source:** `longops.sh`

**Arguments:**

- $1 - Oracle SID

**Returns:** None

**Output:** Header line with SID, hostname, timestamp, operation filter to stdout

!!! info "Notes"
    Shows monitoring context for watch mode refreshes

---

### `do_backup` {: #do-backup }

RMAN backup of the source database plus oradba_clone.info

**Source:** `oradba_dbclone.sh`

**Arguments:**

- None

**Returns:** RC_OK, RC_USAGE when refused, RC_FAILED on error

**Output:** RMAN output, messages to log

---

### `do_duplicate` {: #do-duplicate }

New database from the backup with RMAN DUPLICATE

**Source:** `oradba_dbclone.sh`

**Arguments:**

- None

**Returns:** RC_OK, RC_USAGE when refused, RC_FAILED on error

**Output:** RMAN output, messages to log

---

### `download_extension_from_github` {: #download-extension-from-github }

Download extension from GitHub repository

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Repository (owner/repo format)
- $2 - Version/tag (optional, uses latest if empty)
- $3 - Output file path
- $4 - Branch (optional, installs a development tree on purpose)

**Returns:** 0 on success, 1 on failure

**Output:** Download status to stdout, errors and warnings to stderr

!!! info "Notes"
    Tries: specific release → latest release → latest tag
    Falls back to tags only when the API answered 404 for releases
    and the repository itself is accessible; any other API error
    (rate limit, no access, network) aborts with its cause
    A branch is installed only when $4 is given, never as fallback
    Adds 'v' prefix to versions if missing

---

### `download_github_release` {: #download-github-release }

Download latest extension template from GitHub

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Output file path for downloaded tarball

**Returns:** 0 on success, 1 on failure

**Output:** Download status and tag name to stdout

!!! info "Notes"
    Downloads from oehrlis/oradba_extension repository
    Uses GitHub API to find latest release
    Validates downloaded file is valid gzip archive
    Falls back through tarball URLs if needed

---

### `execute_parallel_background` {: #execute-parallel-background }

Execute RMAN for multiple SIDs using background jobs

**Source:** `oradba_rman.sh`

**Arguments:**

- $@ - List of Oracle SIDs

**Returns:** 0 if all successful, 1 if any failed

**Output:** Parallel execution status to log

!!! info "Notes"
    Standard bash background jobs with wait
    Default parallel method if GNU parallel unavailable
    Updates FAILED_SIDS and SUCCESSFUL_SIDS arrays

---

### `execute_parallel_gnu` {: #execute-parallel-gnu }

Execute RMAN for multiple SIDs using GNU parallel

**Source:** `oradba_rman.sh`

**Arguments:**

- $@ - List of Oracle SIDs

**Returns:** 0 if all successful, 1 if any failed

**Output:** Parallel execution status to log

!!! info "Notes"
    Requires GNU parallel command installed
    Better load balancing and progress tracking than background
    Exports execute_rman_for_sid function for parallel

---

### `execute_rman_for_sid` {: #execute-rman-for-sid }

Execute RMAN script for a specific Oracle SID

**Source:** `oradba_rman.sh`

**Arguments:**

- $1 - Oracle SID

**Returns:** 0 on success, 1 on failure

**Output:** RMAN execution results to log and stdout

!!! info "Notes"
    Orchestrates: set environment, load config, process template, run RMAN
    Captures success/failure for notification
    Creates timestamped logs per SID

---

### `export_config` {: #export-config }

Export Oracle Homes configuration

**Source:** `oradba_homes.sh`

---

### `extract_embedded_payload` {: #extract-embedded-payload }

Extract OraDBA from embedded base64 payload

**Source:** `oradba_install.sh`

**Arguments:**

- None (reads from $0 - the installer script itself)

**Returns:** 0 on success, 1 on failure

**Output:** Extraction status to stdout

!!! info "Notes"
    Looks for \_\_PAYLOAD_BEGINS\_\_ marker in script
    Decodes base64 and extracts tar.gz to TEMP_DIR
    Includes filesystem sync and retry logic for containers
    Suggests alternative methods if payload missing/corrupted

---

### `extract_github_release` {: #extract-github-release }

Download and extract OraDBA from GitHub releases

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Version string (optional, uses latest if empty)

**Returns:** 0 on success, 1 on failure

**Output:** Download and extraction status to stdout

!!! info "Notes"
    Queries GitHub API for latest version if not specified
    Supports curl or wget for downloads
    Includes archived version notice for 0.x releases
    Verifies download and extracts to TEMP_DIR

---

### `extract_local_tarball` {: #extract-local-tarball }

Extract OraDBA from local tarball file

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Path to local tarball file

**Returns:** 0 on success, 1 on failure

**Output:** Extraction status to stdout

!!! info "Notes"
    Validates file exists and is readable
    Extracts to TEMP_DIR with filesystem sync for containers
    Includes retry logic for slow filesystem sync
    Used for air-gapped installations

---

### `fix_qopatch_dirs` {: #fix-qopatch-dirs }

Re-point the stale OPATCH_\* directory objects to ORACLE_HOME

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None (uses STALE_DIRS)

**Returns:** 0 on success, RC_FAILED on error

**Output:** Messages to log

!!! info "Notes"
    In a CDB the OPATCH_\* directories are Oracle-maintained common
    objects: a change in a PDB fails with ORA-65040, a change in
    CDB$ROOT reaches every PDB. So each directory is replaced once,
    in the root (or in the non-CDB itself).

---

### `force_logrotate` {: #force-logrotate }

Force immediate log rotation for testing (requires root)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if not root or user aborts

**Output:** Warning, confirmation prompt, rotation progress for each config

!!! info "Notes"
    Uses logrotate -f -v; actually rotates logs; requires yes confirmation

---

### `format_status` {: #format-status }

Format extension status with color

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Status string ("Enabled" or "Disabled")

**Returns:** 0

**Output:** Colored status string to stdout

!!! info "Notes"
    Green for Enabled, Red for Disabled, Yellow for unknown
    Uses terminal color codes if TTY detected

---

### `generate_cron` {: #generate-cron }

Generate crontab entry for automated user-mode log rotation

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** None (always succeeds)

**Output:** Crontab entry with full script path, daily 2 AM schedule, instructions

!!! info "Notes"
    Shows entry for manual addition to crontab; auto-detects script path; output redirected to null

---

### `generate_home_name` {: #generate-home-name }

Generate home name from directory name and product type

**Source:** `oradba_homes.sh`

**Arguments:**

- $1 - Directory name (basename of path)
- $2 - Product type (java, iclient, client, etc.)

**Returns:** 0 on success

**Output:** Normalized home name

!!! info "Notes"
    Java, JRE, and instant client use lowercase conventions

---

### `generate_oracle_home_aliases` {: #generate-oracle-home-aliases }

Create shell aliases for all registered Oracle Homes

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- None

**Returns:** 0 on success

**Output:** Creates shell aliases for Oracle Home switching

!!! info "Notes"
    Creates aliases for both NAME and ALIAS_NAME entries
    Example: DBHOMEFREE and rdbms26 both point to same home

---

### `generate_pdb_aliases` {: #generate-pdb-aliases }

Generate aliases for PDBs in the current CDB

**Source:** `oradba_database_discovery.sh`

**Arguments:**

- None

**Returns:** 0 on success

**Output:** Creates shell aliases for each PDB and exports ORADBA_PDBLIST

---

### `generate_sid_lists` {: #generate-sid-lists }

Generate SID lists and aliases from oratab and Oracle Homes config

**Source:** `oradba_database_discovery.sh`

**Arguments:**

- $1 - (Optional) Path to oratab file (defaults to get_oratab_path)

**Returns:** 0 on success, 1 if oratab not found

**Output:** Sets ORADBA_SIDLIST and ORADBA_REALSIDLIST environment variables

!!! info "Notes"
    SIDLIST includes all SIDs and aliases, REALSIDLIST excludes dummies

---

### `generate_tnsnames` {: #generate-tnsnames }

Generate and append TNS alias entry to tnsnames.ora

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - ORACLE_SID for alias

**Returns:** 0 on success, 1 if SID missing or entry already exists

**Output:** Success message or duplicate warning

!!! info "Notes"
    Auto-detects hostname (FQDN preferred) and uses port 1521; warns if alias exists

---

### `get_checksum_exclusions` {: #get-checksum-exclusions }

Parse .checksumignore file and generate awk exclusion patterns

**Source:** `oradba_version.sh`

**Arguments:**

- $1 - extension_path (extension directory containing .checksumignore)

**Returns:** 0 (always succeeds)

**Output:** Space-separated awk patterns for field 2 matching (e.g., "$2 ~ /^log\// || $2 ~ /^\.extension$/")

!!! info "Notes"
    Always excludes .extension, .checksumignore, log/; converts glob patterns (\* to .*, ? to .)

---

### `get_cman_instance_name` {: #get-cman-instance-name }

Extract CMAN instance name from cman.ora configuration

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Connector home path

**Returns:** 0 on success, 1 if cman.ora not found

**Output:** CMAN instance name (defaults to "cust_cman" if not found)

!!! info "Notes"
    Parses first non-comment line with = sign from cman.ora

---

### `get_connectors` {: #get-connectors }

Get Data Safe connectors from registry

**Source:** `oradba_dsctl.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** One line per connector: NAME:HOME:AUTOSTART (excludes dummy entries)

!!! info "Notes"
    Uses oradba_registry API to get datasafe type installations

---

### `get_databases` {: #get-databases }

Parse oratab to extract database entries

**Source:** `oradba_dbctl.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if oratab not found

**Output:** One line per database: SID:HOME:FLAG (excludes comments, empty lines, dummy entries)

!!! info "Notes"
    Filters out entries with flag=D; reads from ${ORATAB:-/etc/oratab}

---

### `get_db_mode` {: #get-db-mode }

Get database open mode (OPEN, MOUNTED, etc.)

**Source:** `oraup.sh`

**Returns:** Open mode or "n/a"

---

### `get_db_status` {: #get-db-status }

Get database instance status by checking pmon process

**Source:** `oraup.sh`

**Arguments:**

- $1 - SID name
- $2 - Optional: cached process list (from get_process_list)

**Returns:** "up" or "down"

!!! info "Notes"
    If process list is provided, uses it instead of calling ps -ef

---

### `get_entry` {: #get-entry }

Retrieve a wallet entry value by key using mkstore

**Source:** `get_seps_pwd.sh`

**Arguments:**

- $1 - Wallet entry key

**Returns:** 0 on success

**Output:** Entry value to stdout

!!! info "Notes"
    Uses mkstore -viewEntry; filters output to extract value after '= '

---

### `get_first_oracle_home` {: #get-first-oracle-home }

Get first valid Oracle Home from oratab

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- None (reads from ${ORATAB} or /etc/oratab)

**Returns:** 0 on success, 1 if oratab not found or no valid home

**Output:** Oracle Home path to stdout

!!! info "Notes"
    Skips entries marked :D (dummy); returns first active database home

---

### `get_install_info` {: #get-install-info }

Get installation metadata value by key

**Source:** `oradba_version_metadata.sh`

**Arguments:**

- $1 - Metadata key to retrieve

**Returns:** 0 - Key found and value retrieved

**Output:** Value for the specified key

!!! info "Notes"
    Supports both old format (install_version) and new format (version).
    Example: install_date=$(get_install_info "install_date")

---

### `get_installed_version` {: #get-installed-version }

Get currently installed OraDBA version

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path

**Returns:** 0

**Output:** Version string to stdout (or "unknown" if not found)

!!! info "Notes"
    Reads version from VERSION file in install directory
    Returns "unknown" if VERSION file missing

---

### `get_oracle_home_alias` {: #get-oracle-home-alias }

Get alias name for a registered Oracle Home

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Oracle Home name

**Returns:** 0 on success, 1 if not found

**Output:** Alias name (or home name if no alias defined)

!!! info "Notes"
    Reads from oradba_homes.conf, column 5 (ALIAS_NAME)

---

### `get_oracle_home_path` {: #get-oracle-home-path }

Get ORACLE_HOME path for a registered Oracle Home

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Oracle Home name

**Returns:** 0 on success, 1 if not found

**Output:** ORACLE_HOME path

!!! info "Notes"
    Reads from oradba_homes.conf, column 2 (PATH)

---

### `get_oracle_home_type` {: #get-oracle-home-type }

Get product type for a registered Oracle Home

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Oracle Home name

**Returns:** 0 on success, 1 if not found

**Output:** Product type (database, client, oud, weblogic, oms, emagent, etc.)

!!! info "Notes"
    Reads from oradba_homes.conf, column 3 (TYPE)

---

### `get_oracle_homes_path` {: #get-oracle-homes-path }

Get path to oradba_homes.conf configuration file

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- None

**Returns:** 0 if file exists, 1 if not found

**Output:** Prints path to oradba_homes.conf

!!! info "Notes"
    Looks for ${ORADBA_BASE}/etc/oradba_homes.conf

---

### `get_oradba_version` {: #get-oradba-version }

Get OraDBA version from VERSION file

**Source:** `oradba_version_metadata.sh`

**Arguments:**

- None

**Returns:** 0 - Version retrieved successfully

**Output:** Version string (e.g., "1.0.0-dev") or "unknown"

!!! info "Notes"
    Example: version=$(get_oradba_version)

---

### `get_process_list` {: #get-process-list }

Get cached process list (for batch process detection)

**Source:** `oraup.sh`

**Returns:** Full process list from ps -ef

**Output:** Process list to stdout

!!! info "Notes"
    Call once at start, reuse results to avoid repeated ps -ef calls

---

### `get_running_listeners` {: #get-running-listeners }

Get list of all currently running listeners

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** List of listener names (one per line, sorted, unique)

!!! info "Notes"
    Uses lsnrctl services to detect running listeners; parses output for names

---

### `get_systemd_service_name` {: #get-systemd-service-name }

Derive the systemd service name for a connector home path

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Connector home path (e.g. /appl/oracle/product/exacc-wob-vwg-ha3)

**Returns:** 0 on success

**Output:** Service name (e.g. oracle_datasafe_exacc-wob-vwg-ha3.service)

!!! info "Notes"
    Service name is oracle_datasafe_\<basename(home)\>.service

---

### `get_tns_admin` {: #get-tns-admin }

Determine TNS_ADMIN directory path

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** TNS_ADMIN directory path (TNS_ADMIN var, ORACLE_HOME/network/admin, or ~/.oracle/network/admin)

!!! info "Notes"
    Precedence: TNS_ADMIN env var, then ORACLE_HOME, finally HOME fallback

---

### `github_api_get` {: #github-api-get }

GET a GitHub API URL and keep HTTP status, headers, body and error

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - API URL

**Returns:** 0 on HTTP 200, 1 otherwise

**Output:** None; sets GH_API_URL, GH_API_STATUS (000 = no HTTP answer),

!!! info "Notes"
    Call directly, not in $(...) - the result lives in globals
    wget fallback does not send the token (it would show in ps)

---

### `github_api_header` {: #github-api-header }

Value of a response header from the last github_api_get call

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Header name (case-insensitive)

**Returns:** 0

**Output:** Header value (last occurrence), empty if missing

---

### `github_api_report_error` {: #github-api-report-error }

Explain why the last github_api_get call failed

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Repository (owner/repo)

**Returns:** 0

**Output:** ERROR line with cause and a hint to stderr

!!! info "Notes"
    Distinguishes no HTTP answer (network/proxy), 401 bad token,
    403/429 rate limit (with reset time) or access denied, 404

---

### `github_curl` {: #github-curl }

Run curl with the GitHub token as Authorization header, if set

**Source:** `oradba_extension.sh`

**Arguments:**

- $@ - curl arguments

**Returns:** Exit code of curl

**Output:** Output of curl

!!! info "Notes"
    Token from GITHUB_TOKEN, else GH_TOKEN (5000 instead of 60 API
    requests per hour, access to private repositories)
    The header is passed via --config on stdin, so the token never
    appears in the process list

---

### `import_config` {: #import-config }

Import Oracle Homes configuration

**Source:** `oradba_homes.sh`

---

### `info_value` {: #info-value }

Read one key from oradba_clone.info

**Source:** `oradba_dbclone.sh`

**Arguments:**

- $1 - Key

**Returns:** 0

**Output:** Value to stdout (empty when missing)

!!! info "Notes"
    The file is parsed, never sourced - it comes from another host.

---

### `init_install_info` {: #init-install-info }

Initialize installation info file with metadata

**Source:** `oradba_version_metadata.sh`

**Arguments:**

- None

**Returns:** 0 - Installation info initialized successfully

**Output:** Info message about initialization

!!! info "Notes"
    Uses lowercase keys without quotes to match installer format.
    Creates ${ORADBA_BASE}/.install_info with install metadata.
    Example: init_install_info

---

### `install_logrotate` {: #install-logrotate }

Install logrotate configurations to system directory (requires root)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if not root or directories missing

**Output:** Installation progress, backup notices, summary, next steps

!!! info "Notes"
    Installs from ${TEMPLATE_DIR} to /etc/logrotate.d; backs up existing configs; sets 644 permissions

---

### `install_sqlnet` {: #install-sqlnet }

Install sqlnet.ora from template with variable substitution

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - Template type (basic|secure, defaults to basic)

**Returns:** 0 on success, 1 if template not found

**Output:** Installation success message with target path, or error with available templates

!!! info "Notes"
    Uses envsubst if available, otherwise sed; backs up existing file; sets 644 permissions

---

### `install_user` {: #install-user }

Set up user-mode logrotate configurations (non-root operation)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if logrotate command not found

**Output:** Setup progress, generated configs (alert, trace, listener), next steps for testing and automation

!!! info "Notes"
    Creates ~/.oradba/logrotate/ with user-specific configs and state directory; requires manual execution or crontab

---

### `is_bundled_component` {: #is-bundled-component }

Check if directory is a common bundled component of Oracle Home

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Directory basename

**Returns:** 0 if bundled component, 1 if not

**Output:** None

!!! info "Notes"
    Excludes common subdirectories found in Oracle Homes
    Examples: jdk, jre, lib, inventory, OPatch, etc.

---

### `is_oracle_home` {: #is-oracle-home }

Check if given name refers to an Oracle Home (vs database SID)

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Name to check (Oracle Home name/alias or SID)

**Returns:** 0 - Name is an Oracle Home

**Output:** None

!!! info "Notes"
    Example: if is_oracle_home "ora19"; then echo "Oracle Home"; fi

---

### `is_readonly_home` {: #is-readonly-home }

Detect Oracle read-only home configuration (18c+ feature)

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - Oracle Home path (defaults to ORACLE_HOME env var)

**Returns:** 0 if read-only home detected, 1 if read-write or unsupported version

**Output:** None

!!! info "Notes"
    Uses orabasehome utility; output != ORACLE_HOME indicates read-only mode
    Read-only homes use ORACLE_BASE_HOME and ORACLE_BASE_CONFIG for writable files

---

### `is_subdirectory_of_oracle_home` {: #is-subdirectory-of-oracle-home }

Check if path is a subdirectory of a valid Oracle Home

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Path to check
- $2 - Array of already-validated Oracle Home paths (passed by reference)

**Returns:** 0 if is subdirectory, 1 if not

**Output:** None

!!! info "Notes"
    Used to avoid false positives in discovery (e.g., dbhomeFree/jdk)
    Checks if path is beneath any Oracle Home in the validated list

---

### `list_aliases` {: #list-aliases }

List all TNS aliases defined in tnsnames.ora

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if tnsnames.ora not found

**Output:** Numbered list of all TNS aliases (sorted)

!!! info "Notes"
    Extracts alias names from lines matching pattern: ALIAS = ...

---

### `list_homes` {: #list-homes }

List registered Oracle Homes

**Source:** `oradba_homes.sh`

---

### `list_logrotate` {: #list-logrotate }

List all installed OraDBA logrotate configurations

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** File details (ls -lh) for each config, count, installation suggestion if none found

!!! info "Notes"
    Searches for oradba\* and oracle-* in /etc/logrotate.d

---

### `list_oracle_homes` {: #list-oracle-homes }

List all Oracle Homes from oradba_homes.conf

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - (Optional) Filter by product type

**Returns:** 0 on success, 1 if config file not found

**Output:** One line per home: NAME PATH TYPE ORDER ALIAS DESCRIPTION VERSION

!!! info "Notes"
    Output sorted by ORDER (column 4), ascending

---

### `load_config` {: #load-config }

Load configuration from multiple sources (script config, alt config, CLI config)

**Source:** `sync_to_peers.sh`

**Arguments:**

- None

**Returns:** None (sets global vars)

**Output:** None

!!! info "Notes"
    Sources ${SCRIPT_CONF}, ${ETC_BASE}/*.conf, ${CONFIG_FILE}; sets SSH_USER, SSH_PORT, PEER_HOSTS

---

### `load_config` {: #load-config }

Load oradba_services.conf or create from template

**Source:** `oradba_services.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** Log messages for config loading/creation

!!! info "Notes"
    Sources config file; creates from template if missing; uses defaults if unavailable

---

### `load_config` {: #load-config }

Load configuration from multiple sources (script config, alt config, CLI config)

**Source:** `sync_from_peers.sh`

**Arguments:**

- None

**Returns:** None (sets global vars)

**Output:** None

!!! info "Notes"
    Sources ${SCRIPT_CONF}, ${ETC_BASE}/*.conf, ${CONFIG_FILE}; sets SSH_USER, SSH_PORT, PEER_HOSTS

---

### `load_rman_config` {: #load-rman-config }

Load SID-specific RMAN configuration file

**Source:** `oradba_rman.sh`

**Arguments:**

- $1 - Oracle SID

**Returns:** 0 if loaded, 1 if not found

**Output:** Config loading status to log

!!! info "Notes"
    Location: \${ORADBA_ORA_ADMIN_SID}/etc/oradba_rman.conf
    Sets variables: RMAN_CHANNELS, RMAN_FORMAT, RMAN_TAG, etc.
    CLI options override config file settings

---

### `load_wallet_password` {: #load-wallet-password }

Load wallet password from file, environment, or interactive prompt

**Source:** `get_seps_pwd.sh`

**Arguments:**

- None

**Returns:** None (sets global WALLET_PASSWORD)

**Output:** Debug message if loaded from file; prompt if interactive

!!! info "Notes"
    Tries ${WALLET_DIR}/.wallet_pwd (base64), then env var, then prompts

---

### `log_debug` {: #log-debug }

Display debug message with [DEBUG] prefix when debug mode is enabled

**Source:** `oradba_install.sh`

**Arguments:**

- $* - Message text

**Returns:** 0

**Output:** Debug message to stderr (only if ORADBA_DEBUG=true)

!!! info "Notes"
    Enable via ORADBA_DEBUG=true or --debug flag

---

### `log_debug` {: #log-debug }

Display debug message when debug mode is enabled

**Source:** `oradba_check.sh`

**Arguments:**

- $* - Message text

**Returns:** 0

**Output:** Debug message to stderr (only if ORADBA_DEBUG=true)

!!! info "Notes"
    Enable via ORADBA_DEBUG=true or --debug flag

---

### `log_error` {: #log-error }

Display error message with red [ERROR] prefix

**Source:** `oradba_install.sh`

**Arguments:**

- $* - Message text

**Returns:** 0

**Output:** Colored message to stderr

!!! info "Notes"
    Simple installer logging

---

### `log_fail` {: #log-fail }

Log failed check with red X

**Source:** `oradba_check.sh`

**Arguments:**

- $1 - Failure message

**Returns:** None

**Output:** Red ✗ followed by message (always displayed)

!!! info "Notes"
    Increments CHECKS_FAILED counter; never suppressed (critical errors)

---

### `log_header` {: #log-header }

Display bold section header with underline

**Source:** `oradba_check.sh`

**Arguments:**

- $1 - Header text

**Returns:** None

**Output:** Blank line, bold header text, dynamic underline (suppressed in quiet mode)

!!! info "Notes"
    Underline matches header length; respects --quiet flag

---

### `log_info` {: #log-info }

Display informational message with green [INFO] prefix

**Source:** `oradba_install.sh`

**Arguments:**

- $* - Message text

**Returns:** 0

**Output:** Colored message to stdout

!!! info "Notes"
    Simple installer logging, not the full oradba_log system

---

### `log_info` {: #log-info }

Log informational message with blue info icon

**Source:** `oradba_check.sh`

**Arguments:**

- $1 - Informational message

**Returns:** None

**Output:** Blue ℹ followed by message (suppressed in quiet mode)

!!! info "Notes"
    Increments CHECKS_INFO counter; respects --quiet flag

---

### `log_pass` {: #log-pass }

Log successful check with green checkmark

**Source:** `oradba_check.sh`

**Arguments:**

- $1 - Success message

**Returns:** None

**Output:** Green ✓ followed by message (suppressed in quiet mode)

!!! info "Notes"
    Increments CHECKS_PASSED counter; respects --quiet flag

---

### `log_warn` {: #log-warn }

Display warning message with yellow [WARN] prefix

**Source:** `oradba_install.sh`

**Arguments:**

- $* - Message text

**Returns:** 0

**Output:** Colored message to stdout

!!! info "Notes"
    Simple installer logging

---

### `log_warn` {: #log-warn }

Log warning with yellow warning sign

**Source:** `oradba_check.sh`

**Arguments:**

- $1 - Warning message

**Returns:** None

**Output:** Yellow ⚠ followed by message (suppressed in quiet mode)

!!! info "Notes"
    Increments CHECKS_WARNING counter; respects --quiet flag

---

### `main` {: #main }

Entry point and command-line argument dispatcher

**Source:** `oradba_logrotate.sh`

**Arguments:**

- $@ - Command-line arguments (see usage for options)

**Returns:** Exit code from selected operation (0 success, 1 error)

**Output:** Depends on selected operation (install/test/run/list/customize/help)

!!! info "Notes"
    Dispatches to system-wide (root) or user-mode functions; shows usage if invalid option or no args

---

### `main` {: #main }

Entry point and topic dispatcher

**Source:** `oradba_help.sh`

**Arguments:**

- $1 - Topic name (aliases/scripts/variables/config/sql/online) or empty for main help

**Returns:** 0 on success, 1 on unknown topic

**Output:** Depends on selected topic

!!! info "Notes"
    Routes to appropriate show_\*_help function; defaults to main help

---

### `main` {: #main }

Orchestrate wallet password retrieval workflow

**Source:** `get_seps_pwd.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exit code from search_wallet (0 success, 1 failure)

**Output:** Depends on mode (quiet/check/normal)

!!! info "Notes"
    Workflow: parse args → validate → load password → search wallet

---

### `main` {: #main }

Main entry point for database status display

**Source:** `dbstatus.sh`

**Arguments:**

- [OPTIONS] - Command-line options

**Returns:** 0 on success, 1 on error

**Output:** Database status information to stdout

!!! info "Notes"
    Parses arguments, validates environment, calls show_database_status
    Requires ORACLE_HOME and ORACLE_SID (or --sid option)

---

### `main` {: #main }

Parse command and dispatch to appropriate subcommand

**Source:** `oradba_setup.sh`

**Arguments:**

- Command line arguments (command + options)

**Returns:** Exit code from subcommand (0 success, 1 failure)

**Output:** Depends on selected command

!!! info "Notes"
    Commands: link-oratab, check, show-config, help; parses --force, --verbose, --help options

---

### `main` {: #main }

Orchestrate long operations monitoring workflow

**Source:** `longops.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exit code from run_monitor

**Output:** Depends on watch/filter modes

!!! info "Notes"
    Workflow: parse args → run monitor; defaults to $ORACLE_SID if no SIDs specified

---

### `main` {: #main }

Main entry point for Oracle Environment management utility

**Source:** `oradba_env.sh`

**Arguments:**

- $1 - Command (list|show|status|validate|changes|version|help)
- $@ - Command-specific options and arguments

**Returns:** 0 on success, 1 on error

**Output:** Command output to stdout, errors to stderr

!!! info "Notes"
    Dispatches to cmd_\* handler functions for each command
    Shows usage for unknown commands or help flags
    Can be sourced or executed directly

---

### `main` {: #main }

Entry point and command-line argument dispatcher

**Source:** `oradba_version.sh`

**Arguments:**

- $@ - Command-line arguments (see usage for options)

**Returns:** Depends on selected operation (0 success, 1 error, 2 update available)

**Output:** Depends on selected operation (check/verify/update-check/info/help)

!!! info "Notes"
    Defaults to version_info if no action specified; parses --verbose and --show-backup flags

---

### `main` {: #main }

Orchestrate sync-to-peers workflow

**Source:** `sync_to_peers.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exit code 0 if all syncs succeed, 1 if any fail

**Output:** Depends on verbose/quiet mode

!!! info "Notes"
    Workflow: load config → parse args → perform sync → show summary; exits 1 if failures exist

---

### `main` {: #main }

Main entry point for Oracle status display utility

**Source:** `oraup.sh`

**Arguments:**

- [OPTIONS] - Command-line flags (-h|--help, -v|--verbose, -q|--quiet)

**Returns:** 0 on success, 1 on error

**Output:** Oracle status information to stdout (unless --quiet)

!!! info "Notes"
    Quick status display for current Oracle environment
    Shows databases, listeners, and Oracle Homes status
    Part of oraenv/oraup quick environment switching workflow

---

### `main` {: #main }

Main entry point for RMAN wrapper script

**Source:** `oradba_rman.sh`

**Arguments:**

- $@ - Command-line arguments

**Returns:** 0 if all operations successful, 1-3 for errors

**Output:** Execution status and results to stdout/log

!!! info "Notes"
    Parses arguments, validates requirements, orchestrates execution
    Supports single/parallel execution, dry-run mode
    Sends notifications on completion
    Exit codes: 0=success, 1=failed, 2=invalid args, 3=critical error

---

### `main` {: #main }

Main entry point for Oracle Homes management

**Source:** `oradba_homes.sh`

**Arguments:**

- $1 - Command (list|show|add|remove|discover|validate|dedupe|export|import)
- $@ - Command-specific options and arguments

**Returns:** 0 on success, 1 on error

**Output:** Command output to stdout, errors to stderr

!!! info "Notes"
    Dispatches to appropriate command handler function
    Shows usage if no command or -h/--help provided

---

### `main` {: #main }

Main entry point for extension management tool

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Command (add|create|list|info|validate|validate-all|discover|paths|enabled|disabled|enable|disable|help)
- $@ - Command-specific arguments

**Returns:** 0 on success, 1 on error

**Output:** Command output to stdout, errors to stderr

!!! info "Notes"
    Dispatcher to cmd_\* handler functions
    Shows usage for unknown commands or help flags

---

### `main` {: #main }

Entry point and command-line argument dispatcher

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $@ - Command-line arguments (see usage for options)

**Returns:** 0 on success, 1 on error

**Output:** Depends on selected operation (install/generate/test/list/validate/backup/setup)

!!! info "Notes"
    Dispatches to appropriate function based on first argument; shows usage if no args

---

### `main` {: #main }

Orchestrate sync-from-peers workflow

**Source:** `sync_from_peers.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exit code 0 if all syncs succeed, 1 if any fail

**Output:** Depends on verbose/quiet mode

!!! info "Notes"
    Workflow: load config → parse args → perform sync → show summary; exits 1 if failures exist

---

### `migrate_config_files` {: #migrate-config-files }

Move SQL\*Net config files from source to centralized target directory

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - Source directory path, $2 - Target directory path

**Returns:** 0 (always succeeds)

**Output:** Success/warning messages for each file operation, final count

!!! info "Notes"
    Handles sqlnet.ora, tnsnames.ora, ldap.ora, listener.ora; backs up before moving

---

### `monitor_longops` {: #monitor-longops }

Query v$session_longops for a specific SID and display results

**Source:** `longops.sh`

**Arguments:**

- $1 - Oracle SID

**Returns:** 0 on success

**Output:** Formatted table with operation name, user, progress%, elapsed/remaining time, message to stdout

!!! info "Notes"
    Applies OPERATION_FILTER and SHOW_ALL filters; calculates elapsed/remaining minutes

---

### `open_all_pdbs` {: #open-all-pdbs }

Open all pluggable databases in a CDB

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Database SID (must be CDB)

**Returns:** None (always succeeds)

**Output:** Status messages via oradba_log, SQL output to ${LOGFILE}

!!! info "Notes"
    Executes ALTER PLUGGABLE DATABASE ALL OPEN; checks for failures; warns if some PDBs fail

---

### `oradba_env_output_divider` {: #oradba-env-output-divider }

Print a divider line

**Source:** `oradba_env_output.sh`

---

### `oradba_env_output_kv` {: #oradba-env-output-kv }

Print a label/value pair with consistent alignment

**Source:** `oradba_env_output.sh`

**Arguments:**

- $1 - Label
- $2 - Value
- $3 - Force output even if value is empty (true/false)

---

### `oradba_env_output_print_home_section` {: #oradba-env-output-print-home-section }

Print the home/environment section

**Source:** `oradba_env_output.sh`

**Arguments:**

- $1 - ORACLE_BASE
- $2 - ORACLE_HOME
- $3 - TNS_ADMIN
- $4 - DATASAFE_HOME
- $5 - JAVA_HOME
- $6 - ORACLE_VERSION
- $7 - PRODUCT_TYPE

---

### `oradba_env_output_resolve_oracle_base` {: #oradba-env-output-resolve-oracle-base }

Resolve ORACLE_BASE for output (never empty)

**Source:** `oradba_env_output.sh`

**Arguments:**

- $1 - ORACLE_HOME

**Output:** ORACLE_BASE string

---

### `parse_args` {: #parse-args }

Parse command line arguments and validate required parameters

**Source:** `get_seps_pwd.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exits if validation fails, otherwise returns 0

**Output:** Error message to stderr if connect string missing

!!! info "Notes"
    Sets global vars CONNECT_STRING, CHECK, QUIET, DEBUG, WALLET_DIR

---

### `parse_args` {: #parse-args }

Parse command line arguments and set mode flags

**Source:** `longops.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exits on unknown option

**Output:** Error messages to stderr for invalid options

!!! info "Notes"
    Sets OPERATION_FILTER, SHOW_ALL, WATCH_MODE, WATCH_INTERVAL, SID_LIST globals

---

### `parse_args` {: #parse-args }

Parse command line arguments and validate required parameters

**Source:** `sync_to_peers.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exits on validation failure

**Output:** Error messages to stderr

!!! info "Notes"
    Sets DRYRUN, VERBOSE, DEBUG, DELETE, QUIET, PEER_HOSTS, REMOTE_BASE, SOURCE; validates source exists

---

### `parse_args` {: #parse-args }

Parse command line arguments and validate required parameters

**Source:** `sync_from_peers.sh`

**Arguments:**

- Command line arguments (passed as "$@")

**Returns:** Exits on validation failure

**Output:** Error messages to stderr

!!! info "Notes"
    Validates -p (source peer) and source path required; sets REMOTE_PEER, SOURCE, PEER_HOSTS

---

### `parse_arguments` {: #parse-arguments }

Parse command-line arguments

**Source:** `oradba_dbclone.sh`

**Arguments:**

- $@ - All command-line arguments

**Returns:** 0 on success, exits RC_USAGE on error

**Output:** None (sets global variables)

---

### `parse_arguments` {: #parse-arguments }

Parse the subcommand and its options

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $@ - Command line arguments

**Returns:** 0 on success, exits with RC_USAGE on invalid input

**Output:** Error messages to log

!!! info "Notes"
    Options are accepted only where they make sense: --sid is not a
    render option, --days only belongs to collect.

---

### `parse_arguments` {: #parse-arguments }

Parse command-line arguments

**Source:** `oradba_datapatch.sh`

**Arguments:**

- $@ - All command-line arguments

**Returns:** 0 on success, exits RC_USAGE on error

**Output:** None (sets global variables)

---

### `parse_arguments` {: #parse-arguments }

Parse command-line arguments

**Source:** `oradba_dbca.sh`

**Arguments:**

- $@ - All command-line arguments

**Returns:** 0 on success, 1 on error

**Output:** None (sets global variables)

---

### `parse_bool` {: #parse-bool }

Normalise a boolean switch value

**Source:** `oradba_dbca.sh`

**Arguments:**

- $1 - Name of the switch (for the error message)
- $2 - Value

**Returns:** 0 on a known value, 1 on anything else

**Output:** "true" or "false" to stdout

!!! info "Notes"
    Accepts true|false|yes|no|1|0 in any case. An unknown value is an
    error, never a silent default.

---

### `parse_oracle_home` {: #parse-oracle-home }

Parse Oracle Home configuration entry from oradba_homes.conf

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Oracle Home name or alias to parse

**Returns:** 0 - Successfully parsed

**Output:** Space-separated values: name alias type path version

!!! info "Notes"
    Example: read -r oh_name oh_alias oh_type oh_path oh_version \< \<(parse_oracle_home "ora19")
    Returns: "ora19 19c database /u01/app/oracle/product/19.3.0/dbhome_1 19.3.0"

---

### `parse_oratab` {: #parse-oratab }

Parse oratab file to get Oracle home path for a SID

**Source:** `oradba_database_discovery.sh`

**Arguments:**

- $1 - Oracle SID to look up
- $2 - (Optional) Path to oratab file (defaults to get_oratab_path)

**Returns:** 0 if SID found, 1 if not found or error

**Output:** Oracle home path for the specified SID

!!! info "Notes"
    Skips comment lines and dummy entries (:D flag)

---

### `perform_sync` {: #perform-sync }

Execute rsync to each peer host

**Source:** `sync_to_peers.sh`

**Arguments:**

- None (uses global SOURCE, PEER_HOSTS, REMOTE_BASE, RSYNC_OPTS)

**Returns:** 0 if all syncs succeed, 1 if any fails

**Output:** Status messages via oradba_log; rsync output if verbose

!!! info "Notes"
    Skips local host; converts to absolute paths; tracks success/failure arrays

---

### `perform_sync` {: #perform-sync }

Two-phase sync: pull from source peer to local, then push to all other peers

**Source:** `sync_from_peers.sh`

**Arguments:**

- None (uses global REMOTE_PEER, SOURCE, PEER_HOSTS, REMOTE_BASE, RSYNC_OPTS)

**Returns:** 0 if all syncs succeed, 1 if phase 1 or any phase 2 sync fails

**Output:** Status messages via oradba_log; rsync output if verbose

!!! info "Notes"
    Phase 1: pull from REMOTE_PEER; Phase 2: push to peers (excluding source and self)

---

### `perform_update` {: #perform-update }

Pre-checks and backup for an update of an existing installation

**Source:** `oradba_install.sh`

**Arguments:**

- None (uses global variables)

**Returns:** 0 on success; exits 0 when already up to date, 1 on failure

**Output:** Update progress and status to stdout

!!! info "Notes"
    Sets the globals UPDATE_VERSION_CHECKED, BACKUP_DIR and CONFIG_DIR.
    Must be called directly, not in a command substitution: its exit
    calls have to end the installer (#224).
    Does not remove the installation - that happens in the main flow
    only after the new version was extracted successfully. A failure
    after the backup triggers the restore in cleanup().

---

### `persist_discovered_instances` {: #persist-discovered-instances }

Write auto-discovered instances to oratab file with fallback

**Source:** `oradba_database_discovery.sh`

**Arguments:**

- $1 - Discovered oratab entries (multi-line string)
- $2 - Target oratab file (optional, defaults to ORATAB_FILE)

**Returns:** 0 - Successfully persisted

**Output:** Appends entries to oratab, logs warnings/info

!!! info "Notes"
    - Tries system oratab first (e.g., /etc/oratab)
    - Falls back to local oratab if permission denied
    - Checks for duplicates before adding
    - Updates ORATAB_FILE if fallback used
    Example: persist_discovered_instances "$discovered_data"

---

### `post_config` {: #post-config }

Post steps of the Oracle container images

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** Status messages to log

!!! info "Notes"
    local_listener='' (register with the default listener on 1521),
    open all PDBs and SAVE STATE, tnsnames aliases for SID and PDB in
    the TNS_ADMIN of the home (orabasehome for read-only homes).

---

### `prepare_dbt` {: #prepare-dbt }

Render the dbt template and the dbt-specific placeholders

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** None (sets DBT_FILE, DB_OPTIONS, INIT_PARAMS, GDB_NAME, NUMBER_PDBS)

---

### `preserve_runtime_files` {: #preserve-runtime-files }

Preserve runtime-generated files before installation overwrite

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path
- $2 - Temporary preserve directory path

**Returns:** 0 always

**Output:** Logs preserved files

!!! info "Notes"
    Protects runtime-managed and user config files from payload overwrite:
    .install_info, etc/oradba.conf, etc/oradba_homes.conf,
    etc/oratab, etc/sid.dummy.conf, templates/etc/oratab.example
    sensitive runtime files in etc/ and `extensions/*/etc/`
    (`*.b64`, `*.pem`, `*.key`, `*.crt`, `*_customer.conf`)
    per-SID configs (`sid.*.conf`) EXCEPT the shipped sid._DEFAULT_.conf
    and ALL symlinks in etc/ (symlinks are always user-created)
    Single preserve path for both embedded and --github update flows.
    Framework configs (oradba_core.conf, oradba_standard.conf) are
    deliberately NOT preserved - the payload must win for those, and
    local overrides belong in `*_customer.conf`. sid._DEFAULT_.conf is the
    only shipped sid file, so every other `sid.*.conf` is user-created and
    was silently lost on --update before this was added.

---

### `print_message` {: #print-message }

Print colored message to stdout

**Source:** `oradba_logrotate.sh`

**Arguments:**

- $1 - Color code (RED/GREEN/YELLOW), $2 - Message text

**Returns:** None

**Output:** Colored message followed by NC (no color) reset

!!! info "Notes"
    Uses echo -e for ANSI color codes

---

### `process_template` {: #process-template }

Process RMAN script template with tag substitution

**Source:** `oradba_rman.sh`

**Arguments:**

- $1 - Input template file path
- $2 - Output file path
- $3 - Number of channels (optional)
- $4 - Format pattern (optional)
- $5 - Backup tag (optional)
- $6 - Compression level (optional)
- $7 - Backup path (optional)

**Returns:** 0 on success, 1 on error

**Output:** Processed script to output file, status to log

!!! info "Notes"
    Replaces template tags: \<ALLOCATE_CHANNELS\>, \<FORMAT\>, \<TAG\>, etc.
    Supports tablespaces, datafiles, PDB selections
    Handles FRA vs explicit backup paths

---

### `profile_has_oradba` {: #profile-has-oradba }

Check if profile already has OraDBA integration

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Profile file path

**Returns:** 0 if integrated, 1 otherwise

**Output:** None

!!! info "Notes"
    Checks for OraDBA marker comment or oraenv.sh source
    Prevents duplicate profile entries

---

### `prompt_oracle_base` {: #prompt-oracle-base }

Interactively prompt for Oracle Base directory if not specified

**Source:** `oradba_install.sh`

**Arguments:**

- None (sets global ORACLE_BASE_PARAM)

**Returns:** 0 on success, 1 on error

**Output:** Prompt and validation messages to stdout

!!! info "Notes"
    Skipped if ORACLE_BASE_PARAM set, silent mode, or ORACLE_BASE detected
    Validates absolute path and parent directory permissions
    Default: /opt/oracle

---

### `remove_home` {: #remove-home }

Remove an Oracle Home from configuration

**Source:** `oradba_homes.sh`

---

### `resolve_datasafe_env` {: #resolve-datasafe-env }

Resolve Data Safe environment paths for display

**Source:** `oradba_env.sh`

**Arguments:**

- $1 - Data Safe base install path

**Output:** install_dir|oracle_home|tns_admin|java_home

---

### `resolve_default_tns_admin` {: #resolve-default-tns-admin }

Resolve non-DataSafe TNS_ADMIN for display

**Source:** `oradba_env.sh`

**Arguments:**

- $1 - Oracle Home path

**Output:** TNS_ADMIN path (may be empty)

---

### `resolve_oracle_base` {: #resolve-oracle-base }

Return ORACLE_BASE, or the convention default when it is unset

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** ORACLE_BASE path to stdout; WARN to stderr when the default is used

!!! info "Notes"
    Default ${ORADBA_DEFAULT_ORACLE_BASE:-/u00/app/oracle} per the
    conventions page (#225); standalone script, so no oradba_common.sh

---

### `resolve_oracle_base` {: #resolve-oracle-base }

Return ORACLE_BASE, or the convention default when it is unset

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** ORACLE_BASE path to stdout; WARN to stderr when the default is used

!!! info "Notes"
    Default ${ORADBA_DEFAULT_ORACLE_BASE:-/u00/app/oracle} per the
    conventions page (#225); standalone script, so no oradba_common.sh

---

### `resolve_oracle_home_name` {: #resolve-oracle-home-name }

Resolve Oracle Home alias to actual NAME from oradba_homes.conf

**Source:** `oradba_home_discovery.sh`

**Arguments:**

- $1 - Name or alias to resolve

**Returns:** 0 on success, 1 if not found or error

**Output:** Actual Oracle Home NAME (or original if not found)

!!! info "Notes"
    Checks both NAME and ALIAS_NAME columns in oradba_homes.conf

---

### `resolve_profile_home` {: #resolve-profile-home }

Resolve the home directory whose profile OraDBA should be wired into

**Source:** `oradba_install.sh`

**Arguments:**

- None (uses PROFILE_USER)

**Returns:** 0 if a home directory was resolved, 1 otherwise

**Output:** Home directory path to stdout; diagnostics to stderr via log_\*

!!! info "Notes"
    Without --profile-user this is ${HOME}, which is correct when the
    installer runs as the Oracle user - the intended way to install.
    When the installer runs under sudo/become (Ansible does), ${HOME} is
    /root and the Oracle user's profile is never touched, so oradba is
    installed but not available interactively. --profile-user names the
    real target. getent is used where present; macOS has no getent, so
    `eval echo ~user` is the fallback.

---

### `resolve_sha256_cmd` {: #resolve-sha256-cmd }

Select the SHA-256 tool for checksum verification

**Source:** `oradba_version.sh`

**Arguments:**

- None

**Returns:** 0 when a tool was found, 1 otherwise

**Output:** Sets global array SHA256_CMD; error message when no tool exists

!!! info "Notes"
    sha256sum, else shasum -a 256 (macOS). Without either the check
    reported "FAILED" with 0 issues - the missing tool is named now.

---

### `restore_from_backup` {: #restore-from-backup }

Restore installation from backup directory

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path
- $2 - Backup directory path

**Returns:** 0 on success, 1 on failure

**Output:** Restore status to stdout

!!! info "Notes"
    Removes failed installation first
    Renames backup directory back to original location
    Used for rollback if update fails

---

### `restore_runtime_files` {: #restore-runtime-files }

Restore preserved runtime-generated files after installation copy

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path
- $2 - Temporary preserve directory path

**Returns:** 0 always

**Output:** Logs restored files

---

### `run_as_oracle` {: #run-as-oracle }

Execute oradba_services.sh as Oracle user with sudo/su

**Source:** `oradba_services_root.sh`

**Arguments:**

- $1 - Action (start|stop|restart|status)

**Returns:** Exit code from services script

**Output:** Status messages via oradba_log; service script output

!!! info "Notes"
    Uses 'su - ${ORACLE_USER}' to execute; passes --force flag

---

### `run_clone` {: #run-clone }

Delegate template type clone to oradba_dbclone.sh duplicate

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** Exit code of oradba_dbclone.sh

**Output:** Output of oradba_dbclone.sh

!!! info "Notes"
    The password goes over stdin, not argv.

---

### `run_dbca` {: #run-dbca }

Execute DBCA with response file

**Source:** `oradba_dbca.sh`

**Arguments:**

- $1 - Response file path

**Returns:** 0 on success, 1 on error

**Output:** DBCA output to stdout and log

---

### `run_monitor` {: #run-monitor }

Execute monitoring for all specified SIDs (single shot or watch mode)

**Source:** `longops.sh`

**Arguments:**

- None (uses global SID_LIST, ORACLE_SID, WATCH_MODE, WATCH_INTERVAL)

**Returns:** 0 on success, 1 if no SID specified

**Output:** Monitoring results for each SID to stdout

!!! info "Notes"
    Watch mode clears screen and loops with WATCH_INTERVAL; sources oraenv per SID

---

### `run_preflight_checks` {: #run-preflight-checks }

Execute all pre-installation validation checks

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation directory path

**Returns:** 0 if all checks pass, 1 on failure

**Output:** Check results and status to stdout

!!! info "Notes"
    Runs: required tools, optional tools, disk space, permissions
    Stops installation if critical checks fail
    Optional tool checks only warn, don't block

---

### `run_prereq` {: #run-prereq }

Run datapatch -prereq and classify the queue

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** 0 when classified, RC_FAILED when datapatch failed or the queue

**Output:** None (sets OUTSTANDING)

---

### `run_rman` {: #run-rman }

Run an RMAN script against the target or the auxiliary instance

**Source:** `oradba_dbclone.sh`

**Arguments:**

- $1 - "target" or "auxiliary"
- $2 - RMAN commands

**Returns:** rman exit code

**Output:** RMAN output to stdout and the log file

---

### `run_user` {: #run-user }

Run logrotate manually with user-specific configurations (non-root)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if not initialized or logrotate missing

**Output:** Processing status for each config, state file location

!!! info "Notes"
    Uses ~/.oradba/logrotate/state/logrotate.status for tracking; requires --install-user first

---

### `search_wallet` {: #search-wallet }

Search wallet for connect string and retrieve password

**Source:** `get_seps_pwd.sh`

**Arguments:**

- None (uses global CONNECT_STRING)

**Returns:** 0 if found, 1 if not found

**Output:** Password (quiet mode) or status messages (normal mode) to stdout

!!! info "Notes"
    Case-insensitive search; supports check mode (verify only) and quiet mode (password only)

---

### `send_notification` {: #send-notification }

Send email notification on success or failure

**Source:** `oradba_rman.sh`

**Arguments:**

- $1 - Status ("SUCCESS" or "FAILURE")

**Returns:** 0 on success, 1 if mail command unavailable

**Output:** Email sent to configured address

!!! info "Notes"
    Respects RMAN_NOTIFY_ON_SUCCESS and RMAN_NOTIFY_ON_ERROR flags
    Includes script log path, SID lists, and execution summary
    Requires mail command (sendmail/mailx)

---

### `set_environment` {: #set-environment }

Set ORACLE_SID and find the Oracle Home

**Source:** `oradba_dbclone.sh`

**Arguments:**

- $1 - SID

**Returns:** 0 on success, 1 when no usable home is found

**Output:** Messages to log

!!! info "Notes"
    oradba_set_sid_env keeps a given ORACLE_HOME when the SID is
    not in oratab - the new SID of a duplicate never is.

---

### `set_environment` {: #set-environment }

Set the Oracle environment for DB_SID

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 when no usable home is found

**Output:** Messages to log

!!! info "Notes"
    oradba_set_sid_env: oraenv.sh when the SID is in oratab, the
    given ORACLE_HOME otherwise (container without oratab entry yet).

---

### `set_install_info` {: #set-install-info }

Set installation metadata key-value pair

**Source:** `oradba_version_metadata.sh`

**Arguments:**

- $1 - Metadata key
- $2 - Metadata value

**Returns:** 0 - Key-value set successfully

**Output:** None

!!! info "Notes"
    Uses lowercase keys without quotes for consistency with installer.
    Example: set_install_info "install_date" "2026-01-14"

---

### `set_listener_env` {: #set-listener-env }

Set Oracle environment for listener operations (ORACLE_HOME, PATH, TNS_ADMIN)

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- $1 - Listener name (currently unused, reserved for future)

**Returns:** 0 on success, 1 if cannot determine Oracle Home

**Output:** None (sets environment variables)

!!! info "Notes"
    Gets Oracle Home from get_first_oracle_home; exports ORACLE_HOME, PATH, TNS_ADMIN

---

### `set_prefix_ownership` {: #set-prefix-ownership }

Hand the installed tree to the user who will actually run it

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation prefix directory

**Returns:** 0 on success or when nothing needs doing, 1 if ownership could not

**Output:** Status via log_\*

!!! info "Notes"
    Only acts when --profile-user is given AND the installer runs as
    root. Without this an Ansible `become: true` run leaves the whole
    prefix root-owned and the Oracle user cannot write its own logs -
    the same root cause as the root-owned /var/log/oracle. Never fails
    silently: if chown does not work, that is reported, because a silent
    skip looks exactly like a successful install.

---

### `setup_all_tns_admin` {: #setup-all-tns-admin }

Setup centralized TNS_ADMIN for all databases listed in oratab

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None (reads from ${ORATAB} or /etc/oratab)

**Returns:** 0 if all succeeded, 1 if any errors or oratab missing

**Output:** Progress for each database, final summary with success/error counts

!!! info "Notes"
    Skips ASM (+*) and agent entries; processes regular database SIDs only

---

### `setup_connector_environment` {: #setup-connector-environment }

Set up environment variables for a specific connector

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Connector name, $2 - Connector home path

**Returns:** 0 on success, 1 on failure

**Output:** Exports ORACLE_HOME, LD_LIBRARY_PATH, TNS_ADMIN, DATASAFE_HOME

!!! info "Notes"
    Must be called before any plugin operations for the connector.
    Sets up the complete Oracle environment including library paths.

---

### `setup_tns_admin` {: #setup-tns-admin }

Complete setup of centralized TNS_ADMIN structure for one database

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - ORACLE_SID (defaults to env var), $2 - ORACLE_HOME (defaults to env var)

**Returns:** 0 on success, 1 if SID/ORACLE_BASE missing or creation fails

**Output:** Progress messages, TNS_ADMIN path, profile export suggestion

!!! info "Notes"
    Orchestrates: structure creation, file migration, path updates, symlinks; exports TNS_ADMIN

---

### `should_log` {: #should-log }

Determine if a log message should be displayed based on level and mode

**Source:** `get_seps_pwd.sh`

**Arguments:**

- $1 - Log level (DEBUG/INFO/ERROR)

**Returns:** 0 if should log, 1 if should suppress

**Output:** None

!!! info "Notes"
    Suppresses DEBUG if DEBUG=false; suppresses all if QUIET=true

---

### `should_log` {: #should-log }

Determine if a log message should be displayed based on level and mode

**Source:** `sync_to_peers.sh`

**Arguments:**

- $1 - Log level (DEBUG/INFO/WARN/ERROR)

**Returns:** 0 if should log, 1 if should suppress

**Output:** None

!!! info "Notes"
    Suppresses non-ERROR if QUIET=true; suppresses DEBUG if DEBUG=false

---

### `should_log` {: #should-log }

Determine if a log message should be displayed based on level and mode

**Source:** `sync_from_peers.sh`

**Arguments:**

- $1 - Log level (DEBUG/INFO/WARN/ERROR)

**Returns:** 0 if should log, 1 if should suppress

**Output:** None

!!! info "Notes"
    Suppresses non-ERROR if QUIET=true; suppresses DEBUG if DEBUG=false

---

### `should_show_listener_section` {: #should-show-listener-section }

Check if listener section should be displayed using plugin system

**Source:** `oraup.sh`

**Arguments:**

- $1 - Process list (from get_process_list)
- $2+ - Array of database homes

**Returns:** 0 if section should be shown, 1 otherwise

!!! info "Notes"
    Uses plugin_should_show_listener() from database plugin

---

### `show_alias_help` {: #show-alias-help }

Display comprehensive alias reference documentation

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Alias help from ${ORADBA_BASE}/doc/alias_help.txt with navigation info

!!! info "Notes"
    Shows full alias list with usage; provides links to online docs and alih/alig commands

---

### `show_config_help` {: #show-config-help }

Display configuration system documentation and current settings

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Config hierarchy, file locations, precedence order, current values, examples

!!! info "Notes"
    Shows config system structure; explains override mechanism; provides edit commands

---

### `show_home` {: #show-home }

Show detailed information about an Oracle Home

**Source:** `oradba_homes.sh`

---

### `show_installed_extensions` {: #show-installed-extensions }

Display list of all installed extensions with status indicators

**Source:** `oradba_version.sh`

**Arguments:**

- None (sources lib/extensions.sh)

**Returns:** 0 (always succeeds)

**Output:** Table NAME/VERSION/PRIORITY/STATUS matching oradba_extension.sh list format

!!! info "Notes"
    Sorted by priority; checksum indicator (✓/✗) for enabled extensions

---

### `show_inventory` {: #show-inventory }

Show home patches against DBA_REGISTRY_SQLPATCH (information)

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** 0

**Output:** Patch lines to stdout

!!! info "Notes"
    Not every home patch has a SQL part (JDK, OPatch-only fixes), so a
    home patch missing in the registry is shown, not judged.

---

### `show_main_help` {: #show-main-help }

Display main OraDBA help menu with topic overview

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Formatted help menu (usage, topics, quick help, documentation, examples)

!!! info "Notes"
    Entry point for help system; shows available topics and resources

---

### `show_online_help` {: #show-online-help }

Open online OraDBA documentation in default browser

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (always succeeds)

**Output:** Status message and URL

!!! info "Notes"
    Tries open (macOS), xdg-open (Linux), then fallback to URL display

---

### `show_oracle_home_status` {: #show-oracle-home-status }

Display Oracle Home environment info for non-database homes

**Source:** `oradba_env_output.sh`

---

### `show_oracle_status` {: #show-oracle-status }

Display comprehensive Oracle status overview

**Source:** `oraup.sh`

---

### `show_oracle_status_registry` {: #show-oracle-status-registry }

Display Oracle status using registry API (Phase 1)

**Source:** `oraup.sh`

**Arguments:**

- Array of installation objects from registry

!!! info "Notes"
    Uses plugin system for product-specific behavior
    Implements batch process detection and parallel status checks

---

### `show_scripts_help` {: #show-scripts-help }

List all available OraDBA scripts with descriptions

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Formatted list of scripts from ${ORADBA_BIN_DIR} with extracted purpose lines

!!! info "Notes"
    Extracts purpose from script headers; shows SQL script location; provides usage info

---

### `show_services` {: #show-services }

List all installed oracle_datasafe_\* systemd service units

**Source:** `oradba_dsctl.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if systemctl not available

**Output:** Table of service name, state, and registry alias

!!! info "Notes"
    Maps connector directory back to registry alias where possible

---

### `show_sql_help` {: #show-sql-help }

Display SQL\*Plus scripts help and location info

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** SQL script location, usage within SQL\*Plus, online documentation link

!!! info "Notes"
    Brief help; directs to oh.sql help within SQL\*Plus for comprehensive info

---

### `show_status` {: #show-status }

Display current status of a database instance

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Database SID

**Returns:** 0 on success, 1 if environment sourcing fails

**Output:** One line: "SID: STATUS" or "SID: NOT RUNNING"

!!! info "Notes"
    Queries v$instance for status (OPEN/MOUNTED/etc.); sources environment per SID

---

### `show_status` {: #show-status }

Display status of specified listener

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- $1 - Listener name

**Returns:** 0 on success, 1 if failed to set environment

**Output:** Status output from lsnrctl status

!!! info "Notes"
    Uses lsnrctl status to display listener information

---

### `show_status` {: #show-status }

Show status of all Oracle services (databases and listeners)

**Source:** `oradba_services.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** Combined status output from oradba_dbctl.sh and oradba_lsnrctl.sh

!!! info "Notes"
    Calls oradba_dbctl.sh status and oradba_lsnrctl.sh status

---

### `show_status` {: #show-status }

Display current status of a connector

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Connector name, $2 - Connector home path

**Returns:** 0 on success, 1 on error

**Output:** One line: "NAME: STATUS"

!!! info "Notes"
    Uses plugin_check_status from datasafe_plugin if available

---

### `show_summary` {: #show-summary }

Display synchronization results summary

**Source:** `sync_to_peers.sh`

**Arguments:**

- None (uses global SYNC_SUCCESS, SYNC_FAILURE, VERBOSE, QUIET)

**Returns:** None

**Output:** Success/failure counts and lists to stdout (if verbose mode)

!!! info "Notes"
    Shows local host, successful peers, failed peers; only in verbose mode

---

### `show_summary` {: #show-summary }

Display two-phase synchronization results summary

**Source:** `sync_from_peers.sh`

**Arguments:**

- None (uses global REMOTE_PEER, SYNC_SUCCESS, SYNC_FAILURE, VERBOSE, QUIET)

**Returns:** None

**Output:** Source peer, local host, successful/failed syncs to stdout (if verbose)

!!! info "Notes"
    Shows phase 1 source and phase 2 distribution results; only in verbose mode

---

### `show_templates` {: #show-templates }

Display available DBCA templates

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success

**Output:** List of available templates to stdout

---

### `show_usage` {: #show-usage }

Display usage information

**Source:** `oraup.sh`

---

### `show_usage` {: #show-usage }

Display usage information

**Source:** `oradba_homes.sh`

---

### `show_variables_help` {: #show-variables-help }

Display currently set environment variables (ORADBA_\* and Oracle)

**Source:** `oradba_help.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Formatted lists of ORADBA_\* and Oracle variables with descriptions of key vars

!!! info "Notes"
    Shows active environment; explains key configuration variables

---

### `show_version` {: #show-version }

Display script version information

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 (always succeeds)

**Output:** Script name, version string, and OraDBA project description

!!! info "Notes"
    Uses SCRIPT_NAME and SCRIPT_VERSION constants

---

### `start_all` {: #start-all }

Start all Oracle services in configured order

**Source:** `oradba_services.sh`

**Arguments:**

- None (uses STARTUP_ORDER from config)

**Returns:** 0 if all succeeded, 1 if any failures

**Output:** Log messages for each service startup, final summary

!!! info "Notes"
    Processes STARTUP_ORDER (default: listener,database); tracks success/failure counts

---

### `start_connector` {: #start-connector }

Start a Data Safe connector instance

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Connector name, $2 - Connector home path

**Returns:** 0 on success, 1 on failure

**Output:** Status messages via oradba_log

!!! info "Notes"
    Uses cmctl startup command; checks if already running first

---

### `start_database` {: #start-database }

Start an Oracle database instance

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Database SID

**Returns:** 0 on success, 1 on failure

**Output:** Status messages via oradba_log, SQL output to ${LOGFILE}

!!! info "Notes"
    Sources environment for SID; checks if already running; executes STARTUP; optionally opens PDBs

---

### `start_databases` {: #start-databases }

Start Oracle databases using oradba_dbctl.sh

**Source:** `oradba_services.sh`

**Arguments:**

- None (uses FORCE_MODE, DB_OPTIONS, SPECIFIC_DBS from config)

**Returns:** 0 on success, 1 on failure

**Output:** Log messages with command execution and results

!!! info "Notes"
    Constructs oradba_dbctl.sh start command with options

---

### `start_listener` {: #start-listener }

Start specified Oracle listener

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- $1 - Listener name

**Returns:** 0 on success, 1 if failed to set env or start

**Output:** Log messages; lsnrctl output redirected to LOGFILE

!!! info "Notes"
    Checks if already running first; uses lsnrctl start

---

### `start_listeners` {: #start-listeners }

Start Oracle listeners using oradba_lsnrctl.sh

**Source:** `oradba_services.sh`

**Arguments:**

- None (uses FORCE_MODE, LSNR_OPTIONS, SPECIFIC_LISTENERS from config)

**Returns:** 0 on success, 1 on failure

**Output:** Log messages with command execution and results

!!! info "Notes"
    Constructs oradba_lsnrctl.sh command with options; respects force mode

---

### `stop_all` {: #stop-all }

Stop all Oracle services in configured order

**Source:** `oradba_services.sh`

**Arguments:**

- None (uses SHUTDOWN_ORDER from config)

**Returns:** 0 if all succeeded, 1 if any failures

**Output:** Log messages for each service shutdown, final summary

!!! info "Notes"
    Processes SHUTDOWN_ORDER (default: database,listener); tracks success/failure counts

---

### `stop_connector` {: #stop-connector }

Stop a Data Safe connector instance with timeout and fallback

**Source:** `oradba_dsctl.sh`

**Arguments:**

- $1 - Connector name, $2 - Connector home path

**Returns:** 0 on success, 1 on failure

**Output:** Status messages via oradba_log

!!! info "Notes"
    Uses cmctl shutdown command; attempts graceful shutdown with timeout

---

### `stop_database` {: #stop-database }

Stop an Oracle database instance with timeout and fallback

**Source:** `oradba_dbctl.sh`

**Arguments:**

- $1 - Database SID

**Returns:** 0 on success, 1 on failure

**Output:** Status messages via oradba_log, SQL output to ${LOGFILE}

!!! info "Notes"
    Tries SHUTDOWN IMMEDIATE with ${SHUTDOWN_TIMEOUT}; falls back to SHUTDOWN ABORT on timeout

---

### `stop_databases` {: #stop-databases }

Stop Oracle databases using oradba_dbctl.sh

**Source:** `oradba_services.sh`

**Arguments:**

- None (uses FORCE_MODE, DB_OPTIONS, SPECIFIC_DBS from config)

**Returns:** 0 on success, 1 on failure

**Output:** Log messages with command execution and results

!!! info "Notes"
    Constructs oradba_dbctl.sh stop command with options

---

### `stop_listener` {: #stop-listener }

Stop specified Oracle listener

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- $1 - Listener name

**Returns:** 0 on success, 1 if failed to set env or stop

**Output:** Log messages; lsnrctl output redirected to LOGFILE

!!! info "Notes"
    Checks if running first; uses lsnrctl stop

---

### `stop_listeners` {: #stop-listeners }

Stop Oracle listeners using oradba_lsnrctl.sh

**Source:** `oradba_services.sh`

**Arguments:**

- None (uses FORCE_MODE, LSNR_OPTIONS, SPECIFIC_LISTENERS from config)

**Returns:** 0 on success, 1 on failure

**Output:** Log messages with command execution and results

!!! info "Notes"
    Constructs oradba_lsnrctl.sh stop command with options

---

### `substitute_variables` {: #substitute-variables }

Substitute template variables with actual values

**Source:** `oradba_dbca.sh`

**Arguments:**

- $1 - Input template file path
- $2 - Output response file path

**Returns:** 0 on success, 1 on error

**Output:** Generated response file

!!! info "Notes"
    Replacement strings are quoted so that '&' in a password is taken
    literally (bash 5.2 patsub_replacement).

---

### `test_item` {: #test-item }

Execute a single validation test and track results

**Source:** `oradba_validate.sh`

**Arguments:**

- $1 - Test name (description)
- $2 - Test command to execute
- $3 - Test type (required|optional, default: required)

**Returns:** 0 if test passes, 1 if test fails

**Output:** Test result with checkmark/X/warning (if verbose or failed)

!!! info "Notes"
    Updates global counters TOTAL, PASSED, FAILED, WARNINGS
    Optional tests show warning symbol instead of failure

---

### `test_logrotate` {: #test-logrotate }

Test logrotate configurations in dry-run mode (no actual rotation)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 if configs found, 1 if none found

**Output:** Dry-run results for each config (logrotate -d, last 30 lines)

!!! info "Notes"
    Uses logrotate -d for debug/dry-run; safe to run without root

---

### `test_tnsalias` {: #test-tnsalias }

Test TNS alias connectivity using tnsping and display entry details

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - TNS alias name

**Returns:** 0 on success (always returns 0, shows results only)

**Output:** Tnsping results (if available) and TNS entry from tnsnames.ora

!!! info "Notes"
    Uses tnsping for connectivity test (3 attempts), then displays full alias definition

---

### `uninstall_logrotate` {: #uninstall-logrotate }

Remove OraDBA logrotate configurations from system directory (requires root)

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 if not root

**Output:** Removal progress for each config, final count

!!! info "Notes"
    Removes oradba\* and oracle-* files from /etc/logrotate.d

---

### `update_extension` {: #update-extension }

Update existing extension with backup of modified files

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension path (existing installation)
- $2 - New content directory (extracted from tarball)

**Returns:** 0 on success, 1 on failure

**Output:** Update status to stdout

!!! info "Notes"
    Creates timestamped backup of entire extension
    Creates .save backups of modified files (based on checksums)
    Also preserves user-added files (*.conf not in checksum)
    Restores all preserved files after copying new content
    Similar to RPM update behavior for configs

---

### `update_profile` {: #update-profile }

Add OraDBA auto-loading to shell profile

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Installation prefix directory

**Returns:** 0 on success, 1 on error

**Output:** Profile update status and manual instructions to stdout

!!! info "Notes"
    Interactive prompt if TTY available (unless --silent or --update-profile)
    Creates backup of profile before modification
    Adds oraenv.sh sourcing and oraup.sh status display
    Respects UPDATE_PROFILE variable (yes/no/auto)
    Exports ORADBA_AUTO_DISCOVER_ORATAB=true if ENABLE_ORATAB_DISCOVERY is set
    Exports ORADBA_AUTO_DISCOVER_PRODUCTS=true if ENABLE_PRODUCT_DISCOVERY is set

---

### `update_sqlnet_paths` {: #update-sqlnet-paths }

Update sqlnet.ora with centralized log and trace directory paths

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- $1 - sqlnet.ora file path, $2 - Base directory for logs/traces

**Returns:** 0 (always succeeds if file exists)

**Output:** Update confirmation message

!!! info "Notes"
    Removes existing LOG/TRACE_DIRECTORY lines, appends new paths for client/server

---

### `usage` {: #usage }

Display comprehensive help for logrotate configuration management

**Source:** `oradba_logrotate.sh`

**Arguments:**

- None

**Returns:** None (prints to stdout)

**Output:** Multi-section help (scenarios, options, examples, notes for root/user modes)

!!! info "Notes"
    Explains both system-wide (root) and user-mode (non-root) operation scenarios

---

### `usage` {: #usage }

Display usage information and examples

**Source:** `oradba_services_root.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Usage text, actions, environment variables, examples

!!! info "Notes"
    Shows wrapper purpose and available service actions

---

### `usage` {: #usage }

Display usage information for validation script

**Source:** `oradba_validate.sh`

**Arguments:**

- None

**Returns:** 0 (exits after display)

**Output:** Usage help to stdout

!!! info "Notes"
    Shows options and examples for running validation

---

### `usage` {: #usage }

Display usage information and examples

**Source:** `get_seps_pwd.sh`

**Arguments:**

- None

**Returns:** Exits with code 0

**Output:** Usage text, options, examples, notes to stdout

!!! info "Notes"
    Shows required connect string option, optional wallet dir, check/quiet modes

---

### `usage` {: #usage }

Display usage information

**Source:** `oradba_dbclone.sh`

**Arguments:**

- None

**Returns:** Exits with 0

**Output:** Usage text to stdout

---

### `usage` {: #usage }

Display usage information and command-line options

**Source:** `dbstatus.sh`

**Arguments:**

- None

**Returns:** 0 (exits after display)

**Output:** Usage information to stdout

!!! info "Notes"
    Shows options, examples, and requirements

---

### `usage` {: #usage }

Display usage information and examples

**Source:** `oradba_dbctl.sh`

**Arguments:**

- None

**Returns:** Exits with code 1

**Output:** Usage text, options, examples, environment variables to stdout

!!! info "Notes"
    Shows action modes (start/stop/restart/status), timeout config, SID selection

---

### `usage` {: #usage }

Display usage information, commands, examples

**Source:** `oradba_setup.sh`

**Arguments:**

- None

**Returns:** None (outputs to stdout)

**Output:** Usage text, commands, options, examples, description

!!! info "Notes"
    Shows post-installation tasks: link-oratab, check, show-config

---

### `usage` {: #usage }

Display usage information, options, examples, and common operation patterns

**Source:** `longops.sh`

**Arguments:**

- None

**Returns:** Exits with code 0

**Output:** Usage text, options, examples, pattern reference to stdout

!!! info "Notes"
    Shows watch mode, operation filters, interval config, common patterns for RMAN/DataPump

---

### `usage` {: #usage }

Display usage information

**Source:** `oradba_env.sh`

---

### `usage` {: #usage }

Display comprehensive help information for version utility

**Source:** `oradba_version.sh`

**Arguments:**

- None

**Returns:** None (prints to stdout)

**Output:** Multi-section help (options, examples, exit codes)

!!! info "Notes"
    Shows all command-line options for version checking, verification, updates

---

### `usage` {: #usage }

Display usage information, options, examples

**Source:** `sync_to_peers.sh`

**Arguments:**

- None

**Returns:** Exits with code 0

**Output:** Usage text, configuration summary, examples to stdout

!!! info "Notes"
    Shows rsync options, peer hosts, SSH config; demonstrates common use cases

---

### `usage` {: #usage }

Display usage information, general or for one subcommand

**Source:** `oradba_backup_report.sh`

**Arguments:**

- $1 - Subcommand (optional)

**Returns:** Exits with 0

**Output:** Usage text to stdout

---

### `usage` {: #usage }

Display usage information

**Source:** `oradba_datapatch.sh`

**Arguments:**

- None

**Returns:** Exits with 0

**Output:** Usage text to stdout

---

### `usage` {: #usage }

Display help for Oracle listener control

**Source:** `oradba_lsnrctl.sh`

**Arguments:**

- None

**Returns:** Exits with code 1

**Output:** Multi-section help (actions, options, arguments, examples, env vars)

!!! info "Notes"
    Shows start/stop/restart/status actions; supports multiple listeners

---

### `usage` {: #usage }

Display installer usage information and examples

**Source:** `oradba_install.sh`

**Arguments:**

- None

**Returns:** 0 (exits after display)

**Output:** Usage help to stdout

!!! info "Notes"
    Shows installation modes, location options, examples
    Includes pre-Oracle installation instructions

---

### `usage` {: #usage }

Display help for Oracle services orchestration

**Source:** `oradba_services.sh`

**Arguments:**

- None

**Returns:** Exits with code 1

**Output:** Multi-section help (actions, options, config, examples, env vars)

!!! info "Notes"
    Shows start/stop/restart/status actions; explains config file usage

---

### `usage` {: #usage }

Display usage information and examples

**Source:** `oradba_dsctl.sh`

**Arguments:**

- None

**Returns:** Exits with code 1

**Output:** Usage text, options, examples, environment variables to stdout

!!! info "Notes"
    Shows action modes (start/stop/restart/status), timeout config, connector selection

---

### `usage` {: #usage }

Display comprehensive usage information for RMAN wrapper script

**Source:** `oradba_rman.sh`

**Arguments:**

- None

**Returns:** 0 (exits after display)

**Output:** Usage help, options, examples to stdout

!!! info "Notes"
    Shows required/optional arguments, configuration, template tags
    Comprehensive RMAN backup automation documentation

---

### `usage` {: #usage }

Display usage information and command reference

**Source:** `oradba_extension.sh`

**Arguments:**

- None

**Returns:** 0 (exits after display)

**Output:** Usage help to stdout

!!! info "Notes"
    Shows all extension management commands
    Includes add, create, list, info, validate, discover, paths, enabled/disabled

---

### `usage` {: #usage }

Display comprehensive help information and exit

**Source:** `oradba_check.sh`

**Arguments:**

- None

**Returns:** Exits with code 0

**Output:** Multi-section help (usage, options, exit codes, examples, checks, download)

!!! info "Notes"
    Shows script version, all command-line options, performed checks, standalone usage

---

### `usage` {: #usage }

Display comprehensive help for SQL\*Net configuration management

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None

**Returns:** None (prints to stdout)

**Output:** Multi-section usage text (commands, options, templates, examples)

!!! info "Notes"
    Shows installation, setup, generation, testing, validation operations

---

### `usage` {: #usage }

Display usage information

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** Exits with 0

**Output:** Usage text to stdout

---

### `usage` {: #usage }

Display usage information, options, examples

**Source:** `sync_from_peers.sh`

**Arguments:**

- None

**Returns:** Exits with code 0

**Output:** Usage text, configuration summary, examples to stdout

!!! info "Notes"
    Shows required -p option for source peer; demonstrates two-phase sync pattern

---

### `validate_arguments` {: #validate-arguments }

Validate required arguments are provided

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** Error messages if validation fails

---

### `validate_config` {: #validate-config }

Validate SQL\*Net configuration files and environment

**Source:** `oradba_sqlnet.sh`

**Arguments:**

- None

**Returns:** 0 if all checks pass, 1 if any errors found

**Output:** Validation results for each component (sqlnet.ora, tnsnames.ora, ORACLE_HOME)

!!! info "Notes"
    Checks file existence, readability, basic syntax; reports errors with count

---

### `validate_environment` {: #validate-environment }

Validate wallet directory existence and mkstore availability

**Source:** `get_seps_pwd.sh`

**Arguments:**

- None

**Returns:** Exits with code 1 on validation failure

**Output:** Error messages via oradba_log

!!! info "Notes"
    Checks wallet dir exists and is readable; checks mkstore command available

---

### `validate_extension_name` {: #validate-extension-name }

Validate extension name meets naming requirements

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension name

**Returns:** 0 if valid, 1 if invalid

**Output:** Error messages to stderr

!!! info "Notes"
    Requirements: alphanumeric/dash/underscore, starts with letter
    Example valid names: myext, my_ext, my-ext-123

---

### `validate_extension_structure` {: #validate-extension-structure }

Validate extension has proper directory structure

**Source:** `oradba_extension.sh`

**Arguments:**

- $1 - Extension directory path

**Returns:** 0 if valid structure, 1 otherwise

**Output:** None

!!! info "Notes"
    Valid if has .extension file OR standard directories (bin/sql/rcv/etc/lib)
    Used to verify downloaded/extracted extensions

---

### `validate_homes` {: #validate-homes }

Validate Oracle Homes configuration

**Source:** `oradba_homes.sh`

---

### `validate_prerequisites` {: #validate-prerequisites }

Validate prerequisites for database creation

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 on success, 1 on error

**Output:** Validation messages to log

---

### `validate_write_permissions` {: #validate-write-permissions }

Validate write permissions for installation target

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - Target installation path

**Returns:** 0 if writable, 1 otherwise

**Output:** Permission errors and suggestions to stderr

!!! info "Notes"
    Checks target if exists, otherwise checks/creates parent directory
    Suggests sudo or alternative location if no permissions
    Handles root directory edge case

---

### `verify_open` {: #verify-open }

Confirm the new instance is OPEN after dbca

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 when OPEN, 1 otherwise

**Output:** Status messages to log

!!! info "Notes"
    dbca has returned 0 after partial failures; the open instance is
    the evidence, not the dbca exit code.

---

### `verify_registry` {: #verify-registry }

Confirm every installed component in DBA_REGISTRY is VALID

**Source:** `oradba_dbca.sh`

**Arguments:**

- None

**Returns:** 0 when all components are VALID (or OPTION OFF), 1 otherwise

**Output:** Component and invalid object list to log

!!! info "Notes"
    dbca reports success with CATPROC INVALID - seen 2026-12-02 on a
    19.27 home whose rdbms/admin/dbmsdg.sql held DBMS_DISKGROUP
    without a closing slash: DBMS_DG missing, DBMS_SUMMARY broken.
    The database is left in place for inspection.

---

### `version` {: #version }

Display script version information

**Source:** `dbstatus.sh`

**Arguments:**

- None

**Returns:** 0 (exits after display)

**Output:** Version string to stdout

!!! info "Notes"
    Simple version display and exit

---

### `version_compare` {: #version-compare }

Compare two semantic version strings

**Source:** `oradba_version_metadata.sh`

**Arguments:**

- $1 - First version string (e.g., "1.2.3")
- $2 - Second version string (e.g., "1.2.0")

**Returns:** 0 - Versions are equal

**Output:** None

!!! info "Notes"
    Example: version_compare "1.2.3" "1.2.0"; result=$?  # Returns 1

---

### `version_compare` {: #version-compare }

Compare two semantic version strings

**Source:** `oradba_install.sh`

**Arguments:**

- $1 - First version (e.g., "1.2.3")
- $2 - Second version (e.g., "1.2.4")

**Returns:** 0 if v1 == v2, 1 if v1 \> v2, 2 if v1 \< v2

**Output:** None

!!! info "Notes"
    Handles versions with or without 'v' prefix
    Compares major.minor.patch numerically
    Ignores pre-release suffixes (e.g., -beta)

---

### `version_info` {: #version-info }

Display comprehensive version information, installation details, and integrity check

**Source:** `oradba_version.sh`

**Arguments:**

- None

**Returns:** Return code from check_integrity (0 if verified, 1 if failed)

**Output:** Version, install path, installation metadata, installed extensions, integrity status

!!! info "Notes"
    Reads .install_info for details; calls show_installed_extensions and check_integrity

---

### `version_meets_requirement` {: #version-meets-requirement }

Check if current version meets minimum requirement

**Source:** `oradba_version_metadata.sh`

**Arguments:**

- $1 - Current version string
- $2 - Required version string

**Returns:** 0 - Current version meets requirement (\>=)

**Output:** None

!!! info "Notes"
    Example: if version_meets_requirement "1.2.3" "1.2.0"; then echo "OK"; fi

---
