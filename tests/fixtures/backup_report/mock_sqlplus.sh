#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: mock_sqlplus.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.14
# Revision...: 1.3.0
# Purpose....: sqlplus stand-in for the oradba_backup_report.sh bats tests
# Notes......: Installed as <home>/bin/sqlplus. Reads the SQL*Plus script from
#              stdin and answers from files in ${BR_MOCK_DIR}:
#                calls.log            argv and stdin of every call (appended)
#                <SID>.status         instance status (default OPEN), "down"
#                                     = no instance
#                <SID>.jobs           BR_JOB rows of the controlfile query
#                <SID>.catalog_jobs   BR_JOB rows of the catalog query
#                <SID>.arc            BR_ARC rows (controlfile or catalog)
#                <SID>.cur            BR_CUR rows (controlfile)
#                catalog_fail         catalog connect fails (ORA-12154)
#                local_fail           controlfile query fails (ORA-01219)
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------
set -euo pipefail

mock="${BR_MOCK_DIR:?BR_MOCK_DIR not set}"
sid="${ORACLE_SID:-}"
script="$(cat)"
{
    printf 'ARGV: %s\n' "$*"
    printf 'SID: %s HOME: %s\n' "${sid}" "${ORACLE_HOME:-}"
    printf '%s\n--- end of call ---\n' "${script}"
} >> "${mock}/calls.log"

emit() {
    [[ -f "$1" ]] && cat "$1"
    return 0
}

if grep -qF 'rc_rman_backup_job_details' <<< "${script}"; then
    if [[ -f "${mock}/catalog_fail" ]]; then
        printf 'ERROR:\nORA-12154: TNS:could not resolve the connect identifier specified\n'
        exit 1
    fi
    emit "${mock}/${sid}.catalog_jobs"
    grep -qF 'BR_ARC' <<< "${script}" && emit "${mock}/${sid}.arc"
    printf 'BR_END\n'
    exit 0
fi

if grep -qF 'v$rman_backup_job_details' <<< "${script}" \
    || grep -qF 'v$archived_log' <<< "${script}"; then
    if [[ -f "${mock}/local_fail" ]]; then
        printf 'ERROR at line 1:\nORA-01219: database or pluggable database not open\n'
        exit 1
    fi
    grep -qF 'v$rman_backup_job_details' <<< "${script}" && emit "${mock}/${sid}.jobs"
    grep -qF 'v$backup_archivelog_details' <<< "${script}" && emit "${mock}/${sid}.arc"
    grep -qF 'v$archived_log' <<< "${script}" && emit "${mock}/${sid}.cur"
    printf 'BR_END\n'
    exit 0
fi

# instance probe
status="OPEN"
[[ -f "${mock}/${sid}.status" ]] && status="$(cat "${mock}/${sid}.status")"
case "${status}" in
    down)
        printf 'Connected to an idle instance.\n'
        printf 'ORA-01034: ORACLE not available\n'
        ;;
    STARTED)
        printf 'BR_INST|STARTED\n'
        printf 'ORA-01507: database not mounted\n'
        ;;
    *)
        printf 'BR_INST|%s\n' "${status}"
        printf 'BR_DB|1234567890|%s|1\n' "${sid%_*}"
        ;;
esac
exit 0
