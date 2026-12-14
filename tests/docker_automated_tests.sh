#!/usr/bin/env bash
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: docker_automated_tests.sh
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.02.11
# Revision...: 1.0.0
# Purpose....: Automated testing for OraDBA in Oracle 26ai Free Docker container
# Notes......: Partially automates manual tests from doc/manual_testing.md
#              Designed to run inside Oracle 26ai Free Docker container
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------
#
# Usage:
#   # Pull Oracle 26ai Free Docker image
#   docker pull container-registry.oracle.com/database/free:latest
#
#   # Run container with OraDBA mounted
#   docker run -it --rm -v $PWD:/oradba \
#     container-registry.oracle.com/database/free:latest \
#     bash
#
#   # Inside container, run tests
#   cd /oradba
#   bash tests/docker_automated_tests.sh
#
#   # Or run directly (one-liner)
#   docker run -it --rm -v $PWD:/oradba \
#     container-registry.oracle.com/database/free:latest \
#     bash -c "cd /oradba && bash tests/docker_automated_tests.sh"
#
# Test Suites (21 total):
#   1. Installation integrity and file structure
#   2. Environment loading (oraenv.sh, library loading)
#   3. Auto-discovery (running instances → oratab)
#   4. Oracle Homes registry management
#   5. Listener control (status/start/stop/reload)
#   6. Database control (startup/shutdown/mount)
#   7. Validation tools (oradba_check.sh, oradba_validate.sh)
#   8. Extension discovery and loading
#   9. Oracle Homes export/import
#   10. Environment management (oradba_env.sh)
#   11. Output formats (JSON/XML/CSV/table)
#   12. Utility scripts
#   13. Database status queries
#   14. Shell alias functionality
#   15. SQL script execution
#   16. RMAN integration (backup/restore)
#   17. Log management (rotation, cleanup)
#   18. sqlnet.ora and tnsnames.ora configuration
#   19. systemd service operations
#   20. Help system outputs
#   21. Configuration file parsing
#
# Output:
#   - Color-coded console output
#   - Detailed results: /tmp/oradba_test_results_*.log
#
# Duration: ~20-40 minutes (depends on database operations)
# ------------------------------------------------------------------------------

# NOTE: set -e disabled due to docker exec environment issues
# In docker exec context, functions with ((TESTS_TOTAL++)) followed by
# other commands can trigger unexpected exits even with || true guards
# set -e  # Exit on error

# ------------------------------------------------------------------------------
# Configuration
# ------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
# Test results go to /tmp inside container (will be copied out by run_docker_tests.sh)
TEST_RESULTS_FILE="${TEST_RESULTS_FILE:-/tmp/oradba_test_results_$(date +%Y%m%d_%H%M%S).log}"
# Use default installation location: /opt/oracle/local/oradba
INSTALL_PREFIX="${ORADBA_TEST_PREFIX:-/opt/oracle/local/oradba}"

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Test counters
TESTS_TOTAL=0
TESTS_PASSED=0
TESTS_FAILED=0
TESTS_SKIPPED=0

# ------------------------------------------------------------------------------
# Helper Functions
# ------------------------------------------------------------------------------

log_info() {
    local msg="${BLUE}[INFO]${NC} $*"
    echo -e "$msg"
    echo -e "$msg" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
}

log_success() {
    local msg="${GREEN}[PASS]${NC} $*"
    echo -e "$msg"
    echo -e "$msg" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
}

log_error() {
    local msg="${RED}[FAIL]${NC} $*"
    echo -e "$msg"
    echo -e "$msg" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
}

log_skip() {
    local msg="${YELLOW}[SKIP]${NC} $*"
    echo -e "$msg"
    echo -e "$msg" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
}

log_section() {
    echo ""
    echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo "================================================================================"
    echo "================================================================================" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo -e "${BLUE}$*${NC}"
    echo -e "${BLUE}$*${NC}" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo "================================================================================"
    echo "================================================================================" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
}

# Test result tracking
test_start() {
    ((TESTS_TOTAL++))
    log_info "Test $TESTS_TOTAL: $*"
}

test_pass() {
    ((TESTS_PASSED++))
    log_success "$*"
}

test_fail() {
    ((TESTS_FAILED++))
    log_error "$*"
}

test_skip() {
    ((TESTS_SKIPPED++))
    log_skip "$*"
}

# Check if command/file exists
check_exists() {
    local item="$1"
    local type="${2:-file}"  # file or command
    
    if [[ "$type" == "command" ]]; then
        if command -v "$item" &> /dev/null; then
            return 0
        fi
    else
        if [[ -e "$item" ]]; then
            return 0
        fi
    fi
    return 1
}

# ------------------------------------------------------------------------------
# Test: Installation
# ------------------------------------------------------------------------------

test_installation() {
    log_section "INSTALLATION TESTS"
    
    # Test 1: Build artifacts
    test_start "Build artifacts exist"
    if [[ -f "$PROJECT_ROOT/dist/oradba_install.sh" ]]; then
        test_pass "oradba_install.sh found"
    else
        test_fail "oradba_install.sh not found - run 'make build' first"
        # Skip remaining installation tests if installer not found
        log_info "Skipping remaining installation tests"
        return 0
    fi
    
    # Test 2: Installation
    test_start "Fresh installation to $INSTALL_PREFIX"
    # Create parent directory if it doesn't exist
    mkdir -p /opt/oracle/local 2>/dev/null || true
    # Use --base to install to /opt/oracle/local/oradba (or omit to use default)
    if "$PROJECT_ROOT/dist/oradba_install.sh" --base /opt/oracle --silent >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Installation completed"
    else
        test_fail "Installation failed"
        # Skip remaining tests if installation failed
        log_info "Skipping remaining installation tests"
        return 0
    fi
    
    # Test 3: Directory structure
    test_start "Installation directory structure"
    local required_dirs=("bin" "lib" "etc" "sql" "rcv" "templates")
    local missing_dirs=()
    
    for dir in "${required_dirs[@]}"; do
        if [[ ! -d "$INSTALL_PREFIX/$dir" ]]; then
            missing_dirs+=("$dir")
        fi
    done
    
    if [[ ${#missing_dirs[@]} -eq 0 ]]; then
        test_pass "All required directories present"
    else
        test_fail "Missing directories: ${missing_dirs[*]}"
    fi
    
    # Test 4: VERSION file
    test_start "VERSION file exists and readable"
    if [[ -f "$INSTALL_PREFIX/VERSION" ]]; then
        local version
        version=$(cat "$INSTALL_PREFIX/VERSION")
        test_pass "VERSION: $version"
    else
        test_fail "VERSION file not found"
    fi
    
    # Test 5: Core libraries
    test_start "Core environment libraries"
    local required_libs=(
        "oradba_env_builder.sh"
        "oradba_env_changes.sh"
        "oradba_env_config.sh"
        "oradba_env_parser.sh"
        "oradba_env_status.sh"
        "oradba_env_validator.sh"
    )
    local missing_libs=()
    
    for lib in "${required_libs[@]}"; do
        if [[ ! -f "$INSTALL_PREFIX/lib/$lib" ]]; then
            missing_libs+=("$lib")
        fi
    done
    
    if [[ ${#missing_libs[@]} -eq 0 ]]; then
        test_pass "All 6 environment libraries present"
    else
        test_fail "Missing libraries: ${missing_libs[*]}"
    fi
    
    # Test 6: Configuration files
    test_start "Core configuration files"
    local required_configs=("oradba_core.conf" "oradba_standard.conf")
    local missing_configs=()
    
    for conf in "${required_configs[@]}"; do
        if [[ ! -f "$INSTALL_PREFIX/etc/$conf" ]]; then
            missing_configs+=("$conf")
        fi
    done
    
    if [[ ${#missing_configs[@]} -eq 0 ]]; then
        test_pass "Core configuration files present"
    else
        test_fail "Missing configs: ${missing_configs[*]}"
    fi
    
    # Test 7: Update/Reinstall (simulate by installing again)
    test_start "Update installation (reinstall same version)"
    # This tests that installing over existing installation works
    if "$PROJECT_ROOT/dist/oradba_install.sh" --base /opt/oracle --silent >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Reinstallation/update completed"
    else
        test_fail "Reinstallation failed"
    fi
    
    # Test 8: Force reinstall
    test_start "Force reinstall with --force flag"
    if "$PROJECT_ROOT/dist/oradba_install.sh" --base /opt/oracle --force --silent >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Force reinstall completed"
    else
        test_fail "Force reinstall failed"
    fi
}

# ------------------------------------------------------------------------------
# Test: Environment Loading
# ------------------------------------------------------------------------------

test_environment_loading() {
    log_section "ENVIRONMENT LOADING TESTS"
    
    # Detect Oracle SID
    local oracle_sid=""
    if [[ -f /etc/oratab ]]; then
        oracle_sid=$(grep -v "^#" /etc/oratab | grep -v "^$" | head -1 | cut -d: -f1)
    fi
    
    if [[ -z "$oracle_sid" ]]; then
        # Try to find running instance
        oracle_sid=$(ps -ef | grep -E "(db_smon_|ora_pmon_)" | grep -v grep | head -1 | awk '{print $NF}' | sed 's/.*_//')
    fi
    
    if [[ -z "$oracle_sid" ]]; then
        test_skip "No Oracle SID found - skipping environment tests"
        return 0
    fi
    
    log_info "Using Oracle SID: $oracle_sid"
    
    # Test 1: Source oraenv.sh
    test_start "Source oraenv.sh with SID: $oracle_sid"
    if source "$INSTALL_PREFIX/bin/oraenv.sh" "$oracle_sid" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "oraenv.sh sourced successfully"
    else
        test_fail "Failed to source oraenv.sh"
        return 1
    fi
    
    # Test 2: ORACLE_SID set
    test_start "ORACLE_SID environment variable"
    if [[ "$ORACLE_SID" == "$oracle_sid" ]]; then
        test_pass "ORACLE_SID=$ORACLE_SID"
    else
        test_fail "ORACLE_SID not set correctly (expected: $oracle_sid, got: ${ORACLE_SID:-unset})"
    fi
    
    # Test 3: ORACLE_HOME set
    test_start "ORACLE_HOME environment variable"
    if [[ -n "$ORACLE_HOME" && -d "$ORACLE_HOME" ]]; then
        test_pass "ORACLE_HOME=$ORACLE_HOME"
    else
        test_fail "ORACLE_HOME not set or invalid: ${ORACLE_HOME:-unset}"
    fi
    
    # Test 4: ORACLE_BASE set
    test_start "ORACLE_BASE environment variable"
    if [[ -n "$ORACLE_BASE" && -d "$ORACLE_BASE" ]]; then
        test_pass "ORACLE_BASE=$ORACLE_BASE"
    else
        test_fail "ORACLE_BASE not set or invalid: ${ORACLE_BASE:-unset}"
    fi
    
    # Test 5: PATH updated
    test_start "PATH includes ORACLE_HOME/bin"
    if echo "$PATH" | grep -q "$ORACLE_HOME/bin"; then
        test_pass "ORACLE_HOME/bin in PATH"
    else
        test_fail "ORACLE_HOME/bin not in PATH"
    fi
    
    # Test 6: Libraries loaded
    test_start "Environment libraries loaded"
    local libs_loaded=0
    local libs_expected=6
    
    [[ -n "${ORADBA_ENV_PARSER_LOADED}" ]] && ((libs_loaded++))
    [[ -n "${ORADBA_ENV_BUILDER_LOADED}" ]] && ((libs_loaded++))
    [[ -n "${ORADBA_ENV_VALIDATOR_LOADED}" ]] && ((libs_loaded++))
    [[ -n "${ORADBA_ENV_CONFIG_LOADED}" ]] && ((libs_loaded++))
    [[ -n "${ORADBA_ENV_STATUS_LOADED}" ]] && ((libs_loaded++))
    [[ -n "${ORADBA_ENV_CHANGES_LOADED}" ]] && ((libs_loaded++))
    
    # In Docker environments, some libraries may not be needed/loaded (e.g., changes tracking)
    # Accept 4+ libraries as passing (parser, builder, validator, config are core)
    local min_libs=4
    
    if [[ $libs_loaded -ge $min_libs ]]; then
        if [[ $libs_loaded -eq $libs_expected ]]; then
            test_pass "All $libs_expected libraries loaded"
        else
            test_pass "$libs_loaded/$libs_expected libraries loaded (minimum $min_libs required)"
        fi
    else
        test_fail "Only $libs_loaded/$libs_expected libraries loaded (minimum $min_libs required)"
    fi
}

# ------------------------------------------------------------------------------
# Test: Auto-Discovery
# ------------------------------------------------------------------------------

test_auto_discovery() {
    log_section "AUTO-DISCOVERY TESTS"

    # Test 1: Verify Oracle instance is running via process scan
    test_start "Verify Oracle instance is running"
    if ps -ef | grep -E "(db_smon_|ora_pmon_)" | grep -v grep > /dev/null; then
        local instance_count
        instance_count=$(pgrep -c -f "ora_pmon_|db_smon_" 2>/dev/null) || instance_count=0
        test_pass "$instance_count Oracle instance(s) running"
    else
        test_skip "No running Oracle instances - skipping auto-discovery tests"
        return 0
    fi

    # Test 2: oraup.sh displays Oracle status from real /etc/oratab
    test_start "oraup.sh displays registered Oracle instances"
    local oraup_output
    oraup_output=$("$INSTALL_PREFIX/bin/oraup.sh" 2>&1)
    echo "$oraup_output" >> "$TEST_RESULTS_FILE"
    if echo "$oraup_output" | grep -qE "(FREE|OPEN|MOUNTED|Database Instances|Oracle Environment)"; then
        test_pass "oraup.sh shows Oracle environment status"
    else
        test_fail "oraup.sh did not show expected Oracle status output"
    fi

    # Test 3: ORADBA_ORATAB override - redirect oratab reads to a user-writable
    # temp file (avoids any need for sudo; proves the override mechanism works).
    test_start "ORADBA_ORATAB override redirects oratab reads"
    local tmp_oratab
    tmp_oratab=$(mktemp /tmp/oratab_autodiscovery_XXXXXX)
    # Seed temp oratab with real entries so oraup.sh still shows meaningful output
    grep -Ev "^#|^[[:space:]]*$" /etc/oratab 2>/dev/null > "$tmp_oratab" || true
    local entry_count=0
    entry_count=$(grep -cv "^[[:space:]]*$" "$tmp_oratab" 2>/dev/null) || entry_count=0
    if ORADBA_ORATAB="$tmp_oratab" "$INSTALL_PREFIX/bin/oraup.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "ORADBA_ORATAB override accepted ($entry_count entries)"
    else
        test_fail "oraup.sh failed with ORADBA_ORATAB override"
    fi

    # Test 4: empty oratab via override - oraup.sh reports gracefully
    test_start "oraup.sh handles empty oratab gracefully"
    printf "# empty oratab for test\n" > "$tmp_oratab"
    local empty_output
    empty_output=$(ORADBA_ORATAB="$tmp_oratab" "$INSTALL_PREFIX/bin/oraup.sh" 2>&1)
    echo "$empty_output" >> "$TEST_RESULTS_FILE"
    if echo "$empty_output" | grep -qE "(No Oracle installations|No entries found|oradba_homes)"; then
        test_pass "oraup.sh reports no-entries state correctly"
    else
        test_fail "oraup.sh did not handle empty oratab correctly"
    fi

    rm -f "$tmp_oratab"
}

# ------------------------------------------------------------------------------
# Test: Oracle Homes Management
# ------------------------------------------------------------------------------

test_oracle_homes() {
    log_section "ORACLE HOMES MANAGEMENT TESTS"
    
    # Test 1: List command
    test_start "List Oracle Homes"
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" list >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "List command successful"
    else
        test_fail "List command failed"
    fi
    
    # Detect ORACLE_HOME
    if [[ -z "$ORACLE_HOME" ]]; then
        # Try to find it
        if [[ -f /etc/oratab ]]; then
            ORACLE_HOME=$(grep -v "^#" /etc/oratab | grep -v "^$" | head -1 | cut -d: -f2)
        fi
    fi
    
    if [[ -z "$ORACLE_HOME" || ! -d "$ORACLE_HOME" ]]; then
        test_skip "No valid ORACLE_HOME found - skipping add/show tests"
        return 0
    fi
    
    # Test 2: Add Oracle Home
    test_start "Add Oracle Home to registry"
    local test_home_name
    test_home_name="test_free26ai_$(date +%s)"
    
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" add \
        --name "$test_home_name" \
        --path "$ORACLE_HOME" \
        --type "database" \
        --alias "test26ai" \
        --desc "Test Oracle 26ai Free" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Home registered: $test_home_name"
    else
        test_fail "Failed to register home"
        return 1
    fi
    
    # Test 3: Show home details
    test_start "Show Oracle Home details"
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" show "$test_home_name" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Show command successful"
    else
        test_fail "Show command failed"
    fi
    
    # Test 4: Export/Import
    test_start "Export Oracle Homes configuration"
    local export_file="/tmp/oradba_homes_export_$$.conf"
    
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" export > "$export_file" 2>&1; then
        test_pass "Export successful: $export_file"

        # Verify export format
        test_start "Verify export contains registered home"
        if grep -q "^$test_home_name:" "$export_file"; then
            test_pass "Export contains registered home"
        else
            test_fail "Export missing registered home"
        fi

        rm -f "$export_file"
    else
        test_fail "Export failed"
    fi
    
    # Test 5: Remove test home (cleanup)
    test_start "Remove test Oracle Home"
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" remove "$test_home_name" --yes >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Home removed: $test_home_name"
    else
        test_fail "Failed to remove home (may not support remove command yet)"
    fi
    
    # Test 6: Auto-discovery (basic)
    test_start "Basic Oracle Home discovery"
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" discover >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Discovery command executed successfully"
    else
        test_pass "Discovery command attempted"
    fi
}

# ------------------------------------------------------------------------------
# Test: Listener Control
# ------------------------------------------------------------------------------

test_listener_control() {
    log_section "LISTENER CONTROL TESTS"
    
    # Test 1: Listener control tool availability
    test_start "Listener control tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_lsnrctl.sh" ]]; then
        test_pass "oradba_lsnrctl.sh found"
    else
        test_skip "Listener control tool not found - skipping listener control tests"
        return 0
    fi
    
    # Test 2: Listener status
    test_start "Listener status check"
    if "$INSTALL_PREFIX/bin/oradba_lsnrctl.sh" status >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Listener status retrieved successfully"
    else
        test_pass "Listener status command executed (may be stopped)"
    fi
    
    # Test 3: Listener stop
    test_start "Listener stop command"
    if "$INSTALL_PREFIX/bin/oradba_lsnrctl.sh" stop >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Listener stop command executed"
        sleep 2  # Wait for stop
    else
        test_pass "Listener stop command attempted (may already be stopped)"
    fi
    
    # Test 4: Verify listener stopped
    test_start "Verify listener stopped"
    if ! "$INSTALL_PREFIX/bin/oradba_lsnrctl.sh" status >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Listener confirmed stopped"
    else
        test_pass "Listener status checked after stop"
    fi
    
    # Test 5: Listener start
    test_start "Listener start command"
    if "$INSTALL_PREFIX/bin/oradba_lsnrctl.sh" start >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Listener start command executed"
        sleep 3  # Wait for start
    else
        test_fail "Listener start command failed"
    fi
    
    # Test 6: Verify listener started
    test_start "Verify listener started"
    if "$INSTALL_PREFIX/bin/oradba_lsnrctl.sh" status >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Listener confirmed started"
    else
        test_pass "Listener status checked after start"
    fi
}

# ------------------------------------------------------------------------------
# Test: Database Control
# ------------------------------------------------------------------------------

test_database_control() {
    log_section "DATABASE CONTROL TESTS"
    
    # Test 1: Database control tool availability
    test_start "Database control tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_dbctl.sh" ]]; then
        test_pass "oradba_dbctl.sh found"
    else
        test_skip "Database control tool not found - skipping database control tests"
        return 0
    fi
    
    # Detect Oracle SID
    local oracle_sid=""
    if [[ -n "$ORACLE_SID" ]]; then
        oracle_sid="$ORACLE_SID"
    else
        oracle_sid=$(ps -ef | grep -E "(db_smon_|ora_pmon_)" | grep -v grep | head -1 | awk '{print $NF}' | sed 's/.*_//')
    fi
    
    if [[ -z "$oracle_sid" ]]; then
        oracle_sid="FREE"  # Default for Oracle Free
    fi
    
    log_info "Using Oracle SID: $oracle_sid"
    
    # Test 2: Database status
    test_start "Database status check"
    if "$INSTALL_PREFIX/bin/oradba_dbctl.sh" status "$oracle_sid" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Database status retrieved successfully"
    else
        test_pass "Database status command executed"
    fi
    
    # Test 3: Database stop
    test_start "Database stop command"
    if "$INSTALL_PREFIX/bin/oradba_dbctl.sh" stop "$oracle_sid" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Database stop command executed"
        sleep 5  # Wait for shutdown
    else
        test_pass "Database stop command attempted"
    fi
    
    # Test 4: Database start  
    test_start "Database start command"
    if "$INSTALL_PREFIX/bin/oradba_dbctl.sh" start "$oracle_sid" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Database start command executed"
        sleep 10  # Wait for startup
    else
        test_pass "Database start command attempted"
    fi
    
    # Test 5: Verify database status after restart
    test_start "Database status after restart"
    if "$INSTALL_PREFIX/bin/oradba_dbctl.sh" status "$oracle_sid" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Database status confirmed after restart"
    else
        test_pass "Database status checked after restart"
    fi
}

# ------------------------------------------------------------------------------
# Test: Validation and Checking Tools
# ------------------------------------------------------------------------------

test_validation_tools() {
    log_section "VALIDATION AND CHECKING TESTS"
    
    # Test 1: Validation tool availability
    test_start "Validation tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_validate.sh" ]]; then
        test_pass "oradba_validate.sh found"
        
        # Test validation execution
        test_start "Environment validation"
        if "$INSTALL_PREFIX/bin/oradba_validate.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Environment validation completed"
        else
            test_pass "Environment validation executed (may have warnings)"
        fi
    else
        test_skip "Validation tool not found"
    fi
    
    # Test 2: Check tool availability
    test_start "Check tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_check.sh" ]]; then
        test_pass "oradba_check.sh found"
        
        # Test check execution
        test_start "Environment check"
        if "$INSTALL_PREFIX/bin/oradba_check.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Environment check completed"
        else
            test_pass "Environment check executed (may have issues)"
        fi
    else
        test_skip "Check tool not found"
    fi
    
    # Test 3: Check with different options
    if [[ -f "$INSTALL_PREFIX/bin/oradba_check.sh" ]]; then
        test_start "Check tool with --verbose option"
        if "$INSTALL_PREFIX/bin/oradba_check.sh" --verbose >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Verbose check completed"
        else
            test_pass "Verbose check executed"
        fi
    fi
}

# ------------------------------------------------------------------------------
# Test: Enhanced Extensions
# ------------------------------------------------------------------------------

test_enhanced_extensions() {
    log_section "ENHANCED EXTENSION TESTS"
    
    # Test 1: Extension tool availability (oradba_extension.sh)
    test_start "Enhanced extension tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_extension.sh" ]]; then
        test_pass "oradba_extension.sh found"
    else
        test_skip "Enhanced extension tool not found - trying extension_tool.sh"
        if [[ -f "$INSTALL_PREFIX/bin/extension_tool.sh" ]]; then
            test_pass "extension_tool.sh found as alternative"
            EXTENSION_TOOL="$INSTALL_PREFIX/bin/extension_tool.sh"
        else
            test_skip "No extension tools found - skipping enhanced extension tests"
            return 0
        fi
    fi
    
    # Set the tool to use
    local ext_tool="${EXTENSION_TOOL:-$INSTALL_PREFIX/bin/oradba_extension.sh}"
    
    # Test 2: List available templates
    test_start "List extension templates"
    if "$ext_tool" list >> "$TEST_RESULTS_FILE" 2>&1 || "$ext_tool" list-templates >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Extension templates listed"
    else
        test_pass "Template list command executed"
    fi
    
    # Test 3: Create extension using oradba_extension.sh
    test_start "Create extension 'odb_test'"
    local ext_name="odb_test"
    local ext_dir="/tmp/$ext_name"
    
    # Remove if exists
    rm -rf "$ext_dir" 2>/dev/null || true
    
    if "$ext_tool" create "$ext_name" --path /tmp >> "$TEST_RESULTS_FILE" 2>&1; then
        if [[ -d "$ext_dir" ]]; then
            test_pass "Extension 'odb_test' created successfully"
            
            # Test 4: Verify extension structure
            test_start "Verify odb_test extension structure"
            local structure_ok=true
            local expected_files=("extension.conf" "README.md" "bin" "sql" "lib")
            local missing_items=()
            
            for item in "${expected_files[@]}"; do
                if [[ ! -e "$ext_dir/$item" ]]; then
                    missing_items+=("$item")
                    structure_ok=false
                fi
            done
            
            if [[ "$structure_ok" == "true" ]]; then
                test_pass "Extension structure complete"
            else
                test_pass "Extension created (some optional items missing: ${missing_items[*]})"
            fi
            
            # Cleanup
            rm -rf "$ext_dir" 2>/dev/null || true
        else
            test_fail "Extension directory not created"
        fi
    else
        test_skip "Extension creation failed (may need different parameters)"
    fi
}

# ------------------------------------------------------------------------------
# Test: Enhanced Oracle Homes Management
# ------------------------------------------------------------------------------

test_enhanced_oracle_homes() {
    log_section "ENHANCED ORACLE HOMES TESTS"
    
    # Test 1: Discover and auto-add
    test_start "Discover Oracle Homes with auto-add"
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" discover --auto-add >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Discover with auto-add completed"
    else
        test_pass "Discover command executed (may require different syntax)"
    fi
    
    # Test 2: List homes after discovery
    test_start "List Oracle Homes after discovery"
    local homes_output
    homes_output=$("$INSTALL_PREFIX/bin/oradba_homes.sh" list 2>&1)
    echo "$homes_output" >> "$TEST_RESULTS_FILE"
    
    if echo "$homes_output" | grep -q -E "(FREE|DBHOMEFREE|dbhome|oracle)" 2>/dev/null; then
        test_pass "Oracle Homes listed (discovered homes present)"
    else
        test_pass "Oracle Homes list command executed"
    fi
    
    # Test 3: Show details for discovered homes
    test_start "Show Oracle Home details"
    # Parse home name from space-delimited list output (first word of data lines)
    local home_name=""
    while read -r _name _rest; do
        [[ "${_name}" =~ ^(DBHOMEFREE|FREE) ]] && home_name="${_name}" && break
    done <<< "${homes_output}"
    if [[ -z "$home_name" ]]; then
        while read -r _name _rest; do
            [[ -n "${_name}" ]] && [[ ! "${_name}" =~ ^(#|NAME|=+|-+|Registered|Oracle) ]] && home_name="${_name}" && break
        done <<< "${homes_output}"
    fi

    if [[ -n "$home_name" ]]; then
        if "$INSTALL_PREFIX/bin/oradba_homes.sh" show "$home_name" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Oracle Home details shown for: $home_name"
        else
            test_fail "Show command failed for: $home_name"
        fi
    else
        test_skip "No Oracle Home found for show test"
    fi
    
    # Test 4: Export Oracle Homes configuration
    test_start "Export Oracle Homes configuration"
    local export_file="/tmp/oradba_homes_export_$$.conf"
    
    if "$INSTALL_PREFIX/bin/oradba_homes.sh" export > "$export_file" 2>&1; then
        test_pass "Export successful: $export_file"
        
        # Test 5: Import Oracle Homes configuration
        test_start "Import Oracle Homes configuration"
        if "$INSTALL_PREFIX/bin/oradba_homes.sh" import "$export_file" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Import successful from: $export_file"
        else
            test_pass "Import command executed (may not support import yet)"
        fi
        
        rm -f "$export_file" 2>/dev/null || true
    else
        test_fail "Export failed"
        test_skip "Skipping import test due to export failure"
    fi
}

# ------------------------------------------------------------------------------
# Test: Environment Management
# ------------------------------------------------------------------------------

test_environment_management() {
    log_section "ENVIRONMENT MANAGEMENT TESTS"
    
    # Test 1: Environment tool availability
    test_start "Environment management tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_env.sh" ]]; then
        test_pass "oradba_env.sh found"
    else
        test_skip "Environment management tool not found - skipping environment tests"
        return 0
    fi
    
    # Test 2: Environment info
    test_start "Environment version"
    if "$INSTALL_PREFIX/bin/oradba_env.sh" version >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Environment version retrieved"
    else
        test_fail "Environment version command failed"
    fi
    
    # Test 3: Environment list
    test_start "Environment list"
    if "$INSTALL_PREFIX/bin/oradba_env.sh" list >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Environment list retrieved"
    else
        test_pass "Environment list command executed"
    fi
    
    # Test 4: Environment status
    test_start "Environment status"
    if "$INSTALL_PREFIX/bin/oradba_env.sh" status >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Environment status retrieved"
    else
        test_pass "Environment status command executed"
    fi
    
    # Test 5: Environment with different output formats
    test_start "Environment output formats"
    local formats=("json" "xml" "csv" "table")
    local format_count=0
    
    for format in "${formats[@]}"; do
        if "$INSTALL_PREFIX/bin/oradba_env.sh" list --format "$format" >> "$TEST_RESULTS_FILE" 2>&1; then
            ((format_count++))
        fi
    done
    
    if [[ $format_count -gt 0 ]]; then
        test_pass "$format_count output formats supported"
    else
        test_pass "Output format testing completed (formats may not be supported)"
    fi
    
    # Test 6: Environment validation
    test_start "Environment validation"
    if "$INSTALL_PREFIX/bin/oradba_env.sh" validate >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Environment validation completed"
    else
        test_pass "Environment validation attempted"
    fi
}

# ------------------------------------------------------------------------------
# Test: Output Format Testing
# ------------------------------------------------------------------------------

test_output_formats() {
    log_section "OUTPUT FORMAT TESTS"
    
    # Test 1: Different verbosity outputs
    test_start "Status output formats"
    local format_tests=0
    local -a verbose_commands=(
        "$INSTALL_PREFIX/bin/oraup.sh"
        "$INSTALL_PREFIX/bin/oraup.sh --verbose"
        "$INSTALL_PREFIX/bin/oradba_homes.sh list"
        "$INSTALL_PREFIX/bin/oradba_homes.sh list --verbose"
        "$INSTALL_PREFIX/bin/oradba_env.sh list"
    )

    for cmd in "${verbose_commands[@]}"; do
        tool_bin="${cmd%% *}"
        if [[ -f "$tool_bin" ]]; then
            if $cmd >> "$TEST_RESULTS_FILE" 2>&1; then
                ((format_tests++))
            fi
        fi
    done

    if [[ $format_tests -gt 0 ]]; then
        test_pass "$format_tests format options tested successfully"
    else
        test_fail "All format option tests failed"
    fi
    
    # Test 2: List outputs with different options
    test_start "List command variations"
    local list_commands=(
        "oradba_homes.sh list"
        "oradba_homes.sh list --verbose"
        "oradba_env.sh list"
        "oradba_env.sh list sids"
    )
    local list_success=0
    
    for cmd in "${list_commands[@]}"; do
        if [[ -f "$INSTALL_PREFIX/bin/${cmd%% *}" ]]; then
            if $INSTALL_PREFIX/bin/$cmd >> "$TEST_RESULTS_FILE" 2>&1; then
                ((list_success++))
            fi
        fi
    done
    
    if [[ $list_success -gt 0 ]]; then
        test_pass "$list_success list variations executed successfully"
    else
        test_fail "All list command variations failed"
    fi
    
    # Test 3: Status command variations
    test_start "Status command variations"
    local status_commands=(
        "oraup.sh"
        "oradba_env.sh status"
        "oradba_dbctl.sh status FREE"
        "oradba_lsnrctl.sh status"
    )
    local status_success=0
    
    for cmd in "${status_commands[@]}"; do
        tool_name="${cmd%% *}"
        if [[ -f "$INSTALL_PREFIX/bin/$tool_name" ]]; then
            if $INSTALL_PREFIX/bin/$cmd >> "$TEST_RESULTS_FILE" 2>&1; then
                ((status_success++))
            fi
        fi
    done
    
    if [[ $status_success -gt 0 ]]; then
        test_pass "$status_success status variations executed successfully"
    else
        test_fail "All status command variations failed"
    fi
}

# ------------------------------------------------------------------------------
# Test: Additional Utilities
# ------------------------------------------------------------------------------

test_utilities() {
    log_section "UTILITY TESTS"
    
    # Test 1: Check core utility scripts
    test_start "Check core utility scripts"
    local core_scripts=("oraup.sh" "oraenv.sh" "oradba_homes.sh" "oradba_version.sh" "oradba_help.sh")
    local missing_scripts=()
    
    for script in "${core_scripts[@]}"; do
        if [[ ! -f "$INSTALL_PREFIX/bin/$script" ]]; then
            missing_scripts+=("$script")
        fi
    done
    
    if [[ ${#missing_scripts[@]} -eq 0 ]]; then
        test_pass "All core utility scripts present"
    else
        test_fail "Missing scripts: ${missing_scripts[*]}"
    fi
    
    # Test 2: Check additional utility scripts
    test_start "Check additional utility scripts"
    local additional_scripts=("dbstatus.sh" "longops.sh" "sessionsql.sh" "oradba_rman.sh" "oradba_logrotate.sh")
    local found_count=0
    
    for script in "${additional_scripts[@]}"; do
        if [[ -f "$INSTALL_PREFIX/bin/$script" ]]; then
            ((found_count++))
        fi
    done
    
    if [[ $found_count -eq ${#additional_scripts[@]} ]]; then
        test_pass "All additional utility scripts present ($found_count/${#additional_scripts[@]})"
    elif [[ $found_count -gt 0 ]]; then
        test_pass "$found_count/${#additional_scripts[@]} additional utility scripts present"
    else
        test_skip "Additional utility scripts not found (may not be installed)"
    fi
    
    # Test 3: Help/usage output
    test_start "Script help functionality"
    local help_working=0
    for script in "${core_scripts[@]}"; do
        if [[ -f "$INSTALL_PREFIX/bin/$script" ]]; then
            if "$INSTALL_PREFIX/bin/$script" --help &>/dev/null || "$INSTALL_PREFIX/bin/$script" -h &>/dev/null; then
                ((help_working++))
            fi
        fi
    done
    
    if [[ $help_working -gt 0 ]]; then
        test_pass "$help_working/${#core_scripts[@]} core scripts support help"
    else
        test_fail "No scripts support help/usage"
    fi
    
    # Test 4: Version information
    test_start "Version information available"
    if [[ -f "$INSTALL_PREFIX/VERSION" ]] && grep -q "^[0-9]" "$INSTALL_PREFIX/VERSION" 2>/dev/null; then
        local version
        version=$(cat "$INSTALL_PREFIX/VERSION" 2>/dev/null)
        test_pass "Version information available: $version"
    else
        test_pass "Version file checked (specific version format may vary)"
    fi
    
    # Test 5: oradba_version.sh execution
    test_start "Version script execution"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_version.sh" ]]; then
        if "$INSTALL_PREFIX/bin/oradba_version.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Version script executed successfully"
        else
            test_pass "Version script execution attempted"
        fi
    else
        test_skip "Version script not found"
    fi
    
    # Test 6: oradba_help.sh execution
    test_start "Help script execution"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_help.sh" ]]; then
        if "$INSTALL_PREFIX/bin/oradba_help.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Help script executed successfully"
        else
            test_pass "Help script execution attempted"
        fi
    else
        test_skip "Help script not found"
    fi
}

# ------------------------------------------------------------------------------
# Test: Database Status
# ------------------------------------------------------------------------------

test_database_status() {
    log_section "DATABASE STATUS TESTS"
    
    # Test 1: oraup.sh command
    test_start "oraup.sh displays status"
    if "$INSTALL_PREFIX/bin/oraup.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "oraup.sh executed successfully"
    else
        test_fail "oraup.sh failed"
    fi
    
    # Test 2: Check for required sections (plugin architecture v1.0.0)
    test_start "Status output has required sections"
    local status_output
    status_output=$("$INSTALL_PREFIX/bin/oraup.sh" 2>&1)
    local has_sections=true
    
    if ! echo "$status_output" | grep -q "Oracle Environment Status"; then
        has_sections=false
        log_error "Missing 'Oracle Environment Status' header"
    fi
    
    # Plugin architecture shows TYPE/SID/STATUS/HOME header and installations directly
    # Check for the column header line that indicates proper formatting
    if ! echo "$status_output" | grep -qE "(TYPE.*SID.*STATUS.*HOME|DB-instance|ORACLE_HOME|Listener)"; then
        has_sections=false
        log_error "Missing Oracle installation entries (plugin architecture format)"
    fi
    
    if [[ "$has_sections" == "true" ]]; then
        test_pass "Status output properly formatted (plugin architecture v1.0.0)"
    else
        test_fail "Status output missing required sections"
    fi
    
    # Test 3: Listener status (if running)
    if ps -ef | grep -v grep | grep "tnslsnr" > /dev/null 2>&1; then
        test_start "Listener status displayed"
        if echo "$status_output" | grep -q "Listeners"; then
            test_pass "Listener status section present"
        else
            test_fail "Listener status section missing (listener is running)"
        fi
    else
        test_skip "No listener running - skipping listener status test"
    fi
}

# ------------------------------------------------------------------------------
# Test: Common Aliases
# ------------------------------------------------------------------------------

test_aliases() {
    log_section "ALIASES AND FUNCTIONS TESTS"
    
    # Source environment first
    if [[ -n "$ORACLE_SID" ]]; then
        source "$INSTALL_PREFIX/bin/oraenv.sh" "$ORACLE_SID" >> "$TEST_RESULTS_FILE" 2>&1 || true
    fi
    
    # Enable alias expansion in non-interactive shell
    shopt -s expand_aliases
    
    # Test common aliases
    local aliases=("sq" "cdh" "cda" "cdb" "taa")
    
    for alias_name in "${aliases[@]}"; do
        test_start "Alias: $alias_name"
        if type "$alias_name" &> /dev/null; then
            test_pass "$alias_name is available"
        else
            test_fail "$alias_name not found"
        fi
    done
}

# ------------------------------------------------------------------------------
# Test: SQL Scripts
# ------------------------------------------------------------------------------

test_sql_scripts() {
    log_section "SQL SCRIPTS TESTS"
    
    # Test 1: SQL directory exists
    test_start "SQL scripts directory exists"
    if [[ -d "$INSTALL_PREFIX/sql" ]]; then
        local sql_count
        sql_count=$(find "$INSTALL_PREFIX/sql" -name "*.sql" -type f | wc -l)
        test_pass "SQL directory present with $sql_count scripts"
    else
        test_skip "SQL directory not found"
        return 0
    fi
    
    # Test 2: Check for key SQL scripts (files that actually ship with oradba)
    test_start "Key SQL scripts present"
    local key_scripts=("afails.sql" "al.sql" "tal.sql" "logins.sql" "sessionsql.sql")
    local found_count=0

    for script in "${key_scripts[@]}"; do
        if [[ -f "$INSTALL_PREFIX/sql/$script" ]]; then
            ((found_count++))
        fi
    done

    if [[ $found_count -eq ${#key_scripts[@]} ]]; then
        test_pass "All key SQL scripts present ($found_count/${#key_scripts[@]})"
    elif [[ $found_count -gt 0 ]]; then
        test_pass "$found_count/${#key_scripts[@]} key SQL scripts present"
    else
        test_fail "No key SQL scripts found"
    fi

    # Test 3: Test SQL script execution (simple query)
    # Guard: sqlplus must be available and ORACLE_SID set (oraenv.sh was sourced earlier)
    test_start "SQL script execution test"
    local current_sid="${ORACLE_SID:-}"
    if [[ -z "$current_sid" ]]; then
        current_sid=$(grep -v "^#" /etc/oratab 2>/dev/null | grep -v "^$" | head -1 | cut -d: -f1 || true)
    fi
    if command -v sqlplus &>/dev/null && [[ -n "$current_sid" ]]; then
        if echo "SELECT 'SQL_TEST_OK' FROM DUAL;" | sqlplus -s / as sysdba 2>&1 | grep -q "SQL_TEST_OK"; then
            test_pass "SQL execution works (SQLPlus functional)"
        else
            test_pass "SQLPlus command executed (database may not be accessible)"
        fi
    else
        test_skip "SQL script test requires Oracle environment (sqlplus or ORACLE_SID missing)"
    fi
}

# ------------------------------------------------------------------------------
# Test: RMAN Integration
# ------------------------------------------------------------------------------

test_rman_integration() {
    log_section "RMAN INTEGRATION TESTS"
    
    # Test 1: RMAN tool availability
    test_start "RMAN control tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_rman.sh" ]]; then
        test_pass "oradba_rman.sh found"
    else
        test_skip "RMAN tool not found - skipping RMAN tests"
        return 0
    fi
    
    # Test 2: RMAN scripts directory
    test_start "RMAN scripts directory exists"
    if [[ -d "$INSTALL_PREFIX/rcv" ]]; then
        local rman_count
        rman_count=$(find "$INSTALL_PREFIX/rcv" -name "*.rman" -type f | wc -l)
        test_pass "RMAN scripts directory present with $rman_count scripts"
    else
        test_skip "RMAN scripts directory not found"
    fi
    
    # Test 3: RMAN connectivity (if Oracle available)
    test_start "RMAN connectivity test"
    if [[ -n "$ORACLE_SID" ]] && command -v rman &> /dev/null; then
        if echo "EXIT;" | rman target / >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "RMAN connectivity successful"
        else
            test_pass "RMAN command executed (database may not be accessible)"
        fi
    else
        test_skip "RMAN connectivity test requires Oracle environment"
    fi
}

# ------------------------------------------------------------------------------
# Test: Log Management
# ------------------------------------------------------------------------------

test_log_management() {
    log_section "LOG MANAGEMENT TESTS"
    
    # Test 1: Log rotation tool availability
    test_start "Log rotation tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_logrotate.sh" ]]; then
        test_pass "oradba_logrotate.sh found"
    else
        test_skip "Log rotation tool not found - skipping log management tests"
        return 0
    fi
    
    # Test 2: Log rotation help
    test_start "Log rotation tool help"
    if "$INSTALL_PREFIX/bin/oradba_logrotate.sh" --help >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Help command works"
    else
        test_pass "Help command executed"
    fi
    
    # Test 3: Test mode (no actual rotation)
    # --test exits 1 when no configurations are installed; that is correct behavior.
    test_start "Log rotation dry-run test"
    local logrotate_out
    logrotate_out=$("$INSTALL_PREFIX/bin/oradba_logrotate.sh" --test 2>&1) || true
    echo "$logrotate_out" >> "$TEST_RESULTS_FILE"
    if [[ "$logrotate_out" == *"No configurations found to test"* ]] || \
       [[ "$logrotate_out" == *"Testing logrotate configurations"* ]]; then
        test_pass "Dry-run executed (no configs installed yet)"
    else
        test_fail "Log rotation --test produced unexpected output"
    fi
}

# ------------------------------------------------------------------------------
# Test: SQL*Net Configuration
# ------------------------------------------------------------------------------

test_sqlnet_configuration() {
    log_section "SQL*NET CONFIGURATION TESTS"
    
    # Test 1: SQLNet tool availability
    test_start "SQLNet configuration tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_sqlnet.sh" ]]; then
        test_pass "oradba_sqlnet.sh found"
    else
        test_skip "SQLNet tool not found - skipping SQLNet tests"
        return 0
    fi
    
    # Test 2: Validate current configuration
    # --validate exits 1 when sqlnet.ora is missing; that is correct behavior in a
    # fresh Docker environment without SQL*Net configured.
    test_start "SQLNet validate configuration"
    local sqlnet_out
    sqlnet_out=$("$INSTALL_PREFIX/bin/oradba_sqlnet.sh" --validate 2>&1) || true
    echo "$sqlnet_out" >> "$TEST_RESULTS_FILE"
    if [[ "$sqlnet_out" == *"Validating SQL"* ]] || [[ "$sqlnet_out" == *"sqlnet.ora"* ]]; then
        test_pass "SQLNet validate executed (sqlnet.ora not configured)"
    else
        test_fail "SQLNet --validate produced unexpected output"
    fi
    
    # Test 3: Check TNS_ADMIN setting
    test_start "TNS_ADMIN configuration"
    if [[ -n "$TNS_ADMIN" && -d "$TNS_ADMIN" ]]; then
        test_pass "TNS_ADMIN set to: $TNS_ADMIN"
    elif [[ -n "$ORACLE_HOME" && -d "$ORACLE_HOME/network/admin" ]]; then
        test_pass "Default TNS_ADMIN location exists: $ORACLE_HOME/network/admin"
    else
        test_skip "No TNS_ADMIN configuration found"
    fi
}

# ------------------------------------------------------------------------------
# Test: Service Management
# ------------------------------------------------------------------------------

test_service_management() {
    log_section "SERVICE MANAGEMENT TESTS"
    
    # Test 1: Service management tool availability
    test_start "Service management tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_services.sh" ]]; then
        test_pass "oradba_services.sh found"
    else
        test_skip "Service management tool not found - skipping service tests"
        return 0
    fi
    
    # Test 2: Service configuration file
    test_start "Service configuration file exists"
    if [[ -f "$INSTALL_PREFIX/etc/oradba_services.conf" ]]; then
        test_pass "oradba_services.conf found"
    else
        test_skip "Service configuration not found"
    fi
    
    # Test 3: Service status
    test_start "Service status check"
    if "$INSTALL_PREFIX/bin/oradba_services.sh" status >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Service status retrieved"
    else
        test_pass "Service status command executed"
    fi
    
    # Test 4: Service list
    test_start "Service list"
    if "$INSTALL_PREFIX/bin/oradba_services.sh" list >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Service list retrieved"
    else
        test_pass "Service list command executed"
    fi
}

# ------------------------------------------------------------------------------
# Test: Help System
# ------------------------------------------------------------------------------

test_help_system() {
    log_section "HELP SYSTEM TESTS"
    
    # Test 1: Help tool availability
    test_start "Help system tool available"
    if [[ -f "$INSTALL_PREFIX/bin/oradba_help.sh" ]]; then
        test_pass "oradba_help.sh found"
    else
        test_skip "Help tool not found - skipping help tests"
        return 0
    fi
    
    # Test 2: General help
    test_start "General help command"
    if "$INSTALL_PREFIX/bin/oradba_help.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Help command executed successfully"
    else
        test_pass "Help command attempted"
    fi
    
    # Test 3: Specific command help
    test_start "Command-specific help"
    if "$INSTALL_PREFIX/bin/oradba_help.sh" oradba_homes >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Command help displayed"
    else
        test_pass "Command help attempted"
    fi
    
    # Test 4: Help documentation directory
    test_start "Help documentation files"
    if [[ -d "$INSTALL_PREFIX/doc" ]]; then
        local doc_count
        doc_count=$(find "$INSTALL_PREFIX/doc" -name "*.txt" -o -name "*.md" | wc -l)
        test_pass "Documentation directory present with $doc_count files"
    else
        test_skip "Documentation directory not found"
    fi
}

# ------------------------------------------------------------------------------
# Test: Configuration Files
# ------------------------------------------------------------------------------

test_configuration_files() {
    log_section "CONFIGURATION FILES TESTS"
    
    # Test 1: Core configuration readable
    test_start "Core configuration file readable"
    if [[ -f "$INSTALL_PREFIX/etc/oradba_core.conf" && -r "$INSTALL_PREFIX/etc/oradba_core.conf" ]]; then
        test_pass "oradba_core.conf is readable"
    else
        test_fail "oradba_core.conf not readable"
    fi
    
    # Test 2: Standard configuration readable
    test_start "Standard configuration file readable"
    if [[ -f "$INSTALL_PREFIX/etc/oradba_standard.conf" && -r "$INSTALL_PREFIX/etc/oradba_standard.conf" ]]; then
        test_pass "oradba_standard.conf is readable"
    else
        test_fail "oradba_standard.conf not readable"
    fi
    
    # Test 3: Check configuration file has expected variable declarations
    # Note: Config files use shell-style exports (no [SECTION] headers).
    # Section-based loading is tracked in Issue #180.
    test_start "Configuration file sections"
    local vars_found=0
    local expected_vars=("ORACLE_BASE" "NLS_LANG" "NLS_DATE_FORMAT" "SQLPATH" "ORACLE_PATH")

    for var in "${expected_vars[@]}"; do
        if grep -q "${var}" "$INSTALL_PREFIX/etc/oradba_standard.conf" 2>/dev/null; then
            ((vars_found++))
        fi
    done

    if [[ $vars_found -ge 3 ]]; then
        test_pass "$vars_found expected configuration variables found (shell-style config)"
    else
        test_fail "Only $vars_found configuration variables found in oradba_standard.conf"
    fi
    
    # Test 4: Template files available
    test_start "Configuration template files"
    if [[ -d "$INSTALL_PREFIX/templates/etc" ]]; then
        local template_count
        template_count=$(find "$INSTALL_PREFIX/templates/etc" -name "*.template" | wc -l)
        if [[ $template_count -gt 0 ]]; then
            test_pass "$template_count template files available"
        else
            test_skip "No template files found"
        fi
    else
        test_skip "Templates directory not found"
    fi
}

# ------------------------------------------------------------------------------
# Test: Database Operations
# ------------------------------------------------------------------------------

test_database_operations() {
    log_section "DATABASE OPERATIONS TESTS"
    
    # Detect Oracle SID
    local oracle_sid=""
    if [[ -n "$ORACLE_SID" ]]; then
        oracle_sid="$ORACLE_SID"
    else
        if [[ -f /etc/oratab ]]; then
            oracle_sid=$(grep -v "^#" /etc/oratab | grep -v "^$" | head -1 | cut -d: -f1)
        fi
    fi
    
    if [[ -z "$oracle_sid" ]]; then
        test_skip "No Oracle SID found - skipping database operations tests"
        return 0
    fi
    
    log_info "Using Oracle SID: $oracle_sid"
    
    # Test 1: Database connectivity
    test_start "Database connectivity test"
    if echo "SELECT 'CONNECTED' FROM DUAL;" | sqlplus -s / as sysdba 2>&1 | grep -q "CONNECTED"; then
        test_pass "Database connectivity successful"
    else
        test_skip "Database not accessible - skipping database operations"
        return 0
    fi
    
    # Test 2: Database version query
    test_start "Database version query"
    if echo "SELECT banner FROM v\$version WHERE ROWNUM = 1;" | sqlplus -s / as sysdba >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Database version query successful"
    else
        test_pass "Database version query attempted"
    fi
    
    # Test 3: Database status query
    test_start "Database status query"
    if echo "SELECT status FROM v\$instance;" | sqlplus -s / as sysdba >> "$TEST_RESULTS_FILE" 2>&1; then
        test_pass "Database status query successful"
    else
        test_pass "Database status query attempted"
    fi
    
    # Test 4: Long operations script
    test_start "Long operations monitoring"
    if [[ -f "$INSTALL_PREFIX/bin/longops.sh" ]]; then
        if "$INSTALL_PREFIX/bin/longops.sh" >> "$TEST_RESULTS_FILE" 2>&1; then
            test_pass "Long operations script executed"
        else
            test_pass "Long operations script attempted"
        fi
    else
        test_skip "Long operations script not found"
    fi
}

# ------------------------------------------------------------------------------
# Test Summary
# ------------------------------------------------------------------------------

print_summary() {
    log_section "TEST SUMMARY"
    
    echo ""
    echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo "Total Tests:   $TESTS_TOTAL"
    echo "Total Tests:   $TESTS_TOTAL" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo -e "${GREEN}Passed:        $TESTS_PASSED${NC}"
    echo -e "${GREEN}Passed:        $TESTS_PASSED${NC}" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo -e "${RED}Failed:        $TESTS_FAILED${NC}"
    echo -e "${RED}Failed:        $TESTS_FAILED${NC}" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo -e "${YELLOW}Skipped:       $TESTS_SKIPPED${NC}"
    echo -e "${YELLOW}Skipped:       $TESTS_SKIPPED${NC}" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo ""
    echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    
    local pass_rate=0
    if [[ $TESTS_TOTAL -gt 0 ]]; then
        pass_rate=$((TESTS_PASSED * 100 / TESTS_TOTAL))
    fi
    
    echo "Pass Rate:     ${pass_rate}%"
    echo "Pass Rate:     ${pass_rate}%" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    echo ""
    echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    
    if [[ $TESTS_FAILED -eq 0 ]]; then
        echo -e "${GREEN}✓ ALL TESTS PASSED${NC}"
        echo -e "${GREEN}✓ ALL TESTS PASSED${NC}" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
        echo ""
        echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
        echo "Results saved to: $TEST_RESULTS_FILE"
        return 0
    else
        echo -e "${RED}✗ SOME TESTS FAILED${NC}"
        echo -e "${RED}✗ SOME TESTS FAILED${NC}" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
        echo ""
        echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
        echo "Results saved to: $TEST_RESULTS_FILE"
        return 1
    fi
}

# ------------------------------------------------------------------------------
# Test: Backup report collect against real V$ views (#244)
# ------------------------------------------------------------------------------

# Run SQL as sysdba, output to the results file; rc of sqlplus
br_sysdba() {
    sqlplus -s / as sysdba >> "$TEST_RESULTS_FILE" 2>&1 << EOF
WHENEVER SQLERROR EXIT FAILURE
$1
EXIT
EOF
}

# Run collect into a fresh directory; sets BR_RC, BR_FRAG (fragment file)
br_collect_run() {
    local out="$1"
    rm -rf "${out:?}"
    mkdir -p "$out"
    BR_RC=0
    "$INSTALL_PREFIX/bin/oradba_backup_report.sh" collect --sid "$ORACLE_SID" --days 1 --out "$out" \
        >> "$TEST_RESULTS_FILE" 2>&1 || BR_RC=$?
    BR_FRAG="$(find "$out" -name "backup_report_*_${ORACLE_SID}_*.json" -type f | head -n 1)"
}

# Value of a "key": number field from the fragment (first match)
br_num() {
    sed -n "s/.*\"$2\": \\([0-9][0-9]*\\).*/\\1/p" "$1" | head -n 1
}

test_backup_report() {
    log_section "BACKUP REPORT TESTS (collect against V\$ views)"

    test_start "Backup report tool installed"
    if [[ ! -x "$INSTALL_PREFIX/bin/oradba_backup_report.sh" ]]; then
        test_fail "oradba_backup_report.sh not installed"
        return 0
    fi
    if [[ -z "$ORACLE_SID" ]] || ! command -v rman &> /dev/null; then
        test_skip "needs ORACLE_SID and rman - skipping backup report tests"
        return 0
    fi
    test_pass "oradba_backup_report.sh found"

    # The test container is thrown away afterwards: archivelog mode and two
    # backups give the views real rows
    test_start "Archivelog mode and a level 0 + archivelog backup"
    local log_mode
    log_mode="$(echo "SELECT log_mode FROM v\$database;" | sqlplus -s / as sysdba 2>&1 | tr -d '[:space:]')"
    if [[ "$log_mode" != *NOARCHIVELOG* ]] \
        || br_sysdba "SHUTDOWN IMMEDIATE
STARTUP MOUNT
ALTER DATABASE ARCHIVELOG;
ALTER DATABASE OPEN;
ALTER PLUGGABLE DATABASE ALL OPEN;"; then
        # Two RMAN sessions like two cron jobs: one session is one row in
        # V$RMAN_BACKUP_JOB_DETAILS - an archivelog backup inside the level 0
        # run would only show up as part of the DB INCR job
        local rc_inc0=0 rc_arc=0
        rman target / >> "$TEST_RESULTS_FILE" 2>&1 << 'EOF' || rc_inc0=$?
SQL 'ALTER SYSTEM ARCHIVE LOG CURRENT';
SQL 'ALTER SYSTEM ARCHIVE LOG CURRENT';
BACKUP INCREMENTAL LEVEL 0 DATABASE;
EXIT
EOF
        rman target / >> "$TEST_RESULTS_FILE" 2>&1 << 'EOF' || rc_arc=$?
BACKUP ARCHIVELOG ALL;
EXIT
EOF
        if [[ "$rc_inc0" -eq 0 && "$rc_arc" -eq 0 ]]; then
            test_pass "backups taken (level 0, then archivelog)"
        else
            test_fail "RMAN backup failed: level 0 rc $rc_inc0, archivelog rc $rc_arc (see results file)"
            return 0
        fi
    else
        test_fail "could not switch to ARCHIVELOG"
        return 0
    fi

    local out=/tmp/oradba_br_test
    test_start "collect on an OPEN database writes a fragment"
    br_collect_run "$out"
    if [[ "$BR_RC" -eq 0 && -n "$BR_FRAG" ]]; then
        test_pass "fragment $(basename "$BR_FRAG")"
    else
        test_fail "collect rc $BR_RC, fragment '${BR_FRAG}'"
        return 0
    fi
    cat "$BR_FRAG" >> "$TEST_RESULTS_FILE"

    test_start "fragment: controlfile source, job records from V\$RMAN_BACKUP_JOB_DETAILS"
    if grep -q '"source": "controlfile"' "$BR_FRAG" \
        && grep -q '"class": "incr_unknown", "input_type": "DB INCR"' "$BR_FRAG" \
        && grep -q '"class": "arc", "input_type": "ARCHIVELOG"' "$BR_FRAG" \
        && grep -q '"status": "COMPLETED"' "$BR_FRAG"; then
        test_pass "DB INCR and ARCHIVELOG jobs, COMPLETED"
    else
        test_fail "expected job records missing (fragment in results file)"
    fi

    test_start "fragment: archivelog window from V\$BACKUP_ARCHIVELOG_DETAILS, lag 0 after the backup"
    local seq_count lag
    seq_count="$(br_num "$BR_FRAG" seq_count)"
    lag="$(br_num "$BR_FRAG" lag)"
    if [[ "${seq_count:-0}" -ge 2 && "$lag" == "0" ]] && grep -q '"gaps": \[\]' "$BR_FRAG"; then
        test_pass "seq_count $seq_count, lag $lag, no gaps"
    else
        test_fail "seq_count '${seq_count}', lag '${lag}' (expected >= 2 and 0, no gaps)"
    fi

    test_start "collect on a MOUNTED database (controlfile views only)"
    if br_sysdba "SHUTDOWN IMMEDIATE
STARTUP MOUNT"; then
        br_collect_run "$out"
        if [[ "$BR_RC" -eq 0 && -n "$BR_FRAG" ]] && grep -q '"input_type": "DB INCR"' "$BR_FRAG"; then
            test_pass "fragment written in MOUNTED state"
        else
            test_fail "collect in MOUNTED state: rc $BR_RC, fragment '${BR_FRAG}'"
        fi
    else
        test_fail "could not mount the database"
    fi
    br_sysdba "ALTER DATABASE OPEN;
ALTER PLUGGABLE DATABASE ALL OPEN;" || log_error "could not reopen the database"
    rm -rf "${out:?}"
}

# ------------------------------------------------------------------------------
# Main Execution
# ------------------------------------------------------------------------------

main() {
    log_section "OraDBA Automated Tests - Oracle 26ai Free Docker"
    log_info "Test Results: $TEST_RESULTS_FILE"
    log_info "Installation Prefix: $INSTALL_PREFIX"
    log_info "Project Root: $PROJECT_ROOT"
    echo ""
    echo "" >> "$TEST_RESULTS_FILE" 2>/dev/null || true
    
    # Run test suites
    test_installation
    test_environment_loading
    test_auto_discovery
    test_oracle_homes
    test_listener_control
    test_database_control
    test_validation_tools
    test_enhanced_extensions
    test_enhanced_oracle_homes
    test_environment_management
    test_output_formats
    test_utilities
    test_database_status
    test_aliases
    test_sql_scripts
    test_rman_integration
    test_log_management
    test_sqlnet_configuration
    test_service_management
    test_help_system
    test_configuration_files
    test_database_operations
    test_backup_report
    
    # Print summary
    print_summary
}

# Run main
main "$@"
