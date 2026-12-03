#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_datapatch.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.02
# Revision...: 1.2.0
# Purpose....: Compare the patches of an Oracle Home with the SQL patch state
#              of a database and run datapatch when work is left
# Notes......: --check reports, --apply runs datapatch -verbose and utlrp.
#              The verdict comes from "datapatch -prereq": its installation
#              queue lists per kind either "No <kind> patches need to be
#              <verb>" or the patches to install - every other queue line is
#              work. "opatch lspatches" against DBA_REGISTRY_SQLPATCH is shown
#              for information. A major release change between home and
#              dictionary (CATPROC) is an upgrade, not a patch, and refused.
#              OPATCH_* directory objects left on an old home (clone, home
#              switch) are reported by --check and re-pointed by --apply.
#              Runs as oracle without TTY, OS authentication (/ as sysdba).
#              Users: container start after an image change, home switch.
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
# Source the lifecycle helpers (oradba_sql_sysdba, oradba_set_sid_env, ...)
if [[ -f "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh" ]]; then
    # shellcheck source=../lib/oradba_db_lifecycle.sh
    source "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh"
else
    echo "ERROR: Cannot find oradba_db_lifecycle.sh library" >&2
    exit 1
fi

# Script variables
VERSION="1.2.0"
MODE=""
DB_SID="${ORACLE_SID:-}"
DRY_RUN="false"
RUN_UTLRP="true"

# Exit codes
readonly RC_OK=0
readonly RC_USAGE=1
readonly RC_PENDING=2
readonly RC_DB=3
readonly RC_MAJOR=4
readonly RC_FAILED=5

# ------------------------------------------------------------------------------
# Function: usage
# Purpose.: Display usage information
# Args....: None
# Returns.: Exits with 0
# Output..: Usage text to stdout
# ------------------------------------------------------------------------------
usage() {
    cat << EOF
Usage: ${SCRIPT_NAME} --check|--apply [OPTIONS]

Compare the Oracle Home patches with the SQL patch state of a database and
run datapatch when work is left.

Modes:
    --check             Report only: home patches, registry, datapatch queue
    --apply             Run datapatch -verbose and utlrp when work is left

Options:
    -s, --sid SID       Database SID (default: \${ORACLE_SID})
    --no-utlrp          Skip utlrp after datapatch
    --dry-run           With --apply: show what would run, change nothing
    -d, --debug         Debug logging
    -h, --help          Show this help

Exit codes:
    0   nothing to do, or datapatch applied and the queue is empty
    1   invalid call or environment (no home, no datapatch, no SID)
    2   --check: datapatch has work left (the queue lines are printed), or
        OPATCH_* directories point to another home (--apply re-points them)
    3   database not available (sqlplus error or instance not OPEN)
    4   major release of home and dictionary differ - upgrade, refused
    5   datapatch or utlrp failed, the queue could not be read, or work is
        still left after --apply

Examples:
    ${SCRIPT_NAME} --check --sid CDB19
    ${SCRIPT_NAME} --apply --sid CDB19
    ORACLE_SID=FREE ${SCRIPT_NAME} --apply --dry-run

EOF
    exit 0
}

# ------------------------------------------------------------------------------
# Function: set_environment
# Purpose.: Set the Oracle environment for DB_SID
# Args....: None
# Returns.: 0 on success, 1 when no usable home is found
# Output..: Messages to log
# Notes...: oradba_set_sid_env: oraenv.sh when the SID is in oratab, the
#           given ORACLE_HOME otherwise (container without oratab entry yet).
# ------------------------------------------------------------------------------
set_environment() {
    if ! oradba_set_sid_env "${DB_SID}"; then
        oradba_log ERROR "No Oracle Home for ${DB_SID} (ORACLE_HOME=${ORACLE_HOME:-unset})"
        return 1
    fi
    local tool
    for tool in bin/sqlplus OPatch/datapatch OPatch/opatch; do
        if [[ ! -x "${ORACLE_HOME}/${tool}" ]]; then
            oradba_log ERROR "Not found or not executable: ${ORACLE_HOME}/${tool}"
            return 1
        fi
    done
    oradba_log INFO "Oracle Home: ${ORACLE_HOME}, SID: ${DB_SID}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: check_database
# Purpose.: Confirm the instance is OPEN and read the dictionary release
# Args....: None
# Returns.: 0 when OPEN, RC_DB otherwise
# Output..: None (sets DICT_VERSION, IS_CDB, CLOSED_PDBS)
# ------------------------------------------------------------------------------
check_database() {
    local out="" rc=0
    out="$(oradba_sql_sysdba "SELECT 'INSTANCE=' || status FROM v\$instance;
SELECT 'CDB=' || cdb FROM v\$database;
SELECT 'CATPROC=' || version FROM dba_registry WHERE comp_id = 'CATPROC';
SELECT 'CLOSED=' || COUNT(*) FROM v\$pdbs WHERE name <> 'PDB\$SEED' AND open_mode <> 'READ WRITE';" 2>&1)" || rc=$?
    local status
    status="$(sed -n 's/^INSTANCE=//p' <<< "${out}" | tr -d '[:space:]')"
    if [[ ${rc} -ne 0 || "${status}" != "OPEN" ]]; then
        oradba_log ERROR "Database ${DB_SID} is not available (status: ${status:-none})"
        oradba_log ERROR "$(oradba_sql_error "${out}" "${rc}")"
        return "${RC_DB}"
    fi
    DICT_VERSION="$(sed -n 's/^CATPROC=//p' <<< "${out}" | tr -d '[:space:]')"
    IS_CDB="$(sed -n 's/^CDB=//p' <<< "${out}" | tr -d '[:space:]')"
    CLOSED_PDBS="$(sed -n 's/^CLOSED=//p' <<< "${out}" | tr -d '[:space:]')"
    return 0
}

# ------------------------------------------------------------------------------
# Function: check_major
# Purpose.: Refuse a major release change between home and dictionary
# Args....: None (uses ORACLE_HOME, DICT_VERSION)
# Returns.: 0 when equal, RC_MAJOR when different, RC_FAILED when unknown
# Output..: Messages to log
# ------------------------------------------------------------------------------
check_major() {
    local home_major=""
    if [[ -x "${ORACLE_HOME}/bin/oraversion" ]]; then
        home_major="$("${ORACLE_HOME}/bin/oraversion" -majorVersion 2> /dev/null || true)"
    fi
    local dict_major="${DICT_VERSION%%.*}"
    if [[ -z "${home_major}" || -z "${dict_major}" ]]; then
        oradba_log ERROR "Cannot compare releases (home: ${home_major:-unknown}, dictionary: ${DICT_VERSION:-unknown})"
        return "${RC_FAILED}"
    fi
    if [[ "${home_major}" != "${dict_major}" ]]; then
        oradba_log ERROR "Home release ${home_major} differs from dictionary release ${DICT_VERSION}: this is an upgrade, not a patch"
        oradba_log ERROR "Refused - upgrade with AutoUpgrade, then run ${SCRIPT_NAME} again"
        return "${RC_MAJOR}"
    fi
    oradba_log INFO "Release: home ${home_major}, dictionary ${DICT_VERSION}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: show_inventory
# Purpose.: Show home patches against DBA_REGISTRY_SQLPATCH (information)
# Args....: None
# Returns.: 0
# Output..: Patch lines to stdout
# Notes...: Not every home patch has a SQL part (JDK, OPatch-only fixes), so a
#           home patch missing in the registry is shown, not judged.
# ------------------------------------------------------------------------------
show_inventory() {
    local home_patches="" db_patches=""
    home_patches="$("${ORACLE_HOME}/OPatch/opatch" lspatches 2> /dev/null | grep -E '^[0-9]+;' || true)"
    db_patches="$(oradba_sql_sysdba "SELECT patch_id || ';' || action || ';' || status
  FROM (SELECT patch_id, action, status,
               ROW_NUMBER() OVER (PARTITION BY patch_id ORDER BY action_time DESC) rn
          FROM dba_registry_sqlpatch)
 WHERE rn = 1;" 2> /dev/null || true)"

    echo "Home patches (opatch lspatches) against SQL registry (DBA_REGISTRY_SQLPATCH, CDB\$ROOT):"
    if [[ -z "${home_patches}" ]]; then
        echo "  none"
        return 0
    fi
    local line id desc state
    while IFS= read -r line; do
        id="${line%%;*}"
        desc="${line#*;}"
        state="$(grep -E "^${id};" <<< "${db_patches}" | head -1 | cut -d';' -f2- | tr ';' ' ' || true)"
        echo "  ${id} ${desc} - registry: ${state:-not registered}"
    done <<< "${home_patches}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: check_qopatch_dirs
# Purpose.: Find OPATCH_* directory objects that point outside ORACLE_HOME
# Args....: None
# Returns.: 0
# Output..: None (sets STALE_DIRS, one "con_name directory path" per line)
# Notes...: After a clone or home switch OPATCH_INST_DIR, OPATCH_LOG_DIR and
#           OPATCH_SCRIPT_DIR still point to the old home, and datapatch
#           -prereq fails with ORA-20013 "DBMS_QOPATCH ran mostly in non
#           install area" (seen 2026-12-02: clone from a 19.27 home below /u00
#           into a 19.19 home below /opt/oracle). OPATCH_TEMP_DIR is
#           recreated by datapatch itself.
# ------------------------------------------------------------------------------
check_qopatch_dirs() {
    local view="dba_directories" con_expr="SYS_CONTEXT('USERENV', 'CON_NAME')"
    if [[ "${IS_CDB}" == "YES" ]]; then
        view="cdb_directories d JOIN v\$containers c ON c.con_id = d.con_id"
        con_expr="c.name"
    fi
    STALE_DIRS="$(oradba_sql_sysdba "SELECT 'DIR=' || ${con_expr} || ' ' || directory_name || ' ' || directory_path
  FROM ${view}
 WHERE directory_name IN ('OPATCH_INST_DIR', 'OPATCH_LOG_DIR', 'OPATCH_SCRIPT_DIR')
   AND directory_path NOT LIKE '${ORACLE_HOME}/%';" 2> /dev/null | sed -n 's/^DIR=//p' || true)"
    return 0
}

# ------------------------------------------------------------------------------
# Function: fix_qopatch_dirs
# Purpose.: Re-point the stale OPATCH_* directory objects to ORACLE_HOME
# Args....: None (uses STALE_DIRS)
# Returns.: 0 on success, RC_FAILED on error
# Output..: Messages to log
# Notes...: In a CDB the OPATCH_* directories are Oracle-maintained common
#           objects: a change in a PDB fails with ORA-65040, a change in
#           CDB$ROOT reaches every PDB. So each directory is replaced once,
#           in the root (or in the non-CDB itself).
# ------------------------------------------------------------------------------
fix_qopatch_dirs() {
    local line dir path target sql="" done_dirs=" "
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        read -r _ dir path <<< "${line}"
        [[ "${done_dirs}" == *" ${dir} "* ]] && continue
        case "${dir}" in
            OPATCH_INST_DIR) target="${ORACLE_HOME}/OPatch" ;;
            OPATCH_LOG_DIR) target="${ORACLE_HOME}/rdbms/log" ;;
            OPATCH_SCRIPT_DIR) target="${ORACLE_HOME}/QOpatch" ;;
            *) continue ;;
        esac
        oradba_log INFO "Re-pointing ${dir}: ${path} -> ${target}"
        sql+="CREATE OR REPLACE DIRECTORY ${dir} AS '${target}';"$'\n'
        done_dirs+="${dir} "
    done <<< "${STALE_DIRS}"
    [[ -z "${sql}" ]] && return 0
    if ! oradba_sql_sysdba "${sql}" > /dev/null; then
        oradba_log ERROR "Re-pointing the OPATCH directories failed"
        return "${RC_FAILED}"
    fi
    # Re-check the root only: CDB_DIRECTORIES shows the PDB rows of a
    # common object with a delay (seen 2026-12-02); datapatch -prereq
    # runs right after and fails with ORA-20013 if a PDB is still stale.
    check_qopatch_dirs
    local root_stale="${STALE_DIRS}"
    if [[ "${IS_CDB}" == "YES" ]]; then
        root_stale="$(awk '$1 == "CDB$ROOT"' <<< "${STALE_DIRS}")"
    fi
    if [[ -n "${root_stale}" ]]; then
        oradba_log ERROR "OPATCH directories still outside ${ORACLE_HOME} after re-pointing:"
        printf '  %s\n' "${root_stale//$'\n'/$'\n  '}" >&2
        return "${RC_FAILED}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: classify_prereq
# Purpose.: Extract the outstanding work from datapatch -prereq output
# Args....: $1 - datapatch -prereq output
# Returns.: 0 when the queue was found, 1 when it is missing
# Output..: One line per outstanding queue entry to stdout (empty = none)
# Notes...: Inside "Installation queue:" a line is work unless it is a
#           "For the following PDBs" header or starts with "No ". Lines with
#           "need to be" that do not start with "No" (the oci-labs rule) count
#           as work as well. Fixed phrases like "nothing to apply" are not
#           used - datapatch never prints them (false FAIL 2026-08-21).
# ------------------------------------------------------------------------------
classify_prereq() {
    local output="$1"
    if ! grep -q 'Installation queue:' <<< "${output}"; then
        return 1
    fi
    awk '
        /^Installation queue:/ { inq = 1; next }
        inq && /^[^[:space:]]/ { inq = 0 }
        {
            line = $0
            sub(/^[[:space:]]+/, "", line)
            sub(/[[:space:]]+$/, "", line)
            if (line == "") next
            if (inq) {
                if (line ~ /^For the following PDBs/) next
                if (line ~ /^No /) next
                print line
            } else if (line ~ /need to be/ && line !~ /^No /) {
                print line
            }
        }
    ' <<< "${output}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: run_prereq
# Purpose.: Run datapatch -prereq and classify the queue
# Args....: None
# Returns.: 0 when classified, RC_FAILED when datapatch failed or the queue
#           is missing
# Output..: None (sets OUTSTANDING)
# ------------------------------------------------------------------------------
run_prereq() {
    local out="" rc=0
    oradba_log INFO "Running datapatch -prereq (this takes a minute)"
    out="$(cd "${TMPDIR:-/tmp}" && "${ORACLE_HOME}/OPatch/datapatch" -prereq 2>&1)" || rc=$?
    oradba_log DEBUG "datapatch -prereq output:"$'\n'"${out}"
    if [[ ${rc} -ne 0 ]] || grep -qiE 'prereq check failed|^Error|DBD::|ORA-[0-9]+' <<< "${out}"; then
        oradba_log ERROR "datapatch -prereq failed (rc=${rc})"
        grep -iE 'error|failed|ORA-' <<< "${out}" | head -5 | while IFS= read -r line; do
            oradba_log ERROR "  ${line}"
        done
        if grep -q 'ORA-01804' <<< "${out}"; then
            oradba_log ERROR "ORA-01804: the database uses a newer time zone file than ${ORACLE_HOME} ships -"
            oradba_log ERROR "a home with a lower RU than the one that created the database cannot patch it"
        fi
        return "${RC_FAILED}"
    fi
    if ! OUTSTANDING="$(classify_prereq "${out}")"; then
        oradba_log ERROR "datapatch -prereq printed no installation queue - cannot classify, the patch state stays unknown"
        return "${RC_FAILED}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: apply_patches
# Purpose.: Run datapatch -verbose and utlrp
# Args....: None
# Returns.: 0 on success, RC_FAILED on error
# Output..: datapatch output to stdout
# ------------------------------------------------------------------------------
apply_patches() {
    if [[ "${IS_CDB}" == "YES" && "${CLOSED_PDBS:-0}" != "0" ]]; then
        oradba_log INFO "Opening ${CLOSED_PDBS} PDB(s) that are not READ WRITE - datapatch only patches open PDBs"
        if ! oradba_sql_sysdba "ALTER PLUGGABLE DATABASE ALL OPEN;" > /dev/null; then
            oradba_log ERROR "ALTER PLUGGABLE DATABASE ALL OPEN failed"
            return "${RC_FAILED}"
        fi
    fi

    oradba_log INFO "Running datapatch -verbose"
    local rc=0
    (cd "${TMPDIR:-/tmp}" && "${ORACLE_HOME}/OPatch/datapatch" -verbose) || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        oradba_log ERROR "datapatch -verbose failed (rc=${rc}); logs below ${ORACLE_BASE:-\$ORACLE_BASE}/cfgtoollogs/sqlpatch"
        return "${RC_FAILED}"
    fi

    if [[ "${RUN_UTLRP}" == "true" ]]; then
        oradba_log INFO "Recompiling invalid objects (utlrp)"
        rc=0
        if [[ "${IS_CDB}" == "YES" ]]; then
            local log_dir
            log_dir="$(mktemp -d "${TMPDIR:-/tmp}/oradba_utlrp.XXXXXX")"
            "${ORACLE_HOME}/perl/bin/perl" "${ORACLE_HOME}/rdbms/admin/catcon.pl" -n 1 -e \
                -d "${ORACLE_HOME}/rdbms/admin" -l "${log_dir}" -b utlrp utlrp.sql > /dev/null 2>&1 || rc=$?
            oradba_log INFO "catcon logs: ${log_dir}"
        else
            oradba_sql_sysdba "@?/rdbms/admin/utlrp.sql" > /dev/null || rc=$?
        fi
        if [[ ${rc} -ne 0 ]]; then
            oradba_log ERROR "utlrp failed (rc=${rc})"
            return "${RC_FAILED}"
        fi
        local invalid=""
        invalid="$(oradba_sql_sysdba "SELECT COUNT(*) FROM dba_objects WHERE status = 'INVALID';" 2> /dev/null | tr -d '[:space:]' || true)"
        if [[ -n "${invalid}" && "${invalid}" != "0" ]]; then
            oradba_log WARN "${invalid} invalid object(s) left in ${DB_SID} (CDB\$ROOT) after utlrp"
        else
            oradba_log INFO "No invalid objects left (CDB\$ROOT)"
        fi
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: parse_arguments
# Purpose.: Parse command-line arguments
# Args....: $@ - All command-line arguments
# Returns.: 0 on success, exits RC_USAGE on error
# Output..: None (sets global variables)
# ------------------------------------------------------------------------------
parse_arguments() {
    [[ $# -eq 0 ]] && usage
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --check)
                MODE="check"
                shift
                ;;
            --apply)
                MODE="apply"
                shift
                ;;
            -s | --sid)
                DB_SID="$2"
                shift 2
                ;;
            --no-utlrp)
                RUN_UTLRP="false"
                shift
                ;;
            --dry-run)
                DRY_RUN="true"
                shift
                ;;
            -d | --debug)
                export ORADBA_LOG_LEVEL=DEBUG
                shift
                ;;
            -h | --help)
                usage
                ;;
            *)
                oradba_log ERROR "Unknown option: $1"
                exit "${RC_USAGE}"
                ;;
        esac
    done
    if [[ -z "${MODE}" ]]; then
        oradba_log ERROR "One of --check or --apply is required"
        exit "${RC_USAGE}"
    fi
    if [[ -z "${DB_SID}" ]]; then
        oradba_log ERROR "No SID: use --sid or set ORACLE_SID"
        exit "${RC_USAGE}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Main function
# ------------------------------------------------------------------------------
main() {
    parse_arguments "$@"
    local suffix=""
    [[ "${DRY_RUN}" == "true" ]] && suffix=" (dry run)"
    oradba_log INFO "OraDBA datapatch v${VERSION} - mode ${MODE}${suffix}"

    set_environment || exit "${RC_USAGE}"

    check_database || exit $?
    check_major || exit $?
    if [[ "${IS_CDB}" == "YES" && "${CLOSED_PDBS:-0}" != "0" ]]; then
        oradba_log WARN "${CLOSED_PDBS} PDB(s) not READ WRITE - datapatch only sees open PDBs"
    fi

    show_inventory

    STALE_DIRS=""
    check_qopatch_dirs
    if [[ -n "${STALE_DIRS}" ]]; then
        echo "OPATCH directory objects outside ${ORACLE_HOME} (clone or home switch):"
        printf '  %s\n' "${STALE_DIRS//$'\n'/$'\n  '}"
        if [[ "${MODE}" == "check" ]]; then
            oradba_log WARN "datapatch -prereq would fail with ORA-20013 - run: ${SCRIPT_NAME} --apply --sid ${DB_SID}"
            exit "${RC_PENDING}"
        fi
        if [[ "${DRY_RUN}" == "true" ]]; then
            oradba_log INFO "Dry run: would re-point the OPATCH directories, then run datapatch -prereq"
            exit "${RC_OK}"
        fi
        fix_qopatch_dirs || exit $?
    fi

    OUTSTANDING=""
    run_prereq || exit $?

    if [[ -z "${OUTSTANDING}" ]]; then
        echo "datapatch: nothing to do for ${DB_SID}"
        oradba_log SUCCESS "SQL patch state of ${DB_SID} matches the home"
        exit "${RC_OK}"
    fi

    echo "datapatch: work left for ${DB_SID}:"
    printf '  %s\n' "${OUTSTANDING//$'\n'/$'\n  '}"

    if [[ "${MODE}" == "check" ]]; then
        oradba_log WARN "datapatch has work left - run: ${SCRIPT_NAME} --apply --sid ${DB_SID}"
        exit "${RC_PENDING}"
    fi

    if [[ "${DRY_RUN}" == "true" ]]; then
        oradba_log INFO "Dry run: would run datapatch -verbose (utlrp: ${RUN_UTLRP})"
        exit "${RC_OK}"
    fi

    apply_patches || exit $?

    OUTSTANDING=""
    run_prereq || exit $?
    if [[ -n "${OUTSTANDING}" ]]; then
        oradba_log ERROR "datapatch finished, but the queue is not empty:"
        printf '  %s\n' "${OUTSTANDING//$'\n'/$'\n  '}" >&2
        exit "${RC_FAILED}"
    fi
    echo "datapatch: applied for ${DB_SID}, queue empty"
    oradba_log SUCCESS "datapatch applied for ${DB_SID}"
    exit "${RC_OK}"
}

main "$@"
