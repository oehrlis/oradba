#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_backup_report.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.14
# Revision...: 1.3.0
# Purpose....: Backup schedule and runtime observability - read the backup
#              schedule from crontab and the backup runs from the database,
#              write one JSON fragment per (host, sid), merge and render them
# Notes......: Subcommands collect | merge | render | show | gaps.
#              Read-only: crontab is parsed, never written; no backup is run.
#              Config cascade: code defaults -> environment -> config file
#              (oradba_backup_report.conf) -> command line.
#              BasEnv: ORACLE_SID/HOME/BASE/TNS_ADMIN are read, never set.
# Change History:
#              2026.12.11 oes 1.3.0 - skeleton: arguments, subcommands, config
#                                     cascade, BasEnv detection (phase 1)
#              2026.12.14 oes 1.3.0 - collect: crontab parser, source
#                                     resolution (catalog/controlfile), job
#                                     runtimes (SQL 9.1), fragment writer
#                                     (phase 2)
#              2026.12.14 oes 1.3.0 - collect: archivelog backup window, gaps
#                                     and lag per thread (SQL 9.2/9.3, phase 3)
#              2026.12.14 oes 1.3.0 - collect: DB INCR jobs classed inc0/inc1
#                                     by the nearest crontab slot (phase 4)
#              2026.12.14 oes 1.3.0 - merge (newest fragment per host/sid) and
#                                     show (text summary) (phase 5)
#              2026.12.26 oes 1.3.0 - render: weekly grid as SVG or HTML,
#                                     window week|weekend|day (phase 6)
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

set -euo pipefail

if ((BASH_VERSINFO[0] < 4)); then
    echo "ERROR: bash 4.0+ required (found ${BASH_VERSION}); on macOS: brew install bash" >&2
    exit 1
fi

# Script directory and common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
ORADBA_BASE="$(dirname "${SCRIPT_DIR}")"

# Source common library
if [[ -f "${ORADBA_BASE}/lib/oradba_common.sh" ]]; then
    # shellcheck source=../lib/oradba_common.sh
    source "${ORADBA_BASE}/lib/oradba_common.sh"
else
    echo "ERROR: Cannot find oradba_common.sh library" >&2
    exit 1
fi

# Script variables
VERSION="1.3.0"
readonly SCHEMA_VERSION="1.0"
readonly CONFIG_FILE_NAME="oradba_backup_report.conf"
readonly SID_REGEX='^[A-Za-z][A-Za-z0-9_]{0,11}$'
SUBCOMMAND=""
CONFIG_FILE=""
DRY_RUN="false"
ASSUME_YES="false"
BASENV_MODE=""

# Command line values (empty = not given, the config cascade applies)
OPT_SID=""
OPT_DAYS=""
OPT_OUT=""
OPT_IN=""
OPT_FORMAT=""
OPT_WINDOW=""
OPT_WARN_LAG=""
OPT_CRIT_LAG=""

# Work variables of collect (functions return through these, not stdout)
BR_RET=""
BR_VAL=""
BR_JSON=""
BR_ROWS=""
BR_CATALOG=""
BR_RMAN_CONF=""
BR_DB_NAME=""
BR_DBID=""
BR_RESETLOGS=""
BR_JSON_ARC=""
BR_ARC_SUMMARY=""
BR_WHY=""
BR_Y=""
BR_F_HOST=""
BR_F_SID=""
BR_F_GEN=""
BR_SKIPPED=0
declare -a BR_FILES=()
BR_M=""
BR_D=""
BR_WD=""
declare -a BR_SCHED=()
declare -a BR_ORATAB_SIDS=()
declare -A BR_ORATAB_HOME=()

# Exit codes
readonly RC_OK=0
readonly RC_USAGE=1
readonly RC_FAILED=2
# collect: some SIDs without datapoint; gaps (phase 7): lag above warning
readonly RC_PARTIAL=3

# Implementation phase per subcommand (spec section 17) - a subcommand that is
# not built yet says so and fails, it never pretends to have run
declare -A SUBCOMMAND_PHASE=([gaps]=7)

# ------------------------------------------------------------------------------
# Function: usage
# Purpose.: Display usage information, general or for one subcommand
# Args....: $1 - Subcommand (optional)
# Returns.: Exits with 0
# Output..: Usage text to stdout
# ------------------------------------------------------------------------------
usage() {
    local cmd="${1:-}"
    case "${cmd}" in
        collect)
            cat << EOF
Usage: ${SCRIPT_NAME} collect [--sid ALL|SID[,SID...]] [--days N] [--out DIR]
                              [--format json] [COMMON]

Write one JSON fragment per local database: backup schedule from the crontab
of the executing user, backup runs and archivelog backup state from the
database (RMAN catalog when rman.conf names one, else the controlfile).

Sources: oratab for the SIDs and homes; crontab lines that call rman_exec.ksh,
oradba_backup.sh or oradba_rman.sh with a <name>_bck_inc0|inc1c|arc service
and -t SID / --sid SID; \${ORACLE_BASE}/admin/<SID>/etc/rman.conf, else
oradba_rman.conf, for the catalog connect (read, never sourced). A SID whose
instance is not at least MOUNTED gets no fragment (exit 3, or 2 when none).

    --sid ALL|LIST    SIDs to collect, comma separated (default: ALL = every
                      SID in oratab)
    --days N          Collection window in days (default: \${ORADBA_BR_DAYS})
    --out DIR         Fragment directory (default: \${ORADBA_BR_REPORT_DIR})
    --format json     Fragment format (only json)
EOF
            ;;
        merge)
            cat << EOF
Usage: ${SCRIPT_NAME} merge --in DIR [--out FILE] [COMMON]

Merge a directory of fragments (already copied together) into one JSON file;
per (host, sid) the newest fragment wins.

    --in DIR          Directory with fragment files (required)
    --out FILE        Merged JSON file (default: stdout)
EOF
            ;;
        render)
            cat << EOF
Usage: ${SCRIPT_NAME} render --in FILE --format svg|html [--out FILE]
                             [--window week|weekend|day] [COMMON]

Draw the weekly backup grid from a merged JSON file: one row per server,
database and backup class, bars at the scheduled start, length = median
runtime.

    --in FILE         Merged JSON file (required)
    --format FMT      svg or html (required)
    --out FILE        Output file (default: stdout)
    --window WIN      week (Mon-Sun), weekend (Fri 18:00 - Mon 00:00) or day
                      (default: \${ORADBA_BR_RENDER_WINDOW})

Layout: left Server | Database | Job (inc0, inc1, arc; an extra incr_unknown row
only when such jobs exist), top the weekdays with a gridline per hour (bold every
6 h and at midnight, weekend tinted). Bars start at the scheduled time and are as
long as the median runtime of the COMPLETED jobs of that class (inc0 red, inc1
blue; a thin faded bar means no COMPLETED job in the collect window). arc is a
green diamond. incr_unknown jobs (class not decided) are drawn grey at their real
start. A bar crossing the window edge is clipped; one crossing Sunday night
continues on Monday. The window "day" draws the schedule of all weekdays on one
24 h axis. The input is a merged file; a single fragment works too. Pure
transform: no database, no crontab. HTML is one self-contained page (no script,
no external asset); SVG can be embedded with an image link in Markdown.

Schedule records with a day-of-month or month rule cannot be placed on a weekly
grid: they are named in a WARN, not drawn, and the exit code is 3.

Examples:
    ${SCRIPT_NAME} merge --in /tmp/fragments --out /tmp/merged.json
    ${SCRIPT_NAME} render --in /tmp/merged.json --format svg --out week.svg
    ${SCRIPT_NAME} render --in /tmp/merged.json --format html --window weekend --out we.html

Exit: 0 drawn, 1 usage or config, 2 no database in the input or no output
written, 3 drawn, but records were left out.
EOF
            ;;
        show)
            cat << EOF
Usage: ${SCRIPT_NAME} show [--sid SID] [--in FILE] [COMMON]

Text summary per SID: schedule, median/min/max runtime per backup class,
archivelog backup lag.

    --sid SID         Only this SID
    --in FILE         Fragment or merged JSON (default: newest fragments in
                      \${ORADBA_BR_REPORT_DIR})
EOF
            ;;
        gaps)
            cat << EOF
Usage: ${SCRIPT_NAME} gaps [--sid SID] [--in FILE] [--warn-lag N] [--crit-lag N]
                           [COMMON]

Archivelog backup health: lag of the newest backed-up sequence behind the
current sequence per thread, and missing sequences inside the backed-up
range. Exit code for monitoring hooks.

    --sid SID         Only this SID
    --in FILE         Fragment or merged JSON (default: newest fragments in
                      \${ORADBA_BR_REPORT_DIR})
    --warn-lag N      Warning threshold (default: \${ORADBA_BR_WARN_LAG})
    --crit-lag N      Critical threshold (default: \${ORADBA_BR_CRIT_LAG})

Exit codes: 0 lag below warning, 3 warning, 2 critical or failed, 1 usage
EOF
            ;;
        *)
            cat << EOF
Usage: ${SCRIPT_NAME} <subcommand> [OPTIONS]
       ${SCRIPT_NAME} <subcommand> --help
       ${SCRIPT_NAME} --help | --version

Backup schedule and runtime observability. Read-only: crontab is parsed, never
written, and no backup is started.

Subcommands:
    collect     Write JSON fragments for local databases (runs on the DB host)
    merge       Merge a directory of fragments into one JSON file
    render      Draw the weekly backup grid (SVG or HTML) from merged JSON
    show        Text summary per SID
    gaps        Archivelog backup lag and gaps, exit code for monitoring
EOF
            ;;
    esac
    cat << EOF

Common options (every subcommand):
    --config FILE     Config file (default: \${ORADBA_CONFIG_DIR:-\${ORADBA_BASE}/etc}/${CONFIG_FILE_NAME})
    --dry-run         Validate and show the effective settings, write nothing
    --yes             Overwrite existing output files without asking
    --debug           Debug output
    -h, --help        Show this help

Configuration (code default -> environment -> config file -> command line):
    ORADBA_BR_DAYS                Collection window in days (28)
    ORADBA_BR_REPORT_DIR          Fragment directory (\${ORADBA_LOG}/backup_report)
    ORADBA_BR_SLOT_TOLERANCE_MIN  Job-to-schedule tolerance in minutes (90)
    ORADBA_BR_WARN_LAG            Archivelog lag warning threshold (8)
    ORADBA_BR_CRIT_LAG            Archivelog lag critical threshold (20)
    ORADBA_BR_SERVICE_PREFIX      Backup service prefix, e.g. abc_bck_ (empty:
                                  any <name>_bck_ service)
    ORADBA_BR_RENDER_WINDOW       Default render window (week)
    ORADBA_BR_CATALOG_KEYS        Keys of the RMAN catalog connect in
                                  rman.conf / oradba_rman.conf (RMAN_CATALOG)

Exit codes:
    0   done
    1   invalid call or configuration
    2   failed (gaps: critical lag)
    3   partial (collect: SIDs without datapoint; gaps: warning lag)
EOF
    exit "${RC_OK}"
}

# ------------------------------------------------------------------------------
# Function: br_detect_basenv_mode
# Purpose.: Determine how the Oracle environment is owned on this host
# Args....: None
# Returns.: 0
# Output..: Sets BASENV_MODE (standalone | basenv | basenv-maximal)
# Notes...: ORADBA_COEXIST_MODE wins when set (oraenv sets it); otherwise
#           detect_basenv decides. The mode is only recorded (meta.basenv_mode)
#           - this script never sets ORACLE_SID/HOME/BASE/TNS_ADMIN.
# ------------------------------------------------------------------------------
br_detect_basenv_mode() {
    if [[ -n "${ORADBA_COEXIST_MODE:-}" ]]; then
        BASENV_MODE="${ORADBA_COEXIST_MODE}"
    elif detect_basenv; then
        BASENV_MODE="basenv"
    else
        BASENV_MODE="standalone"
    fi
    oradba_log DEBUG "Environment mode: ${BASENV_MODE}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_load_config
# Purpose.: Apply the config cascade: code defaults -> environment -> config
#           file -> command line
# Args....: None
# Returns.: 0 on success, RC_USAGE when an explicit --config file is missing
# Output..: Sets the ORADBA_BR_* variables; debug messages to log
# Notes...: The environment counts as the layer above the code defaults (the
#           standard oradba env exports its settings). The config file is
#           optional unless given with --config.
# ------------------------------------------------------------------------------
br_load_config() {
    # 1. Code defaults, kept where the environment already has a value
    ORADBA_BR_DAYS="${ORADBA_BR_DAYS:-28}"
    ORADBA_BR_REPORT_DIR="${ORADBA_BR_REPORT_DIR:-${ORADBA_LOG:-${ORADBA_BASE}/log}/backup_report}"
    ORADBA_BR_SLOT_TOLERANCE_MIN="${ORADBA_BR_SLOT_TOLERANCE_MIN:-90}"
    ORADBA_BR_WARN_LAG="${ORADBA_BR_WARN_LAG:-8}"
    ORADBA_BR_CRIT_LAG="${ORADBA_BR_CRIT_LAG:-20}"
    ORADBA_BR_SERVICE_PREFIX="${ORADBA_BR_SERVICE_PREFIX:-}"
    ORADBA_BR_RENDER_WINDOW="${ORADBA_BR_RENDER_WINDOW:-week}"
    ORADBA_BR_CATALOG_KEYS="${ORADBA_BR_CATALOG_KEYS:-RMAN_CATALOG}"

    # 2. Config file
    local conf="${CONFIG_FILE}"
    if [[ -n "${conf}" ]]; then
        if [[ ! -f "${conf}" ]]; then
            oradba_log ERROR "Config file not found: ${conf}"
            return "${RC_USAGE}"
        fi
    else
        conf="${ORADBA_CONFIG_DIR:-${ORADBA_BASE}/etc}/${CONFIG_FILE_NAME}"
    fi
    if [[ -f "${conf}" ]]; then
        load_config_file "${conf}" || return "${RC_USAGE}"
        oradba_log DEBUG "Config file: ${conf}"
        CONFIG_FILE="${conf}"
    else
        oradba_log DEBUG "No config file ${conf} - code defaults and environment apply"
    fi

    # 3. Command line
    [[ -n "${OPT_DAYS}" ]] && ORADBA_BR_DAYS="${OPT_DAYS}"
    [[ -n "${OPT_WINDOW}" ]] && ORADBA_BR_RENDER_WINDOW="${OPT_WINDOW}"
    [[ -n "${OPT_WARN_LAG}" ]] && ORADBA_BR_WARN_LAG="${OPT_WARN_LAG}"
    [[ -n "${OPT_CRIT_LAG}" ]] && ORADBA_BR_CRIT_LAG="${OPT_CRIT_LAG}"
    if [[ "${SUBCOMMAND}" == "collect" && -n "${OPT_OUT}" ]]; then
        ORADBA_BR_REPORT_DIR="${OPT_OUT%/}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_validate_config
# Purpose.: Check the effective settings after the cascade
# Args....: None
# Returns.: 0 when valid, RC_USAGE otherwise
# Output..: One error per invalid value, naming the variable
# Notes...: A value the script does not know is an error, never a silent
#           default - it may come from the environment or the config file.
# ------------------------------------------------------------------------------
br_validate_config() {
    local errors=0 name
    for name in ORADBA_BR_DAYS ORADBA_BR_SLOT_TOLERANCE_MIN ORADBA_BR_WARN_LAG ORADBA_BR_CRIT_LAG; do
        if [[ ! "${!name:-}" =~ ^[0-9]+$ ]]; then
            oradba_log ERROR "${name}='${!name:-}' is not a whole number (environment, config file or option)"
            errors=$((errors + 1))
        fi
    done
    if [[ "${ORADBA_BR_DAYS}" =~ ^[0-9]+$ ]] && ((10#${ORADBA_BR_DAYS} < 1)); then
        oradba_log ERROR "ORADBA_BR_DAYS must be at least 1"
        errors=$((errors + 1))
    fi
    if [[ "${ORADBA_BR_WARN_LAG}" =~ ^[0-9]+$ && "${ORADBA_BR_CRIT_LAG}" =~ ^[0-9]+$ ]] \
        && ((10#${ORADBA_BR_WARN_LAG} > 10#${ORADBA_BR_CRIT_LAG})); then
        oradba_log ERROR "Warning lag (${ORADBA_BR_WARN_LAG}) is above critical lag (${ORADBA_BR_CRIT_LAG})"
        errors=$((errors + 1))
    fi
    case "${ORADBA_BR_RENDER_WINDOW}" in
        week | weekend | day) ;;
        *)
            oradba_log ERROR "ORADBA_BR_RENDER_WINDOW='${ORADBA_BR_RENDER_WINDOW}' - use week, weekend or day"
            errors=$((errors + 1))
            ;;
    esac
    if [[ ! "${ORADBA_BR_SERVICE_PREFIX}" =~ ^[A-Za-z0-9_]*$ ]]; then
        oradba_log ERROR "ORADBA_BR_SERVICE_PREFIX='${ORADBA_BR_SERVICE_PREFIX}' - letters, digits and _ only"
        errors=$((errors + 1))
    fi
    if [[ ! "${ORADBA_BR_CATALOG_KEYS}" =~ ^[A-Za-z_][A-Za-z0-9_]*([[:space:]]+[A-Za-z_][A-Za-z0-9_]*)*$ ]]; then
        oradba_log ERROR "ORADBA_BR_CATALOG_KEYS='${ORADBA_BR_CATALOG_KEYS}' - one or more variable names"
        errors=$((errors + 1))
    fi
    if [[ -z "${ORADBA_BR_REPORT_DIR}" ]]; then
        oradba_log ERROR "ORADBA_BR_REPORT_DIR is empty"
        errors=$((errors + 1))
    fi
    ((errors == 0)) || return "${RC_USAGE}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_validate_options
# Purpose.: Check the subcommand options that are not part of the cascade
# Args....: None
# Returns.: 0 when valid, RC_USAGE otherwise
# Output..: One error per invalid option
# ------------------------------------------------------------------------------
br_validate_options() {
    local errors=0 sid
    case "${SUBCOMMAND}" in
        collect)
            OPT_SID="${OPT_SID:-ALL}"
            if [[ "${OPT_SID}" != "ALL" ]]; then
                local -a sids=()
                IFS=, read -ra sids <<< "${OPT_SID}"
                if ((${#sids[@]} == 0)); then
                    oradba_log ERROR "--sid is empty"
                    errors=$((errors + 1))
                fi
                for sid in "${sids[@]}"; do
                    if [[ ! "${sid}" =~ ${SID_REGEX} ]]; then
                        oradba_log ERROR "Invalid SID: '${sid}'"
                        errors=$((errors + 1))
                    fi
                done
            fi
            OPT_FORMAT="${OPT_FORMAT:-json}"
            if [[ "${OPT_FORMAT}" != "json" ]]; then
                oradba_log ERROR "collect --format '${OPT_FORMAT}' - only json"
                errors=$((errors + 1))
            fi
            ;;
        merge)
            if [[ -z "${OPT_IN}" ]]; then
                oradba_log ERROR "merge needs --in DIR"
                errors=$((errors + 1))
            elif [[ ! -d "${OPT_IN}" ]]; then
                oradba_log ERROR "Fragment directory not found: ${OPT_IN}"
                errors=$((errors + 1))
            fi
            ;;
        render)
            if [[ -z "${OPT_IN}" ]]; then
                oradba_log ERROR "render needs --in FILE"
                errors=$((errors + 1))
            elif [[ ! -f "${OPT_IN}" ]]; then
                oradba_log ERROR "Input file not found: ${OPT_IN}"
                errors=$((errors + 1))
            fi
            case "${OPT_FORMAT}" in
                svg | html) ;;
                "")
                    oradba_log ERROR "render needs --format svg|html"
                    errors=$((errors + 1))
                    ;;
                *)
                    oradba_log ERROR "render --format '${OPT_FORMAT}' - use svg or html"
                    errors=$((errors + 1))
                    ;;
            esac
            ;;
        show | gaps)
            if [[ -n "${OPT_SID}" && ! "${OPT_SID}" =~ ${SID_REGEX} ]]; then
                oradba_log ERROR "Invalid SID: '${OPT_SID}' (${SUBCOMMAND} takes one SID)"
                errors=$((errors + 1))
            fi
            if [[ -n "${OPT_IN}" && ! -f "${OPT_IN}" ]]; then
                oradba_log ERROR "Input file not found: ${OPT_IN}"
                errors=$((errors + 1))
            fi
            ;;
    esac
    ((errors == 0)) || return "${RC_USAGE}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_log_settings
# Purpose.: Show the effective settings of this run
# Args....: $1 - Log level (INFO for --dry-run, DEBUG otherwise)
# Returns.: 0
# Output..: Settings to log
# ------------------------------------------------------------------------------
br_log_settings() {
    local level="$1"
    oradba_log "${level}" "Config file: ${CONFIG_FILE:-none}"
    oradba_log "${level}" "Environment mode: ${BASENV_MODE}"
    oradba_log "${level}" "ORADBA_BR_DAYS=${ORADBA_BR_DAYS}"
    oradba_log "${level}" "ORADBA_BR_REPORT_DIR=${ORADBA_BR_REPORT_DIR}"
    oradba_log "${level}" "ORADBA_BR_SLOT_TOLERANCE_MIN=${ORADBA_BR_SLOT_TOLERANCE_MIN}"
    oradba_log "${level}" "ORADBA_BR_WARN_LAG=${ORADBA_BR_WARN_LAG}"
    oradba_log "${level}" "ORADBA_BR_CRIT_LAG=${ORADBA_BR_CRIT_LAG}"
    oradba_log "${level}" "ORADBA_BR_SERVICE_PREFIX=${ORADBA_BR_SERVICE_PREFIX:-<any>_bck_}"
    oradba_log "${level}" "ORADBA_BR_RENDER_WINDOW=${ORADBA_BR_RENDER_WINDOW}"
    oradba_log "${level}" "ORADBA_BR_CATALOG_KEYS=${ORADBA_BR_CATALOG_KEYS}"
    case "${SUBCOMMAND}" in
        collect) oradba_log "${level}" "collect: sid=${OPT_SID}, format=${OPT_FORMAT}" ;;
        merge) oradba_log "${level}" "merge: in=${OPT_IN}, out=${OPT_OUT:-stdout}" ;;
        render) oradba_log "${level}" "render: in=${OPT_IN}, format=${OPT_FORMAT}, out=${OPT_OUT:-stdout}" ;;
        show | gaps) oradba_log "${level}" "${SUBCOMMAND}: sid=${OPT_SID:-all}, in=${OPT_IN:-newest fragments}" ;;
    esac
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_not_implemented
# Purpose.: Fail a subcommand that is not built yet, naming its phase
# Args....: None
# Returns.: RC_FAILED
# Output..: Error to log
# ------------------------------------------------------------------------------
br_not_implemented() {
    oradba_log ERROR "${SUBCOMMAND} is not implemented yet (phase ${SUBCOMMAND_PHASE[${SUBCOMMAND}]} of the" \
        "backup report) - nothing was done"
    return "${RC_FAILED}"
}

# ------------------------------------------------------------------------------
# Function: br_cron_value
# Purpose.: Convert one cron value (number or month/day name) to a number
# Args....: $1 - Value (e.g. 5, 07, mon, jan)
#           $2 - Field kind: minute | hour | dom | month | dow
# Returns.: 0 on success, 1 when the value is not valid for the field
# Output..: Sets BR_VAL
# ------------------------------------------------------------------------------
br_cron_value() {
    local value="${1,,}" kind="$2"
    BR_VAL=""
    if [[ "${value}" =~ ^[0-9]+$ ]]; then
        BR_VAL=$((10#${value}))
        return 0
    fi
    local -a names=()
    case "${kind}" in
        month) names=(x jan feb mar apr may jun jul aug sep oct nov dec) ;;
        dow) names=(sun mon tue wed thu fri sat) ;;
        *) return 1 ;;
    esac
    local i
    for i in "${!names[@]}"; do
        if [[ "${names[${i}]}" == "${value}" && "${value}" != "x" ]]; then
            BR_VAL="${i}"
            return 0
        fi
    done
    return 1
}

# ------------------------------------------------------------------------------
# Function: br_cron_expand
# Purpose.: Expand one cron field into a sorted list of values
# Args....: $1 - Field (lists, ranges, steps, *, names)
#           $2 - Lowest value of the field
#           $3 - Highest value of the field
#           $4 - Field kind: minute | hour | dom | month | dow
# Returns.: 0 on success, 1 when the field is not valid
# Output..: Sets BR_RET to the comma separated values (e.g. 1,2,3,4,5)
# Notes...: dow accepts 7 as Sunday and stores it as 0. "a/n" means from a to
#           the highest value in steps of n (vixie cron).
# ------------------------------------------------------------------------------
br_cron_expand() {
    local field="$1" lo="$2" hi="$3" kind="$4"
    BR_RET=""
    [[ -n "${field}" && "${field}" != *,,* && "${field}" != ,* && "${field}" != *, ]] || return 1
    local -a parts=()
    local -A seen=()
    local part range step a b v top="${hi}"
    [[ "${kind}" == "dow" ]] && top=7
    IFS=, read -ra parts <<< "${field}"
    for part in "${parts[@]}"; do
        step=1
        range="${part}"
        if [[ "${part}" == */* ]]; then
            range="${part%%/*}"
            step="${part#*/}"
            [[ "${step}" =~ ^[0-9]+$ ]] || return 1
            step=$((10#${step}))
            ((step > 0)) || return 1
        fi
        if [[ "${range}" == "*" ]]; then
            a="${lo}"
            b="${hi}"
        elif [[ "${range}" == ?*-?* ]]; then
            br_cron_value "${range%%-*}" "${kind}" || return 1
            a="${BR_VAL}"
            br_cron_value "${range#*-}" "${kind}" || return 1
            b="${BR_VAL}"
        else
            br_cron_value "${range}" "${kind}" || return 1
            a="${BR_VAL}"
            b="${a}"
            [[ "${part}" == */* ]] && b="${top}"
        fi
        ((a >= lo && b <= top && a <= b)) || return 1
        for ((v = a; v <= b; v += step)); do
            if [[ "${kind}" == "dow" ]] && ((v == 7)); then
                seen[0]=1
            else
                seen[${v}]=1
            fi
        done
    done
    for ((v = lo; v <= hi; v++)); do
        [[ -n "${seen[${v}]:-}" ]] && BR_RET+="${BR_RET:+,}${v}"
    done
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_service_type
# Purpose.: Map a backup service name to its schedule type
# Args....: $1 - Token from a crontab line
# Returns.: 0 when the token is a backup service of the configured prefix,
#           2 when it is a backup service with another prefix, 1 otherwise
# Output..: Sets BR_RET to inc0 | inc1 | arc
# Notes...: <prefix>inc0 -> inc0, <prefix>inc1c (or inc1) -> inc1,
#           <prefix>arc -> arc. Empty ORADBA_BR_SERVICE_PREFIX = any
#           <name>_bck_ prefix.
# ------------------------------------------------------------------------------
br_service_type() {
    local token="$1" kind
    BR_RET=""
    [[ "${token}" =~ ^[A-Za-z0-9_]+_bck_(inc0|inc1c|inc1|arc)$ ]] || return 1
    kind="${BASH_REMATCH[1]}"
    if [[ -n "${ORADBA_BR_SERVICE_PREFIX}" && "${token}" != "${ORADBA_BR_SERVICE_PREFIX}${kind}" ]]; then
        return 2
    fi
    case "${kind}" in
        inc0) BR_RET="inc0" ;;
        inc1c | inc1) BR_RET="inc1" ;;
        arc) BR_RET="arc" ;;
    esac
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_parse_cron_line
# Purpose.: Parse one crontab line that mentions a backup service
# Args....: $1 - Crontab line (leading blanks removed)
# Returns.: 0 when schedule records were added, 1 when the line is skipped
#           (reason logged as WARN), 2 when the service has another prefix
# Output..: Appends to BR_SCHED: sid TAB type TAB service TAB minute TAB hour
#           TAB dom TAB month TAB dow TAB raw - one record per minute/hour
#           combination of the line
# Notes...: A line counts when it calls rman_exec.ksh, oradba_backup.sh or
#           oradba_rman.sh with a <name>_bck_inc0|inc1c|arc service and names
#           its SID with -t SID or --sid SID[,SID...] (also -t=, --sid=).
# ------------------------------------------------------------------------------
br_parse_cron_line() {
    local line="$1"
    local -a tok=() fields=() sids=()
    read -ra tok <<< "${line}"
    local start=5
    case "${tok[0]}" in
        @hourly) fields=(0 '*' '*' '*' '*') ;;
        @daily | @midnight) fields=(0 0 '*' '*' '*') ;;
        @weekly) fields=(0 0 '*' '*' 0) ;;
        @monthly) fields=(0 0 1 '*' '*') ;;
        @yearly | @annually) fields=(0 0 1 1 '*') ;;
        @*)
            oradba_log WARN "crontab line skipped (${tok[0]} has no schedule time): ${line}"
            return 1
            ;;
        *) fields=("${tok[@]:0:5}") ;;
    esac
    [[ "${tok[0]}" == @* ]] && start=1
    if ((${#tok[@]} <= start)); then
        oradba_log WARN "crontab line skipped (not a cron entry): ${line}"
        return 1
    fi

    local i t value script="" service="" type="" other=""
    for ((i = start; i < ${#tok[@]}; i++)); do
        t="${tok[${i}]//[\"\']/}"
        case "${t##*/}" in
            rman_exec.ksh | oradba_backup.sh | oradba_rman.sh) script="${t##*/}" ;;
        esac
        value=""
        case "${t}" in
            -t | --sid) value="${tok[$((i + 1))]:-}" ;;
            -t=* | --sid=*) value="${t#*=}" ;;
        esac
        if [[ -n "${value}" ]]; then
            local -a more=()
            IFS=, read -ra more <<< "${value//[\"\']/}"
            sids+=("${more[@]}")
        fi
        [[ -n "${service}" ]] && continue
        local rc=0
        br_service_type "${t#*=}" || rc=$?
        case "${rc}" in
            0)
                service="${t#*=}"
                type="${BR_RET}"
                ;;
            2) other="${t#*=}" ;;
        esac
    done

    if [[ -z "${script}" ]]; then
        [[ -z "${service}${other}" ]] && return 1
        oradba_log WARN "crontab line skipped (no rman_exec.ksh, oradba_backup.sh or oradba_rman.sh): ${line}"
        return 1
    fi
    if [[ -z "${service}" ]]; then
        if [[ -n "${other}" ]]; then
            oradba_log DEBUG "crontab line ignored (service ${other} does not match" \
                "ORADBA_BR_SERVICE_PREFIX=${ORADBA_BR_SERVICE_PREFIX}): ${line}"
            return 2
        fi
        oradba_log WARN "crontab line skipped (no <name>_bck_inc0|inc1c|arc service): ${line}"
        return 1
    fi
    if ((${#sids[@]} == 0)); then
        oradba_log WARN "crontab line skipped (no -t SID or --sid SID): ${line}"
        return 1
    fi
    local sid
    for sid in "${sids[@]}"; do
        if [[ ! "${sid}" =~ ${SID_REGEX} ]]; then
            oradba_log WARN "crontab line skipped (invalid SID '${sid}'): ${line}"
            return 1
        fi
    done

    local minutes hours dom month dow
    if ! br_cron_expand "${fields[0]}" 0 59 minute; then
        oradba_log WARN "crontab line skipped (minute field '${fields[0]}'): ${line}"
        return 1
    fi
    minutes="${BR_RET}"
    if ! br_cron_expand "${fields[1]}" 0 23 hour; then
        oradba_log WARN "crontab line skipped (hour field '${fields[1]}'): ${line}"
        return 1
    fi
    hours="${BR_RET}"
    local -a names=(dom month dow) lows=(1 1 0) highs=(31 12 6) values=()
    for i in 0 1 2; do
        if [[ "${fields[$((i + 2))]}" == "*" ]]; then
            values+=("*")
        elif br_cron_expand "${fields[$((i + 2))]}" "${lows[${i}]}" "${highs[${i}]}" "${names[${i}]}"; then
            values+=("${BR_RET}")
        else
            oradba_log WARN "crontab line skipped (${names[${i}]} field '${fields[$((i + 2))]}'): ${line}"
            return 1
        fi
    done
    dom="${values[0]}"
    month="${values[1]}"
    dow="${values[2]}"

    local h m
    local -a hour_list=() minute_list=()
    IFS=, read -ra hour_list <<< "${hours}"
    IFS=, read -ra minute_list <<< "${minutes}"
    for sid in "${sids[@]}"; do
        for h in "${hour_list[@]}"; do
            for m in "${minute_list[@]}"; do
                BR_SCHED+=("${sid}"$'\t'"${type}"$'\t'"${service}"$'\t'"${m}"$'\t'"${h}"$'\t'"${dom}"$'\t'"${month}"$'\t'"${dow}"$'\t'"${line}")
            done
        done
    done
    oradba_log DEBUG "crontab: ${script} ${service} (${type}) for ${sids[*]}: ${line}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_parse_crontab
# Purpose.: Parse crontab text into schedule records
# Args....: $1 - Crontab text
# Returns.: 0
# Output..: Fills BR_SCHED (see br_parse_cron_line); summary to log
# Notes...: Only lines that mention _bck_ are looked at - foreign entries never
#           reach a fragment. Every backup line that cannot be used is named in
#           a WARN; lines of another service prefix are counted.
# ------------------------------------------------------------------------------
br_parse_crontab() {
    local text="$1" line trimmed used=0 skipped=0 other=0 rc
    BR_SCHED=()
    while IFS= read -r line || [[ -n "${line}" ]]; do
        trimmed="${line#"${line%%[![:space:]]*}"}"
        trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"
        [[ -z "${trimmed}" || "${trimmed}" == \#* ]] && continue
        [[ "${trimmed}" == *_bck_* ]] || continue
        rc=0
        br_parse_cron_line "${trimmed}" || rc=$?
        case "${rc}" in
            0) used=$((used + 1)) ;;
            2) other=$((other + 1)) ;;
            *) skipped=$((skipped + 1)) ;;
        esac
    done <<< "${text}"
    oradba_log DEBUG "crontab: ${used} backup lines used, ${skipped} skipped, ${other} of another prefix"
    if ((other > 0)); then
        oradba_log INFO "crontab: ${other} backup line(s) of another service prefix ignored" \
            "(ORADBA_BR_SERVICE_PREFIX=${ORADBA_BR_SERVICE_PREFIX}; --debug names them)"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_read_crontab
# Purpose.: Read the crontab of the executing user
# Args....: None
# Returns.: 0 (an unreadable crontab means an empty schedule, not a failure)
# Output..: Sets BR_RET to the crontab text; WARN when it cannot be read
# ------------------------------------------------------------------------------
br_read_crontab() {
    BR_RET=""
    if ! command -v crontab > /dev/null 2>&1; then
        oradba_log WARN "crontab command not found - fragments carry no schedule"
        return 0
    fi
    local text rc=0
    text="$(crontab -l 2>&1)" || rc=$?
    if ((rc != 0)); then
        if [[ "${text}" == *"no crontab for"* ]]; then
            oradba_log INFO "No crontab for this user - fragments carry no schedule"
        else
            oradba_log WARN "crontab -l failed (rc ${rc}): ${text%%$'\n'*} - fragments carry no schedule"
        fi
        return 0
    fi
    BR_RET="${text}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_read_oratab
# Purpose.: Read the database SIDs and their Oracle homes from oratab
# Args....: None
# Returns.: 0
# Output..: Fills BR_ORATAB_SIDS (in oratab order) and BR_ORATAB_HOME[sid]
# Notes...: Skips comments, ASM (+), -MGMTDB, '*' and dummy entries (flag D).
#           A SID that does not match SID_REGEX is named in a WARN.
# ------------------------------------------------------------------------------
br_read_oratab() {
    BR_ORATAB_SIDS=()
    BR_ORATAB_HOME=()
    local oratab sid home flag rest
    oratab="$(get_oratab_path)" || true
    if [[ ! -f "${oratab}" ]]; then
        oradba_log DEBUG "No oratab at ${oratab}"
        return 0
    fi
    while IFS=: read -r sid home flag rest || [[ -n "${sid}" ]]; do
        sid="${sid//[[:space:]]/}"
        [[ -z "${sid}" || "${sid}" == \#* || "${sid}" == "*" ]] && continue
        [[ "${sid}" == +* || "${sid}" == -* ]] && continue
        [[ "${flag:-}" == D* ]] && continue
        if [[ ! "${sid}" =~ ${SID_REGEX} ]]; then
            oradba_log WARN "oratab ${oratab}: entry '${sid}' skipped (not a valid SID)"
            continue
        fi
        [[ -n "${BR_ORATAB_HOME[${sid}]:-}" ]] && continue
        BR_ORATAB_SIDS+=("${sid}")
        BR_ORATAB_HOME[${sid}]="${home}"
    done < "${oratab}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_sid_home
# Purpose.: Find the Oracle home of a SID
# Args....: $1 - SID
# Returns.: 0 when found, 1 otherwise
# Output..: Sets BR_RET to the Oracle home
# Notes...: oratab first; the current environment (ORACLE_SID/ORACLE_HOME,
#           read only) for a SID that is not in oratab.
# ------------------------------------------------------------------------------
br_sid_home() {
    local sid="$1"
    BR_RET="${BR_ORATAB_HOME[${sid}]:-}"
    if [[ -z "${BR_RET}" && "${ORACLE_SID:-}" == "${sid}" ]]; then
        BR_RET="${ORACLE_HOME:-}"
    fi
    [[ -n "${BR_RET}" ]]
}

# ------------------------------------------------------------------------------
# Function: br_sid_base
# Purpose.: Find the ORACLE_BASE of a SID
# Args....: $1 - Oracle home
# Returns.: 0
# Output..: Sets BR_RET to the Oracle base
# Notes...: orabase of the home when it runs, else ORACLE_BASE from the
#           environment, else the oradba convention default (with WARN).
# ------------------------------------------------------------------------------
br_sid_base() {
    local home="$1" base=""
    if [[ -x "${home}/bin/orabase" ]]; then
        base="$(env ORACLE_HOME="${home}" "${home}/bin/orabase" 2> /dev/null)" || base=""
    fi
    [[ -n "${base}" ]] || base="$(oradba_default_oracle_base)"
    BR_RET="${base}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_catalog_connect
# Purpose.: Read the RMAN catalog connect of a SID from its RMAN config file
# Args....: $1 - SID
#           $2 - Oracle base
# Returns.: 0 when a catalog connect was found, 1 for nocatalog, 2 when the
#           config names a catalog that cannot be used (reason in BR_RET)
# Output..: Sets BR_CATALOG (connect string, never logged), BR_RMAN_CONF (file
#           or empty), BR_RET (reason for rc 2)
# Notes...: Files, first found wins: <base>/admin/<sid>/etc/rman.conf
#           (tvdbackup), then oradba_rman.conf (oradba_rman.sh). The file is
#           read line by line, never sourced; the keys come from
#           ORADBA_BR_CATALOG_KEYS. Empty or "nocatalog" = no catalog.
# ------------------------------------------------------------------------------
br_catalog_connect() {
    local sid="$1" base="$2" file key line value
    BR_CATALOG=""
    BR_RMAN_CONF=""
    BR_RET=""
    for file in "${base}/admin/${sid}/etc/rman.conf" "${base}/admin/${sid}/etc/oradba_rman.conf"; do
        if [[ -f "${file}" ]]; then
            BR_RMAN_CONF="${file}"
            break
        fi
    done
    if [[ -z "${BR_RMAN_CONF}" ]]; then
        oradba_log DEBUG "${sid}: no rman.conf or oradba_rman.conf below ${base}/admin/${sid}/etc - nocatalog"
        return 1
    fi
    if [[ ! -r "${BR_RMAN_CONF}" ]]; then
        BR_RET="${BR_RMAN_CONF} not readable"
        return 2
    fi
    local -a keys=()
    read -ra keys <<< "${ORADBA_BR_CATALOG_KEYS}"
    value=""
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line#export }"
        for key in "${keys[@]}"; do
            if [[ "${line}" == "${key}="* ]]; then
                value="${line#*=}"
            fi
        done
    done < "${BR_RMAN_CONF}"
    value="${value%"${value##*[![:space:]]}"}"
    if [[ "${value}" =~ ^\"(.*)\"$ || "${value}" =~ ^\'(.*)\'$ ]]; then
        value="${BASH_REMATCH[1]}"
    fi
    if [[ -z "${value}" || "${value,,}" == "nocatalog" ]]; then
        oradba_log DEBUG "${sid}: ${BR_RMAN_CONF} names no catalog (${ORADBA_BR_CATALOG_KEYS}) - nocatalog"
        return 1
    fi
    if [[ "${value}" == *'$'* || "${value}" == *'`'* ]]; then
        BR_RET="catalog connect in ${BR_RMAN_CONF} uses shell expansion - not read, the file is never sourced"
        return 2
    fi
    BR_CATALOG="${value}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_sqlplus
# Purpose.: Run a SQL*Plus script for one SID
# Args....: $1 - SID
#           $2 - Oracle home
#           stdin - SQL*Plus script (connects itself, /nolog)
# Returns.: Exit code of sqlplus, 127 when the binary is missing
# Output..: SQL*Plus output (stdout and stderr)
# Notes...: ORACLE_SID/ORACLE_HOME are given to the child process only - the
#           environment of this script stays untouched (BasEnv).
# ------------------------------------------------------------------------------
br_sqlplus() {
    local sid="$1" home="$2"
    if [[ ! -x "${home}/bin/sqlplus" ]]; then
        oradba_log WARN "${sid}: ${home}/bin/sqlplus not found or not executable"
        return 127
    fi
    env ORACLE_SID="${sid}" ORACLE_HOME="${home}" \
        LD_LIBRARY_PATH="${home}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}" \
        "${home}/bin/sqlplus" -S -L /nolog 2>&1
}

# ------------------------------------------------------------------------------
# Function: br_sql_header
# Purpose.: SQL*Plus settings for machine-readable output
# Args....: None
# Returns.: 0
# Output..: Sets BR_RET
# ------------------------------------------------------------------------------
br_sql_header() {
    BR_RET="SET PAGESIZE 0 LINESIZE 32767 TRIMSPOOL ON TRIMOUT ON TAB OFF
SET HEADING OFF FEEDBACK OFF VERIFY OFF ECHO OFF TERMOUT ON SQLBLANKLINES OFF"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_sql_error
# Purpose.: First Oracle/SQL*Plus error line of an output
# Args....: $1 - SQL*Plus output
# Returns.: 0
# Output..: Sets BR_RET (at most 200 characters, "no error line" when none)
# ------------------------------------------------------------------------------
br_sql_error() {
    local line
    BR_RET="no error line"
    while IFS= read -r line; do
        if [[ "${line}" =~ ^(ORA|SP2|TNS)-[0-9]+ ]]; then
            BR_RET="${line:0:200}"
            break
        fi
    done <<< "$1"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_probe_instance
# Purpose.: Check that the instance of a SID is at least MOUNTED
# Args....: $1 - SID
#           $2 - Oracle home
# Returns.: 0 when MOUNTED or OPEN, 1 otherwise (reason in BR_RET)
# Output..: Sets BR_DB_NAME, BR_DBID, BR_RESETLOGS
# ------------------------------------------------------------------------------
br_probe_instance() {
    local sid="$1" home="$2" out rc=0 line status=""
    BR_DB_NAME=""
    BR_DBID=""
    BR_RESETLOGS=""
    br_sql_header
    out="$(br_sqlplus "${sid}" "${home}" << EOF
${BR_RET}
CONNECT / AS SYSDBA
SELECT 'BR_INST|' || status FROM v\$instance;
SELECT 'BR_DB|' || dbid || '|' || name || '|' || resetlogs_change# FROM v\$database;
EXIT
EOF
    )" || rc=$?
    while IFS= read -r line; do
        case "${line}" in
            BR_INST\|*) status="${line#BR_INST|}" ;;
            BR_DB\|*) IFS='|' read -r _ BR_DBID BR_DB_NAME BR_RESETLOGS <<< "${line}" ;;
        esac
    done <<< "${out}"
    case "${status}" in
        MOUNTED | OPEN | "OPEN MIGRATE")
            if [[ -z "${BR_DB_NAME}" || ! "${BR_DBID}" =~ ^[0-9]+$ ]]; then
                br_sql_error "${out}"
                BR_RET="v\$database not readable (${BR_RET})"
                return 1
            fi
            return 0
            ;;
        "")
            br_sql_error "${out}"
            BR_RET="instance not available (sqlplus rc ${rc}, ${BR_RET})"
            return 1
            ;;
        *)
            BR_RET="instance ${status}, needs at least MOUNTED"
            return 1
            ;;
    esac
}

# ------------------------------------------------------------------------------
# Function: br_jobs_sql
# Purpose.: SQL for the backup job runtimes (spec 9.1)
# Args....: $1 - controlfile | catalog
#           $2 - DBID (catalog only)
# Returns.: 0
# Output..: Sets BR_RET; rows are BR_JOB|input_type|start|end|elapsed_s|
#           status|input_bytes|output_bytes|compression_ratio|device
# Notes...: The window is a literal (ORADBA_BR_DAYS is validated as a whole
#           number): a bind needs EXECUTE (PL/SQL), which a MOUNTED instance
#           does not run. The catalog rows are filtered by DBID, not by name.
# ------------------------------------------------------------------------------
br_jobs_sql() {
    local source="$1" dbid="${2:-}" view filter=""
    if [[ "${source}" == "catalog" ]]; then
        view="rc_rman_backup_job_details"
        filter="db_key IN (SELECT db_key FROM rc_database WHERE dbid = ${dbid}) AND "
    else
        view="v\$rman_backup_job_details"
    fi
    BR_RET="SELECT 'BR_JOB|' || input_type
       || '|' || TO_CHAR(start_time, 'YYYY-MM-DD\"T\"HH24:MI:SS')
       || '|' || TO_CHAR(end_time, 'YYYY-MM-DD\"T\"HH24:MI:SS')
       || '|' || TO_CHAR(ROUND(elapsed_seconds))
       || '|' || status
       || '|' || TO_CHAR(input_bytes)
       || '|' || TO_CHAR(output_bytes)
       || '|' || TO_CHAR(compression_ratio, 'FM9999999990D00', 'NLS_NUMERIC_CHARACTERS=''.,''')
       || '|' || output_device_type
FROM   ${view}
WHERE  ${filter}start_time > SYSDATE - $((10#${ORADBA_BR_DAYS}))
ORDER  BY start_time;"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_arc_sql
# Purpose.: SQL for the backed-up archivelog sequences (spec 9.2)
# Args....: $1 - controlfile | catalog
#           $2 - DBID (catalog only)
#           $3 - RESETLOGS_CHANGE# of the current incarnation
# Returns.: 0
# Output..: Sets BR_RET; rows are BR_ARC|thread|sequence|first_time|next_time
# Notes...: Filtered on NEXT_TIME (the spec names COMPLETION_TIME) and on
#           the current incarnation, so sequences restarted by a RESETLOGS
#           never show up as a gap.
# ------------------------------------------------------------------------------
br_arc_sql() {
    local source="$1" dbid="${2:-}" resetlogs="$3" view filter=""
    if [[ "${source}" == "catalog" ]]; then
        view="rc_backup_archivelog_details"
        filter="db_key IN (SELECT db_key FROM rc_database WHERE dbid = ${dbid}) AND "
    else
        view="v\$backup_archivelog_details"
    fi
    BR_RET="SELECT 'BR_ARC|' || thread# || '|' || sequence#
       || '|' || TO_CHAR(first_time, 'YYYY-MM-DD\"T\"HH24:MI:SS')
       || '|' || TO_CHAR(next_time, 'YYYY-MM-DD\"T\"HH24:MI:SS')
FROM   ${view}
WHERE  ${filter}resetlogs_change# = ${resetlogs}
AND    next_time > SYSDATE - $((10#${ORADBA_BR_DAYS}))
ORDER  BY thread#, sequence#;"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_cur_sql
# Purpose.: SQL for the current archived sequence per thread (spec 9.3)
# Args....: None
# Returns.: 0
# Output..: Sets BR_RET; rows are BR_CUR|thread|max_sequence
# Notes...: Always from the local controlfile (V$ARCHIVED_LOG, current
#           incarnation) - decision 3 of the spec, also with a catalog source.
# ------------------------------------------------------------------------------
br_cur_sql() {
    BR_RET="SELECT 'BR_CUR|' || thread# || '|' || MAX(sequence#)
FROM   v\$archived_log
WHERE  resetlogs_change# = (SELECT resetlogs_change# FROM v\$database)
GROUP  BY thread#
ORDER  BY thread#;"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_archivelog_json
# Purpose.: Condense the BR_ARC and BR_CUR rows into the archivelog object
#           (spec section 10)
# Args....: $1 - Rows (BR_ARC / BR_CUR lines, other lines are ignored)
# Returns.: 0
# Output..: Sets BR_JSON_ARC (JSON object, indented for the fragment) and
#           BR_ARC_SUMMARY (one line per thread: thread last current lag gaps)
# Notes...: Per thread: distinct backed-up sequences; every missing run
#           between the lowest and highest one is a gap, gap_after_time is the
#           next_time of the sequence before the hole. backup_lag = current
#           sequence - highest backed-up sequence; null when either side is
#           missing. sort + awk, no jq.
# ------------------------------------------------------------------------------
br_archivelog_json() {
    local rows="$1" out
    out="$(sort -t '|' -k2,2n -k3,3n <<< "${rows}" | awk -F '|' '
        function jstr(v) { return (v == "" ? "null" : "\"" v "\"") }
        $1 == "BR_ARC" && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ {
            t = $2 + 0; q = $3 + 0
            thr[t] = 1
            if (wf == "" || $4 < wf) wf = $4
            if (wn == "" || $5 > wn) wn = $5
            if ((t, q) in seen) { if ($5 > nxt[t, q]) nxt[t, q] = $5; next }
            seen[t, q] = 1; nxt[t, q] = $5; cnt++
            if (t in last && q > last[t] + 1) {
                ng++; gt[ng] = t; gs[ng] = last[t] + 1; ge[ng] = q - 1; ga[ng] = nxt[t, last[t]]
                tgaps[t]++
            }
            last[t] = q
            next
        }
        $1 == "BR_CUR" && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ { thr[$2 + 0] = 1; cur[$2 + 0] = $3 + 0 }
        END {
            n = 0
            for (t in thr) { n++; tl[n] = t + 0 }
            for (i = 2; i <= n; i++) { v = tl[i]; for (j = i - 1; j >= 1 && tl[j] > v; j--) tl[j + 1] = tl[j]; tl[j + 1] = v }
            printf "{\n    \"window_first_time\": %s,\n    \"window_next_time\": %s,\n", jstr(wf), jstr(wn)
            printf "    \"seq_count\": %d,\n    \"thread_count\": %d,\n    \"gaps\": [", cnt, n
            for (i = 1; i <= ng; i++) {
                printf "%s\n      { \"thread\": %d, \"gap_start_seq\": %d, \"gap_end_seq\": %d, \"gap_after_time\": %s }", \
                    (i > 1 ? "," : ""), gt[i], gs[i], ge[i], jstr(ga[i])
            }
            printf "%s],\n    \"backup_lag\": [", (ng > 0 ? "\n    " : "")
            for (i = 1; i <= n; i++) {
                t = tl[i]
                lb = (t in last) ? last[t] : "null"
                cs = (t in cur) ? cur[t] : "null"
                lg = ((t in last) && (t in cur)) ? cur[t] - last[t] : "null"
                printf "%s\n      { \"thread\": %d, \"last_backed_up_seq\": %s, \"current_seq\": %s, \"lag\": %s }", \
                    (i > 1 ? "," : ""), t, lb, cs, lg
                sm = sm "BR_SUM " t " " lb " " cs " " lg " " (tgaps[t] + 0) "\n"
            }
            printf "%s]\n  }\n", (n > 0 ? "\n    " : "")
            printf "%s", sm
        }')"
    BR_JSON_ARC=""
    BR_ARC_SUMMARY=""
    local line
    while IFS= read -r line; do
        if [[ "${line}" == "BR_SUM "* ]]; then
            BR_ARC_SUMMARY+="${BR_ARC_SUMMARY:+$'\n'}${line#BR_SUM }"
        else
            BR_JSON_ARC+="${BR_JSON_ARC:+$'\n'}${line}"
        fi
    done <<< "${out}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_query_source
# Purpose.: Run the data queries of one source and keep the BR_ rows
# Args....: $1 - SID
#           $2 - Oracle home
#           $3 - controlfile | catalog
#           $4 - Queries to run: any of jobs arc cur (cur: controlfile only)
# Returns.: 0 when the script ran to its end marker, 1 otherwise (reason in
#           BR_RET)
# Output..: Appends the BR_* lines of the output to BR_ROWS
# Notes...: The catalog connect goes to sqlplus on stdin, never on the command
#           line, and is never logged. The end marker proves that every query
#           ran: a failed CONNECT leaves it out even when sqlplus exits 0.
# ------------------------------------------------------------------------------
br_query_source() {
    local sid="$1" home="$2" source="$3" wanted="$4" out rc=0 connect="CONNECT / AS SYSDBA" header queries=""
    local end_view part rows=""
    br_sql_header
    header="${BR_RET}"
    if [[ "${source}" == "catalog" ]]; then
        connect="CONNECT ${BR_CATALOG}"
        end_view="dual"
    else
        end_view="v\$instance"
    fi
    for part in ${wanted}; do
        case "${part}" in
            jobs) br_jobs_sql "${source}" "${BR_DBID}" ;;
            arc) br_arc_sql "${source}" "${BR_DBID}" "${BR_RESETLOGS}" ;;
            cur) br_cur_sql ;;
        esac
        queries+="${queries:+$'\n'}${BR_RET}"
    done
    out="$(br_sqlplus "${sid}" "${home}" << EOF
${header}
WHENEVER SQLERROR EXIT FAILURE
${connect}
${queries}
SELECT 'BR_END' FROM ${end_view};
EXIT
EOF
    )" || rc=$?
    local line ended="false"
    while IFS= read -r line; do
        case "${line}" in
            BR_END) ended="true" ;;
            BR_*) rows+="${rows:+$'\n'}${line}" ;;
        esac
    done <<< "${out}"
    if ((rc != 0)) || [[ "${ended}" != "true" ]]; then
        br_sql_error "${out}"
        BR_RET="${source} query failed (sqlplus rc ${rc}, ${BR_RET})"
        return 1
    fi
    BR_ROWS+="${BR_ROWS:+${rows:+$'\n'}}${rows}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_json_str
# Purpose.: Quote a value as a JSON string
# Args....: $1 - Value
# Returns.: 0
# Output..: Sets BR_RET to the quoted string
# ------------------------------------------------------------------------------
br_json_str() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\n'/\\n}"
    s="${s//[[:cntrl:]]/}"
    BR_RET="\"${s}\""
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_json_num
# Purpose.: A number for JSON, null when the value is not a number
# Args....: $1 - Value
# Returns.: 0
# Output..: Sets BR_RET
# ------------------------------------------------------------------------------
br_json_num() {
    BR_RET="null"
    if [[ "$1" =~ ^(-?)0*([0-9]+(\.[0-9]+)?)$ ]]; then
        BR_RET="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_days_from_civil
# Purpose.: Day number of a calendar date (days since 1970-01-01)
# Args....: $1 - Year, $2 - Month (1-12), $3 - Day (1-31)
# Returns.: 0
# Output..: Sets BR_VAL
# Notes...: Pure integer arithmetic (H. Hinnant, days_from_civil) - no GNU or
#           BSD date needed, the same result on Linux, AIX and macOS.
# ------------------------------------------------------------------------------
br_days_from_civil() {
    local y=$((10#$1)) m=$((10#$2)) d=$((10#$3)) era yoe doy doe
    ((m <= 2)) && y=$((y - 1))
    era=$(((y >= 0 ? y : y - 399) / 400))
    yoe=$((y - era * 400))
    doy=$(((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1))
    doe=$((yoe * 365 + yoe / 4 - yoe / 100 + doy))
    BR_VAL=$((era * 146097 + doe - 719468))
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_civil_from_days
# Purpose.: Calendar date and weekday of a day number
# Args....: $1 - Days since 1970-01-01
# Returns.: 0
# Output..: Sets BR_Y, BR_M, BR_D and BR_WD (0 = Sunday)
# ------------------------------------------------------------------------------
br_civil_from_days() {
    local z=$(($1 + 719468)) era doe yoe doy mp
    era=$(((z >= 0 ? z : z - 146096) / 146097))
    doe=$((z - era * 146097))
    yoe=$(((doe - doe / 1460 + doe / 36524 - doe / 146096) / 365))
    doy=$((doe - (365 * yoe + yoe / 4 - yoe / 100)))
    mp=$(((5 * doy + 2) / 153))
    BR_D=$((doy - (153 * mp + 2) / 5 + 1))
    BR_M=$((mp < 10 ? mp + 3 : mp - 9))
    # shellcheck disable=SC2034 # part of the result (date of a day number)
    BR_Y=$((yoe + era * 400 + (BR_M <= 2 ? 1 : 0)))
    BR_WD=$((($1 % 7 + 7 + 4) % 7))
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_cron_day_matches
# Purpose.: Test whether a cron schedule runs on a day
# Args....: $1 - dom list or `*`, $2 - month list or `*`, $3 - dow list or `*`
#           $4 - Day number (days since 1970-01-01)
# Returns.: 0 when the schedule runs that day, 1 otherwise
# Notes...: cron semantics: when both dom and dow are restricted, either one
#           matching is enough; month must always match.
# ------------------------------------------------------------------------------
br_cron_day_matches() {
    local dom="$1" month="$2" dow="$3" dom_ok=1 dow_ok=1
    br_civil_from_days "$4"
    [[ "${month}" == "*" || ",${month}," == *",${BR_M},"* ]] || return 1
    [[ "${dom}" == "*" || ",${dom}," == *",${BR_D},"* ]] && dom_ok=0
    [[ "${dow}" == "*" || ",${dow}," == *",${BR_WD},"* ]] && dow_ok=0
    if [[ "${dom}" != "*" && "${dow}" != "*" ]]; then
        ((dom_ok == 0 || dow_ok == 0))
        return
    fi
    ((dom_ok == 0 && dow_ok == 0))
}

# ------------------------------------------------------------------------------
# Function: br_classify_incr
# Purpose.: Class of a DB INCR job from the nearest inc0/inc1 crontab slot
#           (spec section 7, rule 3)
# Args....: $1 - SID
#           $2 - Job start (YYYY-MM-DDTHH:MI:SS)
# Returns.: 0
# Output..: Sets BR_RET to inc0 | inc1 | incr_unknown and BR_WHY (empty, or
#           "no slot" / "tie" / "bad start" for incr_unknown)
# Notes...: Candidates are the nominal starts of every inc0/inc1 slot of the
#           SID on the days around the job, as far as the tolerance
#           (ORADBA_BR_SLOT_TOLERANCE_MIN) reaches. The nearest slot within the
#           tolerance wins; equally near slots of different type leave the job
#           incr_unknown, never a guess.
# ------------------------------------------------------------------------------
br_classify_incr() {
    local sid="$1" start="$2" tol=$((10#${ORADBA_BR_SLOT_TOLERANCE_MIN}))
    BR_RET="incr_unknown"
    BR_WHY="bad start"
    [[ "${start}" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}) ]] || return 0
    br_days_from_civil "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
    local day="${BR_VAL}" job_min
    job_min=$((day * 1440 + 10#${BASH_REMATCH[4]} * 60 + 10#${BASH_REMATCH[5]}))
    local span=$((tol / 1440 + 1)) rec k diff best=-1 best_type="" tie="false"
    local -a f=()
    for rec in "${BR_SCHED[@]}"; do
        IFS=$'\t' read -r -a f <<< "${rec}"
        [[ "${f[0]}" == "${sid}" && ("${f[1]}" == "inc0" || "${f[1]}" == "inc1") ]] || continue
        for ((k = -span; k <= span; k++)); do
            br_cron_day_matches "${f[5]}" "${f[6]}" "${f[7]}" $((day + k)) || continue
            diff=$((job_min - ((day + k) * 1440 + f[4] * 60 + f[3])))
            ((diff < 0)) && diff=$((-diff))
            ((diff <= tol)) || continue
            if ((best < 0 || diff < best)); then
                best="${diff}"
                best_type="${f[1]}"
                tie="false"
            elif ((diff == best)) && [[ "${f[1]}" != "${best_type}" ]]; then
                tie="true"
            fi
        done
    done
    if ((best < 0)); then
        BR_WHY="no slot"
    elif [[ "${tie}" == "true" ]]; then
        BR_WHY="tie"
    else
        BR_RET="${best_type}"
        BR_WHY=""
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_job_class
# Purpose.: Backup class of a job from its input type (spec section 7)
# Args....: $1 - INPUT_TYPE
# Returns.: 0
# Output..: Sets BR_RET: arc | inc0 | incr_unknown | other
# Notes...: DB INCR is incr_unknown here; br_classify_incr matches it to the
#           crontab slots. Types outside the spec (DATAFILE FULL, CONTROLFILE,
#           SPFILE, ...) become "other" so they stay visible.
# ------------------------------------------------------------------------------
br_job_class() {
    case "$1" in
        ARCHIVELOG | "RECVRY AREA") BR_RET="arc" ;;
        "DB FULL") BR_RET="inc0" ;;
        "DB INCR"*) BR_RET="incr_unknown" ;;
        *) BR_RET="other" ;;
    esac
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_fragment_json
# Purpose.: Build the JSON fragment of one SID
# Args....: $1 - SID
#           $2 - Host
#           $3 - generated_at (ISO 8601 with offset)
#           $4 - Source (controlfile | catalog)
#           $5 - Degraded reason (empty = not degraded)
# Returns.: 0
# Output..: Sets BR_JSON, BR_ARC_SUMMARY; reads BR_SCHED, BR_ROWS, BR_DB_NAME
# ------------------------------------------------------------------------------
br_fragment_json() {
    local sid="$1" host="$2" generated="$3" source="$4" reason="$5"
    local json rec sep version
    local -a f=()
    version="$(get_oradba_version)"
    [[ "${version}" == "unknown" ]] && version="${VERSION}"

    json="{"$'\n'"  \"meta\": {"$'\n'
    json+="    \"schema_version\": \"${SCHEMA_VERSION}\","$'\n'
    br_json_str "${generated}"
    json+="    \"generated_at\": ${BR_RET},"$'\n'
    br_json_str "${host}"
    json+="    \"host\": ${BR_RET},"$'\n'
    br_json_str "${sid}"
    json+="    \"sid\": ${BR_RET},"$'\n'
    br_json_str "${BR_DB_NAME}"
    json+="    \"db_name\": ${BR_RET},"$'\n'
    json+="    \"source\": \"${source}\","$'\n'
    if [[ -n "${reason}" ]]; then
        br_json_str "${reason}"
        json+="    \"source_degraded\": true,"$'\n'"    \"degraded_reason\": ${BR_RET},"$'\n'
    else
        json+="    \"source_degraded\": false,"$'\n'"    \"degraded_reason\": null,"$'\n'
    fi
    br_json_str "${version}"
    json+="    \"oradba_version\": ${BR_RET},"$'\n'
    br_json_str "${BASENV_MODE}"
    json+="    \"basenv_mode\": ${BR_RET},"$'\n'
    json+="    \"collect_days\": $((10#${ORADBA_BR_DAYS}))"$'\n'"  },"$'\n'

    # schedule: the records of this SID
    json+="  \"schedule\": ["
    sep=""
    for rec in "${BR_SCHED[@]}"; do
        IFS=$'\t' read -r -a f <<< "${rec}"
        [[ "${f[0]}" == "${sid}" ]] || continue
        json+="${sep}"$'\n'"    { \"type\": \"${f[1]}\", \"service\": \"${f[2]}\","
        json+=" \"minute\": ${f[3]}, \"hour\": ${f[4]},"
        json+=" \"dom\": \"${f[5]}\", \"month\": \"${f[6]}\", \"dow\": \"${f[7]}\","
        br_json_str "${f[8]}"
        json+=" \"raw\": ${BR_RET} }"
        sep=","
    done
    [[ -n "${sep}" ]] && json+=$'\n'"  "
    json+="],"$'\n'

    # jobs
    json+="  \"jobs\": ["
    sep=""
    local line input start end elapsed status ibytes obytes ratio device
    local no_slot=0 tie=0 bad=0
    while IFS= read -r line; do
        [[ "${line}" == BR_JOB\|* ]] || continue
        IFS='|' read -r _ input start end elapsed status ibytes obytes ratio device <<< "${line}"
        br_job_class "${input}"
        if [[ "${BR_RET}" == "incr_unknown" ]]; then
            br_classify_incr "${sid}" "${start}"
            case "${BR_WHY}" in
                "no slot") no_slot=$((no_slot + 1)) ;;
                tie) tie=$((tie + 1)) ;;
                "bad start") bad=$((bad + 1)) ;;
            esac
        fi
        json+="${sep}"$'\n'"    { \"class\": \"${BR_RET}\","
        br_json_str "${input}"
        json+=" \"input_type\": ${BR_RET},"
        br_json_str "${start}"
        json+=" \"start\": ${BR_RET},"
        if [[ -n "${end}" ]]; then
            br_json_str "${end}"
            json+=" \"end\": ${BR_RET},"
        else
            json+=" \"end\": null,"
        fi
        br_json_num "${elapsed}"
        json+=" \"elapsed_s\": ${BR_RET},"
        br_json_str "${status}"
        json+=" \"status\": ${BR_RET},"
        br_json_num "${ibytes}"
        json+=" \"input_bytes\": ${BR_RET},"
        br_json_num "${obytes}"
        json+=" \"output_bytes\": ${BR_RET},"
        br_json_num "${ratio}"
        json+=" \"compression_ratio\": ${BR_RET},"
        br_json_str "${device}"
        json+=" \"output_device_type\": ${BR_RET} }"
        sep=","
    done <<< "${BR_ROWS}"
    [[ -n "${sep}" ]] && json+=$'\n'"  "
    json+="],"$'\n'

    # archivelog: condensed in shell (spec section 10)
    br_archivelog_json "${BR_ROWS}"
    json+="  \"archivelog\": ${BR_JSON_ARC}"$'\n'"}"
    if ((no_slot > 0)); then
        oradba_log WARN "${sid}: ${no_slot} DB INCR job(s) without an inc0/inc1 crontab slot within" \
            "${ORADBA_BR_SLOT_TOLERANCE_MIN} min - class incr_unknown"
    fi
    if ((tie > 0)); then
        oradba_log WARN "${sid}: ${tie} DB INCR job(s) equally near an inc0 and an inc1 slot - class incr_unknown"
    fi
    if ((bad > 0)); then
        oradba_log WARN "${sid}: ${bad} DB INCR job(s) without a readable start time - class incr_unknown"
    fi
    BR_JSON="${json}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_write_fragment
# Purpose.: Write a fragment file atomically
# Args....: $1 - Target file
#           $2 - JSON text
# Returns.: 0 on success, 1 on failure (logged)
# Output..: The file; ERROR to log
# Notes...: jq validates the JSON when installed (optional dependency). An
#           existing file is replaced only with --yes.
# ------------------------------------------------------------------------------
br_write_fragment() {
    local file="$1" json="$2" tmp
    if [[ -e "${file}" && "${ASSUME_YES}" != "true" ]]; then
        oradba_log ERROR "${file} exists - use --yes to replace it"
        return 1
    fi
    tmp="${file%/*}/.${file##*/}.tmp.$$"
    if ! cat > "${tmp}" <<< "${json}"; then
        oradba_log ERROR "Cannot write ${tmp}"
        rm -f "${tmp}"
        return 1
    fi
    if command -v jq > /dev/null 2>&1 && ! jq -e . "${tmp}" > /dev/null 2>&1; then
        oradba_log ERROR "Fragment ${file##*/} is not valid JSON (jq) - kept as ${tmp}"
        return 1
    fi
    if ! mv -f "${tmp}" "${file}"; then
        oradba_log ERROR "Cannot move ${tmp} to ${file}"
        rm -f "${tmp}"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_log_archivelog
# Purpose.: Report the archivelog backup state of a SID
# Args....: $1 - SID
# Returns.: 0
# Output..: INFO per thread; WARN for a thread without backed-up sequence or
#           with gaps (thresholds are judged by the gaps subcommand, phase 7)
# ------------------------------------------------------------------------------
br_log_archivelog() {
    local sid="$1" line thread last current lag gaps
    if [[ -z "${BR_ARC_SUMMARY}" ]]; then
        oradba_log WARN "${sid}: no archived log and no archivelog backup in the window"
        return 0
    fi
    while read -r thread last current lag gaps; do
        if [[ "${last}" == "null" ]]; then
            oradba_log WARN "${sid}: thread ${thread} has no archivelog backup in the last ${ORADBA_BR_DAYS} days" \
                "(current sequence ${current})"
        elif ((gaps > 0)); then
            oradba_log WARN "${sid}: thread ${thread} has ${gaps} gap(s) in the backed-up sequences" \
                "(last ${last}, current ${current}, lag ${lag})"
        else
            oradba_log INFO "${sid}: thread ${thread} archivelog backup lag ${lag}" \
                "(last ${last}, current ${current})"
        fi
    done <<< "${BR_ARC_SUMMARY}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_collect_sid
# Purpose.: Collect one SID and write its fragment
# Args....: $1 - SID
#           $2 - Host
#           $3 - File time stamp (YYYYMMDD_HHMMSS)
#           $4 - generated_at
# Returns.: 0 when a fragment was written, 1 otherwise (reason logged)
# Output..: Fragment file in ORADBA_BR_REPORT_DIR
# Notes...: Source per spec section 4: catalog when the RMAN config names one
#           and it answers; else the controlfile, flagged source_degraded when
#           a catalog was intended.
# ------------------------------------------------------------------------------
br_collect_sid() {
    local sid="$1" host="$2" stamp="$3" generated="$4" home base source="controlfile" reason="" rc=0
    if ! br_sid_home "${sid}"; then
        oradba_log WARN "${sid}: not in oratab and not the current ORACLE_SID - no datapoint"
        return 1
    fi
    home="${BR_RET}"
    if ! br_probe_instance "${sid}" "${home}"; then
        oradba_log WARN "${sid}: ${BR_RET} - no datapoint"
        return 1
    fi
    oradba_log DEBUG "${sid}: database ${BR_DB_NAME}, DBID ${BR_DBID}, resetlogs SCN ${BR_RESETLOGS}"
    br_sid_base "${home}"
    base="${BR_RET}"
    BR_ROWS=""
    br_catalog_connect "${sid}" "${base}" || rc=$?
    case "${rc}" in
        0)
            if br_query_source "${sid}" "${home}" catalog "jobs arc"; then
                source="catalog"
            else
                BR_ROWS=""
                reason="catalog unreachable: ${BR_RET}"
            fi
            ;;
        2) reason="${BR_RET}" ;;
    esac
    if [[ -n "${reason}" ]]; then
        oradba_log WARN "${sid}: ${reason} - falling back to the controlfile (source_degraded)"
    fi
    local wanted="cur"
    [[ "${source}" == "controlfile" ]] && wanted="jobs arc cur"
    if ! br_query_source "${sid}" "${home}" controlfile "${wanted}"; then
        oradba_log WARN "${sid}: ${BR_RET} - no datapoint"
        return 1
    fi
    oradba_log DEBUG "${sid}: source ${source}${BR_RMAN_CONF:+ (${BR_RMAN_CONF})}"

    br_fragment_json "${sid}" "${host}" "${generated}" "${source}" "${reason}"
    local file="${ORADBA_BR_REPORT_DIR}/backup_report_${host}_${sid}_${stamp}.json"
    br_write_fragment "${file}" "${BR_JSON}" || return 1
    oradba_log INFO "${sid}: ${file} (source ${source}${reason:+, degraded})"
    br_log_archivelog "${sid}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: cmd_collect
# Purpose.: collect subcommand - one fragment per local SID
# Args....: None (OPT_SID, ORADBA_BR_*)
# Returns.: RC_OK all SIDs written, RC_PARTIAL some without datapoint,
#           RC_FAILED none written
# Output..: Fragment files; progress to log
# ------------------------------------------------------------------------------
cmd_collect() {
    local host stamp generated sid
    local -a sids=()
    host="$(uname -n)"
    host="${host%%.*}"
    read -r stamp generated <<< "$(date '+%Y%m%d_%H%M%S %Y-%m-%dT%H:%M:%S%z')"
    generated="${generated%??}:${generated#"${generated%??}"}"

    br_read_oratab
    if [[ "${OPT_SID}" == "ALL" ]]; then
        sids=("${BR_ORATAB_SIDS[@]}")
        if ((${#sids[@]} == 0)); then
            oradba_log ERROR "No database SID in oratab ($(get_oratab_path)) - nothing to collect"
            return "${RC_FAILED}"
        fi
    else
        IFS=, read -ra sids <<< "${OPT_SID}"
    fi

    if ! mkdir -p "${ORADBA_BR_REPORT_DIR}" 2> /dev/null || [[ ! -w "${ORADBA_BR_REPORT_DIR}" ]]; then
        oradba_log ERROR "Fragment directory ${ORADBA_BR_REPORT_DIR} cannot be created or written"
        return "${RC_FAILED}"
    fi

    br_read_crontab
    br_parse_crontab "${BR_RET}"

    local written=0 missing=0
    for sid in "${sids[@]}"; do
        if br_collect_sid "${sid}" "${host}" "${stamp}" "${generated}"; then
            written=$((written + 1))
        else
            missing=$((missing + 1))
        fi
    done
    oradba_log INFO "collect: ${written} fragment(s) written, ${missing} SID(s) without datapoint"
    if ((written == 0)); then
        return "${RC_FAILED}"
    elif ((missing > 0)); then
        return "${RC_PARTIAL}"
    fi
    return "${RC_OK}"
}

# ------------------------------------------------------------------------------
# Function: br_fragment_meta
# Purpose.: Read host, sid and generated_at of a fragment file
# Args....: $1 - Fragment file
# Returns.: 0 for a schema 1.0 fragment, 1 otherwise (reason in BR_RET)
# Output..: Sets BR_F_HOST, BR_F_SID, BR_F_GEN
# Notes...: Reads the line layout this tool writes (one key per line in
#           "meta") - jq is not assumed (spec decision 4). A merged file is
#           not a fragment.
# ------------------------------------------------------------------------------
br_fragment_meta() {
    local file="$1" line schema="" merged="false"
    BR_F_HOST=""
    BR_F_SID=""
    BR_F_GEN=""
    while IFS= read -r line; do
        case "${line}" in
            *'"schema_version": "'*) [[ -z "${schema}" ]] && schema="${line#*\"schema_version\": \"}" ;;
            *'"type": "merged"'*) merged="true" ;;
            *'"generated_at": "'*) [[ -z "${BR_F_GEN}" ]] && BR_F_GEN="${line#*\"generated_at\": \"}" ;;
            *'"host": "'*) [[ -z "${BR_F_HOST}" ]] && BR_F_HOST="${line#*\"host\": \"}" ;;
            *'"sid": "'*) [[ -z "${BR_F_SID}" ]] && BR_F_SID="${line#*\"sid\": \"}" ;;
            *'"schedule": ['*) break ;;
        esac
    done < "${file}"
    schema="${schema%%\"*}"
    BR_F_GEN="${BR_F_GEN%%\"*}"
    BR_F_HOST="${BR_F_HOST%%\"*}"
    BR_F_SID="${BR_F_SID%%\"*}"
    if [[ "${merged}" == "true" ]]; then
        BR_RET="a merged file, not a fragment"
        return 1
    fi
    if [[ "${schema}" != "${SCHEMA_VERSION}" ]]; then
        BR_RET="schema_version '${schema}' (expected ${SCHEMA_VERSION}, or not a fragment of this tool)"
        return 1
    fi
    if [[ -z "${BR_F_HOST}" || -z "${BR_F_SID}" || -z "${BR_F_GEN}" ]]; then
        BR_RET="meta.host, meta.sid or meta.generated_at missing"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: br_select_fragments
# Purpose.: Pick the newest fragment per (host, sid) from a directory
# Args....: $1 - Directory
# Returns.: 0 when at least one fragment was picked, 1 otherwise
# Output..: Sets BR_FILES (sorted by host, sid) and BR_SKIPPED (count of files
#           that are no fragment - each named in a WARN)
# Notes...: Newest = highest generated_at; a host writes its own offset, so
#           the string order is the time order per (host, sid). Older
#           fragments are counted at DEBUG level.
# ------------------------------------------------------------------------------
br_select_fragments() {
    local dir="$1" file key older=0
    local -A newest_file=() newest_gen=()
    BR_FILES=()
    BR_SKIPPED=0
    for file in "${dir%/}"/*.json; do
        [[ -f "${file}" ]] || continue
        if ! br_fragment_meta "${file}"; then
            oradba_log WARN "${file##*/} skipped: ${BR_RET}"
            BR_SKIPPED=$((BR_SKIPPED + 1))
            continue
        fi
        key="${BR_F_HOST}|${BR_F_SID}"
        if [[ -z "${newest_gen[${key}]:-}" ]]; then
            newest_gen[${key}]="${BR_F_GEN}"
            newest_file[${key}]="${file}"
        elif [[ "${BR_F_GEN}" > "${newest_gen[${key}]}" ]]; then
            newest_gen[${key}]="${BR_F_GEN}"
            newest_file[${key}]="${file}"
            older=$((older + 1))
        else
            older=$((older + 1))
        fi
    done
    oradba_log DEBUG "${dir}: ${#newest_file[@]} (host, sid) pairs, ${older} older fragment(s) not used"
    local -a keys=()
    while IFS= read -r key; do
        [[ -n "${key}" ]] && keys+=("${key}")
    done < <(printf '%s\n' "${!newest_file[@]}" | sort)
    for key in "${keys[@]}"; do
        BR_FILES+=("${newest_file[${key}]}")
    done
    ((${#BR_FILES[@]} > 0))
}

# ------------------------------------------------------------------------------
# Function: br_write_output
# Purpose.: Write text to a file (atomically) or to stdout
# Args....: $1 - Target file, empty or "-" = stdout
#           $2 - Text
# Returns.: 0 on success, 1 on failure (logged)
# Output..: The file or stdout
# Notes...: An existing file is replaced only with --yes.
# ------------------------------------------------------------------------------
br_write_output() {
    local file="$1" text="$2" tmp
    if [[ -z "${file}" || "${file}" == "-" ]]; then
        cat <<< "${text}"
        return 0
    fi
    if [[ -e "${file}" && "${ASSUME_YES}" != "true" ]]; then
        oradba_log ERROR "${file} exists - use --yes to replace it"
        return 1
    fi
    tmp="${file}.tmp.$$"
    if ! cat > "${tmp}" <<< "${text}" || ! mv -f "${tmp}" "${file}"; then
        oradba_log ERROR "Cannot write ${file}"
        rm -f "${tmp}"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: cmd_merge
# Purpose.: merge subcommand - newest fragment per (host, sid) into one file
# Args....: None (OPT_IN directory, OPT_OUT file or stdout)
# Returns.: RC_OK, RC_PARTIAL when files were skipped, RC_FAILED when no
#           fragment was found or the output cannot be written
# Output..: Merged JSON: meta (schema, type merged, merged_at, fragments),
#           hosts[], databases[] (the fragments, unchanged, one per entry)
# ------------------------------------------------------------------------------
cmd_merge() {
    if ! br_select_fragments "${OPT_IN}"; then
        oradba_log ERROR "No backup report fragment in ${OPT_IN} - nothing merged"
        return "${RC_FAILED}"
    fi
    local merged_at file line sep="" hosts="" host
    local -A seen_host=()
    merged_at="$(date '+%Y-%m-%dT%H:%M:%S%z')"
    merged_at="${merged_at%??}:${merged_at#"${merged_at%??}"}"
    for file in "${BR_FILES[@]}"; do
        br_fragment_meta "${file}" || true
        host="${BR_F_HOST}"
        [[ -n "${seen_host[${host}]:-}" ]] && continue
        seen_host[${host}]=1
        br_json_str "${host}"
        hosts+="${hosts:+, }${BR_RET}"
    done

    local json="{"$'\n'"  \"meta\": {"$'\n'
    json+="    \"schema_version\": \"${SCHEMA_VERSION}\","$'\n'
    json+="    \"type\": \"merged\","$'\n'
    json+="    \"merged_at\": \"${merged_at}\","$'\n'
    json+="    \"fragments\": ${#BR_FILES[@]}"$'\n'"  },"$'\n'
    json+="  \"hosts\": [${hosts}],"$'\n'
    json+="  \"databases\": ["
    for file in "${BR_FILES[@]}"; do
        json+="${sep}"$'\n'
        local first="true"
        while IFS= read -r line || [[ -n "${line}" ]]; do
            if [[ "${first}" == "true" ]]; then
                json+="    ${line}"
                first="false"
            else
                json+=$'\n'"    ${line}"
            fi
        done < "${file}"
        sep=","
    done
    json+=$'\n'"  ]"$'\n'"}"

    if command -v jq > /dev/null 2>&1 && ! jq -e . > /dev/null 2>&1 <<< "${json}"; then
        oradba_log ERROR "Merged JSON is not valid (jq) - a fragment is damaged; nothing written"
        return "${RC_FAILED}"
    fi
    br_write_output "${OPT_OUT}" "${json}" || return "${RC_FAILED}"
    oradba_log INFO "merge: ${#BR_FILES[@]} fragment(s) from ${#seen_host[@]} host(s)${OPT_OUT:+ -> ${OPT_OUT}}"
    if ((BR_SKIPPED > 0)); then
        oradba_log WARN "merge: ${BR_SKIPPED} file(s) skipped (named above)"
        return "${RC_PARTIAL}"
    fi
    return "${RC_OK}"
}

# ------------------------------------------------------------------------------
# Function: br_show_text
# Purpose.: Text summary of fragment or merged JSON
# Args....: $1 - SID filter (empty = all)
#           stdin - fragment or merged JSON in the layout this tool writes
# Returns.: Exit code of awk
# Output..: Report text to stdout; the line "BR_SHOWN <n>" at the end
# Notes...: Per database: schedule grouped by class/service/days, runtime per
#           class over COMPLETED jobs (median, min, max), archivelog lag per
#           thread. No column padding.
# ------------------------------------------------------------------------------
br_show_text() {
    awk -v want="$1" '
        function val(key,   r, p) {
            p = index($0, "\"" key "\": ")
            if (p == 0) return ""
            r = substr($0, p + length(key) + 4)
            # a string runs to its closing quote, a number or literal to , } or blank
            if (substr(r, 1, 1) == "\"") { r = substr(r, 2); sub("\".*$", "", r) }
            else sub("[,} ].*$", "", r)
            return r
        }
        function hms(s,   h, m) {
            h = int(s / 3600); m = int((s % 3600) / 60)
            return sprintf("%d:%02d:%02d", h, m, s % 60)
        }
        function days(dom, month, dow,   n, a, i, out, names) {
            split("Sun,Mon,Tue,Wed,Thu,Fri,Sat", names, ",")
            if (dow == "*") out = "daily"
            else { n = split(dow, a, ","); out = ""; for (i = 1; i <= n; i++) out = out (i > 1 ? "," : "") names[a[i] + 1] }
            if (dom != "*") out = out " dom " dom
            if (month != "*") out = out " month " month
            return out
        }
        function flush(   k, c, n, i, j, t, line, cls) {
            if (sid == "" || (want != "" && sid != want)) { reset(); return }
            shown++
            printf "%s on %s (database %s, source %s%s, collected %s, %s days)\n", sid, host, db, src, \
                (degraded == "true" ? " degraded" : ""), gen, cdays
            print "  Schedule:"
            if (nsk == 0) print "    none in the crontab"
            for (i = 1; i <= nsk; i++) printf "    %s %s %s %s\n", sk_type[i], sk_svc[i], sk_days[i], sk_times[i]
            print "  Runtime of COMPLETED jobs:"
            if (ncls == 0) print "    no jobs in the window"
            for (i = 1; i <= ncls; i++) {
                cls = cls_name[i]; n = cnt[cls]
                if (n == 0) { printf "    %s: %d job(s), none COMPLETED\n", cls, tot[cls]; continue }
                # insertion sort of the elapsed times
                for (j = 1; j <= n; j++) v[j] = el[cls, j]
                for (j = 2; j <= n; j++) { t = v[j]; for (k = j - 1; k >= 1 && v[k] > t; k--) v[k + 1] = v[k]; v[k + 1] = t }
                med = (n % 2) ? v[(n + 1) / 2] : int((v[n / 2] + v[n / 2 + 1]) / 2)
                printf "    %s: %d job(s), median %s, min %s, max %s%s\n", cls, n, hms(med), hms(v[1]), hms(v[n]), \
                    (tot[cls] > n ? sprintf(" (%d not COMPLETED)", tot[cls] - n) : "")
            }
            print "  Archivelog backup:"
            if (nlag == 0) print "    no thread data"
            for (i = 1; i <= nlag; i++) print "    " lag[i]
            if (ngap > 0) printf "    %d gap(s) in the backed-up sequences\n", ngap
            reset()
        }
        function reset() {
            sid = ""; host = ""; db = ""; src = ""; degraded = ""; gen = ""; cdays = ""
            nsk = 0; ncls = 0; nlag = 0; ngap = 0
            delete sk_key; delete cnt; delete tot; delete el; delete seen_cls
        }
        BEGIN { reset(); shown = 0 }
        /"generated_at": "/ { if (sid != "") flush(); gen = val("generated_at") }
        /"host": "/         { host = val("host") }
        /"sid": "/          { sid = val("sid") }
        /"db_name": "/      { db = val("db_name") }
        /"source": "/       { src = val("source") }
        /"source_degraded": / { degraded = val("source_degraded") }
        /"collect_days": /  { cdays = val("collect_days") }
        /\{ "type": "/ {
            key = val("type") "|" val("service") "|" val("dom") "|" val("month") "|" val("dow")
            tm = sprintf("%02d:%02d", val("hour"), val("minute"))
            if (!(key in sk_key)) {
                nsk++; sk_key[key] = nsk
                sk_type[nsk] = val("type"); sk_svc[nsk] = val("service")
                sk_days[nsk] = days(val("dom"), val("month"), val("dow")); sk_times[nsk] = tm
            } else {
                sk_times[sk_key[key]] = sk_times[sk_key[key]] "," tm
            }
        }
        /\{ "class": "/ {
            cls = val("class")
            if (!(cls in seen_cls)) { seen_cls[cls] = 1; ncls++; cls_name[ncls] = cls; cnt[cls] = 0; tot[cls] = 0 }
            tot[cls]++
            if (val("status") == "COMPLETED" && val("elapsed_s") ~ /^[0-9]+$/) { cnt[cls]++; el[cls, cnt[cls]] = val("elapsed_s") + 0 }
        }
        /\{ "thread": .*"gap_start_seq"/ { ngap++ }
        /\{ "thread": .*"last_backed_up_seq"/ {
            nlag++
            lag[nlag] = sprintf("thread %s: last backed up %s, current %s, lag %s", val("thread"), \
                val("last_backed_up_seq"), val("current_seq"), val("lag"))
        }
        END { if (sid != "") flush(); print "BR_SHOWN " shown }
    '
}

# ------------------------------------------------------------------------------
# Function: cmd_show
# Purpose.: show subcommand - text summary per SID
# Args....: None (OPT_SID, OPT_IN; default input: newest fragments in
#           ORADBA_BR_REPORT_DIR)
# Returns.: RC_OK, RC_FAILED when there is no input or the SID is not in it
# Output..: Report text to stdout
# ------------------------------------------------------------------------------
cmd_show() {
    local input="" text line count=0 report=""
    if [[ -n "${OPT_IN}" ]]; then
        input="$(cat "${OPT_IN}")"
    else
        if [[ ! -d "${ORADBA_BR_REPORT_DIR}" ]] || ! br_select_fragments "${ORADBA_BR_REPORT_DIR}"; then
            oradba_log ERROR "No fragment in ${ORADBA_BR_REPORT_DIR} - run collect first or pass --in FILE"
            return "${RC_FAILED}"
        fi
        local file
        for file in "${BR_FILES[@]}"; do
            input+="$(cat "${file}")"$'\n'
        done
    fi
    text="$(br_show_text "${OPT_SID}" <<< "${input}")" || {
        oradba_log ERROR "show: awk failed"
        return "${RC_FAILED}"
    }
    while IFS= read -r line; do
        if [[ "${line}" == "BR_SHOWN "* ]]; then
            count="${line#BR_SHOWN }"
        else
            report+="${report:+$'\n'}${line}"
        fi
    done <<< "${text}"
    if ((count == 0)); then
        oradba_log ERROR "show: ${OPT_SID:+SID ${OPT_SID} }not found in ${OPT_IN:-${ORADBA_BR_REPORT_DIR}}"
        return "${RC_FAILED}"
    fi
    cat <<< "${report}"
    return "${RC_OK}"
}

# ------------------------------------------------------------------------------
# Function: br_render_svg
# Purpose.: Draw the weekly backup grid as SVG
# Args....: $1 - Window: week | weekend | day
#           stdin - merged or fragment JSON in the layout this tool writes
# Returns.: Exit code of awk
# Output..: SVG to stdout, then the trailer lines "BR_DBS <n>", "BR_SKIP_DATE <n>"
#           (schedule records with a day-of-month or month rule - not placeable
#           on a weekly grid) and "BR_SKIP_TYPE <n>" (records of another type)
# Notes...: Time axis in hours from Monday 00:00 (0..168). week = all of it,
#           weekend = Fri 18:00 - Mon 00:00, day = one 24 h axis on which the
#           schedule of every weekday is drawn on top of each other. Bars start
#           at the scheduled time and are as long as the median runtime of the
#           COMPLETED jobs of that class; arc is a diamond. DB INCR jobs that
#           stayed incr_unknown are drawn grey at their real start (an extra
#           row), so they are not hidden. A bar crossing the window edge is
#           clipped, one crossing Sunday night continues on Monday.
# ------------------------------------------------------------------------------
br_render_svg() {
    awk -v win="$1" '
        function val(key,   r, p) {
            p = index($0, "\"" key "\": ")
            if (p == 0) return ""
            r = substr($0, p + length(key) + 4)
            if (substr(r, 1, 1) == "\"") { r = substr(r, 2); sub("\".*$", "", r) }
            else sub("[,} ].*$", "", r)
            return r
        }
        function xml(s,   i, c, o) {
            o = ""
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "&") o = o "&amp;"
                else if (c == "<") o = o "&lt;"
                else if (c == ">") o = o "&gt;"
                else if (c == "\"") o = o "&quot;"
                else o = o c
            }
            return o
        }
        function hms(s,   h, m) {
            h = int(s / 3600); m = int((s % 3600) / 60)
            return sprintf("%d:%02d:%02d", h, m, s % 60)
        }
        # weekday, Monday = 0, of a civil date (days since 1970-01-01 was a Thursday)
        function wday(y, m, d,   era, yoe, doy, doe, n) {
            if (m <= 2) y--
            era = int(y / 400); yoe = y - era * 400
            doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
            doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
            n = era * 146097 + doe - 719468
            return ((n + 3) % 7 + 7) % 7
        }
        function median(cls,   n, j, k, t) {
            n = cnt[cls]
            if (n == 0) return -1
            for (j = 1; j <= n; j++) v[j] = el[cls, j]
            for (j = 2; j <= n; j++) { t = v[j]; for (k = j - 1; k >= 1 && v[k] > t; k--) v[k + 1] = v[k]; v[k + 1] = t }
            return (n % 2) ? v[(n + 1) / 2] : int((v[n / 2] + v[n / 2 + 1]) / 2)
        }
        function clock(t,   m) {
            m = int(t * 60 + 0.5)
            return sprintf("%02d:%02d", int(m / 60) % 24, m % 60)
        }
        function when(t) { return (win == "day" ? "" : dn[int(t / 24) % 7 + 1] " ") clock(t % 24) }
        # draw one occurrence: class, start (h), length (h), row y, title
        function draw(cls, t, len, y, title, nodata,   k, a, b, a2, b2, w, x, cy, key) {
            key = db "|" cls "|" int(t * 60 + 0.5)
            if (key in drawn) return
            drawn[key] = 1
            for (k = -1; k <= 1; k++) {
                a = t + k * period; b = a + len
                if (a >= w1 || b < w0 || (len == 0 && a < w0)) continue
                if (cls == "arc") {
                    if (a < w0) continue
                    x = x0 + (a - w0) * pxh; cy = y + rh / 2
                    printf "<polygon class=\"marker arc\" data-class=\"arc\" points=\"%.1f,%.1f %.1f,%.1f %.1f,%.1f %.1f,%.1f\"><title>%s</title></polygon>\n", \
                        x, cy - 6, x + 6, cy, x, cy + 6, x - 6, cy, xml(title)
                    nbars++
                    continue
                }
                a2 = (a < w0 ? w0 : a); b2 = (b > w1 ? w1 : b)
                w = (b2 - a2) * pxh; if (w < 2) w = 2
                printf "<rect class=\"bar %s%s\" data-class=\"%s\" x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%d\"><title>%s</title></rect>\n", \
                    cls, (nodata ? " nodata" : ""), cls, x0 + (a2 - w0) * pxh, y + 3, w, rh - 6, xml(title)
                nbars++
            }
        }
        function flush(   i, c) {
            if (sid != "") {
                nd++
                d_host[nd] = host; d_sid[nd] = sid
                d_ns[nd] = ns; d_nj[nd] = nj
                for (i = 1; i <= ns; i++) {
                    s_type[nd, i] = st[i]; s_svc[nd, i] = ssv[i]; s_min[nd, i] = sm[i]; s_hour[nd, i] = sh[i]
                    s_dom[nd, i] = sdom[i]; s_mon[nd, i] = smon[i]; s_dow[nd, i] = sdow[i]
                }
                for (c in cnt) { d_cnt[nd, c] = cnt[c]; for (i = 1; i <= cnt[c]; i++) d_el[nd, c, i] = el[c, i] }
                for (i = 1; i <= nj; i++) { j_start[nd, i] = js[i]; j_len[nd, i] = jl[i] }
            }
            sid = ""; host = ""; ns = 0; nj = 0
            delete cnt; delete el
        }
        BEGIN { dn[1]="Mon"; dn[2]="Tue"; dn[3]="Wed"; dn[4]="Thu"; dn[5]="Fri"; dn[6]="Sat"; dn[7]="Sun" }
        /"generated_at": "/ { flush() }
        /"host": "/ { host = val("host") }
        /"sid": "/ { sid = val("sid") }
        /\{ "type": "/ {
            ns++; st[ns] = val("type"); ssv[ns] = val("service"); sm[ns] = val("minute"); sh[ns] = val("hour")
            sdom[ns] = val("dom"); smon[ns] = val("month"); sdow[ns] = val("dow")
        }
        /\{ "class": "/ {
            c = val("class")
            if (c == "incr_unknown") {
                nj++; js[nj] = val("start"); jl[nj] = (val("elapsed_s") ~ /^[0-9]+$/ ? val("elapsed_s") + 0 : 0)
            } else if (val("status") == "COMPLETED" && val("elapsed_s") ~ /^[0-9]+$/) {
                cnt[c]++; el[c, cnt[c]] = val("elapsed_s") + 0
            }
        }
        END {
            flush()
            if (win == "week") { w0 = 0; w1 = 168; period = 168 }
            else if (win == "weekend") { w0 = 114; w1 = 168; period = 168 }
            else { w0 = 0; w1 = 24; period = 24 }
            lblw = 270; x0 = lblw; rh = 22; top = 44
            pxh = (win == "week" ? 7 : (win == "weekend" ? 20 : 48))
            gw = (w1 - w0) * pxh
            split("inc0 inc1 arc", cl, " ")
            rows = 0
            for (db = 1; db <= nd; db++) {
                rowof[db] = rows; rpd[db] = 3 + (d_nj[db] > 0 ? 1 : 0); rows += rpd[db]
            }
            height = top + rows * rh + 36
            width = x0 + gw + 10
            printf "<svg xmlns=\"http://www.w3.org/2000/svg\" class=\"backup-report\" data-window=\"%s\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\" font-family=\"sans-serif\" font-size=\"11\">\n", win, width, height, width, height
            print "<style>.bar.inc0{fill:#c0392b}.bar.inc1{fill:#2874a6}.bar.incr_unknown{fill:#999}.bar.nodata{fill-opacity:.45}.marker.arc,.legend-arc{fill:#27ae60}.h{stroke:#e5e5e5}.h6{stroke:#bbb}.dd{stroke:#555}.wk{fill:#f3efe6}.hdr{fill:#333}</style>"
            printf "<rect class=\"background\" width=\"%d\" height=\"%d\" fill=\"#fff\"/>\n", width, height
            # weekend tint, day names
            if (win != "day") {
                for (k = 0; k < 7; k++) {
                    a = k * 24; b = a + 24
                    if (b <= w0 || a >= w1) continue
                    a2 = (a < w0 ? w0 : a); b2 = (b > w1 ? w1 : b)
                    if (k >= 5) printf "<rect class=\"wk\" x=\"%.1f\" y=\"%d\" width=\"%.1f\" height=\"%d\"/>\n", x0 + (a2 - w0) * pxh, top, (b2 - a2) * pxh, rows * rh
                    printf "<text class=\"axis-day hdr\" x=\"%.1f\" y=\"15\" font-weight=\"bold\">%s</text>\n", x0 + (a2 - w0) * pxh + 4, dn[k + 1]
                }
            } else {
                printf "<text class=\"axis-day hdr\" x=\"%d\" y=\"15\" font-weight=\"bold\">All weekdays on one day</text>\n", x0 + 4
            }
            # gridlines: every hour, bold every 6 h, day boundaries
            for (h = w0; h <= w1; h++) {
                x = x0 + (h - w0) * pxh
                if (h % 24 == 0) gc = "dd"; else if (h % 6 == 0) gc = "h6"; else gc = "h"
                printf "<line class=\"%s\" x1=\"%.1f\" y1=\"%d\" x2=\"%.1f\" y2=\"%d\"/>\n", gc, x, (gc == "dd" ? 0 : 22), x, top + rows * rh
                if (h % 6 == 0 && h < w1) printf "<text class=\"axis-hour hdr\" x=\"%.1f\" y=\"38\">%02d</text>\n", x + 2, h % 24
            }
            for (db = 1; db <= nd; db++) {
                y0 = top + rowof[db] * rh
                printf "<line class=\"dd\" x1=\"0\" y1=\"%d\" x2=\"%.1f\" y2=\"%d\"/>\n", y0, x0 + gw, y0
                printf "<text class=\"lbl-server\" x=\"4\" y=\"%d\" font-weight=\"bold\">%s</text>\n", y0 + 15, xml(d_host[db])
                printf "<text class=\"lbl-database\" x=\"100\" y=\"%d\" font-weight=\"bold\">%s</text>\n", y0 + 15, xml(d_sid[db])
                for (r = 1; r <= rpd[db]; r++) {
                    cls = (r <= 3 ? cl[r] : "incr_unknown")
                    printf "<text class=\"lbl-job\" x=\"200\" y=\"%d\">%s</text>\n", y0 + (r - 1) * rh + 15, cls
                }
                for (c = 1; c <= 3; c++) {
                    cname = cl[c]; med = -1
                    n = d_cnt[db, cname]
                    for (j = 1; j <= n; j++) el[cname, j] = d_el[db, cname, j]
                    cnt[cname] = n; med = median(cname)
                    delete el
                    y = y0 + (c - 1) * rh
                    for (i = 1; i <= d_ns[db]; i++) {
                        if (s_type[db, i] != cname) {
                            if (s_type[db, i] != "inc0" && s_type[db, i] != "inc1" && s_type[db, i] != "arc" && c == 1) skip_type++
                            continue
                        }
                        dom = s_dom[db, i]; mon = s_mon[db, i]
                        if (dom != "*" || mon != "*") { skip_date++; continue }
                        len = (cname == "arc" ? 0 : (med < 0 ? 0 : med / 3600))
                        sfx = (cname == "arc" ? "" : (med >= 0 ? ", median " hms(med) : ", no COMPLETED job in the window"))
                        ttl = cname " " s_svc[db, i] " " ; tt = s_hour[db, i] + s_min[db, i] / 60
                        if (win == "day") {
                            draw(cname, tt, len, y, ttl clock(tt) sfx, (med < 0 && cname != "arc"))
                        } else {
                            nday = split(s_dow[db, i], dw, ",")
                            for (q = 1; q <= nday; q++) {
                                if (dw[q] == "*") { for (k = 0; k < 7; k++) draw(cname, k * 24 + tt, len, y, ttl dn[k + 1] " " clock(tt) sfx, (med < 0 && cname != "arc")); continue }
                                if (dw[q] !~ /^[0-7]$/) { skip_date++; continue }
                                k = (dw[q] + 6) % 7
                                draw(cname, k * 24 + tt, len, y, ttl dn[k + 1] " " clock(tt) sfx, (med < 0 && cname != "arc"))
                            }
                        }
                    }
                }
                for (i = 1; i <= d_nj[db]; i++) {
                    s = j_start[db, i]
                    if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]/) continue
                    tt = substr(s, 12, 2) + substr(s, 15, 2) / 60
                    k = wday(substr(s, 1, 4) + 0, substr(s, 6, 2) + 0, substr(s, 9, 2) + 0)
                    draw("incr_unknown", (win == "day" ? tt : k * 24 + tt), j_len[db, i] / 3600, y0 + 3 * rh, \
                        "incr_unknown " s ", " hms(j_len[db, i]), 0)
                }
            }
            ly = top + rows * rh + 22
            printf "<rect class=\"legend-inc0 bar inc0\" x=\"4\" y=\"%d\" width=\"18\" height=\"10\"/><text class=\"hdr\" x=\"26\" y=\"%d\">inc0</text>\n", ly - 9, ly
            printf "<rect class=\"legend-inc1 bar inc1\" x=\"70\" y=\"%d\" width=\"18\" height=\"10\"/><text class=\"hdr\" x=\"92\" y=\"%d\">inc1</text>\n", ly - 9, ly
            printf "<polygon class=\"legend-arc\" points=\"145,%d 151,%d 145,%d 139,%d\"/><text class=\"hdr\" x=\"156\" y=\"%d\">arc</text>\n", ly - 9, ly - 4, ly + 1, ly - 4, ly
            printf "<rect class=\"legend-unknown bar incr_unknown\" x=\"200\" y=\"%d\" width=\"18\" height=\"10\"/><text class=\"hdr\" x=\"222\" y=\"%d\">incr_unknown (class not decided)</text>\n", ly - 9, ly
            print "</svg>"
            printf "BR_DBS %d\nBR_SKIP_DATE %d\nBR_SKIP_TYPE %d\n", nd, skip_date + 0, skip_type + 0
        }
    '
}

# ------------------------------------------------------------------------------
# Function: br_render_html
# Purpose.: Wrap an SVG grid into one self-contained HTML page
# Args....: $1 - SVG text
#           $2 - Window
# Returns.: 0
# Output..: Sets BR_RET to the page. No external asset, no script, no storage.
# ------------------------------------------------------------------------------
br_render_html() {
    local svg="$1" window="$2"
    BR_RET="<!DOCTYPE html>"$'\n'
    BR_RET+="<html lang=\"en\">"$'\n'"<head>"$'\n'"<meta charset=\"utf-8\">"$'\n'
    BR_RET+="<title>OraDBA backup report - ${window}</title>"$'\n'
    BR_RET+="<style>body{font-family:sans-serif;margin:1em}.scroll{overflow-x:auto}"
    BR_RET+=".legend span{display:inline-block;margin-right:1.5em}"
    BR_RET+=".sw{display:inline-block;width:1.2em;height:.8em;margin-right:.3em}</style>"$'\n'
    BR_RET+="</head>"$'\n'"<body>"$'\n'
    BR_RET+="<h1>Backup schedule and runtime</h1>"$'\n'
    BR_RET+="<p>Window: ${window}. Bars start at the scheduled time and are as long as the median runtime of the"
    BR_RET+=" completed jobs of that class; diamonds are archivelog backups.</p>"$'\n'
    BR_RET+="<p class=\"legend\"><span><i class=\"sw\" style=\"background:#c0392b\"></i>inc0</span>"
    BR_RET+="<span><i class=\"sw\" style=\"background:#2874a6\"></i>inc1</span>"
    BR_RET+="<span><i class=\"sw\" style=\"background:#27ae60\"></i>arc</span>"
    BR_RET+="<span><i class=\"sw\" style=\"background:#999\"></i>incr_unknown</span></p>"$'\n'
    BR_RET+="<div class=\"scroll\">"$'\n'"${svg}"$'\n'"</div>"$'\n'
    BR_RET+="</body>"$'\n'"</html>"
    return 0
}

# ------------------------------------------------------------------------------
# Function: cmd_render
# Purpose.: render subcommand - weekly grid from merged JSON
# Args....: None (OPT_IN, OPT_FORMAT svg|html, OPT_OUT, ORADBA_BR_RENDER_WINDOW)
# Returns.: RC_OK, RC_PARTIAL when schedule records could not be placed (each
#           class of them is named in a WARN), RC_FAILED when the input holds
#           no database or the output cannot be written
# Output..: SVG or HTML to stdout or --out FILE (an existing file needs --yes)
# Notes...: Pure transform of the input file - no database, no crontab. A
#           single fragment is accepted as well as a merged file.
# ------------------------------------------------------------------------------
cmd_render() {
    local input text line svg="" dbs=0 skip_date=0 skip_type=0 rc="${RC_OK}"
    input="$(cat "${OPT_IN}")"
    text="$(br_render_svg "${ORADBA_BR_RENDER_WINDOW}" <<< "${input}")" || {
        oradba_log ERROR "render: awk failed"
        return "${RC_FAILED}"
    }
    while IFS= read -r line; do
        case "${line}" in
            "BR_DBS "*) dbs="${line#BR_DBS }" ;;
            "BR_SKIP_DATE "*) skip_date="${line#BR_SKIP_DATE }" ;;
            "BR_SKIP_TYPE "*) skip_type="${line#BR_SKIP_TYPE }" ;;
            *) svg+="${svg:+$'\n'}${line}" ;;
        esac
    done <<< "${text}"
    if ((dbs == 0)); then
        oradba_log ERROR "render: no database in ${OPT_IN} - is it a merged file or fragment of this tool?"
        return "${RC_FAILED}"
    fi
    if ((skip_date > 0)); then
        oradba_log WARN "render: ${skip_date} schedule record(s) with a day-of-month or month rule or a day-of-week value" \
            "a weekly grid cannot place - not drawn"
        rc="${RC_PARTIAL}"
    fi
    if ((skip_type > 0)); then
        oradba_log WARN "render: ${skip_type} schedule record(s) of a type other than inc0, inc1 or arc - not drawn"
        rc="${RC_PARTIAL}"
    fi
    if [[ "${OPT_FORMAT}" == "html" ]]; then
        br_render_html "${svg}" "${ORADBA_BR_RENDER_WINDOW}"
        svg="${BR_RET}"
    fi
    br_write_output "${OPT_OUT}" "${svg}" || return "${RC_FAILED}"
    oradba_log INFO "render: ${dbs} database(s), window ${ORADBA_BR_RENDER_WINDOW}, ${OPT_FORMAT}${OPT_OUT:+ -> ${OPT_OUT}}"
    return "${rc}"
}

# ------------------------------------------------------------------------------
# Function: cmd_gaps
# Purpose.: Subcommand handler that is not built yet
# Args....: None (options are parsed into OPT_* and ORADBA_BR_*)
# Returns.: RC_FAILED (br_not_implemented)
# Output..: Error to log
# ------------------------------------------------------------------------------
cmd_gaps() { br_not_implemented; }

# ------------------------------------------------------------------------------
# Function: br_need_value
# Purpose.: Check that an option has a value
# Args....: $1 - Option name
#           $2 - Number of remaining arguments (including the option)
#           $3 - Next argument (may be empty)
# Returns.: 0 when a value follows, exits with RC_USAGE otherwise
# Output..: Error to log
# ------------------------------------------------------------------------------
br_need_value() {
    local opt="$1" remaining="$2" next="${3:-}"
    if ((remaining < 2)) || [[ -z "${next}" || "${next}" == --* ]]; then
        oradba_log ERROR "${opt} needs a value"
        exit "${RC_USAGE}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: parse_arguments
# Purpose.: Parse the subcommand and its options
# Args....: $@ - Command line arguments
# Returns.: 0 on success, exits with RC_USAGE on invalid input
# Output..: Error messages to log
# Notes...: Options are accepted only where they make sense: --sid is not a
#           render option, --days only belongs to collect.
# ------------------------------------------------------------------------------
parse_arguments() {
    if [[ $# -eq 0 ]]; then
        oradba_log ERROR "No subcommand given - use collect, merge, render, show or gaps (--help)"
        exit "${RC_USAGE}"
    fi
    case "$1" in
        -h | --help | help) usage ;;
        -V | --version)
            printf '%s %s\n' "${SCRIPT_NAME}" "${VERSION}"
            exit "${RC_OK}"
            ;;
        collect | merge | render | show | gaps) SUBCOMMAND="$1" ;;
        *)
            oradba_log ERROR "Unknown subcommand: $1 - use collect, merge, render, show or gaps (--help)"
            exit "${RC_USAGE}"
            ;;
    esac
    shift

    local allowed
    case "${SUBCOMMAND}" in
        collect) allowed=" --sid --days --out --format " ;;
        merge) allowed=" --in --out " ;;
        render) allowed=" --in --format --out --window " ;;
        show) allowed=" --sid --in " ;;
        gaps) allowed=" --sid --in --warn-lag --crit-lag " ;;
    esac

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h | --help) usage "${SUBCOMMAND}" ;;
            --dry-run)
                DRY_RUN="true"
                shift
                ;;
            --yes)
                ASSUME_YES="true"
                shift
                ;;
            --debug)
                export ORADBA_LOG_LEVEL=DEBUG
                shift
                ;;
            --config)
                br_need_value "$1" "$#" "${2:-}"
                CONFIG_FILE="$2"
                shift 2
                ;;
            --sid | --days | --out | --in | --format | --window | --warn-lag | --crit-lag)
                if [[ "${allowed}" != *" $1 "* ]]; then
                    oradba_log ERROR "Option $1 does not apply to ${SUBCOMMAND} (${SCRIPT_NAME} ${SUBCOMMAND} --help)"
                    exit "${RC_USAGE}"
                fi
                br_need_value "$1" "$#" "${2:-}"
                case "$1" in
                    --sid) OPT_SID="$2" ;;
                    --days) OPT_DAYS="$2" ;;
                    --out) OPT_OUT="$2" ;;
                    --in) OPT_IN="$2" ;;
                    --format) OPT_FORMAT="$2" ;;
                    --window) OPT_WINDOW="$2" ;;
                    --warn-lag) OPT_WARN_LAG="$2" ;;
                    --crit-lag) OPT_CRIT_LAG="$2" ;;
                esac
                shift 2
                ;;
            *)
                oradba_log ERROR "Unknown option for ${SUBCOMMAND}: $1 (${SCRIPT_NAME} ${SUBCOMMAND} --help)"
                exit "${RC_USAGE}"
                ;;
        esac
    done
    return 0
}

# ------------------------------------------------------------------------------
# Main function
# ------------------------------------------------------------------------------
main() {
    parse_arguments "$@"
    br_detect_basenv_mode

    local rc=0
    br_load_config || rc=$?
    ((rc == 0)) || exit "${rc}"
    br_validate_config || rc=$?
    ((rc == 0)) || exit "${rc}"
    br_validate_options || rc=$?
    ((rc == 0)) || exit "${rc}"

    if [[ "${DRY_RUN}" == "true" ]]; then
        oradba_log INFO "OraDBA backup report v${VERSION} (schema ${SCHEMA_VERSION}) - ${SUBCOMMAND} (dry run)"
        br_log_settings INFO
        oradba_log INFO "Dry run - nothing collected or written"
        exit "${RC_OK}"
    fi
    oradba_log DEBUG "OraDBA backup report v${VERSION} (schema ${SCHEMA_VERSION}) - ${SUBCOMMAND}" \
        "(--yes: ${ASSUME_YES})"
    br_log_settings DEBUG

    case "${SUBCOMMAND}" in
        collect) cmd_collect || rc=$? ;;
        merge) cmd_merge || rc=$? ;;
        render) cmd_render || rc=$? ;;
        show) cmd_show || rc=$? ;;
        gaps) cmd_gaps || rc=$? ;;
    esac
    exit "${rc}"
}

# Run main only when executed; sourcing loads the functions (unit tests)
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
