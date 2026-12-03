#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: oraenv.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.02.11
# Revision...: 0.21.0
# Purpose....: Set Oracle environment for a specific ORACLE_SID
# Notes......: This script sets up the Oracle environment based on the oratab
#              file and hierarchical configuration files. Must be sourced.
#              Usage: source oraenv.sh [ORACLE_SID] [OPTIONS]
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

# Prevent direct execution
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "ERROR: This script must be sourced, not executed directly."
    echo "Usage: source ${0} [ORACLE_SID]"
    exit 1
fi

# Get the directory where this script resides
_ORAENV_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_ORAENV_BASE_DIR="$(dirname "$_ORAENV_SCRIPT_DIR")"

# Set ORADBA_PREFIX for configuration loading (kept for compatibility)
export ORADBA_PREFIX="${_ORAENV_BASE_DIR}"
export ORADBA_BASE="${ORADBA_BASE:-${ORADBA_PREFIX}}"
export ORADBA_CONFIG_DIR="${ORADBA_BASE}/etc"

# Source common library first (provides load_config function)
if [[ -f "${_ORAENV_BASE_DIR}/lib/oradba_common.sh" ]]; then
    source "${_ORAENV_BASE_DIR}/lib/oradba_common.sh"
else
    echo "ERROR: Cannot find common library at ${_ORAENV_BASE_DIR}/lib/oradba_common.sh"
    return 1
fi

# Source registry API (Phase 1 - provides unified installation access)
if [[ -f "${_ORAENV_BASE_DIR}/lib/oradba_registry.sh" ]]; then
    # shellcheck source=/dev/null
    source "${_ORAENV_BASE_DIR}/lib/oradba_registry.sh"
fi

# Load core configuration (provides base settings for oratab, paths, etc.)
# Note: Full hierarchical config (including SID-specific) is loaded after setting ORACLE_SID
# Use load_config_file from oradba_common.sh for unified config loading
if ! load_config_file "${ORADBA_CONFIG_DIR}/oradba_core.conf" "true"; then
    return 1
fi

# Load local configuration (created during installation, contains coexistence mode)
load_config_file "${ORADBA_CONFIG_DIR}/oradba_local.conf"

# Dynamic BasEnv coexistence detection (Step 2 of issue #93)
# Auto-set minimal coexist mode when BasEnv is active but not yet configured.
# basenv-maximal is never auto-set; user must opt-in via oradba_local.conf.
if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
    if detect_basenv; then
        export ORADBA_COEXIST_MODE="basenv"
        oradba_log DEBUG "BasEnv detected at runtime - coexist mode set to basenv (minimal)"
    fi
fi

# Set ORATAB_FILE dynamically if not already set
if [[ -z "${ORATAB_FILE:-}" ]]; then
    ORATAB_FILE="$(get_oratab_path)"
    export ORATAB_FILE
fi

# Source database functions library (optional, only if available)
if [[ -f "${_ORAENV_BASE_DIR}/lib/oradba_db_functions.sh" ]]; then
    source "${_ORAENV_BASE_DIR}/lib/oradba_db_functions.sh"
fi

# Source extension system library (optional, only if enabled)
if [[ "${ORADBA_AUTO_DISCOVER_EXTENSIONS:-}" == "true" ]] && [[ -f "${_ORAENV_BASE_DIR}/lib/extensions.sh" ]]; then
    source "${_ORAENV_BASE_DIR}/lib/extensions.sh"
    oradba_log DEBUG "Extension system library loaded (extensions.sh sourced)"
elif [[ "${ORADBA_AUTO_DISCOVER_EXTENSIONS:-}" != "true" ]]; then
    oradba_log DEBUG "Extension discovery disabled (ORADBA_AUTO_DISCOVER_EXTENSIONS=${ORADBA_AUTO_DISCOVER_EXTENSIONS})"
elif [[ ! -f "${_ORAENV_BASE_DIR}/lib/extensions.sh" ]]; then
    oradba_log DEBUG "Extension system library not found: ${_ORAENV_BASE_DIR}/lib/extensions.sh"
fi

# Lazy-loading of phase libraries is handled by _oraenv_ensure_lib() below.
# Do NOT source oradba_env_parser/builder/validator/config here (CF-014).
export ORADBA_BASE="${_ORAENV_BASE_DIR}"

# Global variables - declared at script level so they persist across functions
# shellcheck disable=SC2034  # Used across functions in _oraenv_parse_args and _oraenv_main
SHOW_ENV=true
SHOW_STATUS=false
ORAENV_STATUS_ONLY=false
ORAENV_INTERACTIVE=true
ORAENV_FAST_SILENT=false
REQUESTED_SID=""

# Optional startup profiling (disabled by default)
_ORAENV_PROFILE_ENABLED=false
_ORAENV_PROFILE_START_MS=0
_ORAENV_PROFILE_LAST_MS=0

# ------------------------------------------------------------------------------
# Function: _oraenv_ensure_lib
# Purpose.: Source a library file exactly once, guarded by a loaded flag.
# Args....: $1 - flag variable name (e.g. _ORAENV_ENV_PARSER_LOADED)
#           $2 - library file path
# Returns.: 0 on success, 1 if file not found
# Notes...: Called lazily from the function that first needs the library.
# ------------------------------------------------------------------------------
_oraenv_ensure_lib() {
    local _flag="$1"
    local _lib="$2"
    [[ -n "${!_flag:-}" ]] && return 0
    if [[ -f "${_lib}" ]]; then
        # shellcheck source=/dev/null
        source "${_lib}"
        declare -g "${_flag}=1"
        return 0
    fi
    return 1
}

# ------------------------------------------------------------------------------
# Function: _oradba_path_contains
# Purpose.: Check whether a directory is present in a colon-separated path variable
# Args....: $1 - Directory to search for
#           $2 - Name of the path variable to inspect (default: PATH)
# Returns.: 0 if directory is found in the path variable, 1 otherwise
# Output..: None
# Notes...: Uses indirect variable expansion (${!pathvar}) to avoid subshells.
#           Used by SQLPATH guard in basenv coexistence mode.
# ------------------------------------------------------------------------------
_oradba_path_contains() {
    local dir="$1" pathvar="${2:-PATH}"
    [[ ":${!pathvar:-}:" == *":${dir}:"* ]]
}

# ------------------------------------------------------------------------------
# Function: _oraenv_now_ms
# Purpose.: Get current timestamp in milliseconds (portable fallback chain)
# Args....: None
# Returns.: 0 on success
# Output..: Milliseconds since epoch
# Notes...: Uses python3 first, then perl Time::HiRes, then date seconds fallback
# ------------------------------------------------------------------------------
_oraenv_now_ms() {
    if command -v python3 &> /dev/null; then
        python3 -c 'import time; print(int(time.time() * 1000))' 2> /dev/null && return 0
    fi

    if command -v perl &> /dev/null; then
        perl -MTime::HiRes=time -e 'print int(time()*1000)' 2> /dev/null && return 0
    fi

    # Coarse fallback (seconds -> milliseconds)
    echo "$(($(date +%s) * 1000))"
}

# ------------------------------------------------------------------------------
# Function: _oraenv_profile_start
# Purpose.: Initialize startup profiling if enabled
# Args....: None
# Returns.: 0 always
# Output..: Optional profile header to stderr
# ------------------------------------------------------------------------------
_oraenv_profile_start() {
    if [[ "${ORADBA_PROFILE_STARTUP:-false}" == "true" ]]; then
        _ORAENV_PROFILE_ENABLED=true
        _ORAENV_PROFILE_START_MS="$(_oraenv_now_ms)"
        _ORAENV_PROFILE_LAST_MS="${_ORAENV_PROFILE_START_MS}"
        echo "[PROFILE] oraenv startup profiling enabled" >&2
    fi
    return 0
}

# ------------------------------------------------------------------------------
# Function: _oraenv_profile_mark
# Purpose.: Record elapsed startup time for a named phase
# Args....: $1 - Phase label
# Returns.: 0 always
# Output..: Profile timing line to stderr when enabled
# ------------------------------------------------------------------------------
_oraenv_profile_mark() {
    local label="$1"
    [[ "${_ORAENV_PROFILE_ENABLED}" != "true" ]] && return 0

    local now_ms
    now_ms="$(_oraenv_now_ms)"

    local delta_ms=$((now_ms - _ORAENV_PROFILE_LAST_MS))
    local total_ms=$((now_ms - _ORAENV_PROFILE_START_MS))

    printf '[PROFILE] +%6d ms  total=%6d ms  %s\n' "${delta_ms}" "${total_ms}" "${label}" >&2
    _ORAENV_PROFILE_LAST_MS="${now_ms}"
    return 0
}

# ------------------------------------------------------------------------------
# Function: _oraenv_profile_dump_effective_flags
# Purpose.: Print effective startup-related flags when profiling is enabled
# Args....: None
# Returns.: 0 always
# Output..: One profile line with key effective flag values
# ------------------------------------------------------------------------------
_oraenv_profile_dump_effective_flags() {
    [[ "${_ORAENV_PROFILE_ENABLED}" != "true" ]] && return 0

    printf '[PROFILE] flags: AUTO_CREATE_SID_CONFIG=%s AUTO_DISCOVER_ORATAB=%s AUTO_DISCOVER_PRODUCTS=%s AUTO_DISCOVER_INSTANCES=%s AUTO_DISCOVER_EXTENSIONS=%s LOAD_ALIASES=%s LOAD_ALIASES_IN_SILENT=%s CONFIGURE_SQLPATH=%s CONFIGURE_SQLPATH_IN_SILENT=%s FAST_SILENT=%s\n' \
        "${ORADBA_AUTO_CREATE_SID_CONFIG:-unset}" \
        "${ORADBA_AUTO_DISCOVER_ORATAB:-unset}" \
        "${ORADBA_AUTO_DISCOVER_PRODUCTS:-unset}" \
        "${ORADBA_AUTO_DISCOVER_INSTANCES:-unset}" \
        "${ORADBA_AUTO_DISCOVER_EXTENSIONS:-unset}" \
        "${ORADBA_LOAD_ALIASES:-unset}" \
        "${ORADBA_LOAD_ALIASES_IN_SILENT:-unset}" \
        "${ORADBA_CONFIGURE_SQLPATH:-unset}" \
        "${ORADBA_CONFIGURE_SQLPATH_IN_SILENT:-unset}" \
        "${ORAENV_FAST_SILENT:-false}" >&2
    return 0
}

# ------------------------------------------------------------------------------
# Function: _oraenv_parse_args
# Purpose.: Parse command line arguments for oraenv.sh
# Args....: $@ - All command line arguments
# Returns.: 0 on success, 1 on error
# Output..: Sets global variables: REQUESTED_SID, SHOW_ENV, SHOW_STATUS,
#           ORAENV_INTERACTIVE, ORAENV_STATUS_ONLY
# Notes...: Detects TTY for interactive mode, processes --silent, --fast-silent,
#           --status, --force, and --help flags
# ------------------------------------------------------------------------------
_oraenv_parse_args() {
    # shellcheck disable=SC2034  # Reserved for future use
    local force_mode=false

    # Detect if running in interactive mode (with TTY)
    if [[ -t 0 ]]; then
        ORAENV_INTERACTIVE=true
        # shellcheck disable=SC2034  # Global variables used in _oraenv_main
        SHOW_STATUS=true # Default to showing status in interactive mode
        # shellcheck disable=SC2034  # Global variables used in _oraenv_main
        SHOW_ENV=true # Show environment info
    else
        ORAENV_INTERACTIVE=false
        # shellcheck disable=SC2034  # Global variables used in _oraenv_main
        SHOW_STATUS=false # Default to silent in non-interactive mode
        # shellcheck disable=SC2034  # Global variables used in _oraenv_main
        SHOW_ENV=false
    fi

    ORAENV_STATUS_ONLY=false # Flag for --status option

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -f | --force)
                # shellcheck disable=SC2034  # Reserved for future use
                force_mode=true
                shift
                ;;
            -s | --silent)
                ORAENV_INTERACTIVE=false
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                SHOW_STATUS=false
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                SHOW_ENV=false
                shift
                ;;
            --fast-silent)
                ORAENV_INTERACTIVE=false
                ORAENV_FAST_SILENT=true
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                SHOW_STATUS=false
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                SHOW_ENV=false
                shift
                ;;
            --status)
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                SHOW_STATUS=true
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                SHOW_ENV=false
                # shellcheck disable=SC2034  # Global variables used in _oraenv_main
                ORAENV_STATUS_ONLY=true
                shift
                ;;
            -h | --help)
                _oraenv_usage
                return 1
                ;;
            -*)
                oradba_log ERROR "Unknown option: $1"
                _oraenv_usage
                return 1
                ;;
            *)
                if [[ -z "$REQUESTED_SID" ]]; then
                    REQUESTED_SID="$1"
                else
                    oradba_log ERROR "Multiple SIDs provided"
                    return 1
                fi
                shift
                ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# Function: _oraenv_usage
# Purpose.: Display usage information for oraenv.sh
# Args....: None
# Returns.: None (outputs to stderr)
# Output..: Usage message with arguments, options, examples, and environment
#           variable documentation
# Notes...: Output goes to stderr so it's visible when script is sourced
# ------------------------------------------------------------------------------
_oraenv_usage() {
    # Output to stderr so it's visible when sourced
    cat >&2 << EOF
Usage: source oraenv.sh [NAME] [OPTIONS]

Set Oracle environment for a database SID or Oracle Home.

Arguments:
  NAME                Database SID or Oracle Home name (optional)

Options:
  -s, --silent        Silent mode: no prompts, no status display
    --fast-silent       Silent mode + skip aliases and SQLPATH setup for faster login
  --status            Force showing detailed database status
  -f, --force         Force environment setup even if validation fails
  -h, --help          Display this help message

Behavior:
  Interactive (TTY): 
    - With NAME: Sets environment and shows database status (for SIDs)
    - Without NAME: Prompts for selection from SIDs and Oracle Homes
  
  Non-interactive (no TTY) or --silent:
    - With NAME: Sets environment silently
    - Without NAME: Uses first entry (Oracle Home or SID) silently

    Fast silent (--fast-silent):
        - Same behavior as --silent
        - Also skips alias generation and SQLPATH configuration during startup
        - Best for login/profile performance; use normal mode for full interactive setup

Examples:
  source oraenv.sh FREE              # Database SID: with status
  source oraenv.sh OUD12             # Oracle Home: silent setup
  source oraenv.sh FREE --silent     # Silent: no status
  source oraenv.sh                   # Interactive: prompt for selection
  echo "..." | source oraenv.sh      # Non-interactive: first entry, silent

Environment Variables:
  ORADBA_ORATAB      Override oratab file location (highest priority)
  ORATAB_FILE        Path to oratab file (default: auto-detected)
  ORACLE_BASE        Oracle base directory
  TNS_ADMIN          TNS configuration directory

  oratab Priority:
    1. \$ORADBA_ORATAB (explicit override)
    2. /etc/oratab (system default)
    3. /var/opt/oracle/oratab (Solaris/AIX)
    4. \${ORADBA_BASE}/etc/oratab (temporary for pre-Oracle)
    5. \${HOME}/.oratab (user fallback)

EOF
}

# ------------------------------------------------------------------------------
# Function: _oraenv_find_oratab
# Purpose.: Locate the oratab file using standard search paths
# Args....: None
# Returns.: 0 on success (oratab found), 1 on error (not found)
# Output..: Echoes path to oratab file if found
# Notes...: Checks ORATAB_FILE variable first, then uses get_oratab_path(),
#           finally falls back to ORATAB_ALTERNATIVES array. Sets ORATAB_FILE
#           environment variable when found.
# ------------------------------------------------------------------------------
_oraenv_find_oratab() {
    # Check if ORATAB_FILE is set and exists
    if [[ -n "${ORATAB_FILE:-}" ]] && [[ -f "${ORATAB_FILE:-}" ]]; then
        echo "${ORATAB_FILE}"
        return 0
    fi

    # Use centralized get_oratab_path() function if available
    if type get_oratab_path &> /dev/null; then
        local oratab_path
        oratab_path=$(get_oratab_path)
        if [[ -f "$oratab_path" ]]; then
            echo "$oratab_path"
            return 0
        fi
    fi

    # Fallback: Check alternative locations
    for oratab in "${ORATAB_ALTERNATIVES[@]}"; do
        if [[ -f "$oratab" ]]; then
            echo "$oratab"
            return 0
        fi
    done

    oradba_log ERROR "No oratab file found"
    return 1
}

# ------------------------------------------------------------------------------
# Function: _oraenv_gather_available_entries
# Purpose.: Gather available database SIDs and Oracle Homes from registry
# Args....: $1 - Path to oratab file
#           $2 - Name reference to SIDs array
#           $3 - Name reference to Homes array
# Returns.: 0 on success, 1 if no entries found
# Output..: Populates referenced arrays with available entries
# Notes...: Uses registry API (Phase 1) first, falls back to auto-discovery
#           if enabled. Separates database SIDs from non-database Oracle Homes.
# ------------------------------------------------------------------------------
_oraenv_gather_available_entries() {
    local oratab_file="$1"
    local sids_var="$2"
    local homes_var="$3"
    local sids_count=0
    local homes_count=0

    # Bind namerefs to the caller-provided array variables (Bash 4.3+).
    # Replaces the previous eval-based array manipulation, which let crafted
    # oratab/registry fields break out of the quoting.
    local -n _sids_ref="${sids_var}"
    local -n _homes_ref="${homes_var}"

    # Initialize output arrays
    _sids_ref=()
    _homes_ref=()

    # Try registry API first (Phase 1)
    if type -t oradba_registry_get_databases &> /dev/null; then
        # Get database SIDs from registry
        while IFS= read -r sid; do
            [[ -z "${sid}" ]] && continue
            if [[ ! "${sid}" =~ ^[A-Za-z0-9_.+-]+$ ]]; then
                oradba_log WARN "Skipping entry with invalid SID characters: ${sid}"
                continue
            fi
            _sids_ref+=("${sid}")
        done < <(oradba_registry_get_databases 2> /dev/null | cut -d'|' -f2)

        # Get non-database homes from registry
        local all_entries
        all_entries=$(oradba_registry_get_all 2> /dev/null)
        if [[ -n "${all_entries}" ]]; then
            while IFS='|' read -r ptype name home version flags order alias desc; do
                # Skip database types (already in sids)
                [[ "${ptype}" == "database" ]] && continue
                if [[ ! "${name}" =~ ^[A-Za-z0-9_.+-]+$ ]]; then
                    oradba_log WARN "Skipping entry with invalid home name characters: ${name}"
                    continue
                fi
                _homes_ref+=("${name}")
            done <<< "${all_entries}"
        fi
    fi

    sids_count=${#_sids_ref[@]}
    homes_count=${#_homes_ref[@]}
    local total_entries=$((sids_count + homes_count))

    # If no non-database homes are registered, try product discovery
    if [[ ${homes_count} -eq 0 ]] && [[ "${ORADBA_AUTO_DISCOVER_PRODUCTS:-false}" == "true" ]] && [[ -x "${_ORAENV_BASE_DIR}/bin/oradba_homes.sh" ]]; then
        oradba_log INFO "Auto-discovering all Oracle products (db, datasafe, java, iclient, oud)..."
        "${_ORAENV_BASE_DIR}/bin/oradba_homes.sh" discover --auto-add --silent 2>&1 | grep -v "^$" | while read -r line; do
            oradba_log INFO "  $line"
        done

        # Refresh homes list after product discovery
        _homes_ref=()
        if command -v oradba_registry_get_all &> /dev/null; then
            local all_entries
            all_entries=$(oradba_registry_get_all 2> /dev/null)
            if [[ -n "${all_entries}" ]]; then
                while IFS='|' read -r ptype name home version flags order alias desc; do
                    [[ "${ptype}" == "database" ]] && continue # Skip database types
                    if [[ ! "${name}" =~ ^[A-Za-z0-9_.+-]+$ ]]; then
                        oradba_log WARN "Skipping entry with invalid home name characters: ${name}"
                        continue
                    fi
                    _homes_ref+=("${name}")
                done <<< "${all_entries}"
            fi
        fi

        sids_count=${#_sids_ref[@]}
        homes_count=${#_homes_ref[@]}
        total_entries=$((sids_count + homes_count))
    fi

    # If no entries found, try auto-discovery
    if [[ $total_entries -eq 0 ]]; then
        # Try auto-discovery for running instances
        if [[ "${ORADBA_AUTO_DISCOVER_INSTANCES:-true}" == "true" ]] && command -v discover_running_oracle_instances &> /dev/null; then
            local discovered_oratab
            discovered_oratab=$(discover_running_oracle_instances 2> /dev/null)

            if [[ -n "$discovered_oratab" ]]; then
                oradba_log INFO "Auto-discovered running Oracle instances (not in oratab)"

                # Extract SIDs from discovered entries (filter empty lines)
                _sids_ref=()
                while IFS=: read -r sid _; do
                    [[ -z "${sid}" ]] && continue
                    if [[ ! "${sid}" =~ ^[A-Za-z0-9_.+-]+$ ]]; then
                        oradba_log WARN "Skipping entry with invalid SID characters: ${sid}"
                        continue
                    fi
                    _sids_ref+=("${sid}")
                done <<< "$discovered_oratab"
            fi
        fi

        # Try oratab auto-discovery (database homes from /etc/oratab)
        if [[ "${ORADBA_AUTO_DISCOVER_ORATAB:-false}" == "true" ]] && command -v auto_discover_oracle_homes &> /dev/null; then
            oradba_log INFO "Auto-discovering database homes from oratab..."
            auto_discover_oracle_homes "${ORADBA_DISCOVERY_PATHS}" "true" # silent mode

            # Refresh homes list after discovery
            _homes_ref=()
            if command -v oradba_registry_get_all &> /dev/null; then
                local all_entries
                all_entries=$(oradba_registry_get_all 2> /dev/null)
                if [[ -n "${all_entries}" ]]; then
                    while IFS='|' read -r ptype name home version flags order alias desc; do
                        [[ "${ptype}" == "database" ]] && continue # Skip database types
                        if [[ ! "${name}" =~ ^[A-Za-z0-9_.+-]+$ ]]; then
                            oradba_log WARN "Skipping entry with invalid home name characters: ${name}"
                            continue
                        fi
                        _homes_ref+=("${name}")
                    done <<< "${all_entries}"
                fi
            fi
        fi

        # Try product discovery (all Oracle products: db, datasafe, java, iclient, oud)
        if [[ "${ORADBA_AUTO_DISCOVER_PRODUCTS:-false}" == "true" ]] && [[ -x "${_ORAENV_BASE_DIR}/bin/oradba_homes.sh" ]]; then
            oradba_log INFO "Auto-discovering all Oracle products (db, datasafe, java, iclient, oud)..."
            "${_ORAENV_BASE_DIR}/bin/oradba_homes.sh" discover --auto-add --silent 2>&1 | grep -v "^$" | while read -r line; do
                oradba_log INFO "  $line"
            done

            # Refresh homes list after product discovery
            _homes_ref=()
            if command -v oradba_registry_get_all &> /dev/null; then
                local all_entries
                all_entries=$(oradba_registry_get_all 2> /dev/null)
                if [[ -n "${all_entries}" ]]; then
                    while IFS='|' read -r ptype name home version flags order alias desc; do
                        [[ "${ptype}" == "database" ]] && continue # Skip database types
                        if [[ ! "${name}" =~ ^[A-Za-z0-9_.+-]+$ ]]; then
                            oradba_log WARN "Skipping entry with invalid home name characters: ${name}"
                            continue
                        fi
                        _homes_ref+=("${name}")
                    done <<< "${all_entries}"
                fi
            fi
        fi

        # Check if any entries were found after auto-discovery
        sids_count=${#_sids_ref[@]}
        homes_count=${#_homes_ref[@]}
        total_entries=$((sids_count + homes_count))
        if [[ $total_entries -eq 0 ]]; then
            oradba_log ERROR "No Oracle instances or homes found"
            return 1
        fi
    fi

    return 0
}

# ------------------------------------------------------------------------------
# Function: _oraenv_display_selection_menu
# Purpose.: Display interactive selection menu for SIDs and Oracle Homes
# Args....: $1 - Name reference to SIDs array
#           $2 - Name reference to Homes array
# Returns.: None (outputs to stderr)
# Output..: Formatted menu with numbered entries showing Oracle Homes (with type)
#           and Database SIDs. Menu is output to stderr for interactive prompting.
# Notes...: Oracle Homes are listed first, then database SIDs. Each entry is
#           numbered sequentially for user selection.
# ------------------------------------------------------------------------------
_oraenv_display_selection_menu() {
    local sids_var="$1"
    local homes_var="$2"
    local -n sids_ref="${sids_var}"
    local -n homes_ref="${homes_var}"

    # Display list to stderr so it appears before the prompt
    {
        echo ""
        echo "Available Oracle instances and homes:"
        echo "========================================"

        local counter=1

        # Display Oracle Homes first (if any)
        if [[ ${#homes_ref[@]} -gt 0 ]]; then
            echo ""
            echo "Oracle Homes:"
            for home in "${homes_ref[@]}"; do
                local home_type=""
                if command -v get_oracle_home_type &> /dev/null; then
                    home_type=$(get_oracle_home_type "$home" 2> /dev/null || echo "")
                fi
                printf "  [%d] %-20s (%s)\n" "$counter" "$home" "${home_type}"
                counter=$((counter + 1))
            done
        fi

        # Display Database SIDs
        if [[ ${#sids_ref[@]} -gt 0 ]]; then
            echo ""
            echo "Database SIDs:"
            for sid in "${sids_ref[@]}"; do
                printf "  [%d] %s\n" "$counter" "$sid"
                counter=$((counter + 1))
            done
        fi
        echo ""
    } >&2
}

# ------------------------------------------------------------------------------
# Function: _oraenv_parse_user_selection
# Purpose.: Parse and validate user selection from interactive prompt
# Args....: $1 - User selection (number or name)
#           $2 - Total number of available entries
#           $3 - Name reference to SIDs array
#           $4 - Name reference to Homes array
# Returns.: 0 on success, 1 if no selection made
# Output..: Echoes selected SID or Oracle Home name
# Notes...: Accepts either numeric selection (1-N) or direct name entry.
#           Numeric selection maps to arrays (Homes first, then SIDs).
# ------------------------------------------------------------------------------
_oraenv_parse_user_selection() {
    local selection="$1"
    local total_entries="$2"
    local sids_var="$3"
    local homes_var="$4"
    local -n sids_ref="${sids_var}"
    local -n homes_ref="${homes_var}"

    # Default to first entry on empty input
    [[ -z "$selection" ]] && selection="1"

    # Check if user entered a number
    if [[ "$selection" =~ ^[0-9]+$ ]] && [[ $selection -ge 1 ]] && [[ $selection -le $total_entries ]]; then
        # User entered a valid number
        local idx=$((selection - 1))
        if [[ $idx -lt ${#homes_ref[@]} ]]; then
            # Selected an Oracle Home
            echo "${homes_ref[$idx]}"
        else
            # Selected a database SID
            local sid_idx=$((idx - ${#homes_ref[@]}))
            echo "${sids_ref[$sid_idx]}"
        fi
    elif [[ -n "$selection" ]]; then
        # User entered a name directly
        echo "$selection"
    else
        oradba_log ERROR "No selection made"
        return 1
    fi
}

# ------------------------------------------------------------------------------
# Function: _oraenv_prompt_sid
# Purpose.: Get SID from user (interactive) or first entry (non-interactive)
# Args....: $1 - Path to oratab file
# Returns.: 0 on success, 1 on error
# Output..: Selected SID or Oracle Home name
# ------------------------------------------------------------------------------
_oraenv_prompt_sid() {
    local oratab_file="$1"

    # Gather available SIDs and Oracle Homes
    local -a sids
    local -a homes

    if ! _oraenv_gather_available_entries "$oratab_file" sids homes; then
        return 1
    fi

    local total_entries=$((${#sids[@]} + ${#homes[@]}))

    # If non-interactive mode, return first entry (SID or Home)
    if [[ "$ORAENV_INTERACTIVE" != "true" ]]; then
        if [[ ${#sids[@]} -gt 0 ]]; then
            echo "${sids[0]}"
        else
            echo "${homes[0]}"
        fi
        return 0
    fi

    # Display selection menu
    _oraenv_display_selection_menu sids homes

    # Prompt for selection
    local selection
    read -rp "Enter name or number [1-${total_entries}] (default: 1): " selection

    # Parse and return user selection
    _oraenv_parse_user_selection "$selection" "$total_entries" sids homes
}

# ------------------------------------------------------------------------------
# Function: _oraenv_apply_path_configs
# Purpose.: Apply Java and client path configurations after environment setup
# Args....: $1 - Product type (DATABASE, DATASAFE, OUD, etc.)
#           $2 - ORACLE_HOME path (optional, for Java auto-detection)
# Returns.: None (modifies PATH, exports JAVA_HOME and ORACLE_CLIENT_HOME)
# Output..: Applies Java and client path settings based on user configuration
# Notes...: Should be called AFTER config files are loaded to honor user settings.
#           Handles both ORADBA_JAVA_PATH_FOR_NON_JAVA and
#           ORADBA_CLIENT_PATH_FOR_NON_CLIENT settings.
# ------------------------------------------------------------------------------
_oraenv_apply_path_configs() {
    local product_type="$1"
    local oracle_home="${2:-${ORACLE_HOME}}"

    # Add Java path for products that need it (e.g., DataSafe, OUD, WebLogic)
    # This happens AFTER config files are loaded so user settings are honored
    if command -v oradba_add_java_path &> /dev/null; then
        oradba_add_java_path "${product_type}" "${oracle_home}"
    fi

    # Add client path for non-client products (e.g., DataSafe, OUD, WebLogic)
    if command -v oradba_add_client_path &> /dev/null; then
        oradba_add_client_path "${product_type}"
    fi

    # Final PATH deduplication after all configs and path additions
    if command -v oradba_dedupe_path &> /dev/null; then
        local final_path
        final_path="$(oradba_dedupe_path "$PATH")"
        export PATH="$final_path"
    fi
}

# ------------------------------------------------------------------------------
# Function: _oraenv_handle_oracle_home
# Purpose.: Setup environment for an Oracle Home (non-database installation)
# Args....: $1 - Oracle Home name from oradba_homes.conf
# Returns.: 0 on success, 1 on error
# Output..: Exports ORACLE_HOME, ORACLE_BASE, ORACLE_SID (empty for non-DB),
#           and other Oracle environment variables
# Notes...: Delegates environment construction to oradba_build_environment
#           (oradba_env_builder.sh); falls back to set_oracle_home_environment
#           when env-builder is not loaded. oraenv-specific config loading,
#           TNS_ADMIN, and path configs are applied after environment building.
#           CF-017 / DECISION 1
# ------------------------------------------------------------------------------
_oraenv_handle_oracle_home() {
    local requested_sid="$1"
    _oraenv_ensure_lib _ORAENV_ENV_BUILDER_LOADED "${_ORAENV_BASE_DIR}/lib/oradba_env_builder.sh"

    oradba_log DEBUG "Setting environment for Oracle Home: $requested_sid"

    # Resolve home name to its actual path before calling oradba_build_environment.
    # oradba_build_environment handles directory paths reliably; name-based lookup
    # inside that function may use a different homes-file resolver. parse_oracle_home
    # is already proven to work at this point (is_oracle_home called it successfully).
    local _build_target="$requested_sid"
    if command -v parse_oracle_home &> /dev/null; then
        local _home_info
        _home_info=$(parse_oracle_home "$requested_sid" 2> /dev/null)
        if [[ -n "$_home_info" ]]; then
            local _ohname _ohpath
            read -r _ohname _ohpath _ <<< "$_home_info"
            if [[ -n "$_ohpath" && -d "$_ohpath" ]]; then
                _build_target="$_ohpath"
                oradba_log DEBUG "Resolved home '$requested_sid' -> '$_build_target'"
            fi
        fi
    fi

    # Unset previous Oracle environment
    _oraenv_unset_old_env

    # Build Oracle Home environment - prefer oradba_build_environment (env-builder)
    # and fall back to set_oracle_home_environment when env-builder is not loaded.
    if command -v oradba_build_environment &> /dev/null; then
        # CF-017 / DECISION 1: delegate to oradba_env_builder
        if ! oradba_build_environment "$_build_target"; then
            oradba_log ERROR "Failed to build Oracle Home environment for: $requested_sid"
            return 1
        fi
        _oraenv_profile_mark "oradba_build_environment"
    elif command -v set_oracle_home_environment &> /dev/null; then
        # Fallback: legacy env-builder path
        # Defer expensive Java/client path helper work until after config is loaded
        # (so helper settings from config are applied only once)
        if ! set_oracle_home_environment "$requested_sid" "" "true"; then
            oradba_log ERROR "Failed to set Oracle Home environment for: $requested_sid"
            return 1
        fi
        _oraenv_profile_mark "set_oracle_home_environment"
    else
        oradba_log ERROR "Oracle Homes functions not available"
        return 1
    fi

    if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
        # Set ORACLE_SID to empty for non-database homes
        export ORACLE_SID=""

        # Set ORACLE_BASE if not already set
        if [[ -z "${ORACLE_BASE:-}" ]]; then
            local derived_base
            derived_base="$(derive_oracle_base "$ORACLE_HOME")"
            export ORACLE_BASE="${derived_base}"
        fi
    else
        oradba_log DEBUG "basenv coexist: skipping ORACLE_SID/ORACLE_BASE assignment (BasEnv owns Oracle vars)"
    fi

    # Load hierarchical configuration and extensions for this Oracle Home
    # This allows ORADBA_TNS_ADMIN to be set from config files
    oradba_log DEBUG "LD_LIBRARY_PATH before load_config: ${LD_LIBRARY_PATH:-<empty>}"
    _oraenv_load_configurations "$requested_sid"
    _oraenv_profile_mark "load_configurations_oracle_home"
    oradba_log DEBUG "LD_LIBRARY_PATH after load_config: ${LD_LIBRARY_PATH:-<empty>}"

    # Get product type for TNS_ADMIN and path configurations
    local product_type
    product_type=$(get_oracle_home_type "$requested_sid" 2> /dev/null || echo "unknown")

    if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
        # Set TNS_ADMIN based on product type
        if [[ "${product_type}" == "datasafe" ]]; then
            # DataSafe MUST use its own TNS_ADMIN - cannot share with other connectors
            # Load and call plugin_set_environment
            local plugin_file="${ORADBA_BASE}/lib/plugins/datasafe_plugin.sh"
            if [[ -f "${plugin_file}" ]]; then
                if ! type -t plugin_set_environment &> /dev/null; then
                    # shellcheck source=/dev/null
                    source "${plugin_file}"
                fi
                if type -t plugin_set_environment &> /dev/null; then
                    # For Oracle Homes, ORACLE_HOME is already set correctly
                    # Need to determine base path for plugin_set_environment
                    local base_path="${ORACLE_HOME}"
                    # If ORACLE_HOME ends with oracle_cman_home, use parent as base
                    if [[ "${ORACLE_HOME:-}" =~ /oracle_cman_home$ ]]; then
                        base_path="${ORACLE_HOME%/oracle_cman_home}"
                    fi
                    plugin_set_environment "${base_path}"
                    oradba_log DEBUG "DataSafe TNS_ADMIN set via plugin: ${TNS_ADMIN}"
                fi
            fi
        else
            _oraenv_apply_tns_admin "${product_type}"
        fi
        _oraenv_profile_mark "apply_tns_admin"

        # Set NLS_LANG if not set
        export NLS_LANG="${NLS_LANG:-AMERICAN_AMERICA.AL32UTF8}"
    else
        oradba_log DEBUG "basenv coexist: skipping TNS_ADMIN/NLS_LANG assignment (BasEnv owns Oracle vars)"
    fi

    # Apply Java/client path configurations
    _oraenv_apply_path_configs "${product_type}" "${ORACLE_HOME}"
    _oraenv_profile_mark "apply_path_configs"

    oradba_log DEBUG "Oracle Home environment set: $requested_sid"
    oradba_log DEBUG "ORACLE_HOME: $ORACLE_HOME"
    oradba_log DEBUG "Product Type: ${product_type}"

    return 0
}

# ------------------------------------------------------------------------------
# Function: _oraenv_lookup_oratab_entry
# Purpose.: Lookup database entry from registry or oratab file
# Args....: $1 - Requested SID name
#           $2 - Path to oratab file
# Returns.: None (outputs via echo)
# Output..: Echoes oratab entry in format "SID:HOME:FLAGS" if found, empty if not
# Notes...: Uses registry API (Phase 1) first via oradba_registry_get_by_name(),
#           falls back to direct oratab parsing with parse_oratab(). Converts
#           registry format to oratab format for compatibility.
# ------------------------------------------------------------------------------
_oraenv_lookup_oratab_entry() {
    local requested_sid="$1"
    local oratab_file="$2"
    local oratab_entry=""

    # Try registry API first (Phase 1)
    if type -t oradba_registry_get_by_name &> /dev/null; then
        local registry_entry
        registry_entry=$(oradba_registry_get_by_name "$requested_sid" 2> /dev/null)

        if [[ -n "${registry_entry}" ]]; then
            # Parse registry format: type|name|home|version|flags|order|alias|desc
            local ptype name home flags
            local version order alias desc
            # shellcheck disable=SC2034  # version, order, alias, desc intentionally unused
            IFS='|' read -r ptype name home version flags order alias desc <<< "${registry_entry}"
            # Convert to oratab format for compatibility: sid:home:flags
            oratab_entry="${name}:${home}:${flags}"
            oradba_log DEBUG "Found entry in registry: ${requested_sid} -> ${home}"
        fi
    fi

    # Fallback to direct oratab parsing if registry didn't find it
    if [[ -z "${oratab_entry}" ]]; then
        oratab_entry=$(parse_oratab "$requested_sid" "$oratab_file")
    fi

    echo "${oratab_entry}"
}

# ------------------------------------------------------------------------------
# Function: _oraenv_auto_discover_instances
# Purpose.: Auto-discover running Oracle instances when oratab is empty
# Args....: $1 - Requested SID name (optional, for targeted discovery)
#           $2 - Path to oratab file
# Returns.: None (outputs via echo)
# Output..: Echoes discovered oratab entry in format "SID:HOME:FLAGS"
# Notes...: Only runs if ORADBA_AUTO_DISCOVER_INSTANCES=true and oratab is empty.
#           Uses discover_running_oracle_instances() to find running processes.
#           Case-insensitive SID matching with awk. Optionally persists discoveries
#           to oratab via persist_discovered_instances().
# ------------------------------------------------------------------------------
_oraenv_auto_discover_instances() {
    local requested_sid="$1"
    local oratab_file="$2"
    local oratab_entry=""

    # Check if auto-discovery is enabled
    if [[ "${ORADBA_AUTO_DISCOVER_INSTANCES:-true}" != "true" ]]; then
        return 1
    fi

    # Check if oratab is empty
    local entry_count
    entry_count=$(grep -cv "^#\|^[[:space:]]*$" "$oratab_file" 2> /dev/null) || entry_count=0

    if [[ "$entry_count" -ne 0 ]]; then
        return 1
    fi

    # Attempt discovery
    local discovered_oratab
    discovered_oratab=$(discover_running_oracle_instances 2> /dev/null)

    if [[ -z "$discovered_oratab" ]]; then
        return 1
    fi

    oradba_log INFO "Auto-discovered running Oracle instances (not in oratab)"

    # Persist discovered instances to oratab
    if command -v persist_discovered_instances &> /dev/null; then
        persist_discovered_instances "$discovered_oratab" "$oratab_file"
    else
        oradba_log INFO "These are temporary entries - add them to $oratab_file if needed"
    fi

    # If no SID was requested, use first discovered instance
    if [[ -z "$requested_sid" ]]; then
        oratab_entry=$(echo "$discovered_oratab" | head -n1)
        oradba_log INFO "Auto-selecting first discovered instance: ${oratab_entry%%:*}"
    else
        # Try to find requested SID in discovered instances (case-insensitive)
        local _oratab_line _first_field
        oratab_entry=""
        while IFS= read -r _oratab_line; do
            _first_field="${_oratab_line%%:*}"
            if [[ "${_first_field,,}" == "${requested_sid,,}" ]]; then
                oratab_entry="${_oratab_line}"
                break
            fi
        done <<< "${discovered_oratab}"

        if [[ -z "$oratab_entry" ]]; then
            oradba_log DEBUG "SID '$requested_sid' not found in discovered instances"
            oradba_log DEBUG "Discovered entries: $discovered_oratab"
        else
            oradba_log INFO "Found discovered instance: ${oratab_entry%%:*}"
        fi
    fi

    echo "${oratab_entry}"
}

# ------------------------------------------------------------------------------
# Function: _oraenv_apply_product_adjustments
# Purpose.: Apply product-specific path adjustments (e.g., DataSafe plugin)
# Args....: $1 - Oracle Home path from oratab
# Returns.: None (outputs via echo)
# Output..: Echoes "adjusted_home|datasafe_install_dir" pipe-delimited values
# Notes...: Detects DataSafe installations by oracle_cman_home subdirectory,
#           sources datasafe_plugin.sh, and calls plugin_adjust_environment().
#           Returns original path if no adjustments needed. Plugin system allows
#           extensible product-specific environment handling.
# ------------------------------------------------------------------------------
_oraenv_apply_product_adjustments() {
    local oracle_home="$1"
    local adjusted_home="${oracle_home}"
    local datasafe_install_dir=""

    # Check if this is a DataSafe installation using plugin
    if [[ -d "${oracle_home}/oracle_cman_home" ]]; then
        local plugin_file="${ORADBA_BASE}/lib/plugins/datasafe_plugin.sh"
        if [[ -f "${plugin_file}" ]]; then
            # shellcheck source=/dev/null
            source "${plugin_file}"
            datasafe_install_dir="${oracle_home}"
            adjusted_home=$(plugin_adjust_environment "${oracle_home}")
            oradba_log DEBUG "DataSafe detected: ORACLE_HOME adjusted via plugin"
        fi
    fi

    # Output: adjusted_home|datasafe_install_dir
    echo "${adjusted_home}|${datasafe_install_dir}"
}

# ------------------------------------------------------------------------------
# Function: _oraenv_apply_tns_admin
# Purpose.: Set TNS_ADMIN for non-DataSafe products
# Args....: $1 - Product type
# Returns.: 0 on success
# Output..: None (exports TNS_ADMIN)
# Notes...: Uses ORADBA_TNS_ADMIN if configured, otherwise defaults to
#           ORACLE_BASE/network/admin or ORACLE_HOME/network/admin.
# ------------------------------------------------------------------------------
_oraenv_apply_tns_admin() {
    local product_type="$1"

    if [[ "${product_type}" == "datasafe" ]]; then
        return 0
    fi

    # In basenv coexist mode BasEnv owns TNS_ADMIN — skip all assignment
    if [[ "${ORADBA_COEXIST_MODE:-standalone}" == "basenv"* ]]; then
        oradba_log DEBUG "basenv coexist: skipping TNS_ADMIN assignment in _oraenv_apply_tns_admin"
        return 0
    fi

    unset TNS_ADMIN

    if [[ -n "${ORADBA_TNS_ADMIN:-}" ]]; then
        export TNS_ADMIN="${ORADBA_TNS_ADMIN}"
        oradba_log DEBUG "Using configured TNS_ADMIN: ${TNS_ADMIN}"
    elif [[ -n "${ORACLE_BASE:-}" ]]; then
        export TNS_ADMIN="${ORACLE_BASE}/network/admin"
        oradba_log DEBUG "Using ORACLE_BASE TNS_ADMIN: ${TNS_ADMIN}"
    elif [[ -n "${ORACLE_HOME:-}" ]]; then
        export TNS_ADMIN="${ORACLE_HOME}/network/admin"
        oradba_log DEBUG "Using ORACLE_HOME TNS_ADMIN: ${TNS_ADMIN}"
    fi
}

# ------------------------------------------------------------------------------
# Function: _oraenv_setup_environment_variables
# Purpose.: Setup Oracle environment variables for database instance
# Args....: $1 - Actual SID from oratab (preserves case)
#           $2 - Oracle Home path (after product adjustments)
#           $3 - Complete oratab entry (SID:HOME:FLAGS)
#           $4 - DataSafe install directory (optional, empty if not DataSafe)
# Returns.: None (exports environment variables)
# Output..: Exports ORACLE_SID, ORACLE_HOME, ORACLE_BASE, ORACLE_STARTUP,
#           and optional DataSafe variables (DATASAFE_HOME, DATASAFE_INSTALL_DIR,
#           DATASAFE_CONFIG). Derives ORACLE_BASE if not set.
# Notes...: Uses oradba_set_lib_path() with plugin system for library paths.
#           Startup flag (Y/N) extracted from oratab entry field 3.
# ------------------------------------------------------------------------------
_oraenv_setup_environment_variables() {
    local actual_sid="$1"
    local oracle_home="$2"
    local oratab_entry="$3"
    local datasafe_install_dir="$4"

    # Get product type
    local product_type="database"
    if command -v get_oracle_home_type &> /dev/null; then
        product_type=$(get_oracle_home_type "$actual_sid" 2> /dev/null || echo "database")
    fi
    export ORADBA_CURRENT_HOME_TYPE="${product_type}"

    # Set DataSafe-specific variables if applicable (oradba namespace - not guarded)
    if [[ -n "$datasafe_install_dir" ]]; then
        export DATASAFE_HOME="$oracle_home"
        export DATASAFE_INSTALL_DIR="$datasafe_install_dir"
        if [[ -d "${oracle_home}/config" ]]; then
            export DATASAFE_CONFIG="${oracle_home}/config"
        fi
    fi

    if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
        # Set new environment (use actual SID from oratab to preserve case)
        export ORACLE_SID="$actual_sid"
        export ORACLE_HOME="$oracle_home"

        # Set ORACLE_BASE if not already set
        if [[ -z "${ORACLE_BASE:-}" ]]; then
            local derived_base
            derived_base="$(derive_oracle_base "$ORACLE_HOME")"
            export ORACLE_BASE="${derived_base}"
        fi

        # Clean old Oracle paths before adding new ones
        if command -v oradba_clean_path &> /dev/null; then
            oradba_clean_path
        fi

        # Set library path using plugin system
        if command -v oradba_set_lib_path &> /dev/null; then
            oradba_set_lib_path "$ORACLE_HOME" "$product_type"
        fi

        # Set PATH
        export PATH="${ORACLE_HOME}/bin:${PATH}"

        # Set TNS_ADMIN based on product type
        if [[ "${product_type}" == "datasafe" ]]; then
            # DataSafe MUST use its own TNS_ADMIN - cannot share with other connectors
            # Call plugin_set_environment to set connector-specific TNS_ADMIN
            local plugin_file="${ORADBA_BASE}/lib/plugins/datasafe_plugin.sh"
            if [[ -f "${plugin_file}" ]]; then
                # Plugin already sourced in _oraenv_apply_product_adjustments, but ensure it's loaded
                if ! type -t plugin_set_environment &> /dev/null; then
                    # shellcheck source=/dev/null
                    source "${plugin_file}"
                fi
                if type -t plugin_set_environment &> /dev/null; then
                    # Pass the base path (before adjustment), plugin will handle oracle_cman_home
                    plugin_set_environment "${datasafe_install_dir:-${ORACLE_HOME}}"
                    oradba_log DEBUG "DataSafe TNS_ADMIN set via plugin: ${TNS_ADMIN}"
                fi
            fi
        fi

        # Set NLS_LANG if not set
        export NLS_LANG="${NLS_LANG:-AMERICAN_AMERICA.AL32UTF8}"
    else
        oradba_log DEBUG "basenv coexist: skipping Oracle variable assignment (ORACLE_SID/HOME/BASE/NLS_LANG/PATH/TNS_ADMIN) — BasEnv owns these"
    fi

    # Set startup flag from oratab (always — oradba internal tracking only)
    local startup_flag
    local _oe_rest="${oratab_entry#*:}"
    startup_flag="${_oe_rest#*:}"
    startup_flag="${startup_flag%%:*}"
    export ORACLE_STARTUP="${startup_flag:-N}"
}

# ------------------------------------------------------------------------------
# Function: _oraenv_load_configurations
# Purpose.: Load hierarchical configurations and extensions for environment
# Args....: $1 - SID or Oracle Home name identifier
# Returns.: None (modifies environment)
# Output..: Loads configuration hierarchy: core → standard → customer → default
#           → sid-specific. Configures SQLPATH and loads extensions.
# Notes...: Calls load_config() for hierarchical config merging. Later configs
#           override earlier ones including aliases. Configures SQLPATH unless
#           ORADBA_CONFIGURE_SQLPATH=false. Loads extensions via load_extensions()
#           unless in basenv coexistence mode (unless ORADBA_EXTENSIONS_IN_COEXIST=true).
# ------------------------------------------------------------------------------
_oraenv_load_configurations() {
    local identifier="$1"
    _oraenv_ensure_lib _ORAENV_ENV_VALIDATOR_LOADED "${_ORAENV_BASE_DIR}/lib/oradba_env_validator.sh"
    _oraenv_ensure_lib _ORAENV_ENV_CONFIG_LOADED "${_ORAENV_BASE_DIR}/lib/oradba_env_config.sh"
    local original_load_aliases="${ORADBA_LOAD_ALIASES:-true}"
    local original_configure_sqlpath="${ORADBA_CONFIGURE_SQLPATH:-true}"
    local restore_load_aliases=false
    local restore_configure_sqlpath=false

    # Optional startup optimization for silent/non-interactive mode.
    # Backward compatible defaults keep current behavior unless explicitly disabled.
    if [[ "${ORAENV_FAST_SILENT:-}" == "true" ]]; then
        export ORADBA_LOAD_ALIASES="false"
        export ORADBA_CONFIGURE_SQLPATH="false"
        export ORADBA_LOAD_PDB_ALIASES="false"
        restore_load_aliases=true
        restore_configure_sqlpath=true
        oradba_log DEBUG "Fast silent mode: aliases and SQLPATH disabled for startup"
    elif [[ "${ORAENV_INTERACTIVE:-}" != "true" ]]; then
        if [[ "${ORADBA_LOAD_ALIASES_IN_SILENT:-true}" != "true" ]]; then
            export ORADBA_LOAD_ALIASES="false"
            restore_load_aliases=true
            oradba_log DEBUG "Silent mode optimization: ORADBA_LOAD_ALIASES disabled"
        fi
        if [[ "${ORADBA_CONFIGURE_SQLPATH_IN_SILENT:-true}" != "true" ]]; then
            export ORADBA_CONFIGURE_SQLPATH="false"
            restore_configure_sqlpath=true
            oradba_log DEBUG "Silent mode optimization: ORADBA_CONFIGURE_SQLPATH disabled"
        fi
    fi

    # Load hierarchical configuration
    # This reloads all configs in order: core -> standard -> customer -> default -> sid-specific
    # Later configs override earlier settings, including aliases
    load_config "$identifier"
    _oraenv_profile_dump_effective_flags
    _oraenv_profile_mark "load_config (${identifier})"

    # Configure SQLPATH for SQL script discovery (#11)
    if [[ "${ORADBA_CONFIGURE_SQLPATH:-}" != "false" ]]; then
        if [[ "${ORADBA_COEXIST_MODE:-standalone}" == "basenv"* ]] && _oradba_path_contains "${ORADBA_BASE}/sql" "SQLPATH"; then
            oradba_log DEBUG "SQLPATH guard: BasEnv already manages SQLPATH (${ORADBA_BASE}/sql present), skipping configure_sqlpath"
        else
            configure_sqlpath
            _oraenv_profile_mark "configure_sqlpath"
        fi
    fi

    # Load extensions (skip in coexistence mode unless forced) (#15)
    oradba_log DEBUG "Checking extension loading conditions..."
    if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]] || [[ "${ORADBA_EXTENSIONS_IN_COEXIST:-}" == "true" ]]; then
        if [[ "${ORADBA_AUTO_DISCOVER_EXTENSIONS:-}" == "true" ]] && command -v load_extensions &> /dev/null; then
            oradba_log DEBUG "Loading enabled extension bin directories into PATH"
            load_extensions
            _oraenv_profile_mark "load_extensions"
        elif [[ "${ORADBA_AUTO_DISCOVER_EXTENSIONS:-}" != "true" ]]; then
            oradba_log DEBUG "Extension loading skipped: ORADBA_AUTO_DISCOVER_EXTENSIONS=${ORADBA_AUTO_DISCOVER_EXTENSIONS}"
        elif ! command -v load_extensions &> /dev/null; then
            oradba_log DEBUG "Extension loading skipped: load_extensions function not available (extensions.sh not sourced)"
        fi
    else
        oradba_log DEBUG "Extension loading skipped: Coexistence mode (ORADBA_COEXIST_MODE=${ORADBA_COEXIST_MODE}, ORADBA_EXTENSIONS_IN_COEXIST=${ORADBA_EXTENSIONS_IN_COEXIST:-false})"
    fi

    # Restore original settings to avoid side effects for later manual operations
    if [[ "${restore_load_aliases}" == "true" ]]; then
        export ORADBA_LOAD_ALIASES="${original_load_aliases}"
    fi
    if [[ "${restore_configure_sqlpath}" == "true" ]]; then
        export ORADBA_CONFIGURE_SQLPATH="${original_configure_sqlpath}"
    fi
}

# ------------------------------------------------------------------------------
# Function: _oraenv_set_environment
# Purpose.: Set Oracle environment for a database SID or Oracle Home
# Args....: $1 - Requested SID or Oracle Home name
#           $2 - Path to oratab file
# Returns.: 0 on success, 1 on error
# ------------------------------------------------------------------------------
_oraenv_set_environment() {
    local requested_sid="$1"
    local oratab_file="$2"
    _oraenv_ensure_lib _ORAENV_ENV_PARSER_LOADED "${_ORAENV_BASE_DIR}/lib/oradba_env_parser.sh"

    # Check if this is an Oracle Home (not a database SID)
    if command -v is_oracle_home &> /dev/null && is_oracle_home "$requested_sid"; then
        _oraenv_handle_oracle_home "$requested_sid"
        return $?
    fi

    # Not an Oracle Home - proceed with normal database SID lookup
    local oratab_entry
    oratab_entry=$(_oraenv_lookup_oratab_entry "$requested_sid" "$oratab_file")
    _oraenv_profile_mark "lookup_sid_entry"

    # Try auto-discovery if not found
    if [[ -z "$oratab_entry" ]]; then
        oratab_entry=$(_oraenv_auto_discover_instances "$requested_sid" "$oratab_file")
        _oraenv_profile_mark "auto_discover_sid_entry"

        # Still no entry found after discovery attempt - try syncing database homes
        if [[ -z "$oratab_entry" ]]; then
            # Auto-sync database homes from oratab and retry lookup only when opt-in discovery is enabled
            if [[ "${ORADBA_AUTO_DISCOVER_ORATAB:-false}" == "true" ]] && type -t oradba_registry_sync_oratab &> /dev/null; then
                oradba_log DEBUG "Home not found, syncing database homes from oratab (ORADBA_AUTO_DISCOVER_ORATAB=true)"
                oradba_registry_sync_oratab > /dev/null 2>&1

                # Retry Oracle Home lookup after sync
                if command -v is_oracle_home &> /dev/null && is_oracle_home "$requested_sid"; then
                    _oraenv_handle_oracle_home "$requested_sid"
                    return $?
                fi
            else
                oradba_log DEBUG "Home not found; skipping oratab sync (ORADBA_AUTO_DISCOVER_ORATAB=${ORADBA_AUTO_DISCOVER_ORATAB:-false})"
            fi

            # Still not found - report error
            oradba_log ERROR "ORACLE_SID '$requested_sid' not found in $oratab_file"
            return 1
        fi
    fi

    # Extract actual SID from oratab (preserves uppercase from oratab)
    local actual_sid
    actual_sid="${oratab_entry%%:*}"

    # Extract ORACLE_HOME from oratab
    local oracle_home
    local _oe_rest2="${oratab_entry#*:}"
    oracle_home="${_oe_rest2%%:*}"
    _oraenv_profile_mark "resolve_sid_home"

    if [[ ! -d "$oracle_home" ]]; then
        oradba_log WARN "ORACLE_HOME directory does not exist: $oracle_home"
        oradba_log WARN "This may be a dummy entry or Oracle is not yet installed"
        oradba_log INFO "Continuing with environment setup..."
        # Don't return error - allow setting env even if HOME doesn't exist
    fi

    # Apply product-specific adjustments via plugin system
    local adjustments datasafe_install_dir
    adjustments=$(_oraenv_apply_product_adjustments "$oracle_home")
    oracle_home="${adjustments%%|*}"
    datasafe_install_dir="${adjustments#*|}"

    # Unset previous Oracle environment
    _oraenv_unset_old_env

    # Setup environment variables
    _oraenv_setup_environment_variables "$actual_sid" "$oracle_home" "$oratab_entry" "$datasafe_install_dir"

    # Load configurations and extensions
    _oraenv_load_configurations "$actual_sid"

    # Apply TNS_ADMIN after configs are loaded (non-DataSafe products)
    local product_type="${ORADBA_CURRENT_HOME_TYPE:-database}"
    if [[ "${product_type}" != "datasafe" ]]; then
        _oraenv_apply_tns_admin "${product_type}"
    fi

    # Apply Java and client path configurations after configs are loaded
    _oraenv_apply_path_configs "${product_type}" "${ORACLE_HOME}"

    oradba_log DEBUG "Oracle environment set for SID: $ORACLE_SID"
    oradba_log DEBUG "ORACLE_HOME: $ORACLE_HOME"
    oradba_log DEBUG "ORACLE_BASE: $ORACLE_BASE"
    oradba_log DEBUG "TNS_ADMIN: ${TNS_ADMIN:-not set}"
    oradba_log DEBUG "SQLPATH: ${SQLPATH:-not set}"

    return 0
}

# ------------------------------------------------------------------------------
# Function: _oraenv_unset_old_env
# Purpose.: Unset previous Oracle environment variables before setting new ones
# Args....: None
# Returns.: None (modifies environment)
# Output..: Removes old ORACLE_HOME paths from PATH and LD_LIBRARY_PATH
# Notes...: Uses sed to remove both "$ORACLE_HOME/bin:" and ":$ORACLE_HOME/bin"
#           patterns to handle paths at beginning, middle, or end of PATH/LD_LIBRARY_PATH.
#           Prevents PATH pollution when switching between Oracle environments.
# ------------------------------------------------------------------------------
_oraenv_unset_old_env() {
    # In basenv coexistence mode BasEnv owns PATH/LD_LIBRARY_PATH — do not remove Oracle paths.
    if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
        if [[ -n "${ORACLE_HOME:-}" ]]; then
            local _oh_bin="${ORACLE_HOME}/bin" _oh_lib="${ORACLE_HOME}/lib"
            PATH="${PATH//${_oh_bin}:/}"
            PATH="${PATH//:${_oh_bin}/}"
            LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
            LD_LIBRARY_PATH="${LD_LIBRARY_PATH//${_oh_lib}:/}"
            LD_LIBRARY_PATH="${LD_LIBRARY_PATH//:${_oh_lib}/}"
        fi
    fi

    # Clear product-specific environment from previous home
    # In basenv coexist mode BasEnv owns TNS_ADMIN - do not unset it
    if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
        unset TNS_ADMIN
    fi
    unset JAVA_HOME
    unset ORACLE_CLIENT_HOME
    unset DATASAFE_HOME
    unset DATASAFE_INSTALL_DIR
    unset ORADBA_CURRENT_HOME
    unset ORADBA_CURRENT_HOME_TYPE

    export PATH
    export LD_LIBRARY_PATH
}

# ------------------------------------------------------------------------------
# Function: _oraenv_show_environment
# Purpose.: Display current Oracle environment variables
# Function: _oraenv_main
# Purpose.: Main orchestration function for oraenv.sh
# Args....: $@ - All command line arguments
# Returns.: 0 on success, 1 on error
# Output..: Sets Oracle environment, optionally displays status and environment
# Notes...: Workflow: 1) Parse arguments, 2) Find oratab, 3) Get/prompt for SID,
#           4) Set environment, 5) Show environment (if SHOW_ENV=true),
#           6) Show database status (if SHOW_STATUS=true and available).
#           Handles no-Oracle mode when oratab not found. Must be sourced, not executed.
# ------------------------------------------------------------------------------
_oraenv_main() {
    _oraenv_profile_start

    local _rc=0
    _oraenv_parse_args "$@" || _rc=$?
    _oraenv_profile_mark "parse_args"

    if [[ ${_rc} -ne 0 ]]; then
        return 1
    fi

    # Track whether SID was explicitly provided on the command line.
    # Used to distinguish automatic login (no SID) from explicit switches
    # (e.g. "source oraenv.sh DATASAFE_SID") so coexistence behaviour stays correct.
    local _sid_from_cli=false
    [[ -n "${REQUESTED_SID:-}" ]] && _sid_from_cli=true

    # basenv minimal mode with no explicit SID: oradba_core.conf has already added
    # oradba/bin to PATH. BasEnv owns the Oracle environment — skip full setup.
    # When a SID is explicitly provided (e.g. source oraenv.sh DATASAFE_SID), continue
    # with the full setup so non-BasEnv environments can still be switched to.
    if [[ "${ORADBA_COEXIST_MODE:-standalone}" == "basenv" ]] && [[ "${_sid_from_cli}" == "false" ]]; then
        oradba_log DEBUG "basenv minimal mode: PATH updated; full oraenv setup skipped (BasEnv owns Oracle env)"
        return 0
    fi

    # Find oratab file
    local oratab_file
    local _rc=0
    oratab_file=$(_oraenv_find_oratab) || _rc=$?
    _oraenv_profile_mark "find_oratab"

    if [[ ${_rc} -ne 0 ]]; then
        oradba_log WARN "No oratab file found - running in no-Oracle mode"
        oradba_log INFO "OraDBA is installed but Oracle Database is not detected"
        oradba_log INFO "After installing Oracle, use: oradba_setup.sh link-oratab"

        # Set minimal environment for no-Oracle mode
        # In basenv coexistence mode, BasEnv owns Oracle vars — skip those assignments
        if [[ "${ORADBA_COEXIST_MODE:-standalone}" != "basenv"* ]]; then
            export ORACLE_SID="${REQUESTED_SID:-dummy}"
            export ORACLE_HOME="${ORACLE_HOME:-${ORADBA_BASE}/dummy}"
            export ORACLE_BASE="${ORACLE_BASE:-${ORADBA_BASE%/local/oradba}}"
        fi
        export ORADBA_NO_ORACLE_MODE=true

        oradba_log INFO "Minimal Oracle environment set (no-Oracle mode):"
        oradba_log INFO "  ORACLE_SID:  ${ORACLE_SID}"
        oradba_log INFO "  ORACLE_HOME: ${ORACLE_HOME}"
        oradba_log INFO "  ORACLE_BASE: ${ORACLE_BASE}"

        return 0
    fi

    oradba_log DEBUG "Using oratab file: $oratab_file"

    # Get ORACLE_SID if not provided
    if [[ -z "$REQUESTED_SID" ]]; then
        # basenv-maximal mode: BasEnv has already set ORACLE_SID — use it directly,
        # no interactive menu needed. Fall through to normal prompt only if not set.
        if [[ "${ORADBA_COEXIST_MODE:-standalone}" == "basenv-maximal" ]] && [[ -n "${ORACLE_SID:-}" ]]; then
            REQUESTED_SID="${ORACLE_SID}"
            oradba_log DEBUG "basenv-maximal mode: using BasEnv-set ORACLE_SID=${ORACLE_SID}"
        else
            REQUESTED_SID=$(_oraenv_prompt_sid "$oratab_file")
        fi
        _oraenv_profile_mark "resolve_requested_sid"
        if [[ -z "$REQUESTED_SID" ]]; then
            oradba_log ERROR "No ORACLE_SID provided"
            return 1
        fi
    fi

    # Set environment
    local result=0
    _oraenv_set_environment "$REQUESTED_SID" "$oratab_file" || result=$?
    local current_product_type="${ORADBA_CURRENT_HOME_TYPE:-database}"
    _oraenv_profile_mark "set_environment"

    if [[ $result -eq 0 ]]; then
        # In basenv-maximal login mode (SID taken from BasEnv, not from CLI),
        # suppress status display — BasEnv has already shown the environment.
        # When the user explicitly provides a SID, show status as normal.
        local _effective_show_status="${SHOW_STATUS}"
        if [[ "${ORADBA_COEXIST_MODE:-standalone}" == "basenv-maximal" ]] && [[ "${_sid_from_cli}" == "false" ]]; then
            _effective_show_status="false"
        fi

        # Handle different display modes
        if [[ "$ORAENV_STATUS_ONLY" == "true" ]] && [[ "${current_product_type}" == "database" ]] && command -v show_database_status &> /dev/null; then
            # --status flag: show only database status
            show_database_status
        elif [[ "${_effective_show_status}" == "true" ]] && [[ "${current_product_type}" == "database" ]] && command -v show_database_status &> /dev/null; then
            # Interactive mode with status
            show_database_status
            _oraenv_profile_mark "show_database_status"
        fi
        # Silent mode or no status: show nothing
    fi

    _oraenv_profile_mark "done"

    return $result
}

# Run main function with all arguments
_oraenv_main "$@"
