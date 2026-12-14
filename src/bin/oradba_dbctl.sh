#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_dbctl.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.14
# Revision...: 1.3.0
# Purpose....: Database start/stop control script for Oracle instances
# Notes......: Can be used interactively or in runlevel/systemd scripts
#              Honors oratab :Y flag by default, supports explicit SID override
#              Requires oracle user privileges
#              status --check SID: health probe with exit codes like Oracle's
#              checkDBStatus.sh (container healthcheck, monitoring), plus
#              exit 6 for an open instance whose archiver is stuck (#246)
# Usage......: oradba_dbctl.sh {start|stop|restart|status} [SID1 SID2 ...]
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

set -euo pipefail

if ((BASH_VERSINFO[0] < 4)); then
    echo "ERROR: bash 4.0+ required (found ${BASH_VERSION}); on macOS: brew install bash" >&2
    exit 1
fi

# Source OraDBA libraries
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
ORADBA_BIN="${SCRIPT_DIR}"
ORADBA_BASE="$(dirname "${ORADBA_BIN}")"

# Source common functions
if [[ -f "${ORADBA_BASE}/lib/oradba_common.sh" ]]; then
    # shellcheck source=../lib/oradba_common.sh
    source "${ORADBA_BASE}/lib/oradba_common.sh"
    oradba_log DEBUG "${SCRIPT_NAME}: Sourced oradba_common.sh successfully"
else
    echo "ERROR: Cannot find oradba_common.sh library" >&2
    exit 1
fi

# Source the lifecycle helpers (oradba_set_sid_env, oradba_sql_error)
if [[ -f "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh" ]]; then
    # shellcheck source=../lib/oradba_db_lifecycle.sh
    source "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh"
else
    oradba_log ERROR "${SCRIPT_NAME}: Cannot find oradba_db_lifecycle.sh library"
    exit 1
fi

# Source DB functions
if [[ -f "${ORADBA_BASE}/lib/oradba_db_functions.sh" ]]; then
    # shellcheck source=../lib/oradba_db_functions.sh
    source "${ORADBA_BASE}/lib/oradba_db_functions.sh"
    oradba_log DEBUG "${SCRIPT_NAME}: Sourced oradba_db_functions.sh successfully"
else
    oradba_log DEBUG "${SCRIPT_NAME}: oradba_db_functions.sh not found, continuing without DB functions"
fi

# ------------------------------------------------------------------------------
# Global variables
# ------------------------------------------------------------------------------
ORADBA_DEBUG="${ORADBA_DEBUG:-false}"
DEFAULT_SHUTDOWN_TIMEOUT=180
SHUTDOWN_TIMEOUT=${ORADBA_SHUTDOWN_TIMEOUT:-$DEFAULT_SHUTDOWN_TIMEOUT}
DEFAULT_CHECK_TIMEOUT=30
CHECK_TIMEOUT=${ORADBA_CHECK_TIMEOUT:-$DEFAULT_CHECK_TIMEOUT}
FORCE_MODE=false
OPEN_PDBS=false
CHECK_MODE=false
ACTION=""
SIDS=()
LOGFILE="$(oradba_resolve_log_file "${SCRIPT_NAME%.sh}.log")"

# ------------------------------------------------------------------------------
# Functions
# ------------------------------------------------------------------------------

# ------------------------------------------------------------------------------
# Function: usage
# Purpose.: Display usage information and examples
# Args....: None
# Returns.: Exits with code 1
# Output..: Usage text, options, examples, environment variables to stdout
# Notes...: Shows action modes (start/stop/restart/status), timeout config, SID selection
# ------------------------------------------------------------------------------
usage() {
    cat << EOF
Usage: ${SCRIPT_NAME} {start|stop|restart|status} [OPTIONS] [SID1 SID2 ...]

Actions:
    start       Start Oracle database instance(s)
    stop        Stop Oracle database instance(s)
    restart     Restart Oracle database instance(s)
    status      Show status of Oracle database instance(s)

Options:
    -f, --force             Force operation without confirmation
    -t, --timeout SECONDS   Shutdown timeout (default: ${DEFAULT_SHUTDOWN_TIMEOUT}s)
    -p, --open-pdbs         Explicitly open all PDBs after startup
    -c, --check             With status and exactly one SID: probe only, result
                            as exit code (see below), one line on stdout
    -d, --debug             Enable debug logging
    -h, --help              Show this help message

Arguments:
    SID                     Specific database SID(s) to control
                           If not specified, processes all databases with :Y flag in oratab

Examples:
    ${SCRIPT_NAME} start                    # Start all databases marked :Y
    ${SCRIPT_NAME} start ORCL CDB1          # Start specific databases
    ${SCRIPT_NAME} stop --force             # Stop all without confirmation
    ${SCRIPT_NAME} restart PRODDB           # Restart specific database
    ${SCRIPT_NAME} status                   # Show status of all databases
    ${SCRIPT_NAME} status --check FREE      # Health probe (exit code)
    ${SCRIPT_NAME} --debug start ORCL       # Start with debug logging
    ORADBA_DEBUG=true ${SCRIPT_NAME} status # Status with debug logging

Exit codes of status --check (those of Oracle checkDBStatus.sh, plus 6):
    0   healthy: PRIMARY or SNAPSHOT STANDBY READ WRITE with all PDBs READ WRITE,
        PHYSICAL STANDBY READ ONLY with all PDBs READ ONLY
    1   database role other than PRIMARY, PHYSICAL or SNAPSHOT STANDBY
    2   not open as the role requires, or instance only STARTED (NOMOUNT)
    3   sqlplus error: no connection, instance down, environment not found
    5   instance MOUNTED or a PDB MOUNTED
    6   open but stuck, reason after "STUCK:" - instance SUSPENDED, archiver
        STOPPED/FAILED, local archive destination in ERROR, recovery area
        full (standby READ ONLY: only SUSPENDED and recovery area full),
        or no answer within ORADBA_CHECK_TIMEOUT seconds
    64  invalid call (--check without status or without exactly one SID)

Start behaviour:
    An instance in MOUNTED is opened (ALTER DATABASE OPEN), one in STARTED is
    mounted and opened; an idle one gets STARTUP. -p opens all PDBs, also when
    the instance was already open.

Environment Variables:
    ORADBA_DEBUG               Enable debug logging (true/false)
    ORADBA_SHUTDOWN_TIMEOUT    Shutdown timeout in seconds (default: ${DEFAULT_SHUTDOWN_TIMEOUT})
    ORADBA_CHECK_TIMEOUT       status --check: seconds per query before exit 6
                               (default: ${DEFAULT_CHECK_TIMEOUT}, 0 = no limit)
    ORADBA_LOG                 Log directory (default: /var/log/oracle)
    ORATAB                     Path to oratab file (default: /etc/oratab)

EOF
    exit 1
}

# Enable file logging
export ORADBA_LOG_FILE="${LOGFILE}"

# ------------------------------------------------------------------------------
# Function: get_databases
# Purpose.: Parse oratab to extract database entries
# Args....: None
# Returns.: 0 on success, 1 if oratab not found
# Output..: One line per database: SID:HOME:FLAG (excludes comments, empty lines, dummy entries)
# Notes...: Filters out entries with flag=D; reads from ${ORATAB:-/etc/oratab}
# ------------------------------------------------------------------------------
get_databases() {
    local oratab_file="${ORATAB:-/etc/oratab}"
    oradba_log DEBUG "${SCRIPT_NAME}: get_databases() - Reading oratab from: ${oratab_file}"

    if [[ ! -f "${oratab_file}" ]]; then
        oradba_log ERROR "oratab file not found: ${oratab_file}"
        return 1
    fi

    # Parse oratab, filter out comments and dummy entries
    local entry_count=0
    grep -v '^#' "${oratab_file}" | grep -v '^$' | while IFS=: read -r sid home flag rest; do
        entry_count=$((entry_count + 1))
        oradba_log DEBUG "${SCRIPT_NAME}: get_databases() - Found entry ${entry_count}: SID=${sid}, HOME=${home}, FLAG=${flag}"

        # Skip dummy entries
        if [[ "${flag}" == "D" ]]; then
            oradba_log DEBUG "${SCRIPT_NAME}: get_databases() - Skipping dummy entry: ${sid}"
            continue
        fi

        echo "${sid}:${home}:${flag}"
    done

    oradba_log DEBUG "${SCRIPT_NAME}: get_databases() - Processed ${entry_count} entries from oratab"
}

# ------------------------------------------------------------------------------
# Function: ask_justification
# Purpose.: Prompt for justification when operating on multiple databases
# Args....: $1 - Action name (start/stop/restart), $2 - Database count
# Returns.: 0 if confirmed, 1 if cancelled, no justification, or stdin is not a
#           terminal and --force was not given
# Output..: Warning banner, prompts for justification and confirmation to stdout
# Notes...: Skipped if FORCE_MODE=true; logs justification; requires 'yes' to
#           proceed. On a non-interactive stdin it fails with a message naming
#           --force rather than reading from a stream that cannot answer.
# ------------------------------------------------------------------------------
ask_justification() {
    local action="$1"
    local count="$2"

    if [[ "${FORCE_MODE:-}" == "true" ]]; then
        return 0
    fi

    # Without a terminal there is nobody to answer the prompt. `read` would
    # consume EOF (or worse, an unrelated stream), get an empty justification
    # and cancel with "No justification provided" - which reads like a policy
    # decision rather than a missing flag. systemd, cron and Ansible all land
    # here. Fail with the flag named instead of implying --force: that would
    # silently widen an all-databases operation to every non-interactive caller.
    if [[ ! -t 0 ]]; then
        oradba_log ERROR "${SCRIPT_NAME}: refusing to ${action} all ${count} database(s): stdin is not a terminal, so the required justification cannot be requested."
        oradba_log ERROR "${SCRIPT_NAME}: pass --force to run unattended, or name the databases explicitly."
        return 1
    fi

    echo ""
    echo "=========================================="
    echo "WARNING: About to ${action} ALL databases" >&2
    echo "=========================================="
    echo "This will affect ${count} database(s)"
    echo ""
    read -r -p "Please provide justification for this operation: " justification

    if [[ -z "${justification}" ]]; then
        oradba_log ERROR "Operation cancelled: No justification provided"
        return 1
    fi

    oradba_log INFO "Justification for ${action} all databases: ${justification}"
    read -r -p "Continue with operation? (yes/no): " confirm

    if [[ "${confirm}" != "yes" ]]; then
        oradba_log INFO "Operation cancelled by user"
        return 1
    fi

    return 0
}

# ------------------------------------------------------------------------------
# Function: start_database
# Purpose.: Start an Oracle database instance
# Args....: $1 - Database SID
# Returns.: 0 on success, 1 on failure
# Output..: Status messages via oradba_log, SQL output to ${LOGFILE}
# Notes...: Sources environment for SID; checks if already running; executes STARTUP; optionally opens PDBs
# ------------------------------------------------------------------------------
start_database() {
    local sid="$1"
    oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Starting database '${sid}'"

    oradba_log INFO "Starting database ${sid}..."

    # Source environment for this SID
    export ORACLE_SID="${sid}"
    oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Set ORACLE_SID to '${sid}'"

    if [[ -f "${ORADBA_BIN}/oraenv.sh" ]]; then
        oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Sourcing environment from oraenv.sh"
        source "${ORADBA_BIN}/oraenv.sh" "${sid}" > /dev/null 2>&1 || true
        oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Environment sourced, ORACLE_HOME=${ORACLE_HOME:-unset}"
    else
        oradba_log ERROR "Cannot source oraenv.sh for ${sid}"
        return 1
    fi

    command -v sqlplus > /dev/null 2>&1 || {
        echo "ERROR: sqlplus not found in PATH" >&2
        exit 1
    }

    # Check if database is already running
    oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Checking current database status"
    local status
    status=$(
        sqlplus -s / as sysdba << EOF
SET HEADING OFF FEEDBACK OFF PAGESIZE 0
SELECT status FROM v\$instance WHERE rownum = 1;
EXIT;
EOF
    )

    status="${status//[[:space:]]/}"
    oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Current status: '${status}'"

    # OPEN: nothing to start, but -p still opens the PDBs (container start
    # after a crash leaves PDBs MOUNTED while the CDB is open)
    if [[ "${status}" == "OPEN" ]]; then
        oradba_log INFO "Database ${sid} is already running"
        if [[ "${OPEN_PDBS:-}" == "true" ]]; then
            open_all_pdbs "${sid}"
        fi
        return 0
    fi

    # MOUNTED or STARTED (NOMOUNT): a plain STARTUP would fail with ORA-01081,
    # so finish the open from the current state instead
    local start_sql="STARTUP;"
    case "${status}" in
        MOUNTED)
            oradba_log INFO "Database ${sid} is MOUNTED - opening it"
            start_sql="ALTER DATABASE OPEN;"
            ;;
        STARTED)
            oradba_log INFO "Database ${sid} is STARTED (NOMOUNT) - mounting and opening it"
            start_sql=$'ALTER DATABASE MOUNT;\nALTER DATABASE OPEN;'
            ;;
    esac

    # Start the database. EXIT FAILURE, not SQL.SQLCODE: the shell sees the
    # code modulo 256, so an ORA error that is a multiple of 256 read as success.
    oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Executing: ${start_sql}"
    local rc=0
    sqlplus -s / as sysdba << EOF >> "${LOGFILE}" 2>&1 || rc=$?
WHENEVER SQLERROR EXIT FAILURE
${start_sql}
EXIT;
EOF

    oradba_log DEBUG "${SCRIPT_NAME}: start_database() - STARTUP command completed with exit code: ${rc}"

    if [[ ${rc} -eq 0 ]]; then
        oradba_log INFO "Database ${sid} started successfully"

        # Open PDBs if requested
        if [[ "${OPEN_PDBS:-}" == "true" ]]; then
            oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Opening all PDBs as requested"
            open_all_pdbs "${sid}"
        else
            oradba_log DEBUG "${SCRIPT_NAME}: start_database() - Skipping PDB opening (not requested)"
        fi
        return 0
    else
        oradba_log ERROR "Failed to start database ${sid} (exit code: ${rc})"
        return 1
    fi
}

# ------------------------------------------------------------------------------
# Function: open_all_pdbs
# Purpose.: Open all pluggable databases in a CDB
# Args....: $1 - Database SID (must be CDB)
# Returns.: None (always succeeds)
# Output..: Status messages via oradba_log, SQL output to ${LOGFILE}
# Notes...: Executes ALTER PLUGGABLE DATABASE ALL OPEN; checks for failures; warns if some PDBs fail
# ------------------------------------------------------------------------------
open_all_pdbs() {
    local sid="$1"
    oradba_log DEBUG "${SCRIPT_NAME}: open_all_pdbs() - Opening all PDBs in CDB '${sid}'"

    oradba_log INFO "Opening all PDBs in ${sid}..."

    oradba_log DEBUG "${SCRIPT_NAME}: open_all_pdbs() - Executing ALTER PLUGGABLE DATABASE ALL OPEN"
    sqlplus -s / as sysdba << EOF >> "${LOGFILE}" 2>&1
WHENEVER SQLERROR CONTINUE
ALTER PLUGGABLE DATABASE ALL OPEN;
EXIT;
EOF

    oradba_log DEBUG "${SCRIPT_NAME}: open_all_pdbs() - Checking PDB status after open command"
    # PDB$SEED is READ ONLY by design; heading off so the count stands alone
    local not_open
    not_open="$(
        sqlplus -s / as sysdba << 'EOF' | tr -d '[:space:]'
SET HEADING OFF FEEDBACK OFF PAGESIZE 0
SELECT COUNT(*) FROM v$pdbs WHERE name <> 'PDB$SEED' AND open_mode <> 'READ WRITE';
EXIT;
EOF
    )" || true
    if [[ "${not_open}" == "0" ]]; then
        oradba_log INFO "All PDBs opened successfully in ${sid}"
        oradba_log DEBUG "${SCRIPT_NAME}: open_all_pdbs() - All PDBs are in READ WRITE mode"
    else
        oradba_log WARN "Some PDBs may have failed to open in ${sid}"
        oradba_log DEBUG "${SCRIPT_NAME}: open_all_pdbs() - Some PDBs are not in READ WRITE mode"
    fi
}

# ------------------------------------------------------------------------------
# Function: stop_database
# Purpose.: Stop an Oracle database instance with timeout and fallback
# Args....: $1 - Database SID
# Returns.: 0 on success, 1 on failure
# Output..: Status messages via oradba_log, SQL output to ${LOGFILE}
# Notes...: Tries SHUTDOWN IMMEDIATE with ${SHUTDOWN_TIMEOUT}; falls back to SHUTDOWN ABORT on timeout
# ------------------------------------------------------------------------------
stop_database() {
    local sid="$1"
    oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Stopping database '${sid}'"

    oradba_log INFO "Stopping database ${sid}..."

    # Source environment for this SID
    export ORACLE_SID="${sid}"
    oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Set ORACLE_SID to '${sid}'"

    if [[ -f "${ORADBA_BIN}/oraenv.sh" ]]; then
        oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Sourcing environment from oraenv.sh"
        source "${ORADBA_BIN}/oraenv.sh" "${sid}" > /dev/null 2>&1 || true
        oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Environment sourced, ORACLE_HOME=${ORACLE_HOME:-unset}"
    else
        oradba_log ERROR "Cannot source oraenv.sh for ${sid}"
        return 1
    fi

    # Check if database is running
    oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Checking current database status"
    local status
    status=$(
        sqlplus -s / as sysdba << EOF
SET HEADING OFF FEEDBACK OFF PAGESIZE 0
SELECT status FROM v\$instance WHERE rownum = 1;
EXIT;
EOF
    )

    oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Current status: '${status}'"

    if [[ ! "${status}" =~ (OPEN|MOUNTED) ]]; then
        oradba_log INFO "Database ${sid} is not running"
        oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Database not running, skipping shutdown"
        return 0
    fi

    # Try shutdown immediate with timeout
    oradba_log INFO "Attempting shutdown immediate for ${sid} (timeout: ${SHUTDOWN_TIMEOUT}s)"
    oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Executing SHUTDOWN IMMEDIATE with ${SHUTDOWN_TIMEOUT}s timeout"

    local rc=0
    timeout "${SHUTDOWN_TIMEOUT}" sqlplus -s / as sysdba << EOF >> "${LOGFILE}" 2>&1 || rc=$?
WHENEVER SQLERROR CONTINUE
SHUTDOWN IMMEDIATE;
EXIT;
EOF

    oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - SHUTDOWN IMMEDIATE completed with exit code: ${rc}"

    if [[ ${rc} -eq 0 ]]; then
        oradba_log INFO "Database ${sid} stopped successfully"
        oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Shutdown completed successfully"
        return 0
    elif [[ ${rc} -eq 124 ]]; then
        # Timeout occurred
        oradba_log WARN "Shutdown immediate timed out for ${sid}, forcing shutdown abort"
        oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Timeout occurred, attempting SHUTDOWN ABORT"

        local abort_rc=0
        sqlplus -s / as sysdba << EOF >> "${LOGFILE}" 2>&1 || abort_rc=$?
SHUTDOWN ABORT;
EXIT;
EOF
        oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - SHUTDOWN ABORT completed with exit code: ${abort_rc}"

        if [[ ${abort_rc} -eq 0 ]]; then
            oradba_log INFO "Database ${sid} stopped with abort"
            oradba_log DEBUG "${SCRIPT_NAME}: stop_database() - Shutdown abort completed successfully"
            return 0
        else
            oradba_log ERROR "Failed to stop database ${sid} even with abort"
            return 1
        fi
    else
        oradba_log ERROR "Failed to stop database ${sid} (exit code: ${rc})"
        return 1
    fi
}

# ------------------------------------------------------------------------------
# Function: show_status
# Purpose.: Display current status of a database instance
# Args....: $1 - Database SID
# Returns.: 0 on success, 1 if environment sourcing fails
# Output..: One line: "SID: STATUS" or "SID: NOT RUNNING"
# Notes...: Queries v$instance for status (OPEN/MOUNTED/etc.); sources environment per SID
# ------------------------------------------------------------------------------
show_status() {
    local sid="$1"
    oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Checking status for database '${sid}'"

    # Source environment for this SID
    export ORACLE_SID="${sid}"
    oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Set ORACLE_SID to '${sid}'"

    if [[ -f "${ORADBA_BIN}/oraenv.sh" ]]; then
        # shellcheck source=oraenv.sh
        oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Sourcing environment from oraenv.sh"
        source "${ORADBA_BIN}/oraenv.sh" "${sid}" > /dev/null 2>&1 || true
        oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Environment sourced, ORACLE_HOME=${ORACLE_HOME:-unset}"
    else
        echo "${sid}: Unable to source environment"
        oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Failed to source oraenv.sh"
        return 1
    fi

    # Get database status
    oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Querying v\$instance for status"
    local status
    status=$(
        sqlplus -s / as sysdba << EOF
SET HEADING OFF FEEDBACK OFF PAGESIZE 0
SELECT status FROM v\$instance WHERE rownum = 1;
EXIT;
EOF
    ) || true

    oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Query result: '${status}'"

    if [[ -z "${status}" ]] || [[ "${status}" =~ ERROR ]]; then
        echo "${sid}: NOT RUNNING"
        oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Database not running or query failed"
    else
        echo "${sid}: ${status}"
        oradba_log DEBUG "${SCRIPT_NAME}: show_status() - Database status: ${status}"
    fi
}

# ------------------------------------------------------------------------------
# Function: check_sql
# Purpose.: Run one SQL script as SYSDBA for the health probe, time limited
# Args....: $1 - SQL text (sqlplus stdin)
# Returns.: sqlplus exit code, 124 when CHECK_TIMEOUT expired
# Output..: sqlplus output
# Notes...: While the instance is SUSPENDED even a SYSDBA query hangs (19.27,
#           measured 2026-12-14) - a probe without a limit never answers.
#           CHECK_TIMEOUT 0: no limit (main sets it when there is no timeout
#           command, with a WARN).
# ------------------------------------------------------------------------------
check_sql() {
    if [[ "${CHECK_TIMEOUT}" != "0" ]]; then
        timeout "${CHECK_TIMEOUT}" "${ORACLE_HOME}/bin/sqlplus" -s -L / as sysdba <<< "$1"
    else
        "${ORACLE_HOME}/bin/sqlplus" -s -L / as sysdba <<< "$1"
    fi
}

# ------------------------------------------------------------------------------
# Function: check_stuck_reasons
# Purpose.: Reasons why an OPEN instance cannot work although it is open
# Args....: $1 - Database role (v$database.database_role)
#           $2 - STUCK row: database_status|archiver|log_mode|dest_errors|fra_full
# Returns.: 0 always
# Output..: Comma separated reasons, empty when the instance is not stuck
# Notes...: A PHYSICAL STANDBY gets only SUSPENDED and recovery area full -
#           its archiver and local destinations follow redo apply, not the
#           primary's log switches. A missing row (query not answered) is a
#           reason itself: the probe must not pass on what it did not see.
#           Archiver, destination and recovery area count only in ARCHIVELOG
#           mode (SE2 and EE alike, the views are the same).
# ------------------------------------------------------------------------------
check_stuck_reasons() {
    local role="$1" row="$2"
    local db_status archiver log_mode dest_err fra_full reasons=""

    # strip blanks except inside "INSTANCE RECOVERY"
    row="${row//[$'\t\r\n']/}"
    row="${row## }"
    if [[ -z "${row// /}" ]]; then
        echo "archiver state not readable"
        return 0
    fi
    IFS='|' read -r db_status archiver log_mode dest_err fra_full <<< "${row}"
    dest_err="${dest_err// /}"
    fra_full="${fra_full// /}"

    [[ "${db_status}" == "ACTIVE" ]] || reasons+=", instance ${db_status:-unknown}"
    if [[ "${log_mode}" == "ARCHIVELOG" ]]; then
        if [[ "${role}" != "PHYSICAL STANDBY" ]]; then
            case "${archiver}" in
                STOPPED | FAILED) reasons+=", archiver ${archiver}" ;;
                *) ;;
            esac
            [[ "${dest_err:-0}" == "0" ]] || reasons+=", ${dest_err} archive destination(s) in ERROR"
        fi
        [[ "${fra_full:-0}" == "0" ]] || reasons+=", recovery area full"
    fi
    echo "${reasons#, }"
}

# ------------------------------------------------------------------------------
# Function: check_status
# Purpose.: Health probe for one instance, result as exit code
# Args....: $1 - Database SID
# Returns.: 0 healthy: PRIMARY / SNAPSHOT STANDBY READ WRITE with every PDB
#             READ WRITE, or PHYSICAL STANDBY READ ONLY with every PDB READ ONLY
#           1 database role other than PRIMARY, PHYSICAL or SNAPSHOT STANDBY
#           2 not open as the role requires, or instance STARTED (NOMOUNT)
#           3 sqlplus error (no connection, instance down, no environment)
#           5 instance MOUNTED or a PDB MOUNTED
#           6 instance OPEN but stuck: SUSPENDED, archiver STOPPED/FAILED,
#             local archive destination in ERROR, recovery area full, or
#             no answer within CHECK_TIMEOUT seconds (#246)
# Output..: One status line to stdout, reasons of 6 after "STUCK:"
# Notes...: Codes of Oracle's checkDBStatus.sh (4 is its Data Guard observer
#           check, not used here; 6 is OraDBA's own). Stricter than Oracle:
#           every PDB must be open as the role requires, not just one, and
#           NOMOUNT is 2. Precedence: 3, 2 (NOMOUNT), 1, 5 (instance), 6,
#           5 (PDB), 2. Connects with / as sysdba - no OPS$ account, no
#           password.
# ------------------------------------------------------------------------------
check_status() {
    local sid="$1"

    oradba_set_sid_env "${sid}" || true
    if [[ -z "${ORACLE_HOME:-}" || ! -x "${ORACLE_HOME}/bin/sqlplus" ]]; then
        echo "${sid}: no Oracle environment (ORACLE_HOME=${ORACLE_HOME:-unset})"
        return 3
    fi

    local out="" rc=0 sql_inst=""
    IFS= read -r -d '' sql_inst << 'EOF' || true
WHENEVER SQLERROR EXIT 3
WHENEVER OSERROR EXIT 3
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 LINESIZE 200 TRIMOUT ON TAB OFF
SELECT 'INSTANCE=' || status FROM v$instance;
EXIT;
EOF
    out="$(check_sql "${sql_inst}")" || rc=$?
    if [[ ${rc} -eq 124 ]]; then
        echo "${sid}: STUCK: no answer within ${CHECK_TIMEOUT} s (instance suspended or hung?)"
        return 6
    fi
    local inst_status
    inst_status="$(sed -n 's/^INSTANCE=//p' <<< "${out}" | tr -d '[:space:]')"
    if [[ ${rc} -ne 0 || -z "${inst_status}" ]]; then
        echo "${sid}: sqlplus error ($(oradba_sql_error "${out}" "${rc}"))"
        return 3
    fi
    if [[ "${inst_status}" == "STARTED" ]]; then
        echo "${sid}: STARTED (NOMOUNT)"
        return 2
    fi

    # MOUNTED and OPEN both answer v$database and v$pdbs (quoted heredocs:
    # the v$ names must reach sqlplus unexpanded; read returns 1 at EOF)
    local sql="" sql_stuck=""
    IFS= read -r -d '' sql << 'EOF' || true
WHENEVER SQLERROR EXIT 3
WHENEVER OSERROR EXIT 3
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 LINESIZE 200 TRIMOUT ON TAB OFF
SELECT 'DB=' || open_mode || '|' || database_role FROM v$database;
SELECT 'PDBS=' || COUNT(*) FROM v$pdbs WHERE name <> 'PDB$SEED' AND open_mode <> 'READ WRITE';
SELECT 'PDBRO=' || COUNT(*) FROM v$pdbs WHERE open_mode NOT LIKE 'READ ONLY%';
SELECT 'PDBMOUNTED=' || COUNT(*) FROM v$pdbs WHERE open_mode = 'MOUNTED';
EOF
    # An open instance can still be stuck (#246): suspended, archiver
    # stopped, local archive destination in ERROR, recovery area full. It
    # stays READ WRITE and the queries above see nothing. Asked only when
    # OPEN - a MOUNTED standby stays a plain 5, without this query.
    if [[ "${inst_status}" == "OPEN" ]]; then
        IFS= read -r -d '' sql_stuck << 'EOF' || true
SELECT 'STUCK=' || i.database_status || '|' || i.archiver || '|' || d.log_mode || '|' ||
       (SELECT COUNT(*) FROM v$archive_dest a
         WHERE a.status = 'ERROR' AND a.target = 'PRIMARY' AND a.destination IS NOT NULL) || '|' ||
       (SELECT COUNT(*) FROM v$recovery_file_dest f
         WHERE f.space_limit > 0 AND f.space_used - f.space_reclaimable >= f.space_limit)
  FROM v$instance i, v$database d;
EOF
    fi
    rc=0
    out="$(check_sql "${sql}${sql_stuck}EXIT;")" || rc=$?
    if [[ ${rc} -eq 124 ]]; then
        echo "${sid}: ${inst_status} STUCK: no answer within ${CHECK_TIMEOUT} s (instance suspended or hung?)"
        return 6
    fi
    if [[ ${rc} -ne 0 ]]; then
        echo "${sid}: sqlplus error ($(oradba_sql_error "${out}" "${rc}"))"
        return 3
    fi
    local db_line open_mode role pdbs_not_rw pdbs_not_ro pdbs_mounted
    db_line="$(sed -n 's/^DB=//p' <<< "${out}")"
    open_mode="${db_line%%|*}"
    role="${db_line#*|}"
    pdbs_not_rw="$(sed -n 's/^PDBS=//p' <<< "${out}" | tr -d '[:space:]')"
    pdbs_not_ro="$(sed -n 's/^PDBRO=//p' <<< "${out}" | tr -d '[:space:]')"
    pdbs_mounted="$(sed -n 's/^PDBMOUNTED=//p' <<< "${out}" | tr -d '[:space:]')"

    local stuck=""
    if [[ "${inst_status}" == "OPEN" ]]; then
        stuck="$(check_stuck_reasons "${role}" "$(sed -n 's/^STUCK=//p' <<< "${out}")")"
    fi

    echo "${sid}: ${inst_status} ${open_mode} ${role} (PDBs not READ WRITE: ${pdbs_not_rw:-?}, MOUNTED: ${pdbs_mounted:-?})${stuck:+ STUCK: ${stuck}}"
    case "${role}" in
        PRIMARY | "PHYSICAL STANDBY" | "SNAPSHOT STANDBY") ;;
        *) return 1 ;;
    esac
    if [[ "${inst_status}" == "MOUNTED" ]]; then
        return 5
    fi
    if [[ -n "${stuck}" ]]; then
        return 6
    fi
    if [[ "${pdbs_mounted:-0}" != "0" ]]; then
        return 5
    fi
    if [[ "${role}" == "PHYSICAL STANDBY" ]]; then
        [[ "${open_mode}" == READ\ ONLY* && "${pdbs_not_ro:-1}" == "0" ]] || return 2
        return 0
    fi
    if [[ "${open_mode}" != "READ WRITE" || "${pdbs_not_rw:-1}" != "0" ]]; then
        return 2
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------------

# Parse arguments
if [[ $# -eq 0 ]]; then
    usage
fi

# Check for global --debug flag first
for arg in "$@"; do
    if [[ "$arg" == "--debug" ]] || [[ "$arg" == "-d" ]]; then
        export ORADBA_LOG_LEVEL=DEBUG
        oradba_log DEBUG "${SCRIPT_NAME}: Debug mode enabled via CLI flag"
        break
    fi
done

# Check for ORADBA_DEBUG environment variable
if [[ "${ORADBA_DEBUG:-}" == "true" ]]; then
    export ORADBA_LOG_LEVEL=DEBUG
    oradba_log DEBUG "${SCRIPT_NAME}: Debug mode enabled via ORADBA_DEBUG environment variable"
fi

# Get action
ACTION="$1"
shift
oradba_log DEBUG "${SCRIPT_NAME}: Action specified: ${ACTION}"

case "${ACTION}" in
    start | stop | restart | status) ;;
    *) usage ;;
esac

# Parse options
while [[ $# -gt 0 ]]; do
    case "$1" in
        -f | --force)
            FORCE_MODE=true
            oradba_log DEBUG "${SCRIPT_NAME}: Force mode enabled"
            shift
            ;;
        -t | --timeout)
            SHUTDOWN_TIMEOUT="$2"
            oradba_log DEBUG "${SCRIPT_NAME}: Shutdown timeout set to ${SHUTDOWN_TIMEOUT}s"
            shift 2
            ;;
        -c | --check)
            CHECK_MODE=true
            shift
            ;;
        -p | --open-pdbs)
            OPEN_PDBS=true
            oradba_log DEBUG "${SCRIPT_NAME}: Open PDBs mode enabled"
            shift
            ;;
        -d | --debug)
            export ORADBA_LOG_LEVEL=DEBUG
            oradba_log DEBUG "${SCRIPT_NAME}: Debug mode enabled via CLI flag"
            shift
            ;;
        -h | --help)
            usage
            ;;
        -*)
            echo "Unknown option: $1"
            usage
            ;;
        *)
            SIDS+=("$1")
            oradba_log DEBUG "${SCRIPT_NAME}: Added SID to process: $1"
            shift
            ;;
    esac
done

# Health probe: no banner, no oratab scan, result is the exit code
if [[ "${CHECK_MODE}" == "true" ]]; then
    if [[ "${ACTION}" != "status" || ${#SIDS[@]} -ne 1 ]]; then
        echo "ERROR: --check needs: ${SCRIPT_NAME} status --check <SID> (exactly one SID)" >&2
        exit 64
    fi
    if [[ ! "${CHECK_TIMEOUT}" =~ ^[0-9]+$ ]]; then
        echo "ERROR: ORADBA_CHECK_TIMEOUT must be a number of seconds (0 = no limit): ${CHECK_TIMEOUT}" >&2
        exit 64
    fi
    if [[ "${CHECK_TIMEOUT}" != "0" ]] && ! command -v timeout > /dev/null 2>&1; then
        echo "WARN: no timeout command - status --check runs without a time limit" >&2
        CHECK_TIMEOUT=0
    fi
    check_rc=0
    check_status "${SIDS[0]}" || check_rc=$?
    exit "${check_rc}"
fi

# Log action
oradba_log INFO "========== Starting ${ACTION} operation =========="
oradba_log INFO "User: $(whoami), Host: $(hostname)"

# Determine which databases to process
if [[ ${#SIDS[@]} -eq 0 ]]; then
    # No SIDs specified, get all with :Y flag
    oradba_log INFO "No SIDs specified, processing all databases with :Y flag"
    oradba_log DEBUG "${SCRIPT_NAME}: Reading databases from oratab file"

    mapfile -t db_list < <(get_databases)
    oradba_log DEBUG "${SCRIPT_NAME}: Found ${#db_list[@]} database entries in oratab"

    if [[ ${#db_list[@]} -eq 0 ]]; then
        oradba_log ERROR "No databases found in oratab"
        exit 1
    fi

    # Filter for :Y flag
    for entry in "${db_list[@]}"; do
        IFS=: read -r sid home flag <<< "${entry}"
        oradba_log DEBUG "${SCRIPT_NAME}: Checking database entry - SID: ${sid}, HOME: ${home}, FLAG: ${flag}"
        if [[ "${flag}" == "Y" ]]; then
            SIDS+=("${sid}")
            oradba_log DEBUG "${SCRIPT_NAME}: Added SID '${sid}' to processing list (auto-start enabled)"
        fi
    done

    if [[ ${#SIDS[@]} -eq 0 ]]; then
        oradba_log ERROR "No databases marked for auto-start (:Y flag) in oratab"
        exit 1
    fi

    oradba_log DEBUG "${SCRIPT_NAME}: Selected ${#SIDS[@]} databases for processing: ${SIDS[*]}"

    # Ask for justification when operating on all
    if [[ "${ACTION:-}" != "status" ]]; then
        oradba_log DEBUG "${SCRIPT_NAME}: Requesting justification for ${ACTION} operation on ${#SIDS[@]} databases"
        if ! ask_justification "${ACTION}" "${#SIDS[@]}"; then
            oradba_log DEBUG "${SCRIPT_NAME}: User cancelled operation during justification prompt"
            exit 1
        fi
        oradba_log DEBUG "${SCRIPT_NAME}: User confirmed operation"
    fi
else
    # Explicit SIDs provided
    oradba_log INFO "Processing specified databases: ${SIDS[*]}"
    oradba_log DEBUG "${SCRIPT_NAME}: ${#SIDS[@]} explicit SID(s) provided by user"
fi

# Process each database
success_count=0
failure_count=0

oradba_log DEBUG "${SCRIPT_NAME}: Starting to process ${#SIDS[@]} database(s) for action: ${ACTION}"

for sid in "${SIDS[@]}"; do
    oradba_log DEBUG "${SCRIPT_NAME}: Processing database '${sid}' with action '${ACTION}'"
    case "${ACTION}" in
        start)
            if start_database "${sid}"; then
                success_count=$((success_count + 1))
                oradba_log DEBUG "${SCRIPT_NAME}: Successfully started database '${sid}'"
            else
                failure_count=$((failure_count + 1))
                oradba_log DEBUG "${SCRIPT_NAME}: Failed to start database '${sid}'"
            fi
            ;;
        stop)
            if stop_database "${sid}"; then
                success_count=$((success_count + 1))
                oradba_log DEBUG "${SCRIPT_NAME}: Successfully stopped database '${sid}'"
            else
                failure_count=$((failure_count + 1))
                oradba_log DEBUG "${SCRIPT_NAME}: Failed to stop database '${sid}'"
            fi
            ;;
        restart)
            oradba_log DEBUG "${SCRIPT_NAME}: Restarting database '${sid}' (stop then start)"
            if stop_database "${sid}" && start_database "${sid}"; then
                success_count=$((success_count + 1))
                oradba_log DEBUG "${SCRIPT_NAME}: Successfully restarted database '${sid}'"
            else
                failure_count=$((failure_count + 1))
                oradba_log DEBUG "${SCRIPT_NAME}: Failed to restart database '${sid}'"
            fi
            ;;
        status)
            oradba_log DEBUG "${SCRIPT_NAME}: Checking status for database '${sid}'"
            show_status "${sid}"
            ;;
    esac
done

oradba_log DEBUG "${SCRIPT_NAME}: Completed processing all databases - Success: ${success_count}, Failures: ${failure_count}"

# Summary
if [[ "${ACTION:-}" != "status" ]]; then
    oradba_log INFO "========== Operation completed =========="
    oradba_log INFO "Success: ${success_count}, Failures: ${failure_count}"

    if [[ ${failure_count} -gt 0 ]]; then
        oradba_log WARN "Some databases failed to ${ACTION}"
        exit 1
    fi
fi

oradba_log INFO "Done"
exit 0

# EOF -------------------------------------------------------------------------
