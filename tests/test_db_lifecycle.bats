#!/usr/bin/env bats
# shellcheck disable=SC1090,SC1091,SC2030,SC2031,SC2076,SC2314,SC2315
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: test_db_lifecycle.bats
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.14
# Revision...: 1.2.0
# Purpose....: BATS tests for the DB lifecycle building blocks
# Notes......: oradba_dbca.sh --template-type dbt|clone, oradba_datapatch.sh,
#              oradba_dbctl.sh status --check and start from MOUNTED,
#              oradba_dbclone.sh. Runs without Oracle: a fake ORACLE_HOME
#              provides sqlplus, datapatch, opatch, oraversion, rman, orapwd
#              and perl stubs driven by FAKE_* variables.
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

setup() {
    TEST_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
    PROJECT_ROOT="$(dirname "$TEST_DIR")"
    BIN="${PROJECT_ROOT}/src/bin"
    FIXTURES="${TEST_DIR}/fixtures/datapatch"

    TMP="$(mktemp -d)"
    export ORACLE_HOME="${TMP}/oh"
    export ORACLE_BASE="${TMP}/ob"
    export ORADBA_LOG_DIR="${TMP}/log"
    export ORADBA_LOG="${TMP}/log"
    export ORATAB="${TMP}/oratab"
    export ORATAB_FILE="${TMP}/oratab"
    export TMPDIR="${TMP}"
    # oradba_core.conf defaults to auto-creating sid.<SID>.conf in
    # ${ORADBA_BASE}/etc - that is src/etc of the checkout here (#245)
    export ORADBA_AUTO_CREATE_SID_CONFIG=false
    mkdir -p "${ORACLE_HOME}/bin" "${ORACLE_HOME}/OPatch" "${ORACLE_HOME}/perl/bin" \
        "${ORACLE_HOME}/dbs" "${ORACLE_BASE}" "${ORADBA_LOG_DIR}"
    printf 'TDB:%s:N\n' "${ORACLE_HOME}" > "${ORATAB}"
    unset ORACLE_SID ORACLE_PDB ORACLE_CHARACTERSET ENABLE_ARCHIVELOG ENABLE_FORCE_LOGGING \
        INIT_SGA_SIZE INIT_PGA_SIZE ORACLE_DATA ORACLE_ARCH

    # sqlplus: answers the tagged queries of the scripts from FAKE_* values
    cat > "${ORACLE_HOME}/bin/sqlplus" << 'STUB'
#!/usr/bin/env bash
input="$(cat)"
[[ -n "${FAKE_SLEEP:-}" ]] && sleep "${FAKE_SLEEP}" > /dev/null 2>&1
[[ -n "${FAKE_ECHO_INPUT:-}" ]] && printf '%s\n' "${input}"
if [[ "${FAKE_INSTANCE:-OPEN}" == "DOWN" ]]; then
    echo "ORA-01034: ORACLE not available"
    exit 3
fi
[[ "${input}" == *"'INSTANCE='"* ]] && echo "INSTANCE=${FAKE_INSTANCE:-OPEN}"
[[ "${input}" == *"'DB='"* ]] && echo "DB=${FAKE_OPEN_MODE:-READ WRITE}|${FAKE_ROLE:-PRIMARY}"
[[ "${input}" == *"'PDBS='"* ]] && echo "PDBS=${FAKE_PDBS_BAD:-0}"
[[ "${input}" == *"'PDBRO='"* ]] && echo "PDBRO=${FAKE_PDBS_NOT_RO:-1}"
[[ "${input}" == *"'PDBMOUNTED='"* ]] && echo "PDBMOUNTED=${FAKE_PDBS_MOUNTED:-0}"
if [[ "${input}" == *"'STUCK='"* ]]; then
    touch "${FAKE_STATE_DIR}/stuck_queried"
    [[ -z "${FAKE_STUCK_NOROW:-}" ]] && echo "STUCK=${FAKE_DB_STATUS:-ACTIVE}|${FAKE_ARCHIVER:-STARTED}|${FAKE_LOG_MODE:-ARCHIVELOG}|${FAKE_DEST_ERR:-0}|${FAKE_FRA_FULL:-0}"
fi
[[ "${input}" == *"'CDB='"* ]] && echo "CDB=${FAKE_CDB:-YES}"
[[ "${input}" == *"'CATPROC='"* ]] && echo "CATPROC=${FAKE_CATPROC:-19.0.0.0.0}"
[[ "${input}" == *"'CLOSED='"* ]] && echo "CLOSED=0"
if [[ "${input}" == *"CREATE OR REPLACE DIRECTORY OPATCH_"* ]]; then
    touch "${FAKE_STATE_DIR}/dirs_fixed"
fi
if [[ "${input}" == *"'DIR='"* && -n "${FAKE_STALE_DIRS:-}" && ! -f "${FAKE_STATE_DIR}/dirs_fixed" ]]; then
    printf '%s\n' "${FAKE_STALE_DIRS}" | sed 's/^/DIR=/'
fi
[[ "${input}" == *"FROM dba_registry WHERE status NOT IN"* ]] && echo "${FAKE_REGISTRY_BAD:-}"
[[ "${input}" == *"SELECT status FROM v\$instance;"* ]] && echo "${FAKE_INSTANCE:-OPEN}"
[[ "${input}" == *"'LOG_MODE='"* ]] && echo "LOG_MODE=${FAKE_LOG_MODE:-ARCHIVELOG}" && echo "DB_NAME=SRC"
exit 0
STUB
    # datapatch: prints FAKE_PREREQ, after -verbose FAKE_PREREQ_AFTER
    cat > "${ORACLE_HOME}/OPatch/datapatch" << 'STUB'
#!/usr/bin/env bash
if [[ "$1" == "-verbose" ]]; then
    touch "${FAKE_STATE_DIR}/applied"
    echo "datapatch -verbose ran"
    exit "${FAKE_APPLY_RC:-0}"
fi
if [[ -f "${FAKE_STATE_DIR}/applied" && -n "${FAKE_PREREQ_AFTER:-}" ]]; then
    cat "${FAKE_PREREQ_AFTER}"
else
    cat "${FAKE_PREREQ}"
fi
exit "${FAKE_PREREQ_RC:-0}"
STUB
    cat > "${ORACLE_HOME}/OPatch/opatch" << 'STUB'
#!/usr/bin/env bash
printf '37642901;Database Release Update : 19.27.0.0.250415 (37642901)\n\nOPatch succeeded.\n'
STUB
    cat > "${ORACLE_HOME}/bin/oraversion" << 'STUB'
#!/usr/bin/env bash
echo "${FAKE_MAJOR:-19}"
STUB
    for tool in rman orapwd dbca; do
        printf '#!/usr/bin/env bash\ncat > /dev/null\nexit 0\n' > "${ORACLE_HOME}/bin/${tool}"
    done
    printf '#!/usr/bin/env bash\nexit 0\n' > "${ORACLE_HOME}/perl/bin/perl"
    chmod +x "${ORACLE_HOME}"/bin/* "${ORACLE_HOME}"/OPatch/* "${ORACLE_HOME}/perl/bin/perl"

    export FAKE_STATE_DIR="${TMP}"
    export FAKE_PREREQ="${FIXTURES}/prereq_clean.txt"
}

teardown() {
    rm -rf "${TMP}"
}

@test "status --check writes no SID config into the source tree (#245)" {
    run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ ! -e "${PROJECT_ROOT}/src/etc/sid.TDB.conf" ]
}

# ------------------------------------------------------------------------------
# lib/oradba_db_lifecycle.sh
# ------------------------------------------------------------------------------

load_lib() {
    export ORADBA_BASE="${PROJECT_ROOT}/src"
    source "${PROJECT_ROOT}/src/lib/oradba_common.sh"
    source "${PROJECT_ROOT}/src/lib/oradba_db_lifecycle.sh"
}

@test "lib: oradba_read_password reads the first line of a file, strips CR" {
    load_lib
    printf 'Secret_1\r\nsecond\n' > "${TMP}/pw"
    chmod 600 "${TMP}/pw"
    oradba_read_password "${TMP}/pw" false
    [ "${ORADBA_PASSWORD_VALUE}" = "Secret_1" ]
}

@test "lib: oradba_read_password returns 2 without a source, 1 on empty or double quote" {
    load_lib
    run oradba_read_password "" false
    [ "$status" -eq 2 ]
    : > "${TMP}/pw"
    run oradba_read_password "${TMP}/pw" false
    [ "$status" -eq 1 ]
    printf 'bad"pw\n' > "${TMP}/pw"
    run oradba_read_password "${TMP}/pw" false
    [ "$status" -eq 1 ]
    [[ "$output" =~ "double quote" ]]
    run oradba_read_password "${TMP}/missing" false
    [ "$status" -eq 1 ]
}

@test "lib: oradba_read_password warns on a group readable file" {
    load_lib
    printf 'pw\n' > "${TMP}/pw"
    chmod 644 "${TMP}/pw"
    run oradba_read_password "${TMP}/pw" false
    [ "$status" -eq 0 ]
    [[ "$output" =~ "readable by group or others" ]]
}

@test "lib: oradba_sql_sysdba exits with a fixed code, not SQL.SQLCODE (modulo 256)" {
    load_lib
    FAKE_ECHO_INPUT=1 run oradba_sql_sysdba "SELECT 1 FROM dual;"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "WHENEVER SQLERROR EXIT 3" ]]
    [[ ! "$output" =~ "SQL.SQLCODE" ]]
}

@test "lib: oradba_set_sid_env keeps ORACLE_HOME for a SID not in oratab" {
    load_lib
    oradba_set_sid_env NEWSID
    [ "${ORACLE_SID}" = "NEWSID" ]
    [ "${ORACLE_HOME}" = "${TMP}/oh" ]
}

# ------------------------------------------------------------------------------
# oradba_dbctl.sh status --check
# ------------------------------------------------------------------------------

@test "dbctl --check: open, read write, primary, PDBs open -> 0" {
    run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 0 ]
    [[ "$output" =~ "TDB: OPEN READ WRITE PRIMARY" ]]
}

@test "dbctl --check: physical standby READ ONLY WITH APPLY, PDBs read only -> 0 (as Oracle)" {
    FAKE_ROLE="PHYSICAL STANDBY" FAKE_OPEN_MODE="READ ONLY WITH APPLY" FAKE_PDBS_NOT_RO=0 \
        run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 0 ]
}

@test "dbctl --check: physical standby with a PDB not read only -> 2" {
    FAKE_ROLE="PHYSICAL STANDBY" FAKE_OPEN_MODE="READ ONLY WITH APPLY" FAKE_PDBS_NOT_RO=1 \
        run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 2 ]
}

@test "dbctl --check: logical standby role -> 1" {
    FAKE_ROLE="LOGICAL STANDBY" run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 1 ]
}

@test "dbctl --check: open CDB with a PDB MOUNTED -> 5 (as Oracle)" {
    FAKE_PDBS_BAD=1 FAKE_PDBS_MOUNTED=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 5 ]
}

@test "dbctl --check: a PDB not read write -> 2" {
    FAKE_PDBS_BAD=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 2 ]
    [[ "$output" =~ "PDBs not READ WRITE: 1" ]]
}

@test "dbctl --check: instance STARTED -> 2" {
    FAKE_INSTANCE=STARTED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 2 ]
}

@test "dbctl --check: instance down -> 3 with the ORA error" {
    FAKE_INSTANCE=DOWN run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 3 ]
    [[ "$output" =~ ORA-01034 ]]
}

@test "dbctl --check: instance MOUNTED -> 5" {
    FAKE_INSTANCE=MOUNTED FAKE_OPEN_MODE=MOUNTED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 5 ]
}

@test "dbctl --check (#246): healthy primary asks the archiver state and stays 0" {
    run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 0 ]
    [ -f "${TMP}/stuck_queried" ]
    [[ ! "$output" =~ STUCK ]]
}

@test "dbctl --check (#246): archiver FAILED -> 6, reason named" {
    FAKE_ARCHIVER=FAILED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "TDB: OPEN READ WRITE PRIMARY" ]]
    [[ "$output" =~ "STUCK: archiver FAILED" ]]
}

@test "dbctl --check (#246): archiver STOPPED -> 6" {
    FAKE_ARCHIVER=STOPPED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: archiver STOPPED" ]]
}

@test "dbctl --check (#246): local archive destination in ERROR -> 6" {
    FAKE_DEST_ERR=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: 1 archive destination(s) in ERROR" ]]
}

@test "dbctl --check (#246): recovery area full -> 6, all reasons in one line" {
    FAKE_FRA_FULL=1 FAKE_DEST_ERR=1 FAKE_ARCHIVER=FAILED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [ "${#lines[@]}" -eq 1 ]
    [[ "$output" =~ "STUCK: archiver FAILED, 1 archive destination(s) in ERROR, recovery area full" ]]
}

@test "dbctl --check (#246): instance SUSPENDED -> 6" {
    FAKE_DB_STATUS=SUSPENDED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: instance SUSPENDED" ]]
}

@test "dbctl --check (#246): INSTANCE RECOVERY keeps its blank -> 6" {
    FAKE_DB_STATUS="INSTANCE RECOVERY" run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: instance INSTANCE RECOVERY" ]]
}

@test "dbctl --check (#246): NOARCHIVELOG ignores archiver, destination and recovery area -> 0" {
    FAKE_LOG_MODE=NOARCHIVELOG FAKE_ARCHIVER=STOPPED FAKE_DEST_ERR=1 FAKE_FRA_FULL=1 \
        run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 0 ]
}

@test "dbctl --check (#246): archiver state not answered -> 6, not healthy" {
    FAKE_STUCK_NOROW=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: archiver state not readable" ]]
}

@test "dbctl --check (#246): MOUNTED standby (no Data Guard) -> 5, archiver not asked" {
    FAKE_INSTANCE=MOUNTED FAKE_OPEN_MODE=MOUNTED FAKE_ROLE="PHYSICAL STANDBY" \
        FAKE_ARCHIVER=STOPPED FAKE_FRA_FULL=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 5 ]
    [ ! -f "${TMP}/stuck_queried" ]
    [[ ! "$output" =~ STUCK ]]
}

@test "dbctl --check (#246): standby READ ONLY ignores archiver and destination -> 0" {
    FAKE_ROLE="PHYSICAL STANDBY" FAKE_OPEN_MODE="READ ONLY WITH APPLY" FAKE_PDBS_NOT_RO=0 \
        FAKE_ARCHIVER=STOPPED FAKE_DEST_ERR=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 0 ]
}

@test "dbctl --check (#246): standby READ ONLY with recovery area full -> 6" {
    FAKE_ROLE="PHYSICAL STANDBY" FAKE_OPEN_MODE="READ ONLY WITH APPLY" FAKE_PDBS_NOT_RO=0 \
        FAKE_FRA_FULL=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: recovery area full" ]]
}

@test "dbctl --check (#246): stuck wins over a PDB MOUNTED, role 1 wins over stuck" {
    FAKE_PDBS_BAD=1 FAKE_PDBS_MOUNTED=1 FAKE_ARCHIVER=FAILED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    FAKE_ROLE="LOGICAL STANDBY" FAKE_ARCHIVER=FAILED run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 1 ]
}

@test "dbctl --check (#246): query hangs (SUSPENDED) -> 6 after ORADBA_CHECK_TIMEOUT" {
    command -v timeout > /dev/null 2>&1 || skip "no timeout command on this host (macOS without coreutils)"
    FAKE_SLEEP=10 ORADBA_CHECK_TIMEOUT=1 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 6 ]
    [[ "$output" =~ "STUCK: no answer within 1 s" ]]
}

@test "dbctl --check (#246): invalid ORADBA_CHECK_TIMEOUT -> 64, never a silent default" {
    ORADBA_CHECK_TIMEOUT=30s run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 64 ]
    [[ "$output" =~ "ORADBA_CHECK_TIMEOUT must be a number" ]]
}

@test "dbctl --check (#246): ORADBA_CHECK_TIMEOUT=0 runs without limit, no WARN" {
    ORADBA_CHECK_TIMEOUT=0 run "${BIN}/oradba_dbctl.sh" status --check TDB
    [ "$status" -eq 0 ]
    [[ ! "$output" =~ "no timeout command" ]]
}

@test "dbctl --check (#246): help documents exit code 6" {
    run "${BIN}/oradba_dbctl.sh" --help
    [[ "$output" =~ "6   open but stuck" ]]
}

@test "dbctl --check: without a SID or with two SIDs -> 64" {
    run "${BIN}/oradba_dbctl.sh" status --check
    [ "$status" -eq 64 ]
    run "${BIN}/oradba_dbctl.sh" status --check TDB TDB2
    [ "$status" -eq 64 ]
    run "${BIN}/oradba_dbctl.sh" start --check TDB
    [ "$status" -eq 64 ]
}

@test "dbctl start: MOUNTED instance is opened, not started again" {
    grep -q 'ALTER DATABASE OPEN;' "${BIN}/oradba_dbctl.sh"
    grep -q 'MOUNTED)' "${BIN}/oradba_dbctl.sh"
}

# ------------------------------------------------------------------------------
# oradba_datapatch.sh
# ------------------------------------------------------------------------------

@test "datapatch: clean queue -> 0, nothing to do" {
    run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 0 ]
    [[ "$output" =~ "nothing to do" ]]
    [[ "$output" =~ 37642901 ]]
}

@test "datapatch --check: pending RU and interim patch -> 2, lines listed" {
    FAKE_PREREQ="${FIXTURES}/prereq_pending.txt" run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 2 ]
    [[ "$output" =~ "Patch 37642901" ]]
    [[ "$output" =~ "37499406" ]]
    [[ ! "$output" =~ "No interim patches need to be rolled back" ]]
}

@test "datapatch: missing installation queue -> 5, never 'nothing to do'" {
    FAKE_PREREQ="${FIXTURES}/prereq_noqueue.txt" run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 5 ]
    [[ ! "$output" =~ "nothing to do" ]]
}

@test "datapatch: prereq failure -> 5" {
    FAKE_PREREQ_RC=1 run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 5 ]
}

@test "datapatch: database down -> 3" {
    FAKE_INSTANCE=DOWN run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 3 ]
}

@test "datapatch: major release change home 23 vs dictionary 19 -> 4" {
    FAKE_MAJOR=23 run "${BIN}/oradba_datapatch.sh" --apply --sid TDB
    [ "$status" -eq 4 ]
    [[ "$output" =~ "upgrade, not a patch" ]]
}

@test "datapatch --apply: pending, then clean -> 0" {
    FAKE_PREREQ="${FIXTURES}/prereq_pending.txt" FAKE_PREREQ_AFTER="${FIXTURES}/prereq_clean.txt" \
        run "${BIN}/oradba_datapatch.sh" --apply --sid TDB
    [ "$status" -eq 0 ]
    [[ "$output" =~ "datapatch -verbose ran" ]]
    [[ "$output" =~ "queue empty" ]]
}

@test "datapatch --apply: still pending after the run -> 5" {
    FAKE_PREREQ="${FIXTURES}/prereq_pending.txt" run "${BIN}/oradba_datapatch.sh" --apply --sid TDB
    [ "$status" -eq 5 ]
}

@test "datapatch --apply: datapatch -verbose fails -> 5" {
    FAKE_PREREQ="${FIXTURES}/prereq_pending.txt" FAKE_APPLY_RC=1 run "${BIN}/oradba_datapatch.sh" --apply --sid TDB
    [ "$status" -eq 5 ]
}

@test "datapatch --apply --dry-run: pending, nothing runs -> 0" {
    FAKE_PREREQ="${FIXTURES}/prereq_pending.txt" run "${BIN}/oradba_datapatch.sh" --apply --dry-run --sid TDB
    [ "$status" -eq 0 ]
    [[ ! "$output" =~ "datapatch -verbose ran" ]]
    [ ! -f "${TMP}/applied" ]
}

@test "datapatch --check: OPATCH directories on another home -> 2, named, no prereq" {
    FAKE_STALE_DIRS='CDB$ROOT OPATCH_INST_DIR /u00/old/OPatch' FAKE_PREREQ_RC=1 \
        run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 2 ]
    [[ "$output" =~ "OPATCH_INST_DIR /u00/old/OPatch" ]]
    [[ "$output" =~ "ORA-20013" ]]
}

@test "datapatch --apply: OPATCH directories re-pointed, then prereq clean -> 0" {
    FAKE_STALE_DIRS=$'CDB$ROOT OPATCH_INST_DIR /u00/old/OPatch\nPDB1 OPATCH_INST_DIR /u00/old/OPatch' \
        run "${BIN}/oradba_datapatch.sh" --apply --sid TDB
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Re-pointing OPATCH_INST_DIR: /u00/old/OPatch -> ${ORACLE_HOME}/OPatch" ]]
    [ -f "${TMP}/dirs_fixed" ]
    [[ "$output" =~ "nothing to do" ]]
}

@test "datapatch --apply --dry-run: stale OPATCH directories are not touched" {
    FAKE_STALE_DIRS='CDB$ROOT OPATCH_LOG_DIR /u00/old/rdbms/log' \
        run "${BIN}/oradba_datapatch.sh" --apply --dry-run --sid TDB
    [ "$status" -eq 0 ]
    [ ! -f "${TMP}/dirs_fixed" ]
}

@test "datapatch: ORA-01804 in prereq -> 5 with the time zone hint" {
    printf 'Error: prereq checks failed!\nORA-01804: failure to initialize timezone information\n' > "${TMP}/tz.txt"
    FAKE_PREREQ="${TMP}/tz.txt" FAKE_PREREQ_RC=1 run "${BIN}/oradba_datapatch.sh" --check --sid TDB
    [ "$status" -eq 5 ]
    [[ "$output" =~ "newer time zone file" ]]
}

@test "datapatch: no mode or no SID -> 1" {
    run "${BIN}/oradba_datapatch.sh" --sid TDB
    [ "$status" -eq 1 ]
    run "${BIN}/oradba_datapatch.sh" --check
    [ "$status" -eq 1 ]
}

# ------------------------------------------------------------------------------
# oradba_dbca.sh --template-type dbt / clone, passwords, env mapping
# ------------------------------------------------------------------------------

@test "dbca dbt dry-run: minimal profile switches every option off" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --password-stdin --dry-run 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "dbOptions=JSERVER:false,ORACLE_TEXT:false,SPATIAL:false,CWMLITE:false,OMS:false,DV:false" ]]
    [[ "$output" =~ "templateName=" ]]
    [[ "$output" =~ "sysPassword=********" ]]
    [[ ! "$output" =~ "sysPassword=pw" ]]
}

@test "dbca dbt dry-run: security profile adds Label Security and Database Vault" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --components security --password-stdin --dry-run 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "OMS:true,DV:true" ]]
    [[ "$output" =~ "JSERVER:false" ]]
}

@test "dbca dbt dry-run: 26ai full profile has no Multimedia" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --version 26ai --template-type dbt --components full --password-stdin --dry-run 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "JSERVER:true" ]]
    [[ ! "$output" =~ "IMEDIA" ]]
}

@test "dbca dbt: version is detected from the home" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --template-type dbt --password-stdin --dry-run 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "detected" ]]
    [[ "$output" =~ "schema_v19.0.0" ]]
}

@test "dbca dbt: Oracle image environment names are the defaults" {
    run bash -c "printf 'pw\n' | ORACLE_PDB=APP1 ORACLE_CHARACTERSET=WE8MSWIN1252 ENABLE_ARCHIVELOG=TRUE INIT_SGA_SIZE=1024 INIT_PGA_SIZE=256 '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --password-stdin --dry-run 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "pdbName=APP1" ]]
    [[ "$output" =~ "characterSet=WE8MSWIN1252" ]]
    [[ "$output" =~ "enableArchive=true" ]]
    [[ "$output" =~ "sga_target=1024M" ]]
    [[ "$output" =~ "totalMemory=1280" ]]
}

@test "dbca: unknown ENABLE_ARCHIVELOG value is an error, not a default" {
    run bash -c "printf 'pw\n' | ENABLE_ARCHIVELOG=maybe '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "unknown value 'maybe'" ]]
}

@test "dbca: --components with a seed template is refused" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --components full --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
}

@test "dbca: password file is read, '&' in the password stays literal" {
    printf 'p&w#1\n' > "${TMP}/pwd"
    chmod 600 "${TMP}/pwd"
    printf 'secretline={{SYS_PASSWORD}}\n' > "${TMP}/custom.rsp"
    run "${BIN}/oradba_dbca.sh" --sid CDB1 --version 19c --password-file "${TMP}/pwd" \
        --custom-template "${TMP}/custom.rsp" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "secretline=p&w#1" ]]
}

@test "dbca: empty password file is an error" {
    : > "${TMP}/pwd"
    run "${BIN}/oradba_dbca.sh" --sid CDB1 --version 19c --password-file "${TMP}/pwd" --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" =~ "empty" ]]
}

@test "dbca: --sys-password still works but warns about ps" {
    run "${BIN}/oradba_dbca.sh" --sid CDB1 --version 19c --sys-password a --system-password b --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "visible in the process list" ]]
}

@test "dbca clone: needs --backup-location" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid NEW1 --template-type clone --password-stdin 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "backup-location" ]]
}

@test "dbca: invalid template type is refused" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type xyz --password-stdin 2>&1"
    [ "$status" -eq 1 ]
}

@test "dbca dbt: dbca success with CATPROC INVALID is a failure (registry check)" {
    run bash -c "printf 'pw\n' | FAKE_REGISTRY_BAD='CATPROC INVALID' '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --data-dir '${TMP}/data' --fra-dir '${TMP}/fra' --password-stdin 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Component not VALID after dbca: CATPROC INVALID" ]]
    [[ ! "$output" =~ "Database CDB1 created successfully" ]]
}

@test "dbca dbt: dbca success, instance OPEN, registry VALID -> 0" {
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --data-dir '${TMP}/data' --fra-dir '${TMP}/fra' --password-stdin 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "All components in DBA_REGISTRY are VALID" ]]
    [[ "$output" =~ "Database CDB1 created successfully" ]]
}

@test "dbca dbt: instance not OPEN after dbca is a failure" {
    run bash -c "printf 'pw\n' | FAKE_INSTANCE=MOUNTED '${BIN}/oradba_dbca.sh' --sid CDB1 --version 19c --template-type dbt --data-dir '${TMP}/data' --fra-dir '${TMP}/fra' --password-stdin 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "is not OPEN after dbca" ]]
}

@test "dbt templates exist for 19c and 26ai with the path placeholders" {
    local v
    for v in 19c 26ai; do
        grep -q '{{DATA_DIR}}/system01.dbf' "${PROJECT_ROOT}/src/templates/dbca/${v}/dbt/oradba_${v}.dbt"
        grep -q '{{FRA_DIR}}/control02.ctl' "${PROJECT_ROOT}/src/templates/dbca/${v}/dbt/oradba_${v}.dbt"
        grep -q '^dbOptions={{DB_OPTIONS}}' "${PROJECT_ROOT}/src/templates/dbca/${v}/dbt/dbca_${v}_dbt.rsp"
        ! grep -q 'value="true"' "${PROJECT_ROOT}/src/templates/dbca/${v}/dbt/oradba_${v}.dbt" || false
    done
}

# ------------------------------------------------------------------------------
# oradba_dbclone.sh
# ------------------------------------------------------------------------------

write_info() {
    mkdir -p "${TMP}/bkp"
    cat > "${TMP}/bkp/oradba_clone.info" << EOF
DB_NAME=SRC
DBID=1234567
CDB=YES
VERSION=19.27.0.0.0
COMPATIBLE=19.0.0
DB_BLOCK_SIZE=8192
UNDO_TABLESPACE=UNDOTBS1
CHARSET=AL32UTF8
PDBS=${1:-PDB1}
SOURCE_DATA_DIR=/src/oradata/SRC
FILE=/src/oradata/SRC/system01.dbf
FILE=/src/oradata/SRC/PDB1/system01.dbf
FILE=/src/oradata/SRC/redo01.log
FILE=/src/oradata/SRC/control01.ctl
EOF
}

@test "dbclone duplicate dry-run: names mapped, DBID and backup location in RMAN" {
    write_info
    run bash -c "printf 'Secret_Xy9\n' | '${BIN}/oradba_dbclone.sh' duplicate --sid NEW1 --backup-location '${TMP}/bkp' --password-stdin --pdb-name APP1 --dry-run 2>&1"
    [ "$status" -eq 0 ]
    [[ "$output" =~ "db_file_name_convert='/src/oradata/SRC','${ORACLE_BASE}/oradata/NEW1'" ]]
    [[ "$output" =~ "DUPLICATE DATABASE 'SRC' DBID 1234567 TO 'NEW1'" ]]
    [[ "$output" =~ "enable_pluggable_database=true" ]]
    [[ "$output" =~ "rename PDB PDB1 to APP1" ]]
    [[ ! "$output" =~ Secret_Xy9 ]]
}

@test "dbclone duplicate: file outside the source data directory is refused" {
    write_info
    echo "FILE=/other/disk/users02.dbf" >> "${TMP}/bkp/oradba_clone.info"
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbclone.sh' duplicate --sid NEW1 --backup-location '${TMP}/bkp' --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "/other/disk/users02.dbf" ]]
}

@test "dbclone duplicate: non-empty target data directory is refused" {
    write_info
    mkdir -p "${ORACLE_BASE}/oradata/NEW1"
    touch "${ORACLE_BASE}/oradata/NEW1/system01.dbf"
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbclone.sh' duplicate --sid NEW1 --backup-location '${TMP}/bkp' --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "not empty" ]]
}

@test "dbclone duplicate: SID already in oratab is refused" {
    write_info
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbclone.sh' duplicate --sid TDB --backup-location '${TMP}/bkp' --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "already in" ]]
}

@test "dbclone duplicate: --pdb-name with two source PDBs is refused" {
    write_info "PDB1,PDB2"
    run bash -c "printf 'Secret_Xy9\n' | '${BIN}/oradba_dbclone.sh' duplicate --sid NEW1 --backup-location '${TMP}/bkp' --password-stdin --pdb-name APP1 --dry-run 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "exactly one PDB" ]]
}

@test "dbclone duplicate: major release of backup and home differ -> refused" {
    write_info
    run bash -c "printf 'pw\n' | FAKE_MAJOR=23 '${BIN}/oradba_dbclone.sh' duplicate --sid NEW1 --backup-location '${TMP}/bkp' --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "same major release" ]]
}

@test "dbclone duplicate: without info file or password -> 1" {
    mkdir -p "${TMP}/empty"
    run bash -c "printf 'pw\n' | '${BIN}/oradba_dbclone.sh' duplicate --sid NEW1 --backup-location '${TMP}/empty' --password-stdin --dry-run 2>&1"
    [ "$status" -eq 1 ]
    write_info
    run "${BIN}/oradba_dbclone.sh" duplicate --sid NEW1 --backup-location "${TMP}/bkp" --dry-run
    [ "$status" -eq 1 ]
}

@test "dbclone backup: NOARCHIVELOG without --offline is refused" {
    FAKE_LOG_MODE=NOARCHIVELOG run "${BIN}/oradba_dbclone.sh" backup --sid TDB --backup-location "${TMP}/bkp2" --dry-run
    [ "$status" -eq 1 ]
    [[ "$output" =~ "--offline" ]]
}

@test "dbclone backup dry-run: ARCHIVELOG online backup plus archivelog" {
    run "${BIN}/oradba_dbclone.sh" backup --sid TDB --backup-location "${TMP}/bkp2" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" =~ "DATABASE PLUS ARCHIVELOG" ]]
    [ ! -d "${TMP}/bkp2" ]
}

@test "dbclone: relative backup location and bad SID are refused" {
    run "${BIN}/oradba_dbclone.sh" backup --sid TDB --backup-location rel/dir
    [ "$status" -eq 1 ]
    run "${BIN}/oradba_dbclone.sh" duplicate --sid 'BAD;SID' --backup-location /x
    [ "$status" -eq 1 ]
}

@test "new lifecycle scripts pass shellcheck" {
    if ! command -v shellcheck > /dev/null; then
        skip "shellcheck not installed"
    fi
    run shellcheck "${BIN}/oradba_datapatch.sh" "${BIN}/oradba_dbclone.sh" "${BIN}/oradba_dbca.sh" "${BIN}/oradba_dbctl.sh"
    [ "$status" -eq 0 ]
}

@test "no script or SQL file exits sqlplus with SQL.SQLCODE (exit code modulo 256)" {
    # ORA-01536 (6 x 256) would exit 0 - a failed run reads as success
    run grep -rln 'EXIT SQL\.SQLCODE' "${PROJECT_ROOT}/src/bin" "${PROJECT_ROOT}/src/lib" "${PROJECT_ROOT}/src/sql" \
        --include='*.sh' --include='*.sql'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}
