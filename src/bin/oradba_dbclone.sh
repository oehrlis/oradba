#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_dbclone.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.02
# Revision...: 1.2.0
# Purpose....: Create a database from an RMAN backup (DUPLICATE ... BACKUP
#              LOCATION) and write such a backup in the first place
# Notes......: backup    - RMAN backup of a source database into one directory
#                          plus oradba_clone.info (name, DBID, release, files)
#              duplicate - new database with a new name and a new DBID from
#                          that directory, no connection to the source needed
#              File names are mapped with db_file_name_convert and
#              log_file_name_convert from the source data directory to the new
#              one; a file outside the source data directory, or a non-empty
#              target directory, is refused (NOFILENAMECHECK would otherwise
#              overwrite). Passwords via --password-file or --password-stdin.
#              Runs as oracle without TTY, OS authentication.
#              Derived from oehrlis/oradba_init 56_clone_database.sh.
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
# Source the lifecycle helpers (oradba_sql_sysdba, oradba_read_password, oradba_set_sid_env)
if [[ -f "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh" ]]; then
    # shellcheck source=../lib/oradba_db_lifecycle.sh
    source "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh"
else
    echo "ERROR: Cannot find oradba_db_lifecycle.sh library" >&2
    exit 1
fi

# Script variables
VERSION="1.2.0"
readonly INFO_FILE_NAME="oradba_clone.info"
ACTION=""
DB_SID=""
BACKUP_LOCATION=""
OFFLINE="false"
PDB_NAME=""
DATA_DIR=""
FRA_DIR=""
FRA_SIZE_MB="15360"
SGA_MB="1536"
PGA_MB="512"
PASSWORD_FILE=""
PASSWORD_STDIN="false"
DB_PASSWORD=""
DRY_RUN="false"

# Exit codes
readonly RC_OK=0
readonly RC_USAGE=1
readonly RC_FAILED=2

# ------------------------------------------------------------------------------
# Function: usage
# Purpose.: Display usage information
# Args....: None
# Returns.: Exits with 0
# Output..: Usage text to stdout
# ------------------------------------------------------------------------------
usage() {
    cat << EOF
Usage: ${SCRIPT_NAME} backup    --sid SRC --backup-location DIR [--offline] [--dry-run]
       ${SCRIPT_NAME} duplicate --sid NEW --backup-location DIR [OPTIONS]

Create a database from an RMAN backup, and write that backup first.

Actions:
    backup      RMAN backup of the source database SRC into DIR, plus
                ${INFO_FILE_NAME} (name, DBID, release, compatible, files)
                ARCHIVELOG: online backup PLUS ARCHIVELOG
                NOARCHIVELOG: needs --offline (SHUTDOWN IMMEDIATE, STARTUP
                MOUNT, backup, OPEN) - the source is down meanwhile
    duplicate   New database NEW from DIR: DUPLICATE ... BACKUP LOCATION,
                new DBID, files mapped from the source data directory to
                --data-dir, SYS and SYSTEM get the given password

Options:
    -s, --sid SID              Source SID (backup) or new SID (duplicate)
    -l, --backup-location DIR  Backup directory
    --offline                  backup: allow the consistent backup of a
                               NOARCHIVELOG database (shuts it down)
    -p, --pdb-name NAME        duplicate: rename the single PDB of the source
    -d, --data-dir PATH        duplicate: data directory (default:
                               \${ORACLE_BASE}/oradata/<NEW>, must be empty)
    -r, --fra-dir PATH         duplicate: FRA (default:
                               \${ORACLE_BASE}/fast_recovery_area/<NEW>)
    --fra-size MB              duplicate: FRA size (default: ${FRA_SIZE_MB})
    --sga MB                   duplicate: sga_target (default: ${SGA_MB})
    --pga MB                   duplicate: pga_aggregate_target (default: ${PGA_MB})
    --password-file FILE       duplicate: password for SYS and SYSTEM (first line)
    --password-stdin           duplicate: read that password from stdin
    --dry-run                  Show the RMAN and SQL steps, change nothing
    -h, --help                 Show this help

Exit codes:
    0   done
    1   invalid call, missing prerequisite, refused (target not empty,
        unmapped file, NOARCHIVELOG without --offline)
    2   RMAN, SQL or a check after the run failed

Examples:
    # Template for container starts: backup of CDB19 below /opt/oracle/templates
    ${SCRIPT_NAME} backup --sid CDB19 --backup-location /opt/oracle/templates/CDB19

    # New database CLONE1 from it, PDB renamed to APP1
    ${SCRIPT_NAME} duplicate --sid CLONE1 --backup-location /opt/oracle/templates/CDB19 \\
        --pdb-name APP1 --password-file /run/secrets/oracle_pwd

EOF
    exit 0
}

# ------------------------------------------------------------------------------
# Function: set_environment
# Purpose.: Set ORACLE_SID and find the Oracle Home
# Args....: $1 - SID
# Returns.: 0 on success, 1 when no usable home is found
# Output..: Messages to log
# Notes...: oradba_set_sid_env keeps a given ORACLE_HOME when the SID is
#           not in oratab - the new SID of a duplicate never is.
# ------------------------------------------------------------------------------
set_environment() {
    local sid="$1"
    oradba_set_sid_env "${sid}" || true
    if [[ -z "${ORACLE_HOME:-}" || ! -x "${ORACLE_HOME}/bin/rman" ]]; then
        oradba_log ERROR "No usable Oracle Home (ORACLE_HOME=${ORACLE_HOME:-unset}, rman missing)"
        return 1
    fi
    if [[ -z "${ORACLE_BASE:-}" ]]; then
        ORACLE_BASE="$("${ORACLE_HOME}/bin/orabase" 2> /dev/null || true)"
        export ORACLE_BASE
    fi
    if [[ -z "${ORACLE_BASE}" ]]; then
        oradba_log ERROR "ORACLE_BASE not set and orabase returned nothing"
        return 1
    fi
    ORACLE_DBS="${ORACLE_HOME}/dbs"
    if [[ -x "${ORACLE_HOME}/bin/orabasehome" ]]; then
        ORACLE_DBS="$("${ORACLE_HOME}/bin/orabasehome" 2> /dev/null || echo "${ORACLE_HOME}")/dbs"
    fi
    oradba_log INFO "Oracle Home: ${ORACLE_HOME}, Base: ${ORACLE_BASE}, SID: ${sid}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: run_rman
# Purpose.: Run an RMAN script against the target or the auxiliary instance
# Args....: $1 - "target" or "auxiliary"
#           $2 - RMAN commands
# Returns.: rman exit code
# Output..: RMAN output to stdout and the log file
# ------------------------------------------------------------------------------
run_rman() {
    local role="$1"
    local script="$2"
    if [[ "${DRY_RUN}" == "true" ]]; then
        oradba_log INFO "Dry run - RMAN (${role}):"
        printf '%s\n' "${script}" | sed 's/^/    /' >&2
        return 0
    fi
    "${ORACLE_HOME}/bin/rman" << EOF 2>&1 | tee -a "${ORADBA_LOG_FILE:-/dev/null}"
CONNECT ${role} /
${script}
EXIT;
EOF
}

# ------------------------------------------------------------------------------
# Function: info_value
# Purpose.: Read one key from oradba_clone.info
# Args....: $1 - Key
# Returns.: 0
# Output..: Value to stdout (empty when missing)
# Notes...: The file is parsed, never sourced - it comes from another host.
# ------------------------------------------------------------------------------
info_value() {
    local key="$1"
    sed -n "s/^${key}=//p" "${BACKUP_LOCATION}/${INFO_FILE_NAME}" | head -1
}

# ------------------------------------------------------------------------------
# Function: do_backup
# Purpose.: RMAN backup of the source database plus oradba_clone.info
# Args....: None
# Returns.: RC_OK, RC_USAGE when refused, RC_FAILED on error
# Output..: RMAN output, messages to log
# ------------------------------------------------------------------------------
do_backup() {
    set_environment "${DB_SID}" || return "${RC_USAGE}"

    local meta="" rc=0
    meta="$(oradba_sql_sysdba "SELECT 'DB_NAME=' || name FROM v\$database;
SELECT 'DBID=' || dbid FROM v\$database;
SELECT 'LOG_MODE=' || log_mode FROM v\$database;
SELECT 'CDB=' || cdb FROM v\$database;
SELECT 'OPEN_MODE=' || open_mode FROM v\$database;
SELECT 'VERSION=' || version_full FROM v\$instance;
SELECT 'COMPATIBLE=' || value FROM v\$parameter WHERE name = 'compatible';
SELECT 'DB_BLOCK_SIZE=' || value FROM v\$parameter WHERE name = 'db_block_size';
SELECT 'UNDO_TABLESPACE=' || value FROM v\$parameter WHERE name = 'undo_tablespace';
SELECT 'CHARSET=' || value FROM nls_database_parameters WHERE parameter = 'NLS_CHARACTERSET';
SELECT 'PDBS=' || LISTAGG(name, ',') WITHIN GROUP (ORDER BY con_id) FROM v\$pdbs WHERE name <> 'PDB\$SEED';
SELECT 'FILE=' || name FROM v\$datafile;
SELECT 'FILE=' || name FROM v\$tempfile;
SELECT 'FILE=' || member FROM v\$logfile;
SELECT 'FILE=' || name FROM v\$controlfile;" 2>&1)" || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        oradba_log ERROR "Cannot read the source database ${DB_SID}: $(oradba_sql_error "${meta}" "${rc}")"
        return "${RC_FAILED}"
    fi
    local log_mode db_name
    log_mode="$(sed -n 's/^LOG_MODE=//p' <<< "${meta}" | tr -d '[:space:]')"
    db_name="$(sed -n 's/^DB_NAME=//p' <<< "${meta}" | tr -d '[:space:]')"
    oradba_log INFO "Source ${DB_SID}: db_name ${db_name}, ${log_mode}"

    if [[ "${log_mode}" != "ARCHIVELOG" && "${OFFLINE}" != "true" ]]; then
        oradba_log ERROR "${DB_SID} runs in NOARCHIVELOG - an online backup cannot be restored consistently"
        oradba_log ERROR "Rerun with --offline (the database is shut down and mounted for the backup), or enable ARCHIVELOG"
        return "${RC_USAGE}"
    fi

    if [[ -e "${BACKUP_LOCATION}" && -n "$(ls -A "${BACKUP_LOCATION}" 2> /dev/null)" ]]; then
        oradba_log ERROR "Backup location is not empty: ${BACKUP_LOCATION} - one backup per directory"
        return "${RC_USAGE}"
    fi
    if [[ "${DRY_RUN}" != "true" ]] && ! mkdir -p "${BACKUP_LOCATION}"; then
        oradba_log ERROR "Cannot create backup location: ${BACKUP_LOCATION}"
        return "${RC_USAGE}"
    fi

    local fmt="${BACKUP_LOCATION}/%d_%U.bkp"
    local rman_script
    if [[ "${log_mode}" == "ARCHIVELOG" ]]; then
        rman_script="RUN {
  ALLOCATE CHANNEL c1 DEVICE TYPE DISK FORMAT '${fmt}';
  BACKUP AS COMPRESSED BACKUPSET DATABASE PLUS ARCHIVELOG;
  BACKUP CURRENT CONTROLFILE FORMAT '${BACKUP_LOCATION}/%d_ctl_%U.bkp';
  BACKUP SPFILE FORMAT '${BACKUP_LOCATION}/%d_spf_%U.bkp';
}"
    else
        oradba_log WARN "NOARCHIVELOG with --offline: ${DB_SID} is shut down and mounted for the backup"
        rman_script="SHUTDOWN IMMEDIATE;
STARTUP MOUNT;
RUN {
  ALLOCATE CHANNEL c1 DEVICE TYPE DISK FORMAT '${fmt}';
  BACKUP AS COMPRESSED BACKUPSET DATABASE;
  BACKUP CURRENT CONTROLFILE FORMAT '${BACKUP_LOCATION}/%d_ctl_%U.bkp';
  BACKUP SPFILE FORMAT '${BACKUP_LOCATION}/%d_spf_%U.bkp';
}
ALTER DATABASE OPEN;"
    fi

    rc=0
    run_rman target "${rman_script}" || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        oradba_log ERROR "RMAN backup failed (rc=${rc})"
        return "${RC_FAILED}"
    fi
    if [[ "${log_mode}" != "ARCHIVELOG" && "${DRY_RUN}" != "true" ]]; then
        local open_mode=""
        open_mode="$(oradba_sql_sysdba "SELECT open_mode FROM v\$database;" 2> /dev/null | tr -d '[:space:]' || true)"
        if [[ "${open_mode}" != "READWRITE" ]]; then
            oradba_log ERROR "${DB_SID} is not READ WRITE after the offline backup (${open_mode:-unknown})"
            return "${RC_FAILED}"
        fi
    fi

    if [[ "${DRY_RUN}" == "true" ]]; then
        oradba_log INFO "Dry run - would write ${BACKUP_LOCATION}/${INFO_FILE_NAME}:"
        grep -v '^FILE=' <<< "${meta}" | grep '=' | sed 's/^/    /' >&2
        return "${RC_OK}"
    fi

    local data_dir
    data_dir="$(grep -m1 -E '/system01\.dbf$' < <(sed -n 's/^FILE=//p' <<< "${meta}") | xargs dirname 2> /dev/null || true)"
    {
        echo "# OraDBA clone source - written by ${SCRIPT_NAME} ${VERSION} on $(date '+%Y-%m-%d %H:%M:%S')"
        echo "# Parsed by ${SCRIPT_NAME} duplicate, never sourced."
        grep -v '^FILE=' <<< "${meta}" | grep -E '^[A-Z_]+='
        echo "SOURCE_SID=${DB_SID}"
        echo "SOURCE_HOST=$(hostname)"
        echo "SOURCE_DATA_DIR=${data_dir}"
        echo "BACKUP_TIME=$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        grep '^FILE=' <<< "${meta}"
    } > "${BACKUP_LOCATION}/${INFO_FILE_NAME}"
    oradba_log SUCCESS "Backup of ${DB_SID} written to ${BACKUP_LOCATION} ($(du -sh "${BACKUP_LOCATION}" 2> /dev/null | cut -f1))"
    oradba_log INFO "Clone with: ${SCRIPT_NAME} duplicate --sid <NEW> --backup-location ${BACKUP_LOCATION} --password-file <file>"
    return "${RC_OK}"
}

# ------------------------------------------------------------------------------
# Function: check_file_mapping
# Purpose.: Refuse files outside the source data directory
# Args....: $1 - Source data directory
# Returns.: 0 when every file maps, 1 otherwise
# Output..: Messages to log
# Notes...: Control files are set explicitly, they are not checked here.
# ------------------------------------------------------------------------------
check_file_mapping() {
    local src_dir="$1"
    local bad=0 file
    while IFS= read -r file; do
        [[ -z "${file}" ]] && continue
        [[ "${file}" == *.ctl ]] && continue
        if [[ "${file}" != "${src_dir}/"* ]]; then
            oradba_log ERROR "File outside the source data directory ${src_dir}: ${file}"
            bad=$((bad + 1))
        fi
    done < <(sed -n 's/^FILE=//p' "${BACKUP_LOCATION}/${INFO_FILE_NAME}")
    ((bad == 0))
}

# ------------------------------------------------------------------------------
# Function: do_duplicate
# Purpose.: New database from the backup with RMAN DUPLICATE
# Args....: None
# Returns.: RC_OK, RC_USAGE when refused, RC_FAILED on error
# Output..: RMAN output, messages to log
# ------------------------------------------------------------------------------
do_duplicate() {
    local info="${BACKUP_LOCATION}/${INFO_FILE_NAME}"
    if [[ ! -r "${info}" ]]; then
        oradba_log ERROR "No ${INFO_FILE_NAME} in ${BACKUP_LOCATION} - write the backup with: ${SCRIPT_NAME} backup"
        return "${RC_USAGE}"
    fi
    local pw_rc=0
    oradba_read_password "${PASSWORD_FILE}" "${PASSWORD_STDIN}" || pw_rc=$?
    if [[ ${pw_rc} -eq 2 ]]; then
        oradba_log ERROR "duplicate needs --password-file or --password-stdin"
    fi
    [[ ${pw_rc} -eq 0 ]] || return "${RC_USAGE}"
    DB_PASSWORD="${ORADBA_PASSWORD_VALUE}"
    set_environment "${DB_SID}" || return "${RC_USAGE}"

    local src_name src_dbid src_cdb src_pdbs src_dir compatible block_size undo_ts charset
    src_name="$(info_value DB_NAME)"
    src_dbid="$(info_value DBID)"
    src_cdb="$(info_value CDB)"
    src_pdbs="$(info_value PDBS)"
    src_dir="$(info_value SOURCE_DATA_DIR)"
    compatible="$(info_value COMPATIBLE)"
    block_size="$(info_value DB_BLOCK_SIZE)"
    undo_ts="$(info_value UNDO_TABLESPACE)"
    charset="$(info_value CHARSET)"
    if [[ -z "${src_name}" || -z "${src_dbid}" || -z "${src_dir}" || -z "${compatible}" ]]; then
        oradba_log ERROR "${info} lacks DB_NAME, DBID, SOURCE_DATA_DIR or COMPATIBLE"
        return "${RC_USAGE}"
    fi
    oradba_log INFO "Source: ${src_name} (DBID ${src_dbid}, $(info_value VERSION), CDB ${src_cdb}, PDBs ${src_pdbs:-none}, ${charset})"

    local home_ver=""
    home_ver="$("${ORACLE_HOME}/bin/oraversion" -majorVersion 2> /dev/null || true)"
    local src_major
    src_major="$(info_value VERSION)"
    src_major="${src_major%%.*}"
    if [[ -n "${home_ver}" && -n "${src_major}" && "${home_ver}" != "${src_major}" ]]; then
        oradba_log ERROR "Backup is release ${src_major}, home is ${home_ver} - DUPLICATE needs the same major release"
        return "${RC_USAGE}"
    fi

    DATA_DIR="${DATA_DIR:-${ORACLE_BASE}/oradata/${DB_SID}}"
    FRA_DIR="${FRA_DIR:-${ORACLE_BASE}/fast_recovery_area/${DB_SID}}"
    local admin_dir="${ORACLE_BASE}/admin/${DB_SID}"

    if grep -q "^${DB_SID}:" "${ORATAB:-/etc/oratab}" 2> /dev/null; then
        oradba_log ERROR "${DB_SID} is already in ${ORATAB:-/etc/oratab} - refusing to overwrite"
        return "${RC_USAGE}"
    fi
    if [[ -e "${ORACLE_DBS}/spfile${DB_SID}.ora" || -e "${ORACLE_DBS}/init${DB_SID}.ora" ]]; then
        oradba_log ERROR "Parameter file for ${DB_SID} exists in ${ORACLE_DBS} - refusing to overwrite"
        return "${RC_USAGE}"
    fi
    local dir
    for dir in "${DATA_DIR}" "${FRA_DIR}"; do
        if [[ -d "${dir}" && -n "$(ls -A "${dir}" 2> /dev/null)" ]]; then
            oradba_log ERROR "Target directory is not empty: ${dir}"
            return "${RC_USAGE}"
        fi
    done
    if ! check_file_mapping "${src_dir}"; then
        oradba_log ERROR "Cannot map every file to ${DATA_DIR} - refused"
        return "${RC_USAGE}"
    fi
    if [[ -n "${PDB_NAME}" ]]; then
        if [[ "${src_cdb}" != "YES" || -z "${src_pdbs}" || "${src_pdbs}" == *,* ]]; then
            oradba_log ERROR "--pdb-name needs a source CDB with exactly one PDB (found: ${src_pdbs:-none})"
            return "${RC_USAGE}"
        fi
    fi

    local pfile="${admin_dir}/pfile/init${DB_SID}.ora"
    local params
    params="db_name='${DB_SID}'
db_unique_name='${DB_SID}'
compatible='${compatible}'
db_block_size=${block_size:-8192}
control_files='${DATA_DIR}/control01.ctl','${FRA_DIR}/control02.ctl'
db_file_name_convert='${src_dir}','${DATA_DIR}'
log_file_name_convert='${src_dir}','${DATA_DIR}'
db_recovery_file_dest='${FRA_DIR}'
db_recovery_file_dest_size=${FRA_SIZE_MB}M
sga_target=${SGA_MB}M
pga_aggregate_target=${PGA_MB}M
processes=300
undo_tablespace='${undo_ts:-UNDOTBS1}'
audit_file_dest='${admin_dir}/adump'
diagnostic_dest='${ORACLE_BASE}'
remote_login_passwordfile='EXCLUSIVE'"
    if [[ "${src_cdb}" == "YES" ]]; then
        params+=$'\n'"enable_pluggable_database=true"
    fi

    local rman_script="DUPLICATE DATABASE '${src_name}' DBID ${src_dbid} TO '${DB_SID}'
  BACKUP LOCATION '${BACKUP_LOCATION}'
  NOFILENAMECHECK;"

    if [[ "${DRY_RUN}" == "true" ]]; then
        oradba_log INFO "Dry run - would create ${DATA_DIR}, ${FRA_DIR}, ${admin_dir}/{adump,pfile}"
        oradba_log INFO "Dry run - would write ${pfile}:"
        printf '%s\n' "${params}" | sed 's/^/    /' >&2
        oradba_log INFO "Dry run - would create ${ORACLE_DBS}/orapw${DB_SID} (password from stdin) and spfile${DB_SID}.ora, STARTUP NOMOUNT"
        run_rman auxiliary "${rman_script}"
        [[ -n "${PDB_NAME}" ]] && oradba_log INFO "Dry run - would rename PDB ${src_pdbs} to ${PDB_NAME}"
        oradba_log INFO "Dry run - would set the SYS and SYSTEM password, add ${DB_SID} to oratab"
        return "${RC_OK}"
    fi

    mkdir -p "${DATA_DIR}" "${FRA_DIR}" "${admin_dir}/adump" "${admin_dir}/pfile" "${ORACLE_DBS}" || {
        oradba_log ERROR "Cannot create the target directories"
        return "${RC_USAGE}"
    }
    printf '%s\n' "${params}" > "${pfile}"
    oradba_log INFO "Parameter file written: ${pfile}"

    if ! printf '%s\n' "${DB_PASSWORD}" | "${ORACLE_HOME}/bin/orapwd" file="${ORACLE_DBS}/orapw${DB_SID}" format=12.2 force=y > /dev/null; then
        oradba_log ERROR "orapwd failed"
        return "${RC_FAILED}"
    fi

    local rc=0
    oradba_sql_sysdba "CREATE SPFILE='${ORACLE_DBS}/spfile${DB_SID}.ora' FROM PFILE='${pfile}';
STARTUP NOMOUNT;" > /dev/null || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        oradba_log ERROR "STARTUP NOMOUNT of ${DB_SID} failed (rc=${rc})"
        return "${RC_FAILED}"
    fi

    oradba_log INFO "RMAN DUPLICATE ${src_name} -> ${DB_SID} (this takes a while)"
    rc=0
    run_rman auxiliary "${rman_script}" || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        oradba_log ERROR "RMAN DUPLICATE failed (rc=${rc}) - ${DB_SID} stays in NOMOUNT for inspection"
        return "${RC_FAILED}"
    fi

    # The new password for SYS (password file) and SYSTEM; CONTAINER=ALL for
    # the common user in a CDB. Passed over stdin, never argv.
    local container_clause=""
    [[ "${src_cdb}" == "YES" ]] && container_clause=" CONTAINER=ALL"
    rc=0
    oradba_sql_sysdba "ALTER USER SYS IDENTIFIED BY \"${DB_PASSWORD}\"${container_clause};
ALTER USER SYSTEM IDENTIFIED BY \"${DB_PASSWORD}\"${container_clause};" > /dev/null || rc=$?
    if [[ ${rc} -ne 0 ]]; then
        oradba_log ERROR "Setting the SYS/SYSTEM password failed (rc=${rc})"
        return "${RC_FAILED}"
    fi

    if [[ -n "${PDB_NAME}" && "${PDB_NAME^^}" != "${src_pdbs^^}" ]]; then
        oradba_log INFO "Renaming PDB ${src_pdbs} to ${PDB_NAME}"
        rc=0
        oradba_sql_sysdba "ALTER PLUGGABLE DATABASE ${src_pdbs} CLOSE IMMEDIATE;
ALTER PLUGGABLE DATABASE ${src_pdbs} OPEN RESTRICTED;
ALTER SESSION SET CONTAINER=${src_pdbs};
ALTER PLUGGABLE DATABASE RENAME GLOBAL_NAME TO ${PDB_NAME};
ALTER PLUGGABLE DATABASE CLOSE IMMEDIATE;
ALTER PLUGGABLE DATABASE OPEN;
ALTER SESSION SET CONTAINER=CDB\$ROOT;" > /dev/null || rc=$?
        if [[ ${rc} -ne 0 ]]; then
            oradba_log ERROR "PDB rename failed (rc=${rc})"
            return "${RC_FAILED}"
        fi
    fi
    if [[ "${src_cdb}" == "YES" ]]; then
        oradba_sql_sysdba "ALTER PLUGGABLE DATABASE ALL OPEN;
ALTER PLUGGABLE DATABASE ALL SAVE STATE;" > /dev/null || oradba_log WARN "Opening/saving the PDB state failed"
    fi

    local oratab="${ORATAB:-/etc/oratab}"
    if [[ -w "${oratab}" ]]; then
        echo "${DB_SID}:${ORACLE_HOME}:N" >> "${oratab}"
        oradba_log INFO "Added ${DB_SID} to ${oratab}"
    else
        oradba_log WARN "${oratab} not writable - add '${DB_SID}:${ORACLE_HOME}:N' by hand"
    fi

    local new_dbid="" new_status=""
    new_dbid="$(oradba_sql_sysdba "SELECT dbid FROM v\$database;" 2> /dev/null | tr -d '[:space:]' || true)"
    new_status="$(oradba_sql_sysdba "SELECT open_mode FROM v\$database;" 2> /dev/null | tr -d '[:space:]' || true)"
    if [[ "${new_status}" != "READWRITE" ]]; then
        oradba_log ERROR "${DB_SID} is not READ WRITE after DUPLICATE (${new_status:-unknown})"
        return "${RC_FAILED}"
    fi
    if [[ -z "${new_dbid}" || "${new_dbid}" == "${src_dbid}" ]]; then
        oradba_log ERROR "${DB_SID} has the DBID of the source (${src_dbid}) - DUPLICATE did not assign a new one"
        return "${RC_FAILED}"
    fi
    oradba_log SUCCESS "${DB_SID} created from ${src_name}: DBID ${new_dbid} (source ${src_dbid}), READ WRITE"
    return "${RC_OK}"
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
    case "$1" in
        backup | duplicate)
            ACTION="$1"
            shift
            ;;
        -h | --help) usage ;;
        *)
            oradba_log ERROR "First argument must be backup or duplicate, got: $1"
            exit "${RC_USAGE}"
            ;;
    esac
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -s | --sid)
                DB_SID="$2"
                shift 2
                ;;
            -l | --backup-location)
                BACKUP_LOCATION="${2%/}"
                shift 2
                ;;
            --offline)
                OFFLINE="true"
                shift
                ;;
            -p | --pdb-name)
                PDB_NAME="$2"
                shift 2
                ;;
            -d | --data-dir)
                DATA_DIR="${2%/}"
                shift 2
                ;;
            -r | --fra-dir)
                FRA_DIR="${2%/}"
                shift 2
                ;;
            --fra-size)
                FRA_SIZE_MB="$2"
                shift 2
                ;;
            --sga)
                SGA_MB="$2"
                shift 2
                ;;
            --pga)
                PGA_MB="$2"
                shift 2
                ;;
            --password-file)
                PASSWORD_FILE="$2"
                shift 2
                ;;
            --password-stdin)
                PASSWORD_STDIN="true"
                shift
                ;;
            --dry-run)
                DRY_RUN="true"
                shift
                ;;
            --debug)
                export ORADBA_LOG_LEVEL=DEBUG
                shift
                ;;
            -h | --help) usage ;;
            *)
                oradba_log ERROR "Unknown option: $1"
                exit "${RC_USAGE}"
                ;;
        esac
    done
    local errors=0
    [[ -z "${DB_SID}" ]] && {
        oradba_log ERROR "--sid is required"
        errors=$((errors + 1))
    }
    [[ -z "${BACKUP_LOCATION}" ]] && {
        oradba_log ERROR "--backup-location is required"
        errors=$((errors + 1))
    }
    [[ -n "${BACKUP_LOCATION}" && "${BACKUP_LOCATION}" != /* ]] && {
        oradba_log ERROR "--backup-location must be an absolute path"
        errors=$((errors + 1))
    }
    local num
    for num in "${FRA_SIZE_MB}" "${SGA_MB}" "${PGA_MB}"; do
        [[ "${num}" =~ ^[0-9]+$ ]] || {
            oradba_log ERROR "Size values must be whole MB: ${num}"
            errors=$((errors + 1))
        }
    done
    if [[ -n "${PDB_NAME}" && ! "${PDB_NAME}" =~ ^[A-Za-z][A-Za-z0-9_]{0,29}$ ]]; then
        oradba_log ERROR "Invalid PDB name: ${PDB_NAME}"
        errors=$((errors + 1))
    fi
    if [[ -n "${DB_SID}" && ! "${DB_SID}" =~ ^[A-Za-z][A-Za-z0-9_]{0,11}$ ]]; then
        oradba_log ERROR "Invalid SID: ${DB_SID}"
        errors=$((errors + 1))
    fi
    ((errors == 0)) || exit "${RC_USAGE}"
    return 0
}

# ------------------------------------------------------------------------------
# Main function
# ------------------------------------------------------------------------------
main() {
    parse_arguments "$@"
    local suffix=""
    [[ "${DRY_RUN}" == "true" ]] && suffix=" (dry run)"
    oradba_log INFO "OraDBA dbclone v${VERSION} - ${ACTION}${suffix}"
    local rc=0
    case "${ACTION}" in
        backup) do_backup || rc=$? ;;
        duplicate) do_duplicate || rc=$? ;;
    esac
    exit "${rc}"
}

main "$@"
