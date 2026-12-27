#!/usr/bin/env bats
# shellcheck disable=SC1090,SC1091,SC2030,SC2031,SC2314,SC2315
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: test_oradba_version.bats
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.02.11
# Revision...: 0.4.0
# Purpose....: BATS tests for oradba_version.sh utility
# Notes......: Tests version checking, integrity verification, and update checking
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

# Setup test environment
load helpers/sha256

setup() {
    # Find project root
    if [[ -f "VERSION" ]]; then
        PROJECT_ROOT="$(pwd)"
    elif [[ -f "../VERSION" ]]; then
        PROJECT_ROOT="$(cd .. && pwd)"
    else
        skip "Cannot find project root"
    fi
    
    ORADBA_VERSION="${PROJECT_ROOT}/src/bin/oradba_version.sh"
    VERSION_FILE="${PROJECT_ROOT}/VERSION"
    
    # Skip if script doesn't exist
    [[ -f "$ORADBA_VERSION" ]] || skip "oradba_version.sh not found"
    
    # Create temporary test installation
    TEST_INSTALL_DIR="$(mktemp -d)"
    export ORADBA_BASE="$TEST_INSTALL_DIR"
}

# Cleanup after tests
teardown() {
    if [[ -n "$TEST_INSTALL_DIR" ]] && [[ -d "$TEST_INSTALL_DIR" ]]; then
        rm -rf "$TEST_INSTALL_DIR"
    fi
}

# ------------------------------------------------------------------------------
# Basic functionality tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh exists and is executable" {
    [[ -x "$ORADBA_VERSION" ]]
}

@test "oradba_version.sh --help shows usage" {
    run "$ORADBA_VERSION" --help
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "Usage:" ]]
    [[ "$output" =~ "--check" ]]
    [[ "$output" =~ "--verify" ]]
    [[ "$output" =~ "--update-check" ]]
}

@test "oradba_version.sh with no args shows version info" {
    # Setup minimal test installation
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    
    run "$ORADBA_VERSION"
    [[ "$status" -eq 1 ]] # Expected to fail without checksum file
    [[ "$output" =~ "OraDBA Version Information" ]]
}

# ------------------------------------------------------------------------------
# Version checking tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh --check shows version from VERSION file" {
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    
    run "$ORADBA_VERSION" --check
    [[ "$status" -eq 0 ]]
    [[ -n "$output" ]]
    # Should match version pattern (e.g., 0.3.3, 0.4.0, 1.0.0-dev)
    [[ "$output" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?$ ]]
}

@test "oradba_version.sh --check fails without VERSION file" {
    run "$ORADBA_VERSION" --check
    [[ "$status" -eq 1 ]]
    [[ "$output" == "unknown" ]]
}

# ------------------------------------------------------------------------------
# Integrity verification tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh --verify fails without checksum file" {
    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 1 ]]
    [[ "$output" =~ "ERROR: Checksum file not found" ]]
}

@test "oradba_version.sh --verify succeeds with valid checksums" {
    # Create minimal test installation with checksums
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "test content" > "$TEST_INSTALL_DIR/bin/test.sh"
    
    # Generate checksum
    cd "$TEST_INSTALL_DIR" || return 1
    echo "# Test checksums" > .oradba.checksum
    sha256_cmd VERSION >> .oradba.checksum
    sha256_cmd bin/test.sh >> .oradba.checksum
    cd - > /dev/null || return 1
    
    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "Installation integrity verified" ]]
}

@test "oradba_version.sh --verify detects modified files" {
    # Create test installation
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "original content" > "$TEST_INSTALL_DIR/bin/test.sh"
    
    # Generate checksum
    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd bin/test.sh > .oradba.checksum
    
    # Modify file after checksum generation
    echo "modified content" > bin/test.sh
    cd - > /dev/null || return 1
    
    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 1 ]]
    [[ "$output" =~ "FAILED" ]]
}

@test "oradba_version.sh --verify shows clean output for modified files" {
    # Create test installation
    mkdir -p "$TEST_INSTALL_DIR/bin" "$TEST_INSTALL_DIR/etc"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "original" > "$TEST_INSTALL_DIR/bin/test.sh"
    echo "config" > "$TEST_INSTALL_DIR/etc/config.conf"
    
    # Generate checksums
    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd bin/test.sh etc/config.conf > .oradba.checksum
    
    # Modify one file
    echo "modified" > bin/test.sh
    cd - > /dev/null || return 1
    
    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 1 ]]
    # Check for clean output format
    [[ "$output" =~ bin/test\.sh:\ MODIFIED ]]
    [[ "$output" =~ "Summary:" ]]
    [[ "$output" =~ "Modified files: 1" ]]
}

# Build a PATH with the tools oradba_version.sh needs, optionally plus shasum
make_tool_path() {
    local dir="$1" with_shasum="$2" tool tool_path
    mkdir -p "$dir"
    for tool in bash grep awk wc tr cat basename dirname date sed cut sort head tail mktemp ls find uname; do
        tool_path="$(type -P "$tool")" || continue
        ln -sf "$tool_path" "$dir/$tool"
    done
    if [[ "$with_shasum" == "yes" ]]; then
        tool_path="$(type -P shasum)" || return 1
        ln -sf "$tool_path" "$dir/shasum"
    fi
}

@test "oradba_version.sh --verify uses shasum when sha256sum is missing" {
    command -v shasum > /dev/null || skip "shasum not available"
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "original" > "$TEST_INSTALL_DIR/bin/test.sh"
    (cd "$TEST_INSTALL_DIR" && shasum -a 256 bin/test.sh > .oradba.checksum)
    make_tool_path "${BATS_TEST_TMPDIR}/tools" yes

    run env PATH="${BATS_TEST_TMPDIR}/tools" ORADBA_BASE="$TEST_INSTALL_DIR" bash "$ORADBA_VERSION" --verify
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "Installation integrity verified" ]]
}

@test "oradba_version.sh --verify names the missing SHA-256 tool" {
    # Used to print "FAILED" with "Total issues: 0"
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "original" > "$TEST_INSTALL_DIR/bin/test.sh"
    echo "0000  bin/test.sh" > "$TEST_INSTALL_DIR/.oradba.checksum"
    make_tool_path "${BATS_TEST_TMPDIR}/tools" no

    run env PATH="${BATS_TEST_TMPDIR}/tools" ORADBA_BASE="$TEST_INSTALL_DIR" bash "$ORADBA_VERSION" --verify
    [[ "$status" -ne 0 ]]
    [[ "$output" =~ "neither sha256sum nor shasum found" ]]
    [[ ! "$output" =~ "Total issues" ]]
}

@test "oradba_version.sh --verify shows missing files correctly" {
    # Create test installation
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "content" > "$TEST_INSTALL_DIR/bin/test.sh"
    
    # Generate checksums
    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd bin/test.sh > .oradba.checksum
    # Add a properly formatted checksum for a file that doesn't exist
    echo "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  bin/missing.sh" >> .oradba.checksum
    cd - > /dev/null || return 1
    
    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 1 ]]
    # Check for missing file in clean format
    [[ "$output" =~ bin/missing\.sh:\ MISSING ]]
    [[ "$output" =~ "Summary:" ]]
    [[ "$output" =~ "Missing files:" ]]
}

@test "oradba_version.sh --verify ignores runtime-managed template cache files" {
    # Create test installation with template cache files included in checksum
    mkdir -p "$TEST_INSTALL_DIR/templates/oradba_extension"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "v0.4.0" > "$TEST_INSTALL_DIR/templates/oradba_extension/.version"
    echo "template content" > "$TEST_INSTALL_DIR/templates/oradba_extension/extension-template.tar.gz"

    # Generate checksums then modify runtime-managed files
    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd VERSION templates/oradba_extension/.version templates/oradba_extension/extension-template.tar.gz > .oradba.checksum
    echo "v0.4.1" > templates/oradba_extension/.version
    echo "new template content" > templates/oradba_extension/extension-template.tar.gz
    cd - > /dev/null || return 1

    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "Installation integrity verified" ]]
    [[ "$output" != *"templates/oradba_extension/.version: MODIFIED"* ]]
    [[ "$output" != *"templates/oradba_extension/extension-template.tar.gz: MODIFIED"* ]]
}

@test "oradba_version.sh --verify does not report runtime template cache as additional files" {
    # Simulate release artifact where template cache files are runtime-generated and
    # not present in .oradba.checksum, then ensure --verify stays clean.
    mkdir -p "$TEST_INSTALL_DIR/templates/oradba_extension"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "v0.4.1" > "$TEST_INSTALL_DIR/templates/oradba_extension/.version"
    echo "template runtime content" > "$TEST_INSTALL_DIR/templates/oradba_extension/extension-template.tar.gz"

    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd VERSION > .oradba.checksum
    cd - > /dev/null || return 1

    run "$ORADBA_VERSION" --verify
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "Installation integrity verified" ]]
    [[ "$output" != *"Additional files detected"* ]]
    [[ "$output" != *"templates/oradba_extension/.version"* ]]
    [[ "$output" != *"templates/oradba_extension/extension-template.tar.gz"* ]]
}

# ------------------------------------------------------------------------------
# Update checking tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh --update-check queries GitHub" {
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    
    run "$ORADBA_VERSION" --update-check
    # Status can be 0 (up to date), 1 (error), or 2 (update available)
    [[ "$status" -ge 0 ]] && [[ "$status" -le 2 ]]
    
    # Should show version comparison (if network available)
    if [[ "$status" -ne 1 ]]; then
        [[ "$output" =~ "Current version:" ]]
        [[ "$output" =~ "Latest version:" ]]
    fi
}

@test "oradba_version.sh --update-check handles network errors gracefully" {
    skip "Network error test requires mocking - tested manually"
}

# ------------------------------------------------------------------------------
# Info command tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh --info shows comprehensive information" {
    # Create complete test installation
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "test" > "$TEST_INSTALL_DIR/bin/test.sh"
    
    # Create install info
    cat > "$TEST_INSTALL_DIR/.install_info" <<EOF
install_date=2025-12-16T10:00:00Z
install_version=0.4.0
install_method=installer
install_user=testuser
EOF
    
    # Create checksum
    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd VERSION bin/test.sh > .oradba.checksum
    cd - > /dev/null || return 1
    
    run "$ORADBA_VERSION" --info
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "OraDBA Version Information" ]]
    [[ "$output" =~ "Version:" ]]
    [[ "$output" =~ "Install Path:" ]]
    # Heading is "Installation:", not "Installation Details:" - renamed in
    # 5cd54df (compact Installation/Extensions display) without updating this
    # assertion, which is why the test had been red since v1.0.0.
    [[ "$output" =~ "Installation:" ]]
    # Assert the fields the compact block actually prints, so a future rename
    # cannot pass on the heading alone.
    [[ "$output" =~ "Installed:" ]]
    [[ "$output" =~ "Method:" ]]
    [[ "$output" =~ "Installation integrity verified" ]]
}

# ------------------------------------------------------------------------------
# Error handling tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh rejects invalid options" {
    run "$ORADBA_VERSION" --invalid-option
    [[ "$status" -eq 1 ]]
    [[ "$output" =~ "Unknown option" ]]
}

@test "oradba_version.sh handles missing ORADBA_BASE gracefully" {
    unset ORADBA_BASE
    
    # Should detect base from script location
    run "$ORADBA_VERSION" --check
    # Will fail due to missing VERSION, but shouldn't crash
    [[ "$status" -eq 1 ]]
}

# ------------------------------------------------------------------------------
# Integration tests
# ------------------------------------------------------------------------------

@test "oradba_version.sh works from symlink" {
    skip "Symlink test requires actual installation"
}

@test "oradba_version.sh verifies actual installation" {
    skip "Requires full installation to test"
}

# ------------------------------------------------------------------------------
# CF-009 First-Iteration Regression
# The --verify path increments missing_count / modified_count counters starting
# from 0. With a single checksummed file, the verification loop must complete
# its first iteration cleanly. A reverted from-zero arithmetic fix (CF-001/M1)
# would abort the script under set -e before reporting the result.
# ------------------------------------------------------------------------------

@test "oradba_version_reports_single_home_correctly" {
    # Single-file installation with exactly one entry in the checksum manifest
    mkdir -p "$TEST_INSTALL_DIR/bin"
    cp "$VERSION_FILE" "$TEST_INSTALL_DIR/"
    echo "single content" > "$TEST_INSTALL_DIR/bin/only.sh"

    cd "$TEST_INSTALL_DIR" || return 1
    sha256_cmd bin/only.sh > .oradba.checksum
    cd - > /dev/null || return 1

    # First (and only) iteration of the verify loop must run and report success
    run "$ORADBA_VERSION" --verify
    [ "$status" -eq 0 ]
    [[ "$output" =~ "Installation integrity verified" ]]
}

# ------------------------------------------------------------------------------
# .checksumignore pattern conversion (get_checksum_exclusions)
# ------------------------------------------------------------------------------

# Load get_checksum_exclusions without running main()
load_checksum_exclusions() {
    source <(sed -n '/^get_checksum_exclusions() {/,/^}/p' "$ORADBA_VERSION")
}

@test "get_checksum_exclusions escapes slashes inside patterns" {
    load_checksum_exclusions
    local ext_dir="${TEST_INSTALL_DIR}/ext"
    mkdir -p "$ext_dir"
    printf '%s\n' 'etc/autoupgrade.env' 'etc/*.env' 'jar/*.jar' 'keystore/' > "${ext_dir}/.checksumignore"

    local exclusions
    exclusions=$(get_checksum_exclusions "$ext_dir")
    [[ "$exclusions" == *'/^etc\/autoupgrade\.env$/'* ]]
    [[ "$exclusions" == *'/^jar\/.*\.jar$/'* ]]
    [[ "$exclusions" == *'/^keystore\//'* ]]

    # The generated expression must be valid awk and filter the right entries
    printf '%s\n' 'h1  etc/autoupgrade.env' 'h2  etc/other.env' 'h3  jar/au.jar' \
        'h4  keystore/cwallet.sso' 'h5  bin/tool.sh' 'h6  etc/tool.conf' > "${ext_dir}/sums"
    run awk "!(${exclusions}) {print \$2}" "${ext_dir}/sums"
    [[ "$status" -eq 0 ]]
    [[ "$output" == $'bin/tool.sh\netc/tool.conf' ]]
}

@test "get_checksum_exclusions: documented semantics - * crosses /, patterns anchored at the root (#236)" {
    load_checksum_exclusions
    local ext_dir="${TEST_INSTALL_DIR}/ext236"
    mkdir -p "$ext_dir"
    printf '%s\n' 'etc/*.env' '*.key' 'tmp/' > "${ext_dir}/.checksumignore"

    local exclusions
    exclusions=$(get_checksum_exclusions "$ext_dir")
    printf '%s\n' 'h1  etc/a.env' 'h2  etc/groups/os-fixed-gid.env' 'h3  root.key' \
        'h4  sub/dir/deep.key' 'h5  tmp/x' 'h6  sub/tmp/x' 'h7  bin/tool.sh' > "${ext_dir}/sums"
    run awk "!(${exclusions}) {print \$2}" "${ext_dir}/sums"
    [[ "$status" -eq 0 ]]
    # * matches across directories (etc/groups/..., sub/dir/deep.key);
    # a directory pattern only matches that directory at the extension root
    [[ "$output" == $'sub/tmp/x\nbin/tool.sh' ]]
}

@test "get_checksum_exclusions keeps default exclusions without ignore file" {
    load_checksum_exclusions
    local exclusions
    exclusions=$(get_checksum_exclusions "${TEST_INSTALL_DIR}")
    # shellcheck disable=SC2016 # literal awk expression, $2 must not expand
    [[ "$exclusions" == '$2 ~ /^\.extension$/ || $2 ~ /^\.checksumignore$/ || $2 ~ /^log\//' ]]
}

@test "check_extension_checksums skips update backup directories by name" {
    # Load the check and its helpers without running main(); stub the extensions.sh parts
    for fn in check_extension_checksums get_checksum_exclusions resolve_sha256_cmd; do
        source <(sed -n "/^${fn}() {/,/^}/p" "$ORADBA_VERSION")
    done
    is_extension_enabled() { return 0; }
    # shellcheck disable=SC2034 # read by the sourced check_extension_checksums
    BACKUP_DIR_PATTERN='_backup_[0-9]{8}_[0-9]{6}$'
    # shellcheck disable=SC2034 # read by the sourced check_extension_checksums
    RED="" GREEN="" BLUE="" NC=""
    BASE_DIR="${TEST_INSTALL_DIR}/oradba"
    # shellcheck disable=SC2034 # read by the sourced check_extension_checksums
    ORADBA_LOCAL_BASE="${TEST_INSTALL_DIR}"
    mkdir -p "$BASE_DIR"

    local ext
    for ext in odb_test odb_test_backup_20261015_164657; do
        mkdir -p "${TEST_INSTALL_DIR}/${ext}/bin"
        echo "echo ${ext}" > "${TEST_INSTALL_DIR}/${ext}/bin/tool.sh"
        (cd "${TEST_INSTALL_DIR}/${ext}" && resolve_sha256_cmd && "${SHA256_CMD[@]}" bin/tool.sh > .extension.checksum)
    done

    run check_extension_checksums
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Skipped 'odb_test_backup_20261015_164657': update backup"* ]]
    [[ "$output" == *"Extension 'odb_test': verified (1 files)"* ]]
    [[ "$output" != *"Extension 'odb_test_backup_20261015_164657': verified"* ]]
}
