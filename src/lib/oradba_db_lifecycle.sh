#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_db_lifecycle.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.02
# Revision...: 1.2.0
# Purpose....: Shared helpers of the database lifecycle scripts
# Notes......: Used by oradba_dbca.sh, oradba_dbclone.sh, oradba_datapatch.sh
#              and oradba_dbctl.sh status --check. Sourced after
#              oradba_common.sh (oradba_log, get_oratab_path). A separate
#              library on purpose: oradba_db_functions.sh has downstream users
#              (odb_datasafe) and stays untouched.
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

# Guard against double sourcing
[[ -n "${ORADBA_DB_LIFECYCLE_LOADED:-}" ]] && return 0
ORADBA_DB_LIFECYCLE_LOADED=1

# Exit code of oradba_sql_sysdba on any SQL or OS error
readonly ORADBA_SQL_ERROR_RC=3

# ------------------------------------------------------------------------------
# Function: oradba_sql_sysdba
# Purpose.: Run a SQL block as SYSDBA with OS authentication
# Args....: $1 - SQL text
# Returns.: 0 on success, ORADBA_SQL_ERROR_RC (3) on a SQL or OS error,
#           sqlplus' own code when it cannot start or log on
# Output..: Query output to stdout (heading, feedback and paging off)
# Depends.: ${ORACLE_HOME}/bin/sqlplus, ORACLE_SID
# Notes...: A fixed exit code instead of SQL.SQLCODE: the shell sees the
#           code modulo 256, so every ORA error that is a multiple of 256
#           would exit 0 and read as success. -L: one logon attempt, no
#           prompt without a terminal. The SQL goes over stdin, never argv.
# Example.: oradba_sql_sysdba "SELECT status FROM v\$instance;"
# ------------------------------------------------------------------------------
oradba_sql_sysdba() {
    "${ORACLE_HOME}/bin/sqlplus" -s -L / as sysdba << EOF
WHENEVER SQLERROR EXIT ${ORADBA_SQL_ERROR_RC}
WHENEVER OSERROR EXIT ${ORADBA_SQL_ERROR_RC}
SET HEADING OFF FEEDBACK OFF PAGESIZE 0 LINESIZE 1000 TRIMOUT ON TAB OFF VERIFY OFF
$1
EXIT;
EOF
}

# ------------------------------------------------------------------------------
# Function: oradba_sql_error
# Purpose.: Extract the first ORA- or SP2- message from sqlplus output
# Args....: $1 - sqlplus output
#           $2 - sqlplus exit code (shown when no message is found)
# Returns.: 0
# Output..: Message to stdout
# Example.: oradba_sql_error "${out}" "${rc}"
# ------------------------------------------------------------------------------
oradba_sql_error() {
    grep -m1 -oE '(ORA|SP2)-[0-9]+[^[:cntrl:]]*' <<< "$1" || echo "sqlplus rc=${2:-?}"
}

# ------------------------------------------------------------------------------
# Function: oradba_read_password
# Purpose.: Read a database password from a file or stdin
# Args....: $1 - Password file (empty: none)
#           $2 - "true" to read stdin
# Returns.: 0 when read, 1 on error (unreadable, empty, double quote),
#           2 when neither a file nor stdin was given
# Output..: None (sets ORADBA_PASSWORD_VALUE); errors to log
# Notes...: First line only, a trailing CR is removed. A file readable by
#           group or others gets a WARN. Oracle passwords cannot contain a
#           double quote; rejecting it also keeps the quoted SQL literal safe.
# Example.: oradba_read_password "/run/secrets/oracle_pwd" false
# ------------------------------------------------------------------------------
oradba_read_password() {
    local file="$1"
    local from_stdin="${2:-false}"
    local value="" mode=""
    # shellcheck disable=SC2034  # result for the caller
    ORADBA_PASSWORD_VALUE=""

    if [[ -n "${file}" ]]; then
        if [[ ! -r "${file}" ]]; then
            oradba_log ERROR "Password file not readable: ${file}"
            return 1
        fi
        mode="$(stat -c '%a' "${file}" 2> /dev/null || stat -f '%Lp' "${file}" 2> /dev/null || true)"
        if [[ -n "${mode}" && "${mode: -2}" != "00" ]]; then
            oradba_log WARN "Password file ${file} is readable by group or others (mode ${mode})"
        fi
        IFS= read -r value < "${file}" || true
    elif [[ "${from_stdin}" == "true" ]]; then
        IFS= read -r value || true
    else
        return 2
    fi

    value="${value%$'\r'}"
    if [[ -z "${value}" ]]; then
        oradba_log ERROR "Password source is empty"
        return 1
    fi
    if [[ "${value}" == *'"'* ]]; then
        oradba_log ERROR "Password must not contain a double quote"
        return 1
    fi
    # shellcheck disable=SC2034  # result for the caller
    ORADBA_PASSWORD_VALUE="${value}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: oradba_set_sid_env
# Purpose.: Set ORACLE_SID and the environment of a SID
# Args....: $1 - SID
# Returns.: 0 when ORACLE_HOME is a directory afterwards, 1 otherwise
# Output..: None
# Depends.: ${ORADBA_BASE}/bin/oraenv.sh
# Notes...: oraenv.sh is sourced only when the SID is in oratab (ORATAB, or
#           get_oratab_path). Otherwise - a new SID before dbca/duplicate, a
#           container without oratab entry yet - the given ORACLE_HOME stays.
# Example.: oradba_set_sid_env CDB19 || exit 1
# ------------------------------------------------------------------------------
oradba_set_sid_env() {
    local sid="$1"
    local oratab="${ORATAB:-}"
    [[ -z "${oratab}" ]] && oratab="$(get_oratab_path 2> /dev/null || true)"

    export ORACLE_SID="${sid}"
    if [[ -f "${ORADBA_BASE}/bin/oraenv.sh" && -n "${oratab}" ]] && grep -q "^${sid}:" "${oratab}" 2> /dev/null; then
        # shellcheck source=/dev/null
        source "${ORADBA_BASE}/bin/oraenv.sh" "${sid}" > /dev/null 2>&1 || true
    fi
    export ORACLE_SID="${sid}"
    [[ -n "${ORACLE_HOME:-}" && -d "${ORACLE_HOME}" ]]
}
