#!/usr/bin/env bats
# shellcheck disable=SC1090,SC1091,SC2030,SC2031
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: test_oradba_backup_report.bats
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.14
# Revision...: 1.3.0
# Purpose....: BATS tests for oradba_backup_report.sh
# Notes......: Phase 1: script header, subcommand dispatch, option parsing,
#              config cascade (code default -> environment -> config file ->
#              command line), BasEnv detection. Phase 2: collect - crontab
#              parser (unit tests via source), source resolution, fragment
#              writer against a mock sqlplus and crontab
#              (tests/fixtures/backup_report). Phase 3: archivelog
#              condensation (gaps, lag). Phase 4: DB INCR class by crontab
#              slot. Phase 5: merge and show. Every run starts from an empty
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
    # same flags as make lint-shell, .shellcheckrc applies
    run shellcheck -x -S warning "${SCRIPT}"
    [ "$status" -eq 0 ]
}

@test "conventions: no bare echo or printf outside the bootstrap and --version" {
    # usage() writes heredocs; echo only before oradba_common.sh is loaded.
    # The awk programs (printf is awk there) are cut out: br_archivelog_json
    # br_show_text and br_render_svg
    local shell_only="${TMP}/shell_only.sh"
    sed -e "/awk -F '|' '\$/,/^        }')\"\$/d" -e "/awk -v want=\"\$1\" '\$/,/^    '\$/d" \
        -e "/awk -v win=\"\$1\" '\$/,/^    '\$/d" "${SCRIPT}" \
        > "${shell_only}"
    run grep -c -e "printf \"{" -e 'printf "%s on %s' "${shell_only}"
    [ "$output" -eq 0 ]
    run grep -nE '^[[:space:]]*(echo|printf) ' "${shell_only}"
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
    [ "$output" -eq 8 ]
    br collect --dry-run --config "${TMP}/enabled.conf"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ORADBA_BR_DAYS=28"* ]]
    [[ "$output" == *"ORADBA_BR_CATALOG_KEYS=RMAN_CATALOG"* ]]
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

@test "config: catalog keys are variable names" {
    EXTRA_ENV=(ORADBA_BR_CATALOG_KEYS="RMAN_CATALOG 1BAD")
    br collect --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" == *"ORADBA_BR_CATALOG_KEYS='RMAN_CATALOG 1BAD' - one or more variable names"* ]]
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

# --- collect: helpers ---------------------------------------------------------

# Mock world: oratab, Oracle home with a mock sqlplus, crontab on PATH
mock_world() {
    FIX="${PROJECT_ROOT}/tests/fixtures/backup_report"
    MOCK="${TMP}/mock"
    OH="${TMP}/oh"
    OBASE="${TMP}/obase"
    OUT="${TMP}/frag"
    mkdir -p "${MOCK}" "${OH}/bin" "${TMP}/bin" "${OBASE}"
    cp "${FIX}/mock_sqlplus.sh" "${OH}/bin/sqlplus"
    cat > "${TMP}/bin/crontab" << 'EOF'
#!/usr/bin/env bash
if [[ -f "${BR_MOCK_DIR}/crontab" ]]; then
    cat "${BR_MOCK_DIR}/crontab"
    exit 0
fi
echo "no crontab for oracle" >&2
exit 1
EOF
    chmod +x "${TMP}/bin/crontab"
    cp "${FIX}/crontab.txt" "${MOCK}/crontab"
    cp "${FIX}/FREE.jobs" "${MOCK}/FREE.jobs"
    printf 'FREE:%s:N\n' "${OH}" > "${TMP}/oratab"
    PATH="${TMP}/bin:${PATH}"
    EXTRA_ENV=(BR_MOCK_DIR="${MOCK}" ORADBA_ORATAB="${TMP}/oratab" ORACLE_BASE="${OBASE}"
        ORADBA_BR_SERVICE_PREFIX=abc_bck_)
}

# The one fragment of a SID in OUT, path in FRAG
fragment_of() {
    local -a files=("${OUT}"/backup_report_*_"$1"_*.json)
    [ "${#files[@]}" -eq 1 ] || return 1
    [ -f "${files[0]}" ] || return 1
    FRAG="${files[0]}"
}

# Parse crontab text with the script functions: records to output, log to LOGF
parse_cron() {
    LOGF="${TMP}/parse.log"
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" ORADBA_NO_COLOR=1 ORADBA_BR_SERVICE_PREFIX="${2:-}" \
        bash -c 'source "$1"; br_parse_crontab "$2" 2> "$3"; for r in "${BR_SCHED[@]}"; do
            IFS=$'"'"'\t'"'"' read -r -a f <<< "$r"; printf "%s %s %s %s %s %s %s %s\n" "${f[@]:0:8}"; done' \
        _ "${SCRIPT}" "$1" "${LOGF}"
}

# --- collect: crontab parser (unit) -------------------------------------------

@test "cron: fields are expanded, dow 0/7 and names are Sunday" {
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" bash -c 'source "$1"
        for f in "1-5" "0,7" "5-7" "sun,sat" "mon-fri" "*/2"; do br_cron_expand "$f" 0 6 dow; printf "%s\n" "$BR_RET"; done
        br_cron_expand "*/15" 0 59 minute; printf "%s\n" "$BR_RET"
        br_cron_expand "5/20" 0 59 minute; printf "%s\n" "$BR_RET"
        br_cron_expand "jan,dec" 1 12 month; printf "%s\n" "$BR_RET"
        for bad in "61" "1-" "*/0" "x" "5-1" "1,,2"; do
            if br_cron_expand "$bad" 0 59 minute; then printf "accepted %s\n" "$bad"; fi
        done
        if br_cron_expand 8 0 6 dow; then printf "accepted dow 8\n"; fi' _ "${SCRIPT}"
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "1,2,3,4,5" ]
    [ "${lines[1]}" = "0" ]
    [ "${lines[2]}" = "0,5,6" ]
    [ "${lines[3]}" = "0,6" ]
    [ "${lines[4]}" = "1,2,3,4,5" ]
    [ "${lines[5]}" = "0,2,4,6" ]
    [ "${lines[6]}" = "0,15,30,45" ]
    [ "${lines[7]}" = "5,25,45" ]
    [ "${lines[8]}" = "1,12" ]
    [ "${#lines[@]}" -eq 9 ]
}

@test "cron: backup lines become schedule records, one per minute/hour" {
    parse_cron "$(cat "${PROJECT_ROOT}/tests/fixtures/backup_report/crontab.txt")" abc_bck_
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "FREE inc0 abc_bck_inc0 30 21 * * 5" ]
    [ "${lines[1]}" = "FREE inc1 abc_bck_inc1c 30 22 * * 1,2,3,4,6" ]
    [ "${lines[2]}" = "FREE arc abc_bck_arc 0 0 * * *" ]
    [ "${lines[5]}" = "FREE arc abc_bck_arc 0 18 * * *" ]
    [ "${lines[6]}" = "CDB19 inc0 abc_bck_inc0 15 1 * * 0" ]
    [ "${lines[7]}" = "CDB21 inc0 abc_bck_inc0 15 1 * * 0" ]
    [ "${#lines[@]}" -eq 8 ]
}

@test "cron: foreign and unusable lines never reach the schedule and are named" {
    parse_cron "$(cat "${PROJECT_ROOT}/tests/fixtures/backup_report/crontab.txt")" abc_bck_
    [[ "${output}" != *"backup_home"* ]]
    run cat "${LOGF}"
    [[ "$output" == *"skipped (no rman_exec.ksh, oradba_backup.sh or oradba_rman.sh): 45 3 * * 2 /bin/echo"* ]]
    [[ "$output" == *"skipped (no -t SID or --sid SID): 0 4 * * 3"* ]]
    [[ "$output" == *"1 backup line(s) of another service prefix ignored"* ]]
    [[ "$output" != *"backup_home"* ]]
}

@test "cron: empty prefix takes any <name>_bck_ service" {
    parse_cron "$(cat "${PROJECT_ROOT}/tests/fixtures/backup_report/crontab.txt")" ""
    [ "${#lines[@]}" -eq 9 ]
    [ "${lines[8]}" = "FREE inc0 xyz_bck_inc0 0 5 * * 3" ]
}

@test "cron: macros, invalid fields and options with =" {
    local text
    text=$'@weekly /x/rman_exec.ksh -t=FREE -s abc_bck_inc0\n'
    text+=$'@reboot /x/rman_exec.ksh -t FREE -s abc_bck_arc\n'
    text+=$'61 1 * * * /x/rman_exec.ksh -t FREE -s abc_bck_arc\n'
    text+=$'0 1 * * 9 /x/rman_exec.ksh -t FREE -s abc_bck_arc\n'
    text+=$'0 1 * * * /x/oradba_backup.sh --sid=1BAD abc_bck_arc\n'
    text+=$'  0 3 1 jan * "/x/oradba_backup.sh" --sid "FREE" "abc_bck_inc1"'
    parse_cron "${text}" abc_bck_
    [ "${lines[0]}" = "FREE inc0 abc_bck_inc0 0 0 * * 0" ]
    [ "${lines[1]}" = "FREE inc1 abc_bck_inc1 0 3 1 1 *" ]
    [ "${#lines[@]}" -eq 2 ]
    run cat "${LOGF}"
    [[ "$output" == *"@reboot has no schedule time"* ]]
    [[ "$output" == *"minute field '61'"* ]]
    [[ "$output" == *"dow field '9'"* ]]
    [[ "$output" == *"invalid SID '1BAD'"* ]]
}

# --- collect: end to end with mock sqlplus ------------------------------------

@test "collect: controlfile fragment with schedule and jobs" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"collect: 1 fragment(s) written, 0 SID(s) without datapoint"* ]]
    fragment_of FREE
    run jq -r '.meta | [.schema_version, .sid, .db_name, .source, .source_degraded, .degraded_reason,
        .basenv_mode, .collect_days] | map(tostring) | join(" ")' "${FRAG}"
    [ "$output" = "1.0 FREE FREE controlfile false null standalone 28" ]
    run jq -r '.meta.generated_at' "${FRAG}"
    [[ "$output" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$ ]]
    run jq -r '[.schedule[] | .type] | join(",")' "${FRAG}"
    [ "$output" = "inc0,inc1,arc,arc,arc,arc" ]
    run jq -r '.schedule[0] | [.minute, .hour, .dow, .raw] | map(tostring) | join("|")' "${FRAG}"
    [[ "$output" == "30|21|5|30 21 * * 5 /u00/app/oracle/local/dba/bin/rman_exec.ksh -t FREE"* ]]
    run jq -r '[.jobs[] | .class] | join(",")' "${FRAG}"
    # DB INCR on Mon/Tue 22:30 = the inc1c slot "30 22 * * 1-4,6" (phase 4)
    [ "$output" = "inc0,inc1,arc,inc1" ]
    run jq -r '.jobs[0] | [.elapsed_s, .input_bytes, .output_bytes, .compression_ratio, .output_device_type]
        | map(tostring) | join(" ")' "${FRAG}"
    [ "$output" = "5874 123456789 23456789 5.26 DISK" ]
    run jq -r '.jobs[3] | [.end, .status, .compression_ratio] | map(tostring) | join(" ")' "${FRAG}"
    [ "$output" = "null RUNNING null" ]
    run grep -c 'v\$rman_backup_job_details' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
    run grep -c 'start_time > SYSDATE - 28$' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
}

@test "collect: --days goes into the query and the fragment" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    br collect --out "${OUT}" --days 7
    [ "$status" -eq 0 ]
    fragment_of FREE
    run jq -r '.meta.collect_days' "${FRAG}"
    [ "$output" = "7" ]
    run grep -c 'start_time > SYSDATE - 7$' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
    run grep -c 'next_time > SYSDATE - 7$' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
}

@test "collect: catalog from rman.conf, connect only on stdin, never logged" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    mkdir -p "${OBASE}/admin/FREE/etc"
    printf 'RMAN_CATALOG="rman19/S3cretPw@catdb"\n' > "${OBASE}/admin/FREE/etc/rman.conf"
    cp "${MOCK}/FREE.jobs" "${MOCK}/FREE.catalog_jobs"
    br collect --out "${OUT}" --debug
    [ "$status" -eq 0 ]
    [[ "$output" != *"S3cretPw"* ]]
    fragment_of FREE
    run jq -r '.meta | [.source, .source_degraded] | map(tostring) | join(" ")' "${FRAG}"
    [ "$output" = "catalog false" ]
    run grep -c '^CONNECT rman19/S3cretPw@catdb$' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
    run grep '^ARGV:.*S3cretPw' "${MOCK}/calls.log"
    [ "$status" -eq 1 ]
    # jobs and archivelog from the catalog, by DBID; current sequence local
    run grep -c 'WHERE dbid = 1234567890' "${MOCK}/calls.log"
    [ "$output" -eq 2 ]
    run grep -c 'FROM   rc_backup_archivelog_details' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
    run grep -c 'FROM   v\$archived_log' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
    run grep -c 'S3cretPw' "${FRAG}"
    [ "$output" -eq 0 ]
    # the controlfile was not queried for the jobs
    run grep -c 'v\$rman_backup_job_details' "${MOCK}/calls.log"
    [ "$output" -eq 0 ]
}

@test "collect: unreachable catalog falls back to the controlfile, flagged degraded" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    mkdir -p "${OBASE}/admin/FREE/etc"
    printf 'export RMAN_CATALOG=rman19/pw@catdb\n' > "${OBASE}/admin/FREE/etc/oradba_rman.conf"
    touch "${MOCK}/catalog_fail"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FREE: catalog unreachable"*"ORA-12154"*"falling back to the controlfile"* ]]
    fragment_of FREE
    run jq -r '.meta | [.source, .source_degraded, .degraded_reason] | map(tostring) | join(" | ")' "${FRAG}"
    [[ "$output" == "controlfile | true | catalog unreachable: catalog query failed (sqlplus rc 1, ORA-12154"* ]]
    run jq -r '.jobs | length' "${FRAG}"
    [ "$output" = "4" ]
}

@test "collect: nocatalog and shell expansion in rman.conf" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    mkdir -p "${OBASE}/admin/FREE/etc"
    printf 'RMAN_CATALOG=nocatalog\n' > "${OBASE}/admin/FREE/etc/rman.conf"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    fragment_of FREE
    run jq -r '.meta | [.source, .source_degraded] | map(tostring) | join(" ")' "${FRAG}"
    [ "$output" = "controlfile false" ]
    rm -f "${OUT:?}"/*.json
    # shellcheck disable=SC2016 # literal ${CAT_PW} in the file
    printf 'CATALOG_CONNECT="rman/${CAT_PW}@catdb"\n' > "${OBASE}/admin/FREE/etc/rman.conf"
    EXTRA_ENV+=(ORADBA_BR_CATALOG_KEYS="RMAN_CATALOG CATALOG_CONNECT")
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"uses shell expansion"* ]]
    fragment_of FREE
    run jq -r '.meta | [.source, .source_degraded] | map(tostring) | join(" ")' "${FRAG}"
    [ "$output" = "controlfile true" ]
}

@test "collect: SID not mounted or unknown gets no fragment, exit 3 partial, 2 none" {
    mock_world
    printf 'FREE:%s:N\nDOWN1:%s:N\nNOMNT:%s:Y\n+ASM:%s:N\nTMPL:%s:D\n# comment\n' \
        "${OH}" "${OH}" "${OH}" "${OH}" "${OH}" > "${TMP}/oratab"
    echo down > "${MOCK}/DOWN1.status"
    echo STARTED > "${MOCK}/NOMNT.status"
    br collect --out "${OUT}"
    [ "$status" -eq 3 ]
    [[ "$output" == *"DOWN1: instance not available"*"ORA-01034"*"no datapoint"* ]]
    [[ "$output" == *"NOMNT: instance STARTED, needs at least MOUNTED - no datapoint"* ]]
    [[ "$output" == *"collect: 1 fragment(s) written, 2 SID(s) without datapoint"* ]]
    [[ "$output" != *"+ASM"* && "$output" != *"TMPL"* ]]
    rm -f "${OUT:?}"/*.json
    br collect --out "${OUT}" --sid DOWN1,NOPE
    [ "$status" -eq 2 ]
    [[ "$output" == *"NOPE: not in oratab and not the current ORACLE_SID - no datapoint"* ]]
    run ls -A "${OUT}"
    [ -z "$output" ]
}

@test "collect: a failing controlfile query is no datapoint" {
    mock_world
    touch "${MOCK}/local_fail"
    br collect --out "${OUT}"
    [ "$status" -eq 2 ]
    [[ "$output" == *"controlfile query failed (sqlplus rc 1, ORA-01219"* ]]
}

@test "collect: no crontab means an empty schedule, not a failure" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    rm "${MOCK}/crontab"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"No crontab for this user"* ]]
    fragment_of FREE
    run jq -r '.schedule | length' "${FRAG}"
    [ "$output" = "0" ]
}

@test "collect: quotes and backslashes in a crontab line stay valid JSON" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    printf '%s\n' '0 1 * * 1 /x/rman_exec.ksh -t FREE -s abc_bck_arc --note "a \ b"' > "${MOCK}/crontab"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    fragment_of FREE
    run jq -r '.schedule[0].raw' "${FRAG}"
    [ "$output" = '0 1 * * 1 /x/rman_exec.ksh -t FREE -s abc_bck_arc --note "a \ b"' ]
}

@test "collect: sqlplus runs with the SID of the fragment, the caller environment stays" {
    mock_world
    EXTRA_ENV+=(ORACLE_SID=OTHER ORACLE_HOME=/nowhere)
    br collect --out "${OUT}" --sid FREE
    [ "$status" -eq 0 ]
    run grep -c "^SID: FREE HOME: ${OH}\$" "${MOCK}/calls.log"
    [ "$output" -ge 2 ]
}

# --- collect: archivelog condensation (phase 3) -------------------------------

# Condense rows with the script function, print {"archivelog": ...}
condense() {
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" ORADBA_NO_COLOR=1 bash -c 'source "$1"
        br_archivelog_json "$2"; printf "{ \"archivelog\": %s }\n" "${BR_JSON_ARC}"
        printf "%s\n" "${BR_ARC_SUMMARY}" > "$3"' _ "${SCRIPT}" "$1" "${TMP}/summary"
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" > "${TMP}/arc.json"
    jq -e . "${TMP}/arc.json" > /dev/null
}

@test "archivelog: gaps per thread, duplicates once, lag from the current sequence" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    local rows
    rows=$'BR_ARC|1|13|2026-12-01T03:00:00|2026-12-01T04:00:00\n'
    rows+=$'BR_ARC|1|10|2026-12-01T00:00:00|2026-12-01T01:00:00\n'
    rows+=$'BR_ARC|1|11|2026-12-01T01:00:00|2026-12-01T02:00:00\n'
    rows+=$'BR_ARC|1|11|2026-12-01T01:00:00|2026-12-01T02:00:00\n'
    rows+=$'BR_ARC|1|14|2026-12-01T04:00:00|2026-12-01T05:00:00\n'
    rows+=$'BR_ARC|1|17|2026-12-01T07:00:00|2026-12-01T08:00:00\n'
    rows+=$'BR_ARC|2|5|2026-11-30T23:00:00|2026-12-01T09:00:00\n'
    rows+=$'BR_ARC|2|6|2026-12-01T09:00:00|2026-12-01T10:00:00\n'
    rows+=$'BR_CUR|1|20\nBR_CUR|2|6\nBR_CUR|3|9\nnoise line\nORA-00942: x'
    condense "${rows}"
    run jq -r '.archivelog | [.window_first_time, .window_next_time, .seq_count, .thread_count]
        | map(tostring) | join(" ")' "${TMP}/arc.json"
    [ "$output" = "2026-11-30T23:00:00 2026-12-01T10:00:00 7 3" ]
    run jq -r '.archivelog.gaps[] | [.thread, .gap_start_seq, .gap_end_seq, .gap_after_time]
        | map(tostring) | join(" ")' "${TMP}/arc.json"
    [ "${lines[0]}" = "1 12 12 2026-12-01T02:00:00" ]
    [ "${lines[1]}" = "1 15 16 2026-12-01T05:00:00" ]
    [ "${#lines[@]}" -eq 2 ]
    run jq -r '.archivelog.backup_lag[] | [.thread, .last_backed_up_seq, .current_seq, .lag]
        | map(tostring) | join(" ")' "${TMP}/arc.json"
    [ "${lines[0]}" = "1 17 20 3" ]
    [ "${lines[1]}" = "2 6 6 0" ]
    [ "${lines[2]}" = "3 null 9 null" ]
    run cat "${TMP}/summary"
    [ "${lines[0]}" = "1 17 20 3 2" ]
    [ "${lines[2]}" = "3 null 9 null 0" ]
}

@test "archivelog: no rows is an empty window, not an error" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    condense ""
    run jq -c '.archivelog' "${TMP}/arc.json"
    [ "$output" = '{"window_first_time":null,"window_next_time":null,"seq_count":0,"thread_count":0,"gaps":[],"backup_lag":[]}' ]
}

@test "archivelog: sequences sort numerically, not as text" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    condense $'BR_ARC|1|1000|a|b\nBR_ARC|1|999|a|b\nBR_ARC|1|998|a|b\nBR_CUR|1|1000'
    run jq -c '[.archivelog.gaps, .archivelog.backup_lag[0].lag]' "${TMP}/arc.json"
    [ "$output" = '[[],0]' ]
}

@test "collect: fragment carries the archivelog object, lag and gaps are logged" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    cp "${FIX}/FREE.arc" "${FIX}/FREE.cur" "${MOCK}/"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FREE: thread 1 has 1 gap(s) in the backed-up sequences (last 105, current 109, lag 4)"* ]]
    fragment_of FREE
    run jq -c '.archivelog | [.seq_count, .thread_count, .gaps, .backup_lag]' "${FRAG}"
    [ "$output" = '[4,1,[{"thread":1,"gap_start_seq":102,"gap_end_seq":103,"gap_after_time":"2026-12-01T12:00:00"}],[{"thread":1,"last_backed_up_seq":105,"current_seq":109,"lag":4}]]' ]
    # the archivelog query is scoped to the current incarnation
    run grep -c 'resetlogs_change# = 1$' "${MOCK}/calls.log"
    [ "$output" -eq 1 ]
}

@test "collect: a thread without archivelog backup is a WARN" {
    mock_world
    printf 'BR_CUR|1|50\n' > "${MOCK}/FREE.cur"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FREE: thread 1 has no archivelog backup in the last 28 days (current sequence 50)"* ]]
}

# --- collect: class disambiguation (phase 4) ----------------------------------

# Classify job starts against schedule records; one class (or class/why) per line
classify() {
    local sched="$1"
    shift
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" ORADBA_NO_COLOR=1 ORADBA_BR_SLOT_TOLERANCE_MIN="${TOL:-90}" \
        bash -c 'source "$1"; ORADBA_BR_SLOT_TOLERANCE_MIN="${ORADBA_BR_SLOT_TOLERANCE_MIN}"
            IFS=";" read -ra recs <<< "$2"; BR_SCHED=()
            for r in "${recs[@]}"; do BR_SCHED+=("${r// /$'"'"'\t'"'"'}"); done
            shift 2
            for s in "$@"; do br_classify_incr FREE "$s"; printf "%s%s\n" "$BR_RET" "${BR_WHY:+/$BR_WHY}"; done' \
        _ "${SCRIPT}" "${sched}" "$@"
}

@test "class: date arithmetic matches the calendar (leap day, before 1970, weekday)" {
    run env -i PATH="${PATH}" HOME="${HOME_DIR}" bash -c 'source "$1"
        for d in 1970-01-01 2000-02-29 1969-12-31 2026-12-14 2100-03-01; do
            IFS=- read -r y m dd <<< "$d"; br_days_from_civil "$y" "$m" "$dd"; n=$BR_VAL
            br_civil_from_days "$n"; printf "%s %s %04d-%02d-%02d %s\n" "$d" "$n" "$BR_Y" "$BR_M" "$BR_D" "$BR_WD"
        done' _ "${SCRIPT}"
    [ "${lines[0]}" = "1970-01-01 0 1970-01-01 4" ]
    [ "${lines[1]}" = "2000-02-29 11016 2000-02-29 2" ]
    [ "${lines[2]}" = "1969-12-31 -1 1969-12-31 3" ]
    [ "${lines[3]}" = "2026-12-14 20801 2026-12-14 1" ]
    [ "${lines[4]}" = "2100-03-01 47541 2100-03-01 1" ]
}

@test "class: nearest slot within the tolerance, edges included" {
    # inc0 Fri 21:30, inc1 Mon-Thu 22:30 (2026-12-04 is a Friday)
    local sched="FREE inc0 s 30 21 * * 5;FREE inc1 s 30 22 * * 1,2,3,4"
    classify "${sched}" 2026-12-04T21:30:02 2026-12-04T23:00:00 2026-12-04T23:00:59 \
        2026-12-04T23:01:00 2026-12-07T22:31:00 2026-12-05T21:30:00 garbage
    [ "${lines[0]}" = "inc0" ]
    [ "${lines[1]}" = "inc0" ]
    [ "${lines[2]}" = "inc0" ]
    [ "${lines[3]}" = "incr_unknown/no slot" ]
    [ "${lines[4]}" = "inc1" ]
    [ "${lines[5]}" = "incr_unknown/no slot" ]
    [ "${lines[6]}" = "incr_unknown/bad start" ]
}

@test "class: a slot before midnight matches a job after midnight" {
    # Fri 23:30, job Sat 00:40 (70 min later)
    classify "FREE inc0 s 30 23 * * 5" 2026-12-05T00:40:00
    [ "${lines[0]}" = "inc0" ]
}

@test "class: equally near inc0 and inc1 slots is a tie, never a guess" {
    classify "FREE inc0 s 0 21 * * *;FREE inc1 s 0 23 * * *" 2026-12-04T22:00:00 2026-12-04T21:59:00
    [ "${lines[0]}" = "incr_unknown/tie" ]
    [ "${lines[1]}" = "inc0" ]
}

@test "class: cron day rules - dom OR dow when both are set, month always" {
    # dom 1 or Sunday; 2026-12-01 is a Tuesday, 2026-12-06 a Sunday, 2026-12-02 neither
    classify "FREE inc0 s 0 2 1 * 0" 2026-12-01T02:00:00 2026-12-06T02:00:00 2026-12-02T02:00:00
    [ "${lines[0]}" = "inc0" ]
    [ "${lines[1]}" = "inc0" ]
    [ "${lines[2]}" = "incr_unknown/no slot" ]
    classify "FREE inc0 s 0 2 * 1 *" 2026-12-01T02:00:00 2026-01-15T02:00:00
    [ "${lines[0]}" = "incr_unknown/no slot" ]
    [ "${lines[1]}" = "inc0" ]
}

@test "class: arc slots and other SIDs are not candidates; tolerance from the config" {
    classify "FREE arc s 0 22 * * *;CDB19 inc0 s 0 22 * * *" 2026-12-04T22:00:00
    [ "${lines[0]}" = "incr_unknown/no slot" ]
    TOL=10 classify "FREE inc1 s 0 22 * * *" 2026-12-04T22:11:00 2026-12-04T22:10:00
    [ "${lines[0]}" = "incr_unknown/no slot" ]
    [ "${lines[1]}" = "inc1" ]
}

@test "collect: DB INCR outside every slot stays incr_unknown with a WARN" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    mock_world
    printf 'BR_JOB|DB INCR|2026-12-09T03:00:00|2026-12-09T03:10:00|600|COMPLETED|1|1|1.00|DISK\n' > "${MOCK}/FREE.jobs"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FREE: 1 DB INCR job(s) without an inc0/inc1 crontab slot within 90 min - class incr_unknown"* ]]
    fragment_of FREE
    run jq -r '.jobs[0].class' "${FRAG}"
    [ "$output" = "incr_unknown" ]
}

# --- merge and show (phase 5) -------------------------------------------------

# Two collects of FREE (newest wins) plus a fragment of another host
merge_world() {
    mock_world
    cp "${FIX}/FREE.arc" "${FIX}/FREE.cur" "${MOCK}/"
    br collect --out "${OUT}"
    [ "$status" -eq 0 ]
    fragment_of FREE
    # an older FREE fragment and one of another host, made from the real one
    sed -e 's/"generated_at": "[^"]*"/"generated_at": "2020-01-01T00:00:00+00:00"/' \
        -e 's/"db_name": "FREE"/"db_name": "OLD"/' "${FRAG}" > "${OUT}/backup_report_old_FREE_20200101_000000.json"
    sed -e 's/"host": "[^"]*"/"host": "peer02"/' -e 's/"sid": "FREE"/"sid": "CDB19"/' \
        "${FRAG}" > "${OUT}/backup_report_peer02_CDB19_20261201_000000.json"
}

@test "merge: newest fragment per host and sid, hosts listed, valid JSON" {
    command -v jq > /dev/null || skip "jq not installed (fragment checks need it)"
    merge_world
    br merge --in "${OUT}" --out "${TMP}/merged.json"
    [ "$status" -eq 0 ]
    run jq -r '[.meta.type, .meta.fragments, (.hosts | length), (.databases | length)] | map(tostring) | join(" ")' \
        "${TMP}/merged.json"
    [ "$output" = "merged 2 2 2" ]
    run jq -r '[.databases[].meta | .sid + "/" + .db_name] | join(",")' "${TMP}/merged.json"
    [[ "$output" == *"FREE/FREE"* && "$output" == *"CDB19/FREE"* && "$output" != *"OLD"* ]]
    run jq -r '.databases[] | select(.meta.sid == "FREE") | .archivelog.backup_lag[0].lag' "${TMP}/merged.json"
    [ "$output" = "4" ]
}

@test "merge: a foreign file is skipped by name (exit 3), none at all is exit 2" {
    merge_world
    echo '{"not": "a fragment"}' > "${OUT}/foreign.json"
    br merge --in "${OUT}" --out "${TMP}/merged.json"
    [ "$status" -eq 3 ]
    [[ "$output" == *"foreign.json skipped: schema_version ''"* ]]
    # a merged file is no fragment either
    mkdir -p "${TMP}/only"
    cp "${TMP}/merged.json" "${TMP}/only/"
    br merge --in "${TMP}/only"
    [ "$status" -eq 2 ]
    [[ "$output" == *"merged.json skipped: a merged file, not a fragment"* ]]
    [[ "$output" == *"No backup report fragment in ${TMP}/only - nothing merged"* ]]
}

@test "merge: stdout by default, an existing --out needs --yes" {
    merge_world
    br merge --in "${OUT}"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"type": "merged"'* ]]
    touch "${TMP}/exists.json"
    br merge --in "${OUT}" --out "${TMP}/exists.json"
    [ "$status" -eq 2 ]
    [[ "$output" == *"exists - use --yes to replace it"* ]]
    br merge --in "${OUT}" --out "${TMP}/exists.json" --yes
    [ "$status" -eq 0 ]
    [ -s "${TMP}/exists.json" ]
}

@test "show: schedule, runtime per class and lag from a merged file" {
    merge_world
    br merge --in "${OUT}" --out "${TMP}/merged.json"
    br show --in "${TMP}/merged.json" --sid FREE
    [ "$status" -eq 0 ]
    [[ "$output" == *"FREE on "*"(database FREE, source controlfile, collected "*", 28 days)"* ]]
    [[ "$output" == *"inc0 abc_bck_inc0 Fri 21:30"* ]]
    [[ "$output" == *"inc1 abc_bck_inc1c Mon,Tue,Wed,Thu,Sat 22:30"* ]]
    [[ "$output" == *"arc abc_bck_arc daily 00:00,06:00,12:00,18:00"* ]]
    [[ "$output" == *"inc0: 1 job(s), median 1:37:54, min 1:37:54, max 1:37:54"* ]]
    [[ "$output" == *"inc1: 1 job(s), median 0:11:09, min 0:11:09, max 0:11:09 (1 not COMPLETED)"* ]]
    [[ "$output" == *"thread 1: last backed up 105, current 109, lag 4"* ]]
    [[ "$output" == *"1 gap(s) in the backed-up sequences"* ]]
    [[ "$output" != *"CDB19 on"* ]]
}

@test "show: median of an even count, default input is the newest fragments" {
    mock_world
    printf '%s\n' 'BR_JOB|ARCHIVELOG|2026-12-08T06:00:00|2026-12-08T06:01:00|60|COMPLETED|1|1|1.00|DISK' \
        'BR_JOB|ARCHIVELOG|2026-12-08T12:00:00|2026-12-08T12:02:00|120|COMPLETED|1|1|1.00|DISK' \
        'BR_JOB|ARCHIVELOG|2026-12-08T18:00:00|2026-12-08T18:10:00|600|COMPLETED|1|1|1.00|DISK' \
        'BR_JOB|ARCHIVELOG|2026-12-09T00:00:00|2026-12-09T00:03:00|180|COMPLETED|1|1|1.00|DISK' > "${MOCK}/FREE.jobs"
    EXTRA_ENV+=(ORADBA_BR_REPORT_DIR="${OUT}")
    br collect
    [ "$status" -eq 0 ]
    br show
    [ "$status" -eq 0 ]
    [[ "$output" == *"arc: 4 job(s), median 0:02:30, min 0:01:00, max 0:10:00"* ]]
}

@test "show: unknown SID or no fragments is exit 2 with the reason" {
    merge_world
    br show --in "${OUT}/backup_report_peer02_CDB19_20261201_000000.json" --sid FREE
    [ "$status" -eq 2 ]
    [[ "$output" == *"show: SID FREE not found in"* ]]
    br show --in "${OUT}/backup_report_peer02_CDB19_20261201_000000.json"
    [ "$status" -eq 0 ]
    [[ "$output" == *"CDB19 on peer02"* ]]
    EXTRA_ENV+=(ORADBA_BR_REPORT_DIR="${TMP}/empty")
    br show
    [ "$status" -eq 2 ]
    [[ "$output" == *"No fragment in ${TMP}/empty - run collect first or pass --in FILE"* ]]
}


# --- render (phase 6) ---------------------------------------------------------

# Hand-made merged file: two hosts, a dom rule (not placeable), an incr_unknown
# job and a SID with characters that need XML escaping
render_in() { echo "${PROJECT_ROOT}/tests/fixtures/backup_report/merged.json"; }

@test "render svg: rows, bars, markers and the week axis" {
    br render --in "$(render_in)" --format svg
    [ "$status" -eq 3 ]
    [[ "$output" == *"<svg xmlns="*'data-window="week"'* ]]
    # one inc0 bar per scheduled weekday of DB01 (Fri) and DB<2> (Sat); inc1 on five days
    [ "$(grep -c 'class="bar inc0' <<< "$output")" -eq 2 ]
    [ "$(grep -c 'class="bar inc1' <<< "$output")" -eq 5 ]
    [ "$(grep -c 'class="marker arc"' <<< "$output")" -eq 7 ]
    [[ "$output" == *"inc0 abc_bck_inc0 Fri 21:30, median 2:00:00"* ]]
    [[ "$output" == *"inc1 abc_bck_inc1c Thu 22:30, median 1:00:00"* ]]
    # Fri 21:30 = 117.5 h from Monday, 7 px per hour, 270 px labels
    [[ "$output" == *'class="bar inc0" data-class="inc0" x="1092.5" y="47.0" width="14.0"'* ]]
    # no COMPLETED inc0 job for DB<2>: thin bar, marked
    [[ "$output" == *'class="bar inc0 nodata"'* ]]
    # every weekday name once in the axis
    for d in Mon Tue Wed Thu Fri Sat Sun; do
        [[ "$output" == *">${d}</text>"* ]]
    done
    # labels: server, database (escaped), job row incl. the incr_unknown extra row
    [[ "$output" == *'class="lbl-server"'*">host02</text>"* ]]
    [[ "$output" == *">DB&lt;2&gt;&amp;Co</text>"* ]]
    [[ "$output" == *'class="lbl-job"'*">incr_unknown</text>"* ]]
}

@test "render svg: incr_unknown job is drawn grey at its real start" {
    br render --in "$(render_in)" --format svg
    # Wed 2026-12-09 03:00 = 2*24+3 h = 51 h -> x = 270 + 51*7 = 627, 30 min = 3.5 px
    [[ "$output" == *'class="bar incr_unknown" data-class="incr_unknown" x="627.0"'*'width="3.5"'* ]]
    [[ "$output" == *"incr_unknown 2026-12-09T03:00:00, 0:30:00"* ]]
}

@test "render svg: window selection changes the axis and the drawn bars" {
    br render --in "$(render_in)" --format svg --window weekend
    [[ "$output" == *'data-window="weekend"'* ]]
    # weekend: Fri 18:00 - Mon 00:00 -> Fri, Sat, Sun; no Monday label
    [[ "$output" == *">Fri</text>"* && "$output" == *">Sun</text>"* && "$output" != *">Mon</text>"* ]]
    # inc1 only on Sat; 54 h * 20 px + 270 + 10 = 1360 wide
    [ "$(grep -c 'class="bar inc1' <<< "$output")" -eq 1 ]
    [[ "$output" == *'width="1360"'* ]]
    br render --in "$(render_in)" --format svg --window day
    [[ "$output" == *'data-window="day"'* ]]
    # day: schedules of all weekdays on one axis, same time drawn once
    [ "$(grep -c 'class="bar inc1' <<< "$output")" -eq 1 ]
    [ "$(grep -c 'class="marker arc"' <<< "$output")" -eq 1 ]
    [[ "$output" == *'width="1432"'* ]]
}

@test "render: the window comes from the config cascade when --window is absent" {
    EXTRA_ENV=(ORADBA_BR_RENDER_WINDOW=day)
    br render --in "$(render_in)" --format svg
    [[ "$output" == *'data-window="day"'* ]]
    br render --in "$(render_in)" --format svg --window week
    [[ "$output" == *'data-window="week"'* ]]
}

@test "render: a record a weekly grid cannot place is named, exit 3, never drawn" {
    br render --in "$(render_in)" --format svg
    [ "$status" -eq 3 ]
    [[ "$output" == *"render: 1 schedule record(s) with a day-of-month or month rule"*"not drawn"* ]]
    # the dom 1 inc0 record would be a third inc0 bar if it were drawn
    [ "$(grep -c 'class="bar inc0' <<< "$output")" -eq 2 ]
}

@test "render html: self-contained page around the same SVG" {
    br render --in "$(render_in)" --format html --window weekend
    [[ "$output" == *"<!DOCTYPE html>"* ]]
    [[ "$output" == *"<title>OraDBA backup report - weekend</title>"* ]]
    [[ "$output" == *'<div class="scroll">'*"<svg xmlns="*"</svg>"*"</html>"* ]]
    # no external asset, no script, no storage
    [[ "$output" != *"<script"* && "$output" != *"http://www.w3.org/1999/xlink"* ]]
    [[ "$output" != *'src="'* && "$output" != *"localStorage"* && "$output" != *"<link"* ]]
}

@test "render: --out writes a file, an existing one needs --yes, stdout stays clean" {
    br render --in "$(render_in)" --format svg --out "${TMP}/g.svg"
    [ "$status" -eq 3 ]
    [ -s "${TMP}/g.svg" ]
    [[ "$(head -c 4 "${TMP}/g.svg")" == "<svg" ]]
    br render --in "$(render_in)" --format svg --out "${TMP}/g.svg"
    [ "$status" -eq 2 ]
    [[ "$output" == *"exists - use --yes to replace it"* ]]
    br render --in "$(render_in)" --format svg --out "${TMP}/g.svg" --yes
    [ "$status" -eq 3 ]
}

@test "render svg: well-formed XML" {
    command -v xmllint > /dev/null || skip "xmllint not installed"
    br render --in "$(render_in)" --format svg --out "${TMP}/g.svg"
    run xmllint --noout "${TMP}/g.svg"
    [ "$status" -eq 0 ]
}

@test "render: input without a database is exit 2 with the reason" {
    echo '{"not": "a report"}' > "${TMP}/x.json"
    br render --in "${TMP}/x.json" --format svg
    [ "$status" -eq 2 ]
    [[ "$output" == *"render: no database in ${TMP}/x.json"* ]]
}

@test "render: collect, merge and render chain on real fragments" {
    merge_world
    br merge --in "${OUT}" --out "${TMP}/merged.json"
    br render --in "${TMP}/merged.json" --format svg
    [ "$status" -eq 0 ]
    [[ "$output" == *'class="lbl-database"'*">FREE</text>"* ]]
    [[ "$output" == *">CDB19</text>"* ]]
    [[ "$output" == *"inc0 abc_bck_inc0 Fri 21:30, median 1:37:54"* ]]
}
