#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_backup_report.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.11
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

# Exit codes
readonly RC_OK=0
readonly RC_USAGE=1
readonly RC_FAILED=2
# Used from phase 2 (collect: some SIDs without datapoint) and phase 7
# (gaps: lag above the warning threshold)
# shellcheck disable=SC2034
readonly RC_PARTIAL=3

# Implementation phase per subcommand (spec section 17) - a subcommand that is
# not built yet says so and fails, it never pretends to have run
declare -A SUBCOMMAND_PHASE=([collect]=2 [merge]=5 [render]=6 [show]=5 [gaps]=7)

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
# Function: cmd_collect / cmd_merge / cmd_render / cmd_show / cmd_gaps
# Purpose.: Subcommand handlers
# Args....: None (options are parsed into OPT_* and ORADBA_BR_*)
# Returns.: Exit code of the subcommand
# Output..: Depends on the subcommand
# Notes...: Phase 1 provides dispatch and validation only.
# ------------------------------------------------------------------------------
cmd_collect() { br_not_implemented; }
cmd_merge() { br_not_implemented; }
cmd_render() { br_not_implemented; }
cmd_show() { br_not_implemented; }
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

main "$@"
