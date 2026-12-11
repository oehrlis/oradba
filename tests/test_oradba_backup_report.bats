#!/usr/bin/env bats
# shellcheck disable=SC1090,SC1091,SC2030,SC2031
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: test_oradba_backup_report.bats
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.11
# Revision...: 1.3.0
# Purpose....: BATS tests for oradba_backup_report.sh
# Notes......: Phase 1: script header, subcommand dispatch, option parsing,
#              config cascade (code default -> environment -> config file ->
#              command line), BasEnv detection. Every run starts from an empty
#              environment (env -i) - the developer shell exports ORADBA_*
#              variables that no target host has.
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

setup() {
    TEST_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
    PROJECT_ROOT="$(dirname "$TEST_DIR")"
    SCRIPT="${PROJECT_ROOT}/src/bin/oradba_backup_report.sh"
    TMP="${BATS_TEST_TMPDIR}"
    HOME_DIR="${TMP}/home"
    CONF_DIR="${TMP}/etc"
    LOG_DIR="${TMP}/log"
    mkdir -p "${HOME_DIR}" "${CONF_DIR}" "${LOG_DIR}"
    EXTRA_ENV=()
}

# Run the script in an empty environment plus EXTRA_ENV
br() {
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" ORADBA_CONFIG_DIR="${CONF_DIR}" \
        ORADBA_LOG="${LOG_DIR}" ORADBA_NO_COLOR=1 "${EXTRA_ENV[@]}" "${SCRIPT}" "$@"
}

# --- header and conventions ---------------------------------------------------

@test "header: name, revision and change history match the script" {
    run grep -E '^# Name\.+: oradba_backup_report\.sh$' "${SCRIPT}"
    [ "$status" -eq 0 ]
    local revision version
    revision="$(sed -n 's/^# Revision\.*: //p' "${SCRIPT}")"
    version="$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "${SCRIPT}")"
    [ -n "${revision}" ]
    [ "${revision}" = "${version}" ]
    run grep -E '^# Change History:' "${SCRIPT}"
    [ "$status" -eq 0 ]
    run grep -c '^set -euo pipefail$' "${SCRIPT}"
    [ "$output" -eq 1 ]
}

@test "conventions: the script never assigns ORACLE_SID/HOME/BASE or TNS_ADMIN" {
    run grep -nE '^[[:space:]]*(export[[:space:]]+)?(ORACLE_SID|ORACLE_HOME|ORACLE_BASE|TNS_ADMIN)=' "${SCRIPT}"
    [ "$status" -eq 1 ]
}

@test "conventions: shellcheck clean" {
    command -v shellcheck > /dev/null || skip "shellcheck not installed"
    # --norc: .shellcheckrc carries a directive that shellcheck 0.12 rejects
    # (SC1107); the flags below are the ones of make lint-shell
    run shellcheck --norc -x -S warning -e SC1091 --shell=bash "${SCRIPT}"
    [ "$status" -eq 0 ]
}

@test "conventions: no bare echo or printf outside the bootstrap and --version" {
    # usage() writes heredocs; echo only before oradba_common.sh is loaded
    run grep -nE '^[[:space:]]*(echo|printf) ' "${SCRIPT}"
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 3 ]
    [[ "${lines[0]}" == *'echo "ERROR: bash 4.0+ required'*'>&2' ]]
    [[ "${lines[1]}" == *'echo "ERROR: Cannot find oradba_common.sh library" >&2' ]]
    [[ "${lines[2]}" == *'printf '\''%s %s\n'\'' "${SCRIPT_NAME}" "${VERSION}"' ]]
}

# --- dispatch -----------------------------------------------------------------

@test "--help lists all subcommands and exits 0" {
    br --help
    [ "$status" -eq 0 ]
    local cmd
    for cmd in collect merge render show gaps; do
        [[ "$output" == *"    ${cmd} "* ]]
    done
    [[ "$output" == *"ORADBA_BR_SLOT_TOLERANCE_MIN"* ]]
}

@test "--version prints the script version" {
    br --version
    [ "$status" -eq 0 ]
    [ "$output" = "oradba_backup_report.sh 1.3.0" ]
}

@test "no subcommand exits 1" {
    br
    [ "$status" -eq 1 ]
    [[ "$output" == *"No subcommand given"* ]]
}

@test "unknown subcommand exits 1" {
    br purge
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown subcommand: purge"* ]]
}

@test "every subcommand has its own --help" {
    local cmd
    for cmd in collect merge render show gaps; do
        br "${cmd}" --help
        [ "$status" -eq 0 ]
        [[ "$output" == *"Usage: oradba_backup_report.sh ${cmd} "* ]]
        [[ "$output" == *"--dry-run"* ]]
        [[ "$output" == *"--yes"* ]]
    done
}

@test "unknown option exits 1" {
    br collect --force
    [ "$status" -eq 1 ]
    [[ "$output" == *"Unknown option for collect: --force"* ]]
}

@test "an option of another subcommand is refused" {
    br render --sid ORCL --in /dev/null --format svg
    [ "$status" -eq 1 ]
    [[ "$output" == *"Option --sid does not apply to render"* ]]
    br show --days 3
    [ "$status" -eq 1 ]
    [[ "$output" == *"Option --days does not apply to show"* ]]
}

@test "an option without value exits 1" {
    br collect --days
    [ "$status" -eq 1 ]
    [[ "$output" == *"--days needs a value"* ]]
    br collect --days --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"--days needs a value"* ]]
}

@test "subcommands not built yet fail with exit 2 and say so" {
    touch "${TMP}/merged.json"
    mkdir -p "${TMP}/frag"
    br collect
    [ "$status" -eq 2 ]
    [[ "$output" == *"collect is not implemented yet (phase 2"*"nothing was done"* ]]
    br merge --in "${TMP}/frag"
    [ "$status" -eq 2 ]
    [[ "$output" == *"merge is not implemented yet (phase 5"* ]]
    br render --in "${TMP}/merged.json" --format svg
    [ "$status" -eq 2 ]
    [[ "$output" == *"render is not implemented yet (phase 6"* ]]
    br show
    [ "$status" -eq 2 ]
    [[ "$output" == *"show is not implemented yet (phase 5"* ]]
    br gaps
    [ "$status" -eq 2 ]
    [[ "$output" == *"gaps is not implemented yet (phase 7"* ]]
}

# --- config cascade -----------------------------------------------------------

@test "cascade: code defaults" {
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Config file: none"* ]]
    [[ "$output" == *"ORADBA_BR_DAYS=28"* ]]
    [[ "$output" == *"ORADBA_BR_REPORT_DIR=${LOG_DIR}/backup_report"* ]]
    [[ "$output" == *"ORADBA_BR_SLOT_TOLERANCE_MIN=90"* ]]
    [[ "$output" == *"ORADBA_BR_WARN_LAG=8"* ]]
    [[ "$output" == *"ORADBA_BR_CRIT_LAG=20"* ]]
    [[ "$output" == *"ORADBA_BR_SERVICE_PREFIX=<any>_bck_"* ]]
    [[ "$output" == *"ORADBA_BR_RENDER_WINDOW=week"* ]]
    [[ "$output" == *"collect: sid=ALL, format=json"* ]]
}

@test "cascade: report dir falls back to ORADBA_BASE/log without ORADBA_LOG" {
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" ORADBA_CONFIG_DIR="${CONF_DIR}" ORADBA_NO_COLOR=1 \
        "${SCRIPT}" collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_REPORT_DIR=${PROJECT_ROOT}/src/log/backup_report"* ]]
}

@test "cascade: environment overrides code defaults" {
    EXTRA_ENV=(ORADBA_BR_DAYS=14 ORADBA_BR_RENDER_WINDOW=day)
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_DAYS=14"* ]]
    [[ "$output" == *"ORADBA_BR_RENDER_WINDOW=day"* ]]
}

@test "cascade: config file overrides environment" {
    printf 'ORADBA_BR_DAYS=7\nORADBA_BR_WARN_LAG=3\n' > "${CONF_DIR}/oradba_backup_report.conf"
    EXTRA_ENV=(ORADBA_BR_DAYS=14)
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Config file: ${CONF_DIR}/oradba_backup_report.conf"* ]]
    [[ "$output" == *"ORADBA_BR_DAYS=7"* ]]
    [[ "$output" == *"ORADBA_BR_WARN_LAG=3"* ]]
}

@test "cascade: command line overrides config file" {
    printf 'ORADBA_BR_DAYS=7\nORADBA_BR_REPORT_DIR=/conf/dir\n' > "${CONF_DIR}/oradba_backup_report.conf"
    br collect --dry-run --days 3 --out "${TMP}/out/"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_DAYS=3"* ]]
    [[ "$output" == *"ORADBA_BR_REPORT_DIR=${TMP}/out"* ]]
    printf 'ORADBA_BR_WARN_LAG=1\nORADBA_BR_CRIT_LAG=2\n' > "${CONF_DIR}/oradba_backup_report.conf"
    br gaps --dry-run --warn-lag 5 --crit-lag 9
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_WARN_LAG=5"* ]]
    [[ "$output" == *"ORADBA_BR_CRIT_LAG=9"* ]]
}

@test "cascade: --config names the file, a missing one exits 1" {
    printf 'ORADBA_BR_DAYS=5\n' > "${TMP}/site.conf"
    br collect --dry-run --config "${TMP}/site.conf"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Config file: ${TMP}/site.conf"* ]]
    [[ "$output" == *"ORADBA_BR_DAYS=5"* ]]
    br collect --dry-run --config "${TMP}/missing.conf"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Config file not found: ${TMP}/missing.conf"* ]]
}

@test "cascade: the shipped example config is valid with every key enabled" {
    local example="${PROJECT_ROOT}/src/etc/oradba_backup_report.conf.example"
    run bash -n "${example}"
    [ "$status" -eq 0 ]
    # Every key is commented out: the example as is changes nothing
    br collect --dry-run --config "${example}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_DAYS=28"* ]]
    # With the keys enabled, the documented defaults are the code defaults
    sed 's/^#ORADBA_BR_/ORADBA_BR_/' "${example}" > "${TMP}/enabled.conf"
    run grep -c '^ORADBA_BR_' "${TMP}/enabled.conf"
    [ "$output" -eq 7 ]
    br collect --dry-run --config "${TMP}/enabled.conf"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_DAYS=28"* ]]
    [[ "$output" == *"ORADBA_BR_REPORT_DIR=${LOG_DIR}/backup_report"* ]]
    [[ "$output" == *"ORADBA_BR_SLOT_TOLERANCE_MIN=90"* ]]
    [[ "$output" == *"ORADBA_BR_CRIT_LAG=20"* ]]
    [[ "$output" == *"ORADBA_BR_RENDER_WINDOW=week"* ]]
}

@test "config: an unknown value is an error, never a silent default" {
    printf 'ORADBA_BR_RENDER_WINDOW=month\n' > "${CONF_DIR}/oradba_backup_report.conf"
    br collect --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"ORADBA_BR_RENDER_WINDOW='month'"* ]]
    br render --dry-run --in /dev/null --format svg --window year
    [ "$status" -eq 1 ]
    [[ "$output" == *"ORADBA_BR_RENDER_WINDOW='year'"* ]]
}

@test "config: numbers are checked wherever they come from" {
    EXTRA_ENV=(ORADBA_BR_DAYS=abc)
    br collect --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"ORADBA_BR_DAYS='abc' is not a whole number"* ]]
    EXTRA_ENV=()
    br collect --dry-run --days 0
    [ "$status" -eq 1 ]
    [[ "$output" == *"ORADBA_BR_DAYS must be at least 1"* ]]
    printf 'ORADBA_BR_SLOT_TOLERANCE_MIN=-5\n' > "${CONF_DIR}/oradba_backup_report.conf"
    br collect --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"ORADBA_BR_SLOT_TOLERANCE_MIN='-5'"* ]]
}

@test "config: warning lag above critical lag exits 1" {
    br gaps --dry-run --warn-lag 30
    [ "$status" -eq 1 ]
    [[ "$output" == *"Warning lag (30) is above critical lag (20)"* ]]
}

@test "config: service prefix allows letters, digits and _ only" {
    EXTRA_ENV=(ORADBA_BR_SERVICE_PREFIX=abc_bck_)
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_SERVICE_PREFIX=abc_bck_"* ]]
    EXTRA_ENV=("ORADBA_BR_SERVICE_PREFIX=a*;b")
    br collect --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"letters, digits and _ only"* ]]
}

# --- subcommand options -------------------------------------------------------

@test "collect: SID list is validated" {
    br collect --dry-run --sid CDB19,FREE
    [ "$status" -eq 0 ]
    [[ "$output" == *"collect: sid=CDB19,FREE"* ]]
    br collect --dry-run --sid 'CDB19,1BAD'
    [ "$status" -eq 1 ]
    [[ "$output" == *"Invalid SID: '1BAD'"* ]]
    br collect --dry-run --format csv
    [ "$status" -eq 1 ]
    [[ "$output" == *"only json"* ]]
}

@test "collect --dry-run writes nothing" {
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Dry run - nothing collected or written"* ]]
    [ ! -e "${LOG_DIR}/backup_report" ]
}

@test "merge: --in must be an existing directory" {
    br merge --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"merge needs --in DIR"* ]]
    br merge --dry-run --in "${TMP}/nope"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Fragment directory not found"* ]]
    mkdir -p "${TMP}/frag"
    br merge --dry-run --in "${TMP}/frag" --out "${TMP}/m.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"merge: in=${TMP}/frag, out=${TMP}/m.json"* ]]
}

@test "render: --in and --format svg|html are required" {
    touch "${TMP}/merged.json"
    br render --dry-run --in "${TMP}/merged.json"
    [ "$status" -eq 1 ]
    [[ "$output" == *"render needs --format svg|html"* ]]
    br render --dry-run --in "${TMP}/merged.json" --format png
    [ "$status" -eq 1 ]
    [[ "$output" == *"use svg or html"* ]]
    br render --dry-run --format svg
    [ "$status" -eq 1 ]
    [[ "$output" == *"render needs --in FILE"* ]]
    br render --dry-run --in "${TMP}/merged.json" --format html --window weekend
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_RENDER_WINDOW=weekend"* ]]
}

@test "show and gaps: one SID, existing input file" {
    br show --dry-run --sid CDB19,FREE
    [ "$status" -eq 1 ]
    [[ "$output" == *"show takes one SID"* ]]
    br gaps --dry-run --in "${TMP}/nope.json"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Input file not found"* ]]
    br gaps --dry-run --sid FREE
    [ "$status" -eq 0 ]
    [[ "$output" == *"gaps: sid=FREE, in=newest fragments"* ]]
}

# --- BasEnv detection ---------------------------------------------------------

@test "basenv: standalone without markers" {
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Environment mode: standalone"* ]]
}

@test "basenv: detected from the .BE_HOME marker and from BE_HOME" {
    touch "${HOME_DIR}/.BE_HOME"
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Environment mode: basenv"* ]]
    rm "${HOME_DIR}/.BE_HOME"
    EXTRA_ENV=(BE_HOME=/u00/app/oracle/local/dba)
    br collect --dry-run
    [[ "$output" == *"Environment mode: basenv"* ]]
}

@test "basenv: ORADBA_COEXIST_MODE wins over detection" {
    EXTRA_ENV=(ORADBA_COEXIST_MODE=basenv-maximal)
    br collect --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"Environment mode: basenv-maximal"* ]]
}
