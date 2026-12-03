#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oradba_dbca.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.12.02
# Revision...: 1.2.0
# Purpose....: Automated DBCA database creation using response file templates
# Notes......: Three template types:
#                seed  - dbca seed template (*.dbc), the response files below
#                        templates/dbca/<release>/ (default, as before)
#                dbt   - template without seed (CREATE DATABASE + catalog) from
#                        templates/dbca/<release>/dbt/, components chosen by
#                        --components minimal|security|full
#                clone - new database from an RMAN backup, delegated to
#                        oradba_dbclone.sh duplicate
#              Runs unattended as oracle without TTY: passwords come from
#              --password-file or --password-stdin, never from argv.
#              Environment names of the Oracle container images (ORACLE_PDB,
#              ORACLE_CHARACTERSET, ENABLE_ARCHIVELOG, ENABLE_FORCE_LOGGING,
#              INIT_SGA_SIZE, INIT_PGA_SIZE) are read as defaults; CLI wins.
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

set -euo pipefail

# Script directory and common functions
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"
ORADBA_BASE="$(dirname "${SCRIPT_DIR}")"

# Source common library
if [[ -f "${ORADBA_BASE}/lib/oradba_common.sh" ]]; then
    # shellcheck source=/dev/null
    source "${ORADBA_BASE}/lib/oradba_common.sh"
else
    echo "ERROR: Cannot find oradba_common.sh library" >&2
    exit 3
fi

# Source the lifecycle helpers (oradba_sql_sysdba, oradba_read_password)
if [[ -f "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh" ]]; then
    # shellcheck source=/dev/null
    source "${ORADBA_BASE}/lib/oradba_db_lifecycle.sh"
else
    echo "ERROR: Cannot find oradba_db_lifecycle.sh library" >&2
    exit 3
fi

# Script variables
VERSION="1.2.0"
readonly DBCA_TEMPLATE_DIR="${ORADBA_BASE}/templates/dbca"

# Default values
DEFAULT_CHARSET="AL32UTF8"
DEFAULT_NCHARSET="AL16UTF16"
DEFAULT_MEMORY_MB="2048"
DEFAULT_PDB_NAME="PDB1"
DEFAULT_FRA_SIZE_MB="15360"
DEFAULT_COMPONENTS="minimal"

# Global variables (set by argument parsing)
DB_SID=""
DB_VERSION=""
DB_TEMPLATE="general"
TEMPLATE_TYPE="seed"
COMPONENTS=""
MEMORY_MB=""
SGA_MB="${INIT_SGA_SIZE:-}"
PGA_MB="${INIT_PGA_SIZE:-}"
CHARSET="${ORACLE_CHARACTERSET:-${DEFAULT_CHARSET}}"
NCHARSET="${DEFAULT_NCHARSET}"
PDB_NAME="${ORACLE_PDB:-${DEFAULT_PDB_NAME}}"
CONTAINER="true"
ARCHIVELOG="${ENABLE_ARCHIVELOG:-false}"
FORCE_LOGGING="${ENABLE_FORCE_LOGGING:-false}"
FRA_SIZE_MB="${DEFAULT_FRA_SIZE_MB}"
DATA_DIR=""
FRA_DIR=""
SYS_PASSWORD=""
SYSTEM_PASSWORD=""
PASSWORD_FILE=""
PASSWORD_STDIN="false"
BACKUP_LOCATION=""
CUSTOM_TEMPLATE=""
DRY_RUN="false"
POST_CONFIG="false"
DB_DOMAIN=""
DOMAIN_SET="false"
DB_UNIQUE_NAME=""

# Per-run temp directory holding the password-bearing response file; cleaned
# up by the EXIT trap below on every exit path including failure.
_DBCA_TMPDIR=""
_dbca_cleanup() {
    [[ -n "${_DBCA_TMPDIR:-}" ]] && rm -rf "${_DBCA_TMPDIR}"
    return 0
}
trap _dbca_cleanup EXIT

# ------------------------------------------------------------------------------
# Function: usage
# Purpose.: Display usage information
# Args....: None
# Returns.: Exits with 0
# Output..: Usage text to stdout
# ------------------------------------------------------------------------------
usage() {
    cat << EOF
Usage: ${SCRIPT_NAME} [OPTIONS]

Create Oracle database using DBCA response file templates
(seed template, template without seed, or clone from an RMAN backup).

Options:
    -s, --sid SID              Database SID (required unless --show-templates)
    -h, --oracle-home PATH     Oracle Home (default: \${ORACLE_HOME})
    -b, --oracle-base PATH     Oracle Base (default: \${ORACLE_BASE})
    -v, --version VERSION      Oracle version (19c, 26ai; default: from the home)
    --template-type TYPE       seed (default) | dbt | clone
                                 seed  - dbca seed template, see --template
                                 dbt   - without seed (CREATE DATABASE + catalog)
                                 clone - from an RMAN backup (oradba_dbclone.sh)
    -t, --template NAME        Seed response file (template type seed):
                                 general (default), container, pluggable, dev,
                                 rac, dataguard (19c only), free (26ai only)
    --components PROFILE       Components for template type dbt
                               (default: ${DEFAULT_COMPONENTS}):
                                 minimal  - catalog, catproc, XDB
                                 security - minimal + Label Security + Database Vault
                                            (DV installed, not configured)
                                 full     - security + JVM, Text, Spatial, OLAP
                                            (+ Multimedia on 19c)
    --non-cdb                  Create a non-CDB (template type dbt, 19c only)
    -d, --data-dir PATH        Database files directory
    -r, --fra-dir PATH         Fast Recovery Area directory
    --fra-size MB              Fast Recovery Area size (default: ${DEFAULT_FRA_SIZE_MB})
    -m, --memory MB            Total memory in MB (default: ${DEFAULT_MEMORY_MB},
                               or SGA + PGA when both are set)
    --sga MB                   sga_target in MB (env INIT_SGA_SIZE)
    --pga MB                   pga_aggregate_target in MB (env INIT_PGA_SIZE)
    -c, --charset CHARSET      Character set (default: ${DEFAULT_CHARSET}, env ORACLE_CHARACTERSET)
    -n, --ncharset NCHARSET    National charset (default: ${DEFAULT_NCHARSET})
    -p, --pdb-name NAME        PDB name (default: ${DEFAULT_PDB_NAME}, env ORACLE_PDB)
    --archivelog               ARCHIVELOG mode (env ENABLE_ARCHIVELOG=true|false)
    --force-logging            FORCE LOGGING (env ENABLE_FORCE_LOGGING=true|false)
    --domain DOMAIN            Database domain (seed: auto-detected; dbt: none
                               unless given)
    --db-unique-name NAME      Database unique name (for Data Guard)
    --password-file FILE       File with the password for SYS, SYSTEM and PDBADMIN
                               (first line; container: /run/secrets/oracle_pwd)
    --password-stdin           Read that password from stdin (first line)
    --sys-password PWD         Deprecated: visible in ps, use --password-file
    --system-password PWD      Deprecated: visible in ps, use --password-file
    --backup-location DIR      RMAN backup for template type clone
    --post-config              Post steps like the Oracle images: local_listener='',
                               PDB SAVE STATE, tnsnames aliases for SID and PDB
    --custom-template FILE     Use custom response file
    --dry-run                  Render the response file (passwords masked), create nothing
    --show-templates           List available templates
    -q, --quiet                Quiet mode
    --help                     Show this help

Exit codes:
    0  database created (or dry run rendered)
    1  invalid arguments, missing prerequisites, dbca or post step failed

Examples:
    # Create 19c general purpose database from the seed template
    ${SCRIPT_NAME} --sid ORCL --version 19c --password-file ~/.orapwd

    # Container start: database without seed, minimal components
    ${SCRIPT_NAME} --sid CDB19 --template-type dbt --components minimal \\
        --data-dir /opt/oracle/oradata/CDB19 --password-file /run/secrets/oracle_pwd \\
        --post-config

    # New database from an RMAN backup (see oradba_dbclone.sh backup)
    ${SCRIPT_NAME} --sid CLONE1 --template-type clone \\
        --backup-location /opt/oracle/templates/CDB19 --password-file /run/secrets/oracle_pwd

    # Dry run (render the response file only)
    ${SCRIPT_NAME} --sid ORCL --version 19c --template-type dbt --dry-run --password-stdin <<< "x"

    # List available templates
    ${SCRIPT_NAME} --show-templates

EOF
    exit 0
}

# ------------------------------------------------------------------------------
# Function: show_templates
# Purpose.: Display available DBCA templates
# Args....: None
# Returns.: 0 on success
# Output..: List of available templates to stdout
# ------------------------------------------------------------------------------
show_templates() {
    oradba_log INFO "Available DBCA Templates:"
    echo ""

    for version_dir in "${DBCA_TEMPLATE_DIR}"/*/; do
        local version
        version="$(basename "${version_dir}")"
        [[ "${version}" == "common" || "${version}" == "custom" ]] && continue

        echo "Oracle ${version}:"
        if [[ -d "${version_dir}" ]]; then
            find "${version_dir}" -maxdepth 1 -name '*.rsp' -type f 2> /dev/null | sort | while read -r template; do
                local name
                name=$(basename "${template}" .rsp)
                local type=${name##*_}
                printf "  %s %s\n" "${type}" "$(basename "${template}")"
            done
            if [[ -f "${version_dir}dbt/oradba_${version}.dbt" ]]; then
                printf "  %s %s\n" "--template-type dbt" "dbt/oradba_${version}.dbt (components: minimal, security, full)"
            fi
        fi
        echo ""
    done
}

# ------------------------------------------------------------------------------
# Function: parse_bool
# Purpose.: Normalise a boolean switch value
# Args....: $1 - Name of the switch (for the error message)
#           $2 - Value
# Returns.: 0 on a known value, 1 on anything else
# Output..: "true" or "false" to stdout
# Notes...: Accepts true|false|yes|no|1|0 in any case. An unknown value is an
#           error, never a silent default.
# ------------------------------------------------------------------------------
parse_bool() {
    local name="$1"
    local value="${2,,}"
    case "${value}" in
        true | yes | 1) echo "true" ;;
        false | no | 0 | "") echo "false" ;;
        *)
            oradba_log ERROR "${name}: unknown value '${2}' (expected true or false)"
            return 1
            ;;
    esac
}

# ------------------------------------------------------------------------------
# Function: detect_version
# Purpose.: Derive the template release from the Oracle Home
# Args....: None (uses ORACLE_HOME)
# Returns.: 0 when detected, 1 otherwise
# Output..: 19c or 26ai to stdout
# Notes...: oraversion -majorVersion: 19 -> 19c, 23 -> 26ai
# ------------------------------------------------------------------------------
detect_version() {
    local major=""
    [[ -x "${ORACLE_HOME:-}/bin/oraversion" ]] || return 1
    major="$("${ORACLE_HOME}/bin/oraversion" -majorVersion 2> /dev/null || true)"
    case "${major}" in
        19) echo "19c" ;;
        23 | 26) echo "26ai" ;;
        *) return 1 ;;
    esac
}

# ------------------------------------------------------------------------------
# Function: component_options
# Purpose.: Map a component profile to the dbca dbOptions string
# Args....: $1 - Release (19c|26ai)
#           $2 - Profile (minimal|security|full)
# Returns.: 0 on a known profile, 1 otherwise
# Output..: dbOptions value to stdout
# Notes...: OMS is Oracle Label Security in dbca terms. XDB, catalog and
#           catproc are always installed. Multimedia (IMEDIA) exists in 19c
#           only. DV is installed, not configured - enabling Database Vault
#           (DBMS_MACADM.CONFIGURE_DV, ENABLE_DV) stays a deliberate step.
# ------------------------------------------------------------------------------
component_options() {
    local release="$1"
    local profile="$2"
    local jvm=false text=false spatial=false olap=false ols=false dv=false imedia=false
    case "${profile}" in
        minimal) ;;
        security) ols=true dv=true ;;
        full) ols=true dv=true jvm=true text=true spatial=true olap=true imedia=true ;;
        *)
            oradba_log ERROR "Unknown component profile: ${profile} (minimal|security|full)"
            return 1
            ;;
    esac
    local opts="JSERVER:${jvm},ORACLE_TEXT:${text},SPATIAL:${spatial},CWMLITE:${olap},OMS:${ols},DV:${dv},APEX:false,SAMPLE_SCHEMA:false"
    if [[ "${release}" == "19c" ]]; then
        opts+=",IMEDIA:${imedia}"
    fi
    echo "${opts}"
}

# ------------------------------------------------------------------------------
# Function: build_init_params
# Purpose.: Assemble the initParams value for the dbt response file
# Args....: None (uses SGA_MB, PGA_MB, DB_DOMAIN, DB_UNIQUE_NAME, DB_SID)
# Returns.: 0
# Output..: Comma separated init parameters to stdout
# ------------------------------------------------------------------------------
build_init_params() {
    local params="db_unique_name=${DB_UNIQUE_NAME}"
    [[ -n "${DB_DOMAIN}" ]] && params+=",db_domain=${DB_DOMAIN}"
    [[ -n "${SGA_MB}" ]] && params+=",sga_target=${SGA_MB}M"
    [[ -n "${PGA_MB}" ]] && params+=",pga_aggregate_target=${PGA_MB}M"
    params+=",db_recovery_file_dest_size=${FRA_SIZE_MB}M"
    echo "${params}"
}

# ------------------------------------------------------------------------------
# Function: substitute_variables
# Purpose.: Substitute template variables with actual values
# Args....: $1 - Input template file path
#           $2 - Output response file path
# Returns.: 0 on success, 1 on error
# Output..: Generated response file
# Notes...: Replacement strings are quoted so that '&' in a password is taken
#           literally (bash 5.2 patsub_replacement).
# ------------------------------------------------------------------------------
substitute_variables() {
    local template_file="$1"
    local output_file="$2"

    if [[ ! -f "${template_file}" ]]; then
        oradba_log ERROR "Template file not found: ${template_file}"
        return 1
    fi

    oradba_log INFO "Generating file from template: ${template_file}"

    # Read template and substitute variables
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line//\{\{ORACLE_SID\}\}/"${DB_SID}"}"
        line="${line//\{\{ORACLE_HOME\}\}/"${ORACLE_HOME}"}"
        line="${line//\{\{ORACLE_BASE\}\}/"${ORACLE_BASE}"}"
        line="${line//\{\{DATA_DIR\}\}/"${DATA_DIR}"}"
        line="${line//\{\{FRA_DIR\}\}/"${FRA_DIR}"}"
        line="${line//\{\{FRA_SIZE_MB\}\}/"${FRA_SIZE_MB}"}"
        line="${line//\{\{DOMAIN\}\}/"${DB_DOMAIN}"}"
        line="${line//\{\{GDB_NAME\}\}/"${GDB_NAME:-${DB_SID}}"}"
        line="${line//\{\{SYS_PASSWORD\}\}/"${SYS_PASSWORD}"}"
        line="${line//\{\{SYSTEM_PASSWORD\}\}/"${SYSTEM_PASSWORD}"}"
        line="${line//\{\{PDB_NAME\}\}/"${PDB_NAME}"}"
        line="${line//\{\{NUMBER_PDBS\}\}/"${NUMBER_PDBS:-1}"}"
        line="${line//\{\{CONTAINER\}\}/"${CONTAINER}"}"
        line="${line//\{\{MEMORY_MB\}\}/"${MEMORY_MB}"}"
        line="${line//\{\{CHARSET\}\}/"${CHARSET}"}"
        line="${line//\{\{NCHARSET\}\}/"${NCHARSET}"}"
        line="${line//\{\{ARCHIVELOG\}\}/"${ARCHIVELOG}"}"
        line="${line//\{\{DB_OPTIONS\}\}/"${DB_OPTIONS:-}"}"
        line="${line//\{\{INIT_PARAMS\}\}/"${INIT_PARAMS:-}"}"
        line="${line//\{\{DBT_FILE\}\}/"${DBT_FILE:-}"}"
        line="${line//\{\{DB_UNIQUE_NAME\}\}/"${DB_UNIQUE_NAME}"}"
        line="${line//\{\{ASM_DISKGROUP\}\}/"${ASM_DISKGROUP:-DATA}"}"
        line="${line//\{\{ASM_FRA_DISKGROUP\}\}/"${ASM_FRA_DISKGROUP:-FRA}"}"
        line="${line//\{\{NODELIST\}\}/"${NODELIST:-}"}"

        printf '%s\n' "${line}"
    done < "${template_file}" > "${output_file}"

    oradba_log INFO "File generated: ${output_file}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: validate_prerequisites
# Purpose.: Validate prerequisites for database creation
# Args....: None
# Returns.: 0 on success, 1 on error
# Output..: Validation messages to log
# ------------------------------------------------------------------------------
validate_prerequisites() {
    oradba_log INFO "Validating prerequisites..."

    # Check Oracle Home
    if [[ -z "${ORACLE_HOME:-}" || ! -d "${ORACLE_HOME:-}" ]]; then
        oradba_log ERROR "ORACLE_HOME not set or invalid: ${ORACLE_HOME:-}"
        return 1
    fi

    # Check Oracle Base
    if [[ -z "${ORACLE_BASE:-}" || ! -d "${ORACLE_BASE:-}" ]]; then
        oradba_log ERROR "ORACLE_BASE not set or invalid: ${ORACLE_BASE:-}"
        return 1
    fi

    # Check dbca executable
    if [[ ! -x "${ORACLE_HOME}/bin/dbca" ]]; then
        oradba_log ERROR "DBCA not found or not executable: ${ORACLE_HOME}/bin/dbca"
        return 1
    fi

    # Check if database already exists (basic check)
    if [[ -d "${ORACLE_HOME}/dbs" && -f "${ORACLE_HOME}/dbs/init${DB_SID}.ora" ]]; then
        oradba_log WARN "Database ${DB_SID} may already exist (init file found)"
        oradba_log WARN "Continuing anyway..."
    fi

    # Check if oratab entry exists
    if [[ -f "/etc/oratab" ]] && grep -q "^${DB_SID}:" /etc/oratab 2> /dev/null; then
        oradba_log WARN "Database ${DB_SID} found in /etc/oratab"
    fi

    # Check disk space for data directory
    if [[ -n "${DATA_DIR:-}" ]]; then
        local data_dir_parent
        data_dir_parent=$(dirname "${DATA_DIR}")
        if [[ -d "${data_dir_parent}" ]]; then
            local avail_gb
            avail_gb=$(df -k "${data_dir_parent}" 2> /dev/null | awk 'NR==2 {printf "%.0f", $4/1024/1024}')
            if [[ -n "${avail_gb}" ]] && ((avail_gb < 10)); then
                oradba_log WARN "Low disk space in ${data_dir_parent}: ${avail_gb}GB available"
                oradba_log WARN "Minimum 10GB recommended for database files"
            else
                oradba_log INFO "Available disk space in ${data_dir_parent}: ${avail_gb}GB"
            fi
        fi
    fi

    oradba_log INFO "Prerequisites validated successfully"
    return 0
}

# ------------------------------------------------------------------------------
# Function: create_directories
# Purpose.: Create database directories if they don't exist
# Args....: None
# Returns.: 0 on success, 1 on error
# Output..: Directory creation messages to log
# ------------------------------------------------------------------------------
create_directories() {
    oradba_log INFO "Creating database directories..."

    local dir
    for dir in "${DATA_DIR}" "${FRA_DIR}"; do
        if [[ -d "${dir}" ]]; then
            oradba_log INFO "Directory already exists: ${dir}"
        elif mkdir -p "${dir}" 2> /dev/null; then
            oradba_log INFO "Created directory: ${dir}"
        else
            oradba_log ERROR "Failed to create directory: ${dir}"
            return 1
        fi
    done

    oradba_log INFO "Directories created successfully"
    return 0
}

# ------------------------------------------------------------------------------
# Function: run_dbca
# Purpose.: Execute DBCA with response file
# Args....: $1 - Response file path
# Returns.: 0 on success, 1 on error
# Output..: DBCA output to stdout and log
# ------------------------------------------------------------------------------
run_dbca() {
    local response_file="$1"

    oradba_log INFO "Starting database creation..."
    oradba_log INFO "Database SID: ${DB_SID}"
    oradba_log INFO "Oracle Home: ${ORACLE_HOME}"
    oradba_log INFO "Response File: ${response_file}"

    oradba_log INFO "Executing DBCA..."
    oradba_log DEBUG "Command: ${ORACLE_HOME}/bin/dbca -silent -createDatabase -responseFile ${response_file}"

    # Run DBCA and capture output
    if "${ORACLE_HOME}"/bin/dbca -silent -createDatabase -responseFile "${response_file}" 2>&1 | tee -a "${ORADBA_LOG_FILE:-/dev/null}"; then
        oradba_log INFO "DBCA finished for ${DB_SID}"
        return 0
    else
        oradba_log ERROR "Database creation failed"
        oradba_log ERROR "Check DBCA logs in: ${ORACLE_BASE}/cfgtoollogs/dbca/${DB_UNIQUE_NAME}"
        return 1
    fi
}

# ------------------------------------------------------------------------------
# Function: verify_open
# Purpose.: Confirm the new instance is OPEN after dbca
# Args....: None
# Returns.: 0 when OPEN, 1 otherwise
# Output..: Status messages to log
# Notes...: dbca has returned 0 after partial failures; the open instance is
#           the evidence, not the dbca exit code.
# ------------------------------------------------------------------------------
verify_open() {
    local status=""
    status="$(oradba_sql_sysdba "SELECT status FROM v\$instance;" 2> /dev/null | tr -d '[:space:]')" || true
    if [[ "${status}" == "OPEN" ]]; then
        oradba_log INFO "Instance ${DB_SID} is OPEN"
        return 0
    fi
    oradba_log ERROR "Instance ${DB_SID} is not OPEN after dbca (status: ${status:-none})"
    return 1
}

# ------------------------------------------------------------------------------
# Function: verify_registry
# Purpose.: Confirm every installed component in DBA_REGISTRY is VALID
# Args....: None
# Returns.: 0 when all components are VALID (or OPTION OFF), 1 otherwise
# Output..: Component and invalid object list to log
# Notes...: dbca reports success with CATPROC INVALID - seen 2026-12-02 on a
#           19.27 home whose rdbms/admin/dbmsdg.sql held DBMS_DISKGROUP
#           without a closing slash: DBMS_DG missing, DBMS_SUMMARY broken.
#           The database is left in place for inspection.
# ------------------------------------------------------------------------------
verify_registry() {
    local bad=""
    bad="$(oradba_sql_sysdba "SELECT comp_id || ' ' || status FROM dba_registry WHERE status NOT IN ('VALID', 'OPTION OFF');" 2> /dev/null)" || {
        oradba_log ERROR "Cannot read DBA_REGISTRY of ${DB_SID}"
        return 1
    }
    bad="$(sed '/^[[:space:]]*$/d' <<< "${bad}")"
    if [[ -z "${bad}" ]]; then
        oradba_log INFO "All components in DBA_REGISTRY are VALID"
        return 0
    fi
    local line
    while IFS= read -r line; do
        oradba_log ERROR "Component not VALID after dbca: ${line}"
    done <<< "${bad}"
    local objects=""
    objects="$(oradba_sql_sysdba "SELECT owner || '.' || object_name || ' (' || object_type || ')' FROM dba_objects WHERE status = 'INVALID' AND owner = 'SYS' AND ROWNUM <= 10;" 2> /dev/null || true)"
    while IFS= read -r line; do
        [[ -n "${line// /}" ]] && oradba_log ERROR "  invalid: ${line}"
    done <<< "${objects}"
    oradba_log ERROR "Database ${DB_SID} is left in place for inspection; see ${ORACLE_BASE}/cfgtoollogs/dbca/${DB_UNIQUE_NAME}/catproc0.log"
    return 1
}

# ------------------------------------------------------------------------------
# Function: apply_force_logging
# Purpose.: Switch the new database to FORCE LOGGING
# Args....: None
# Returns.: 0 on success, 1 on error
# Output..: Status messages to log
# ------------------------------------------------------------------------------
apply_force_logging() {
    oradba_log INFO "Enabling FORCE LOGGING for ${DB_SID}"
    if ! oradba_sql_sysdba "ALTER DATABASE FORCE LOGGING;" > /dev/null; then
        oradba_log ERROR "ALTER DATABASE FORCE LOGGING failed"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: add_tns_alias
# Purpose.: Append a tnsnames.ora alias when it is not defined yet
# Args....: $1 - tnsnames.ora path
#           $2 - Alias
#           $3 - Service name
# Returns.: 0
# Output..: Status messages to log
# ------------------------------------------------------------------------------
add_tns_alias() {
    local tns_file="$1"
    local alias_name="$2"
    local service="$3"
    if [[ -f "${tns_file}" ]] && grep -qiE "^[[:space:]]*${alias_name}[[:space:]]*=" "${tns_file}"; then
        oradba_log INFO "tnsnames alias ${alias_name} exists in ${tns_file}"
        return 0
    fi
    printf '%s=(DESCRIPTION=(ADDRESS=(PROTOCOL=TCP)(HOST=localhost)(PORT=%s))(CONNECT_DATA=(SERVER=DEDICATED)(SERVICE_NAME=%s)))\n' \
        "${alias_name}" "${ORACLE_PORT:-1521}" "${service}" >> "${tns_file}"
    oradba_log INFO "Added tnsnames alias ${alias_name} -> ${service} to ${tns_file}"
}

# ------------------------------------------------------------------------------
# Function: post_config
# Purpose.: Post steps of the Oracle container images
# Args....: None
# Returns.: 0 on success, 1 on error
# Output..: Status messages to log
# Notes...: local_listener='' (register with the default listener on 1521),
#           open all PDBs and SAVE STATE, tnsnames aliases for SID and PDB in
#           the TNS_ADMIN of the home (orabasehome for read-only homes).
# ------------------------------------------------------------------------------
post_config() {
    oradba_log INFO "Post configuration for ${DB_SID}"
    local is_cdb=""
    is_cdb="$(oradba_sql_sysdba "SELECT cdb FROM v\$database;" | tr -d '[:space:]')" || {
        oradba_log ERROR "Cannot query v\$database for ${DB_SID}"
        return 1
    }

    local sql="ALTER SYSTEM SET local_listener='' SCOPE=BOTH;"
    if [[ "${is_cdb}" == "YES" ]]; then
        sql+=$'\nALTER PLUGGABLE DATABASE ALL OPEN;\nALTER PLUGGABLE DATABASE ALL SAVE STATE;'
    fi
    if ! oradba_sql_sysdba "${sql}" > /dev/null; then
        oradba_log ERROR "Post configuration SQL failed for ${DB_SID}"
        return 1
    fi
    if [[ "${is_cdb}" == "YES" ]]; then
        oradba_log INFO "local_listener reset, PDBs opened and state saved"
    else
        oradba_log INFO "local_listener reset"
    fi

    local base_home="${ORACLE_HOME}"
    if [[ -x "${ORACLE_HOME}/bin/orabasehome" ]]; then
        base_home="$("${ORACLE_HOME}/bin/orabasehome" 2> /dev/null || echo "${ORACLE_HOME}")"
    fi
    local tns_dir="${TNS_ADMIN:-${base_home}/network/admin}"
    if ! mkdir -p "${tns_dir}" 2> /dev/null; then
        oradba_log ERROR "Cannot create TNS_ADMIN directory: ${tns_dir}"
        return 1
    fi
    local service="${DB_SID}"
    [[ -n "${DB_DOMAIN}" ]] && service="${DB_SID}.${DB_DOMAIN}"
    add_tns_alias "${tns_dir}/tnsnames.ora" "${DB_SID}" "${service}"
    if [[ "${is_cdb}" == "YES" && -n "${PDB_NAME}" ]]; then
        local pdb_service="${PDB_NAME}"
        [[ -n "${DB_DOMAIN}" ]] && pdb_service="${PDB_NAME}.${DB_DOMAIN}"
        add_tns_alias "${tns_dir}/tnsnames.ora" "${PDB_NAME}" "${pdb_service}"
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: detect_domain
# Purpose.: Auto-detect database domain from hostname
# Args....: None
# Returns.: 0 on success
# Output..: Domain name to stdout
# ------------------------------------------------------------------------------
detect_domain() {
    local domain
    domain=$(hostname -d 2> /dev/null || true)
    if [[ -z "${domain}" ]]; then
        domain="localdomain"
    fi
    echo "${domain}"
}

# ------------------------------------------------------------------------------
# Function: parse_arguments
# Purpose.: Parse command-line arguments
# Args....: $@ - All command-line arguments
# Returns.: 0 on success, 1 on error
# Output..: None (sets global variables)
# ------------------------------------------------------------------------------
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -s | --sid)
                DB_SID="$2"
                shift 2
                ;;
            -h | --oracle-home)
                ORACLE_HOME="$2"
                shift 2
                ;;
            -b | --oracle-base)
                ORACLE_BASE="$2"
                shift 2
                ;;
            -v | --version)
                DB_VERSION="$2"
                shift 2
                ;;
            -t | --template)
                DB_TEMPLATE="$2"
                shift 2
                ;;
            --template-type)
                TEMPLATE_TYPE="$2"
                shift 2
                ;;
            --components)
                COMPONENTS="$2"
                shift 2
                ;;
            --non-cdb)
                CONTAINER="false"
                shift
                ;;
            -d | --data-dir)
                DATA_DIR="$2"
                shift 2
                ;;
            -r | --fra-dir)
                FRA_DIR="$2"
                shift 2
                ;;
            --fra-size)
                FRA_SIZE_MB="$2"
                shift 2
                ;;
            -m | --memory)
                MEMORY_MB="$2"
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
            -c | --charset)
                CHARSET="$2"
                shift 2
                ;;
            -n | --ncharset)
                NCHARSET="$2"
                shift 2
                ;;
            -p | --pdb-name)
                PDB_NAME="$2"
                shift 2
                ;;
            --archivelog)
                ARCHIVELOG="true"
                shift
                ;;
            --force-logging)
                FORCE_LOGGING="true"
                shift
                ;;
            --domain)
                DB_DOMAIN="$2"
                DOMAIN_SET="true"
                shift 2
                ;;
            --db-unique-name)
                DB_UNIQUE_NAME="$2"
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
            --sys-password)
                SYS_PASSWORD="$2"
                oradba_log WARN "--sys-password is visible in the process list; use --password-file or --password-stdin"
                shift 2
                ;;
            --system-password)
                SYSTEM_PASSWORD="$2"
                oradba_log WARN "--system-password is visible in the process list; use --password-file or --password-stdin"
                shift 2
                ;;
            --backup-location)
                BACKUP_LOCATION="$2"
                shift 2
                ;;
            --post-config)
                POST_CONFIG="true"
                shift
                ;;
            --custom-template)
                CUSTOM_TEMPLATE="$2"
                shift 2
                ;;
            --dry-run)
                DRY_RUN="true"
                shift
                ;;
            --show-templates)
                show_templates
                exit 0
                ;;
            -q | --quiet)
                export ORADBA_LOG_LEVEL="WARN"
                shift
                ;;
            --help)
                usage
                ;;
            *)
                oradba_log ERROR "Unknown option: $1"
                usage
                ;;
        esac
    done

    return 0
}

# ------------------------------------------------------------------------------
# Function: validate_arguments
# Purpose.: Validate required arguments are provided
# Args....: None
# Returns.: 0 on success, 1 on error
# Output..: Error messages if validation fails
# ------------------------------------------------------------------------------
validate_arguments() {
    local errors=0

    # Check required arguments
    if [[ -z "${DB_SID:-}" ]]; then
        oradba_log ERROR "Database SID is required (--sid)"
        errors=$((errors + 1))
    fi

    case "${TEMPLATE_TYPE}" in
        seed | dbt | clone) ;;
        *)
            oradba_log ERROR "Invalid template type: ${TEMPLATE_TYPE} (seed|dbt|clone)"
            errors=$((errors + 1))
            ;;
    esac

    if [[ "${TEMPLATE_TYPE}" == "clone" ]]; then
        if [[ -z "${BACKUP_LOCATION}" ]]; then
            oradba_log ERROR "Template type clone needs --backup-location"
            errors=$((errors + 1))
        fi
        ((errors > 0)) && return 1
        return 0
    fi

    if [[ -z "${DB_VERSION:-}" ]]; then
        DB_VERSION="$(detect_version || true)"
        if [[ -n "${DB_VERSION}" ]]; then
            oradba_log INFO "Oracle version detected from ${ORACLE_HOME}: ${DB_VERSION}"
        else
            oradba_log ERROR "Oracle version is required (--version)"
            errors=$((errors + 1))
        fi
    fi

    # Validate version
    if [[ -n "${DB_VERSION:-}" ]] && [[ ! "${DB_VERSION:-}" =~ ^(19c|26ai)$ ]]; then
        oradba_log ERROR "Invalid version: ${DB_VERSION} (must be 19c or 26ai)"
        errors=$((errors + 1))
    fi

    if [[ "${TEMPLATE_TYPE}" == "seed" ]]; then
        if [[ -n "${COMPONENTS}" ]]; then
            oradba_log ERROR "--components applies to --template-type dbt only (a seed template has fixed components)"
            errors=$((errors + 1))
        fi
        # Validate template for version
        if [[ "${DB_VERSION:-}" == "19c" ]] && [[ "${DB_TEMPLATE:-}" == "free" ]]; then
            oradba_log ERROR "Template 'free' is not available for 19c"
            errors=$((errors + 1))
        fi
        if [[ "${DB_VERSION:-}" == "26ai" ]] && [[ "${DB_TEMPLATE:-}" == "dataguard" ]]; then
            oradba_log ERROR "Template 'dataguard' is not available for 26ai"
            errors=$((errors + 1))
        fi
    fi

    if [[ "${TEMPLATE_TYPE}" == "dbt" ]]; then
        COMPONENTS="${COMPONENTS:-${DEFAULT_COMPONENTS}}"
        if [[ ! "${COMPONENTS}" =~ ^(minimal|security|full)$ ]]; then
            oradba_log ERROR "Invalid component profile: ${COMPONENTS} (minimal|security|full)"
            errors=$((errors + 1))
        fi
        if [[ "${CONTAINER}" == "false" && "${DB_VERSION:-}" == "26ai" ]]; then
            oradba_log ERROR "--non-cdb is not supported for 26ai"
            errors=$((errors + 1))
        fi
    fi

    local num
    for num in "${MEMORY_MB}" "${SGA_MB}" "${PGA_MB}" "${FRA_SIZE_MB}"; do
        if [[ -n "${num}" && ! "${num}" =~ ^[0-9]+$ ]]; then
            oradba_log ERROR "Memory and size values must be whole MB: ${num}"
            errors=$((errors + 1))
        fi
    done

    if ! ARCHIVELOG="$(parse_bool ENABLE_ARCHIVELOG "${ARCHIVELOG}")"; then
        errors=$((errors + 1))
    fi
    if ! FORCE_LOGGING="$(parse_bool ENABLE_FORCE_LOGGING "${FORCE_LOGGING}")"; then
        errors=$((errors + 1))
    fi

    if ((errors > 0)); then
        return 1
    fi

    return 0
}

# ------------------------------------------------------------------------------
# Function: run_clone
# Purpose.: Delegate template type clone to oradba_dbclone.sh duplicate
# Args....: None
# Returns.: Exit code of oradba_dbclone.sh
# Output..: Output of oradba_dbclone.sh
# Notes...: The password goes over stdin, not argv.
# ------------------------------------------------------------------------------
run_clone() {
    local clone_script="${SCRIPT_DIR}/oradba_dbclone.sh"
    if [[ ! -x "${clone_script}" ]]; then
        oradba_log ERROR "oradba_dbclone.sh not found: ${clone_script}"
        return 1
    fi
    local args=(duplicate --sid "${DB_SID}" --backup-location "${BACKUP_LOCATION}" --password-stdin)
    [[ -n "${DATA_DIR}" ]] && args+=(--data-dir "${DATA_DIR}")
    [[ -n "${FRA_DIR}" ]] && args+=(--fra-dir "${FRA_DIR}")
    [[ "${PDB_NAME}" != "${DEFAULT_PDB_NAME}" || -n "${ORACLE_PDB:-}" ]] && args+=(--pdb-name "${PDB_NAME}")
    [[ -n "${SGA_MB}" ]] && args+=(--sga "${SGA_MB}")
    [[ -n "${PGA_MB}" ]] && args+=(--pga "${PGA_MB}")
    [[ "${DRY_RUN}" == "true" ]] && args+=(--dry-run)
    oradba_log INFO "Template type clone: ${clone_script} ${args[*]}"
    printf '%s\n' "${SYS_PASSWORD}" | "${clone_script}" "${args[@]}"
}

# ------------------------------------------------------------------------------
# Function: prepare_dbt
# Purpose.: Render the dbt template and the dbt-specific placeholders
# Args....: None
# Returns.: 0 on success, 1 on error
# Output..: None (sets DBT_FILE, DB_OPTIONS, INIT_PARAMS, GDB_NAME, NUMBER_PDBS)
# ------------------------------------------------------------------------------
prepare_dbt() {
    local dbt_template="${DBCA_TEMPLATE_DIR}/${DB_VERSION}/dbt/oradba_${DB_VERSION}.dbt"
    DBT_FILE="${_DBCA_TMPDIR}/oradba_${DB_SID}.dbt"
    if ! substitute_variables "${dbt_template}" "${DBT_FILE}"; then
        return 1
    fi
    DB_OPTIONS="$(component_options "${DB_VERSION}" "${COMPONENTS}")" || return 1
    INIT_PARAMS="$(build_init_params)"
    GDB_NAME="${DB_SID}"
    [[ -n "${DB_DOMAIN}" ]] && GDB_NAME="${DB_SID}.${DB_DOMAIN}"
    if [[ "${CONTAINER}" == "true" && -n "${PDB_NAME}" ]]; then
        NUMBER_PDBS=1
    else
        NUMBER_PDBS=0
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Main function
# ------------------------------------------------------------------------------
main() {
    # Initialize logging
    init_logging

    oradba_log INFO "OraDBA DBCA - Automated Database Creation v${VERSION}"

    # Parse arguments
    parse_arguments "$@"

    # Validate arguments
    if ! validate_arguments; then
        oradba_log ERROR "Argument validation failed"
        oradba_log INFO "Use --help for usage information"
        exit 1
    fi

    local pw_rc=0
    oradba_read_password "${PASSWORD_FILE}" "${PASSWORD_STDIN}" || pw_rc=$?
    case "${pw_rc}" in
        0)
            SYS_PASSWORD="${ORADBA_PASSWORD_VALUE}"
            SYSTEM_PASSWORD="${ORADBA_PASSWORD_VALUE}"
            ;;
        2) ;; # no file, no stdin: --sys-password or the prompt below
        *) exit 1 ;;
    esac

    # Prompt for passwords if not provided (only in interactive mode)
    if [[ -z "${SYS_PASSWORD:-}" ]] && [[ -t 0 ]]; then
        read -rs -p "Enter SYS password: " SYS_PASSWORD
        echo ""
    fi

    if [[ -z "${SYSTEM_PASSWORD:-}" ]] && [[ -t 0 ]]; then
        read -rs -p "Enter SYSTEM password: " SYSTEM_PASSWORD
        echo ""
    fi

    # Check if passwords are still empty
    if [[ -z "${SYS_PASSWORD:-}" ]] || [[ -z "${SYSTEM_PASSWORD:-}" ]]; then
        oradba_log ERROR "Passwords are required (use --password-file or --password-stdin)"
        exit 1
    fi

    if [[ "${TEMPLATE_TYPE}" == "clone" ]]; then
        local clone_rc=0
        run_clone || clone_rc=$?
        exit "${clone_rc}"
    fi

    # Set defaults for unspecified values. The dbt template uses a domain only
    # when one is given, like the Oracle images; seed templates keep the
    # detected one because their GDBNAME is SID.DOMAIN.
    if [[ "${TEMPLATE_TYPE}" == "seed" && "${DOMAIN_SET}" == "false" ]]; then
        DB_DOMAIN="$(detect_domain)"
    fi
    DB_UNIQUE_NAME="${DB_UNIQUE_NAME:-${DB_SID}}"
    if [[ -z "${MEMORY_MB}" ]]; then
        if [[ -n "${SGA_MB}" && -n "${PGA_MB}" ]]; then
            MEMORY_MB=$((SGA_MB + PGA_MB))
        else
            MEMORY_MB="${DEFAULT_MEMORY_MB}"
        fi
    fi
    # Conventions page: ORACLE_DATA (/u01) and ORACLE_ARCH (/u02) roots when set,
    # otherwise below ORACLE_BASE as before
    if [[ -n "${ORACLE_DATA:-}" ]]; then
        DATA_DIR="${DATA_DIR:-${ORACLE_DATA}/oradata/${DB_UNIQUE_NAME}}"
    else
        DATA_DIR="${DATA_DIR:-${ORACLE_BASE:-}/oradata/${DB_SID}}"
    fi
    if [[ -n "${ORACLE_ARCH:-}" ]]; then
        FRA_DIR="${FRA_DIR:-${ORACLE_ARCH}/fast_recovery_area}"
    else
        FRA_DIR="${FRA_DIR:-${ORACLE_BASE:-}/fast_recovery_area/${DB_SID}}"
    fi

    # Display configuration
    oradba_log INFO "Configuration:"
    oradba_log INFO "  Database SID: ${DB_SID}"
    oradba_log INFO "  Version: ${DB_VERSION}"
    oradba_log INFO "  Template type: ${TEMPLATE_TYPE}"
    if [[ "${TEMPLATE_TYPE}" == "dbt" ]]; then
        oradba_log INFO "  Components: ${COMPONENTS}"
        oradba_log INFO "  Container database: ${CONTAINER}"
    else
        oradba_log INFO "  Template: ${DB_TEMPLATE}"
    fi
    oradba_log INFO "  Domain: ${DB_DOMAIN:-none}"
    oradba_log INFO "  Data Directory: ${DATA_DIR}"
    oradba_log INFO "  FRA Directory: ${FRA_DIR}"
    oradba_log INFO "  Memory: ${MEMORY_MB} MB${SGA_MB:+ (sga ${SGA_MB} MB)}${PGA_MB:+ (pga ${PGA_MB} MB)}"
    oradba_log INFO "  Character Set: ${CHARSET}"
    oradba_log INFO "  National Character Set: ${NCHARSET}"
    oradba_log INFO "  ARCHIVELOG: ${ARCHIVELOG}, FORCE LOGGING: ${FORCE_LOGGING}"
    if [[ "${DB_TEMPLATE:-}" != "pluggable" ]]; then
        oradba_log INFO "  PDB Name: ${PDB_NAME}"
    fi

    # Find template file
    local template_file
    if [[ -n "${CUSTOM_TEMPLATE:-}" ]]; then
        template_file="${CUSTOM_TEMPLATE}"
        if [[ ! -f "${template_file}" ]]; then
            oradba_log ERROR "Custom template not found: ${template_file}"
            exit 1
        fi
    elif [[ "${TEMPLATE_TYPE}" == "dbt" ]]; then
        template_file="${DBCA_TEMPLATE_DIR}/${DB_VERSION}/dbt/dbca_${DB_VERSION}_dbt.rsp"
    else
        template_file="${DBCA_TEMPLATE_DIR}/${DB_VERSION}/dbca_${DB_VERSION}_${DB_TEMPLATE}.rsp"
    fi
    if [[ ! -f "${template_file}" ]]; then
        oradba_log ERROR "Template not found: ${template_file}"
        oradba_log ERROR "Available templates:"
        show_templates
        exit 1
    fi

    # Generate response file inside a private mktemp directory. The temp dir
    # is held in a script-level variable so the EXIT trap can clean it up on
    # every exit path, including failures (the response file holds passwords).
    _DBCA_TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/oradba_dbca.XXXXXX")"
    chmod 700 "${_DBCA_TMPDIR}"
    local response_file="${_DBCA_TMPDIR}/dbca_${DB_SID}.rsp"

    if [[ "${TEMPLATE_TYPE}" == "dbt" ]] && ! prepare_dbt; then
        exit 1
    fi

    if ! substitute_variables "${template_file}" "${response_file}"; then
        exit 1
    fi
    chmod 600 "${response_file}"

    # Dry run or execute
    if [[ "${DRY_RUN:-}" == "true" ]]; then
        oradba_log INFO "Dry run mode - response file rendered: ${response_file} (removed on exit)"
        oradba_log INFO "Would execute: dbca -silent -createDatabase -responseFile ${response_file}"
        [[ "${FORCE_LOGGING}" == "true" ]] && oradba_log INFO "Would execute: ALTER DATABASE FORCE LOGGING"
        [[ "${POST_CONFIG}" == "true" ]] && oradba_log INFO "Would run post configuration (local_listener, SAVE STATE, tnsnames)"
        echo "----------------------------------------"
        grep -vE '^[[:space:]]*(#|$)' "${response_file}" \
            | sed -E 's/^([A-Za-z]*[Pp]assword[[:space:]]*=[[:space:]]*).*/\1********/'
        echo "----------------------------------------"
        oradba_log INFO "DBCA dry run completed"
        return 0
    fi

    if ! validate_prerequisites; then
        exit 1
    fi

    if ! create_directories; then
        exit 1
    fi

    if ! run_dbca "${response_file}"; then
        oradba_log ERROR "Failed to create database ${DB_SID}"
        exit 1
    fi
    export ORACLE_SID="${DB_SID}"
    if ! verify_open; then
        exit 1
    fi
    if ! verify_registry; then
        exit 1
    fi
    if [[ "${FORCE_LOGGING}" == "true" ]] && ! apply_force_logging; then
        exit 1
    fi
    if [[ "${POST_CONFIG}" == "true" ]] && ! post_config; then
        exit 1
    fi

    oradba_log SUCCESS "Database ${DB_SID} created successfully"
    oradba_log INFO "Next steps:"
    oradba_log INFO "  1. Check database status: oradba_dbctl.sh status --check ${DB_SID}"
    oradba_log INFO "  2. Connect to database: sqlplus / as sysdba"
    oradba_log INFO "  3. Check CDB/PDB status: show pdbs"
    return 0
}

# Execute main
main "$@"
