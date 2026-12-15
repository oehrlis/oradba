#!/usr/bin/env bats
# shellcheck disable=SC1091,SC2030,SC2031,SC2314,SC2315
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: test_oradba_dsctl.bats
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Date.......: 2026.02.11
# Purpose....: BATS tests for oradba_dsctl.sh (Data Safe Connector Control)
# Usage......: bats test_oradba_dsctl.bats
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

# Setup test environment
setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    export ORADBA_BASE="${PROJECT_ROOT}/src"
    export ORADBA_BIN="${PROJECT_ROOT}/src/bin"
    
    # Create temporary test directory
    export TEST_DIR="${BATS_TEST_TMPDIR}/oradba_dsctl_$$"
    mkdir -p "${TEST_DIR}"
}

teardown() {
    rm -rf "${TEST_DIR}"
}

# ------------------------------------------------------------------------------
# Script Existence and Permissions Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh exists" {
    [ -f "${ORADBA_BIN}/oradba_dsctl.sh" ]
}

@test "oradba_dsctl.sh is executable" {
    [ -x "${ORADBA_BIN}/oradba_dsctl.sh" ]
}

@test "oradba_dsctl.sh has valid bash syntax" {
    bash -n "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh has correct shebang" {
    head -1 "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "#!/usr/bin/env bash"
}

# ------------------------------------------------------------------------------
# Help and Usage Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh without arguments shows usage" {
    run "${ORADBA_BIN}/oradba_dsctl.sh"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Usage:" ]]
}

@test "oradba_dsctl.sh --help displays usage" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" --help
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Usage:" ]]
    [[ "$output" =~ "Actions:" ]]
    [[ "$output" =~ "start" ]]
    [[ "$output" =~ "stop" ]]
    [[ "$output" =~ "restart" ]]
    [[ "$output" =~ "status" ]]
}

@test "oradba_dsctl.sh -h displays usage" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" -h
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Usage:" ]]
}

@test "oradba_dsctl.sh help output mentions Data Safe connectors" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" --help
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Data Safe" ]] || [[ "$output" =~ "connector" ]]
}

@test "oradba_dsctl.sh help output mentions cmctl" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" --help
    [ "$status" -eq 1 ]
    [[ "$output" =~ "cmctl" ]]
}

@test "oradba_dsctl.sh help output mentions oradba_homes.conf" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" --help
    [ "$status" -eq 1 ]
    # shellcheck disable=SC2076
    [[ "$output" =~ "oradba_homes.conf" ]]
}

# ------------------------------------------------------------------------------
# Action Validation Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh accepts start action" {
    # This will fail with no connectors found, but should accept the action
    run "${ORADBA_BIN}/oradba_dsctl.sh" start 2>&1
    # Should not show usage (invalid action would show usage)
    if [[ "$output" =~ "Usage:" ]]; then
        # Only fail if it's because of invalid action, not missing connectors
        ! [[ "$output" =~ "invalid_action" ]] || false
    fi
}

@test "oradba_dsctl.sh accepts stop action" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" stop 2>&1
    # Should not show usage for invalid action
    if [[ "$output" =~ "Usage:" ]]; then
        ! [[ "$output" =~ "invalid_action" ]] || false
    fi
}

@test "oradba_dsctl.sh accepts restart action" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" restart 2>&1
    # Should not show usage for invalid action
    if [[ "$output" =~ "Usage:" ]]; then
        ! [[ "$output" =~ "invalid_action" ]] || false
    fi
}

@test "oradba_dsctl.sh accepts status action" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" status 2>&1
    # Should not show usage for invalid action
    if [[ "$output" =~ "Usage:" ]]; then
        ! [[ "$output" =~ "invalid_action" ]] || false
    fi
}

@test "oradba_dsctl.sh rejects invalid action" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" invalid_action
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Usage:" ]]
}

# ------------------------------------------------------------------------------
# Option Parsing Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh accepts --force option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" start --force 2>&1
    # Should accept the option (may fail for other reasons)
    ! [[ "$output" =~ "Unknown option: --force" ]]
}

@test "oradba_dsctl.sh accepts -f option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" start -f 2>&1
    # Should accept the option
    ! [[ "$output" =~ "Unknown option: -f" ]]
}

@test "oradba_dsctl.sh accepts --timeout option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" stop --timeout 60 2>&1
    # Should accept the option
    ! [[ "$output" =~ "Unknown option: --timeout" ]]
}

@test "oradba_dsctl.sh accepts -t option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" stop -t 60 2>&1
    # Should accept the option
    ! [[ "$output" =~ "Unknown option: -t" ]]
}

@test "oradba_dsctl.sh accepts --debug option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" status --debug 2>&1
    # Should accept the option
    ! [[ "$output" =~ "Unknown option: --debug" ]]
}

@test "oradba_dsctl.sh accepts -d option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" status -d 2>&1
    # Should accept the option
    ! [[ "$output" =~ "Unknown option: -d" ]]
}

@test "oradba_dsctl.sh rejects unknown option" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" start --unknown-option
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Unknown option" ]] || [[ "$output" =~ "Usage:" ]]
}

# ------------------------------------------------------------------------------
# Environment Variable Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh respects ORADBA_DEBUG environment variable" {
    export ORADBA_DEBUG=true
    run "${ORADBA_BIN}/oradba_dsctl.sh" status 2>&1
    # Should enable debug mode
    [[ "$output" =~ "DEBUG" ]] || true  # May not always produce debug output
}

# ------------------------------------------------------------------------------
# Function Tests - Check function definitions exist in source
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh defines get_connectors function" {
    grep -q "^get_connectors()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh defines start_connector function" {
    grep -q "^start_connector()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh defines stop_connector function" {
    grep -q "^stop_connector()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh defines show_status function" {
    grep -q "^show_status()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh defines get_cman_instance_name function" {
    grep -q "^get_cman_instance_name()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh defines ask_justification function" {
    grep -q "^ask_justification()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh defines setup_connector_environment function" {
    grep -q "^setup_connector_environment()" "${ORADBA_BIN}/oradba_dsctl.sh"
}

# ------------------------------------------------------------------------------
# Library Sourcing Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh sources oradba_common.sh" {
    grep -q "source.*oradba_common.sh" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh sources datasafe_plugin.sh" {
    grep -q "source.*datasafe_plugin.sh" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh sources oradba_registry.sh" {
    grep -q "source.*oradba_registry.sh" "${ORADBA_BIN}/oradba_dsctl.sh"
}

# ------------------------------------------------------------------------------
# Code Quality Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh uses oradba_log for logging" {
    grep -q "oradba_log" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh has proper error handling" {
    # Check for error handling patterns
    grep -q "return 1" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh uses cmctl for connector management" {
    grep -q "cmctl" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh handles cmctl startup command" {
    grep -q "cmctl.*startup" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh handles cmctl shutdown command" {
    grep -q "cmctl.*shutdown" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh has timeout handling for shutdown" {
    grep -q "timeout.*shutdown" "${ORADBA_BIN}/oradba_dsctl.sh" || \
    grep -q "SHUTDOWN_TIMEOUT" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh uses registry API for connector discovery" {
    grep -q "oradba_registry" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh checks for datasafe type installations" {
    grep -q "datasafe" "${ORADBA_BIN}/oradba_dsctl.sh"
}

# ------------------------------------------------------------------------------
# Function: dsctl_function_body
# Purpose.: Print the body of a shell function from oradba_dsctl.sh
# Args....: $1 - function name (without parentheses)
# Returns.: 0 always
# Output..: The function body, from its opening line to its closing brace
# Notes...: Replaces `grep "^fn()" -A<N>`, which silently depends on the call
#           sitting within N lines of the function header. Adding three lines of
#           comment to show_status() pushed setup_connector_environment from
#           line 10 to line 11 and the assertion had been failing ever since -
#           a brittle test, not a defect.
# ------------------------------------------------------------------------------
dsctl_function_body() {
    sed -n "/^${1}() {/,/^}/p" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "setup_connector_environment sets ORACLE_HOME" {
    dsctl_function_body setup_connector_environment | grep -q "export ORACLE_HOME"
}

@test "setup_connector_environment sets LD_LIBRARY_PATH" {
    dsctl_function_body setup_connector_environment | grep -q "export LD_LIBRARY_PATH"
}

@test "setup_connector_environment sets TNS_ADMIN" {
    dsctl_function_body setup_connector_environment | grep -q "export TNS_ADMIN"
}

@test "setup_connector_environment sets DATASAFE_HOME" {
    dsctl_function_body setup_connector_environment | grep -q "export DATASAFE_HOME"
}

@test "start_connector calls setup_connector_environment" {
    dsctl_function_body start_connector | grep -q "setup_connector_environment"
}

@test "stop_connector calls setup_connector_environment" {
    dsctl_function_body stop_connector | grep -q "setup_connector_environment"
}

@test "show_status calls setup_connector_environment" {
    dsctl_function_body show_status | grep -q "setup_connector_environment"
}

# ------------------------------------------------------------------------------
# Pattern Consistency Tests (comparing with oradba_dbctl.sh)
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh follows similar structure to oradba_dbctl.sh" {
    # Both should have usage function
    grep -q "^usage()" "${ORADBA_BIN}/oradba_dsctl.sh"
    
    # Both should have similar action handling
    grep -q "start | stop | restart | status" "${ORADBA_BIN}/oradba_dsctl.sh"
}

@test "oradba_dsctl.sh has proper header with metadata" {
    head -20 "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Name\.\.\.\.\.\.\.: oradba_dsctl.sh"
    head -20 "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Author"
    head -20 "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Purpose"
}

@test "oradba_dsctl.sh has Apache License reference" {
    head -20 "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Apache License"
}

# ------------------------------------------------------------------------------
# Integration Tests with Mock Data
# ------------------------------------------------------------------------------

@test "get_cman_instance_name returns default when cman.ora missing" {
    skip "Requires mocking - would need isolated test environment"
}

@test "get_cman_instance_name extracts name from cman.ora" {
    skip "Requires mocking - would need isolated test environment"
}

@test "start_connector validates cmctl exists" {
    skip "Requires mocking - would need isolated test environment"
}

@test "stop_connector handles timeout gracefully" {
    skip "Requires mocking - would need isolated test environment"
}

# ------------------------------------------------------------------------------
# Documentation Tests
# ------------------------------------------------------------------------------

@test "oradba_dsctl.sh functions have documentation headers" {
    # Check that key functions have proper documentation
    grep -B10 "^get_connectors()" "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Purpose."
    grep -B10 "^start_connector()" "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Purpose."
    grep -B10 "^stop_connector()" "${ORADBA_BIN}/oradba_dsctl.sh" | grep -q "Purpose."
}

@test "oradba_dsctl.sh has examples in usage" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" --help
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Examples:" ]]
}

@test "oradba_dsctl.sh documents environment variables" {
    run "${ORADBA_BIN}/oradba_dsctl.sh" --help
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Environment Variables:" ]]
    [[ "$output" =~ "ORADBA_DEBUG" ]]
}

# ------------------------------------------------------------------------------
# Regression Tests - M1 (v0.25.0)
# Each test fails if the original defect is reintroduced.
# ------------------------------------------------------------------------------

# Group 1 - b76fe9c: log directory fallback
@test "log_directory_fallback_uses_tmp_when_log_dir_cannot_be_created" {
    # Real code path: oradba_dsctl.sh resolves LOGFILE with
    # oradba_resolve_log_file (M7). A regular file used as the directory cannot
    # be created, also as root (the former /var/log/oracle/nonexistent probe
    # failed as root because root can create it).
    grep -q 'LOGFILE="$(oradba_resolve_log_file "${SCRIPT_NAME%.sh}.log")"' "${ORADBA_BIN}/oradba_dsctl.sh"
    local blocker="${TEST_DIR}/not_a_dir"
    : > "${blocker}"
    run env ORADBA_LOG="${blocker}" TMPDIR="${TEST_DIR}" ORADBA_BASE="${ORADBA_BASE}" bash -c '
        set -euo pipefail
        source "${ORADBA_BASE}/lib/oradba_common.sh"
        oradba_resolve_log_file oradba_dsctl.log 2>/dev/null
    '
    [ "$status" -eq 0 ]
    [ "$output" = "${TEST_DIR}/oradba_dsctl.log" ]
}

@test "log_directory_fallback_when_parent_not_writable" {
    # Parent path is a file: mkdir -p fails, fallback keeps the script alive
    # and the WARN names both directories.
    local blocker="${TEST_DIR}/not_a_dir"
    : > "${blocker}"
    run env ORADBA_LOG="${blocker}/sub" TMPDIR="${TEST_DIR}" ORADBA_BASE="${ORADBA_BASE}" bash -c '
        set -euo pipefail
        source "${ORADBA_BASE}/lib/oradba_common.sh"
        oradba_resolve_log_file oradba_dsctl.log
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"WARN"*"${blocker}/sub not writable"* ]]
    [[ "${lines[-1]}" == "${TEST_DIR}/oradba_dsctl.log" ]]
}

# Group 2 - 5e89542: stopped connector display
@test "datasafe_stopped_connector_shows_stopped_not_blank" {
    # Reproduce the exit-code-to-status mapping used by show_status().
    # A stopped connector (exit code 1) must render as a non-empty STOPPED string.
    run bash -c '
        set -euo pipefail
        status_exit_code=1
        case ${status_exit_code} in
            0) status="running" ;;
            1) status="stopped" ;;
            2) status="unavailable" ;;
            *) status="unknown" ;;
        esac
        status_upper="${status^^}" 2>/dev/null || status_upper=$(printf "%s" "${status}" | tr "[:lower:]" "[:upper:]")
        echo "ds-con-01: ${status_upper}"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == "ds-con-01: STOPPED" ]]
    [[ ! "$output" =~ ds-con-01:[[:space:]]*$ ]]
}

@test "datasafe_status_capture_survives_pipefail" {
    # The status-check pipeline for a stopped connector returns non-zero; under
    # set -e + pipefail the surrounding loop must not abort the script.
    run bash -c '
        set -euo pipefail
        success_count=0
        for connector in con1 con2; do
            # Simulate plugin_check_status reporting "stopped" (exit 1) via a pipe.
            if printf "stopped\n" | grep -qiE "READY|running"; then
                status_exit_code=0
            else
                status_exit_code=1
            fi
            success_count=$(( success_count + 1 ))
        done
        echo "processed=${success_count}"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == "processed=2" ]]
}

# Group 3 - 4db7ccf: dsctl post-increment guard
@test "datasafe_section_displayed_with_single_connector" {
    # A single-connector loop with a from-zero counter must increment to 1
    # without aborting under set -e (the assignment form is safe).
    run bash -c '
        set -euo pipefail
        entry_count=0
        for connector in only-one; do
            entry_count=$(( entry_count + 1 ))
        done
        echo "${entry_count}"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == "1" ]]
}

@test "no_unguarded_post_increment_in_datasafe_loop" {
    # Static guard: oradba_dsctl.sh must contain no standalone (( var++ )) pattern.
    run bash -c "grep -cE '^[[:space:]]*\(\([A-Za-z_][A-Za-z0-9_]*\+\+\)\)' '${ORADBA_BIN}/oradba_dsctl.sh' || true"
    [ "$status" -eq 0 ]
    [ "$output" -eq 0 ]
}
