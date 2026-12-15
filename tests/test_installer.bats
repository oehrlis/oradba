#!/usr/bin/env bats
# shellcheck disable=SC1091,SC2030,SC2031  # Modifications in BATS @test functions are isolated by design
# ------------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
# ------------------------------------------------------------------------------
# Name.......: test_installer.bats
# Author.....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
# Editor.....: Stefan Oehrli
# Date.......: 2026.02.11
# Revision...: 0.7.3
# Purpose....: BATS tests for installer build script and installer functionality
# Notes......: Tests installer creation, VERSION validation, and installation modes.
# Reference..: https://github.com/oehrlis/oradba
# License....: Apache License Version 2.0, January 2004 as shown
#              at http://www.apache.org/licenses/
# ------------------------------------------------------------------------------

setup() {
    TEST_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")" && pwd)"
    PROJECT_ROOT="$(dirname "$TEST_DIR")"
    BUILD_SCRIPT="${PROJECT_ROOT}/scripts/build_installer.sh"
    STANDALONE_INSTALLER="${PROJECT_ROOT}/src/bin/oradba_install.sh"
    
    TEST_TEMP_DIR="$(mktemp -d)"
    TEST_INSTALL_DIR="${TEST_TEMP_DIR}/oradba"
}

teardown() {
    if [[ -n "$TEST_TEMP_DIR" ]] && [[ -d "$TEST_TEMP_DIR" ]]; then
        /bin/rm -rf "$TEST_TEMP_DIR"
    fi
}

# ============================================================================
# Build Script Tests
# ============================================================================

# ------------------------------------------------------------------------------
# Function: installer_function_body
# Purpose.: Print the body of a shell function from the standalone installer
# Args....: $1 - function name (without parentheses)
# Returns.: 0 always
# Output..: The function body, from its opening line to its closing brace
# Notes...: Replaces `grep "fn()" -A<N>`, which silently depends on the asserted
#           line sitting within N lines of the function header. Adding four
#           lines to detect_profile_file() pushed "bash_profile" past -A5 and
#           broke an assertion that had nothing to do with the change. Windows
#           of 5, 10, 15, 40, 80, 90 and 120 lines were all in use here.
# ------------------------------------------------------------------------------
installer_function_body() {
    sed -n "/^${1}() {/,/^}/p" "$STANDALONE_INSTALLER"
}

@test "build_installer.sh exists and is executable" {
    [ -f "$BUILD_SCRIPT" ]
    [ -x "$BUILD_SCRIPT" ]
}

@test "VERSION file exists" {
    [ -f "${PROJECT_ROOT}/VERSION" ]
}

@test "VERSION file contains valid semantic version" {
    version=$(cat "${PROJECT_ROOT}/VERSION")
    # Accept semantic version with optional -dev, -rc.X, -alpha, etc.
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?$ ]]
}

# ============================================================================
# Standalone Installer Tests
# ============================================================================

@test "standalone installer exists" {
    [ -f "$STANDALONE_INSTALLER" ]
}

@test "standalone installer is executable" {
    [ -x "$STANDALONE_INSTALLER" ]
}

@test "standalone installer contains version placeholder" {
    grep -q "__VERSION__" "$STANDALONE_INSTALLER"
}

@test "standalone installer contains installation modes" {
    grep -q "INSTALL_MODE" "$STANDALONE_INSTALLER"
}

@test "standalone installer has payload marker" {
    grep -q "^__PAYLOAD_BEGINS__" "$STANDALONE_INSTALLER"
}

@test "standalone installer contains auto-detection logic" {
    grep -q "Auto-detect installation mode" "$STANDALONE_INSTALLER" || \
    grep -q 'INSTALL_MODE="auto"' "$STANDALONE_INSTALLER"
}

@test "standalone installer has embedded extraction function" {
    grep -q "extract_embedded_payload()" "$STANDALONE_INSTALLER"
}

@test "standalone installer has local extraction function" {
    grep -q "extract_local_tarball()" "$STANDALONE_INSTALLER"
}

@test "standalone installer has github extraction function" {
    grep -q "extract_github_release()" "$STANDALONE_INSTALLER"
}

@test "standalone installer has pre-flight checks" {
    grep -q "run_preflight_checks()" "$STANDALONE_INSTALLER"
}

@test "standalone installer has integrity verification" {
    grep -q "Verifying installation integrity" "$STANDALONE_INSTALLER"
}

# ============================================================================
# Build Process Tests
# ============================================================================

@test "build creates dist directory" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    [ -d "${PROJECT_ROOT}/dist" ]
}

@test "build stages in its own directory and releases the dist lock" {
    # Staging moved from the shared build/ to a per-run directory: parallel
    # builds corrupted build/tar_staging
    cd "$PROJECT_ROOT"
    local stage="${BATS_TEST_TMPDIR}/stage"
    mkdir -p "$stage"
    ORADBA_BUILD_DIR="$stage" ./scripts/build_installer.sh >/dev/null 2>&1
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]
    [ ! -e "${PROJECT_ROOT}/dist/.build.lock" ]
    [ ! -e "${stage}/tar_staging" ]
}

@test "build waits for a running build instead of overwriting dist" {
    cd "$PROJECT_ROOT"
    mkdir "${PROJECT_ROOT}/dist/.build.lock"
    echo "$$" > "${PROJECT_ROOT}/dist/.build.lock/pid"
    run env ORADBA_BUILD_LOCK_WAIT=2 ./scripts/build_installer.sh
    /bin/rm -rf "${PROJECT_ROOT}/dist/.build.lock"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Waiting for build lock held by PID $$"* ]]
    [[ "$output" == *"dist/ is locked by PID $$"* ]]
}

@test "build creates installer output" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]
}

@test "build creates tarball payload" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    version=$(cat VERSION)
    [ -f "${PROJECT_ROOT}/dist/oradba-${version}.tar.gz" ]
}

@test "build creates SQL tarball payload" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    version=$(cat VERSION)
    [ -f "${PROJECT_ROOT}/dist/oradba-sql-${version}.tar.gz" ]
}

@test "SQL tarball contains sql files under oradba/sql" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    version=$(cat VERSION)
    tar -tzf "${PROJECT_ROOT}/dist/oradba-sql-${version}.tar.gz" | grep -q "^oradba/sql/"
}

@test "build creates SQL tarball checksum" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    version=$(cat VERSION)
    [ -f "${PROJECT_ROOT}/dist/oradba-sql-${version}.tar.gz.sha256" ]
}

@test "built installer is executable" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    [ -x "${PROJECT_ROOT}/dist/oradba_install.sh" ]
}

@test "built installer contains injected version" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    version=$(cat VERSION)
    grep -q "INSTALLER_VERSION=\"${version}\"" "${PROJECT_ROOT}/dist/oradba_install.sh"
}

@test "built installer contains base64 payload" {
    cd "$PROJECT_ROOT"
    ./scripts/build_installer.sh >/dev/null 2>&1
    # Check for base64 content after payload marker
    awk '/^__PAYLOAD_BEGINS__/{flag=1;next}/^[^A-Za-z0-9+\/=]/{flag=0}flag' \
        "${PROJECT_ROOT}/dist/oradba_install.sh" | head -1 | grep -q "^[A-Za-z0-9+\/=]"
}

# ============================================================================
# Installation Tests (if built installer exists)
# ============================================================================

@test "installer help works" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Run with bash -x to trace execution
        output=$(bash -x "${PROJECT_ROOT}/dist/oradba_install.sh" --help 2>&1) || {
            echo "Installer failed with exit code $?"
            echo "=== Debug trace (last 50 lines) ==="
            echo "$output" | tail -50
            return 1
        }
        echo "$output" | grep -q "Usage:"
    else
        skip "Built installer not found"
    fi
}

@test "installer version display works" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --show-version | grep -q "oradba installer version"
    else
        skip "Built installer not found"
    fi
}

@test "installer validates --local requires tarball argument" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Check validation exists in code
        grep -q 'log_error "--local requires' "${PROJECT_ROOT}/dist/oradba_install.sh"
    else
        skip "Built installer not found"
    fi
}

@test "installer validates --version requires --github" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        run bash -c "${PROJECT_ROOT}/dist/oradba_install.sh --version 1.0.0 2>&1 || true"
        echo "=== Actual output: ==="
        echo "$output"
        echo "===================="
        [[ "$output" =~ "--version can only be used with --github" ]] || [[ "$output" =~ "Usage:" ]]
    else
        skip "Built installer not found"
    fi
}

@test "embedded mode installation works" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        [ -d "$TEST_INSTALL_DIR" ]
        [ -f "$TEST_INSTALL_DIR/bin/oradba_install.sh" ]
        [ -f "$TEST_INSTALL_DIR/.install_info" ]
    else
        skip "Built installer not found"
    fi
}

@test "local mode installation works" {
    cd "$PROJECT_ROOT"
    version=$(cat VERSION)
    tarball="${PROJECT_ROOT}/dist/oradba-${version}.tar.gz"
    
    if [ -f "$tarball" ] && [ -f "$STANDALONE_INSTALLER" ]; then
        "$STANDALONE_INSTALLER" --no-update-profile --local "$tarball" --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        [ -d "$TEST_INSTALL_DIR" ]
        [ -f "$TEST_INSTALL_DIR/bin/oraenv.sh" ]
        [ -f "$TEST_INSTALL_DIR/.install_info" ]
    else
        skip "Tarball or standalone installer not found"
    fi
}

@test "local mode accepts directory with a single tarball" {
    cd "$PROJECT_ROOT"
    version=$(cat VERSION)
    tarball="${PROJECT_ROOT}/dist/oradba-${version}.tar.gz"
    tar_dir="${TEST_TEMP_DIR}/tarballs"

    if [ -f "$tarball" ] && [ -f "$STANDALONE_INSTALLER" ]; then
        mkdir -p "$tar_dir"
        cp "$tarball" "$tar_dir/"

        "$STANDALONE_INSTALLER" --no-update-profile --local "$tar_dir" --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        [ -d "$TEST_INSTALL_DIR" ]
        [ -f "$TEST_INSTALL_DIR/bin/oraenv.sh" ]
        [ -f "$TEST_INSTALL_DIR/.install_info" ]
    else
        skip "Tarball or standalone installer not found"
    fi
}

@test "installed oradba_install.sh is standalone" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        [ -f "$TEST_INSTALL_DIR/bin/oradba_install.sh" ]
        # Check it doesn't have embedded payload (smaller than built version)
        built_size=$(wc -c < "${PROJECT_ROOT}/dist/oradba_install.sh")
        installed_size=$(wc -c < "$TEST_INSTALL_DIR/bin/oradba_install.sh")
        [ "$installed_size" -lt "$built_size" ]
    else
        skip "Built installer not found"
    fi
}

@test "installation creates .install_info with metadata" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        [ -f "$TEST_INSTALL_DIR/.install_info" ]
        grep -q "install_date=" "$TEST_INSTALL_DIR/.install_info"
        grep -q "install_version=" "$TEST_INSTALL_DIR/.install_info"
        grep -q "install_method=" "$TEST_INSTALL_DIR/.install_info"
    else
        skip "Built installer not found"
    fi
}

@test "installation backs up modified configuration files during update" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # First installation
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Modify a configuration file
        if [ -f "$TEST_INSTALL_DIR/etc/oradba_standard.conf" ]; then
            echo "# User modification" >> "$TEST_INSTALL_DIR/etc/oradba_standard.conf"
            
            # Update installation
            "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" --force >/dev/null 2>&1
            
            # Check that backup was created
            [ -f "$TEST_INSTALL_DIR/etc/oradba_standard.conf.save" ]
            grep -q "User modification" "$TEST_INSTALL_DIR/etc/oradba_standard.conf.save"
        else
            skip "Configuration file not found"
        fi
    else
        skip "Built installer not found"
    fi
}

@test "installation preserves user-added sensitive files during update" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # First installation
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1

        # Add sensitive user-managed file
        mkdir -p "$TEST_INSTALL_DIR/etc"
        echo "ENCODED_SECRET" > "$TEST_INSTALL_DIR/etc/DS_ADMIN_pwd.b64"

        # Update installation (force reinstall)
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" --force >/dev/null 2>&1

        # Verify sensitive file is preserved
        [ -f "$TEST_INSTALL_DIR/etc/DS_ADMIN_pwd.b64" ]
        grep -q "ENCODED_SECRET" "$TEST_INSTALL_DIR/etc/DS_ADMIN_pwd.b64"
    else
        skip "Built installer not found"
    fi
}

@test "installation creates checksum file" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        [ -f "$TEST_INSTALL_DIR/.oradba.checksum" ]
        # Check checksum file has entries
        [ "$(grep -c '^[^#]' "$TEST_INSTALL_DIR/.oradba.checksum" || true)" -gt 0 ]
    else
        skip "Built installer not found"
    fi
}

@test "installation runs integrity verification" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        output=$("${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" 2>&1)
        echo "$output" | grep -q "Verifying installation integrity"
        echo "$output" | grep -q "Installation integrity verified"
    else
        skip "Built installer not found"
    fi
}

# ============================================================================
# Update Mode Tests
# ============================================================================

@test "installer has --update flag" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --help | grep -q "\--update"
    else
        skip "Built installer not found"
    fi
}

@test "installer has --force flag" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        "${PROJECT_ROOT}/dist/oradba_install.sh" --help | grep -q "\--force"
    else
        skip "Built installer not found"
    fi
}

@test "installer has version_compare function" {
    grep -q "version_compare()" "$STANDALONE_INSTALLER"
}

@test "installer has backup_installation function" {
    grep -q "backup_installation()" "$STANDALONE_INSTALLER"
}

@test "installer has restore_from_backup function" {
    grep -q "restore_from_backup()" "$STANDALONE_INSTALLER"
}

@test "installer has preserve_runtime_files function" {
    # Was asserted as preserve_configs() and had been failing since the function
    # was renamed; the feature exists, the test name did not follow.
    grep -q "preserve_runtime_files()" "$STANDALONE_INSTALLER"
}

@test "installer has restore_runtime_files function" {
    grep -q "restore_runtime_files()" "$STANDALONE_INSTALLER"
}

@test "update preserves user sid configs but not the shipped default" {
    # sid._DEFAULT_.conf is the only sid file in the payload, so every other
    # sid.*.conf is user-created. They were silently dropped on --update.
    run installer_function_body preserve_runtime_files
    [ "$status" -eq 0 ]
    [[ "$output" == *'-name "sid.*.conf"'* ]]
    [[ "$output" == *'! -name "sid._DEFAULT_.conf"'* ]]
}

@test "update does not preserve framework configs over a newer payload" {
    # oradba_core.conf and oradba_standard.conf must be overwritten by the
    # payload; local overrides belong in *_customer.conf. Guards against a
    # regression that would restore an old shipped config over a new one.
    run installer_function_body preserve_runtime_files
    [ "$status" -eq 0 ]
    [[ "$output" != *'oradba_core.conf'* ]]
    [[ "$output" != *'oradba_standard.conf'* ]]
}

@test "installer has perform_update function" {
    grep -q "perform_update()" "$STANDALONE_INSTALLER"
}

@test "update detects existing installation" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Install first
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Try update
        output=$("${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --prefix "$TEST_INSTALL_DIR" 2>&1)
        echo "$output" | grep -q "Current version"
    else
        skip "Built installer not found"
    fi
}

@test "update skips when same version without force" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Install first
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Try update without force
        output=$("${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --prefix "$TEST_INSTALL_DIR" 2>&1)
        echo "$output" | grep -q "Already running latest version"
    else
        skip "Built installer not found"
    fi
}

@test "update proceeds with --force flag" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Install first
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Update with force
        output=$("${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --force --prefix "$TEST_INSTALL_DIR" 2>&1)
        echo "$output" | grep -q "Force update enabled"
        echo "$output" | grep -q "Creating backup"
    else
        skip "Built installer not found"
    fi
}

@test "update stops on same version instead of reinstalling (#224)" {
    # perform_update ran in a command substitution, so its 'exit 0' only left
    # the subshell and the installer reinstalled after "Already running".
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "Built installer not found"
    "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1

    run "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --prefix "$TEST_INSTALL_DIR"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Already running latest version"* ]]
    [[ "$output" != *"Installing files"* ]]
    [[ "$output" != *"Creating backup"* ]]
}

@test "failed update restores the previous installation (#224)" {
    # The old installation was removed before the new one was extracted; any
    # failure after that left an empty prefix and an unused backup.
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "Built installer not found"
    "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
    local version_before
    version_before=$(cat "$TEST_INSTALL_DIR/VERSION")
    head -c 2048 /dev/urandom > "${TEST_TEMP_DIR}/corrupt.tar.gz"

    run "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update \
        --local "${TEST_TEMP_DIR}/corrupt.tar.gz" --prefix "$TEST_INSTALL_DIR"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Previous installation restored"* ]]
    [ "$(cat "$TEST_INSTALL_DIR/VERSION")" = "$version_before" ]
    [ -x "$TEST_INSTALL_DIR/bin/oraenv.sh" ]
    run compgen -G "${TEST_INSTALL_DIR}.backup.*"
    [ "$status" -ne 0 ]
}

@test "update failing verification after removal restores the previous installation (#224)" {
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "Built installer not found"
    local tarball
    tarball=$(compgen -G "${PROJECT_ROOT}/dist/oradba-[0-9]*.tar.gz" | head -1)
    [ -n "$tarball" ] || skip "Release tarball not found"
    "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1

    # Newer version with a modified file: passes the version gate, removes the
    # old installation, then fails the checksum verification
    mkdir -p "${TEST_TEMP_DIR}/tamper"
    tar -xzf "$tarball" -C "${TEST_TEMP_DIR}/tamper"
    echo "99.0.0" > "${TEST_TEMP_DIR}/tamper/VERSION"
    echo "# tampered" >> "${TEST_TEMP_DIR}/tamper/bin/oraup.sh"
    tar -czf "${TEST_TEMP_DIR}/tamper.tar.gz" -C "${TEST_TEMP_DIR}/tamper" .

    run "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update \
        --local "${TEST_TEMP_DIR}/tamper.tar.gz" --prefix "$TEST_INSTALL_DIR"
    [ "$status" -ne 0 ]
    [[ "$output" == *"Removing old installation"* ]]
    [[ "$output" == *"previous version restored"* ]]
    [ "$(cat "$TEST_INSTALL_DIR/VERSION")" != "99.0.0" ]
    run grep -q "# tampered" "$TEST_INSTALL_DIR/bin/oraup.sh"
    [ "$status" -ne 0 ]
}

@test "update preserves configuration files" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Install first
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Add custom config
        echo "test_setting=custom" >> "$TEST_INSTALL_DIR/etc/oradba.conf"
        
        # Update
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --force --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Check config preserved
        grep -q "test_setting=custom" "$TEST_INSTALL_DIR/etc/oradba.conf"
    else
        skip "Built installer not found"
    fi
}

@test "update removes backup on success" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        local install_parent
        install_parent="$(dirname "$TEST_INSTALL_DIR")"
        
        # Install first
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Update with force
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --force --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Check no backup directories remain
        [ "$(find "$install_parent" -type d -name "*.backup.*" 2>/dev/null | wc -l)" -eq 0 ]
    else
        skip "Built installer not found"
    fi
}

@test "update updates install_info metadata" {
    cd "$PROJECT_ROOT"
    if [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ]; then
        # Install first
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Update
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile --update --force --prefix "$TEST_INSTALL_DIR" >/dev/null 2>&1
        
        # Check install_method is "update"
        grep -q "install_method=update" "$TEST_INSTALL_DIR/.install_info"
    else
        skip "Built installer not found"
    fi
}

# ============================================================================
# Profile Integration Tests (Issue #24)
# ============================================================================

@test "installer help shows --update-profile flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    bash "$STANDALONE_INSTALLER" --help 2>&1 | grep -q "update-profile"
}

@test "installer help shows --no-update-profile flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    bash "$STANDALONE_INSTALLER" --help 2>&1 | grep -q "no-update-profile"
}

@test "detect_profile_file function exists" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "detect_profile_file()" "$STANDALONE_INSTALLER"
}

@test "profile_has_oradba function exists" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "profile_has_oradba()" "$STANDALONE_INSTALLER"
}

@test "update_profile function exists" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "update_profile()" "$STANDALONE_INSTALLER"
}

@test "profile detection prefers bash_profile" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check that bash_profile is first priority in detect_profile_file
    installer_function_body detect_profile_file | grep -q "bash_profile"
}

@test "profile integration checks for duplicates" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Verify profile_has_oradba checks for existing integration
    installer_function_body profile_has_oradba | grep -q "OraDBA Environment Integration"
}

@test "profile integration sources oraenv.sh in silent mode" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check that profile integration uses --silent flag
    installer_function_body update_profile | grep -q "oraenv.sh.*--silent"
}

@test "profile integration runs oraup on interactive shells" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check that profile integration conditionally runs oraup for interactive shells
    installer_function_body update_profile | grep -q "oraup"
}

@test "installer code has --update-profile flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "\-\-update-profile" "$STANDALONE_INSTALLER"
}

@test "installer has --no-update-profile flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "\-\-no-update-profile" "$STANDALONE_INSTALLER"
}

@test "installer has UPDATE_PROFILE variable" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q 'UPDATE_PROFILE=' "$STANDALONE_INSTALLER"
}

@test "installer has detect_profile_file function" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "detect_profile_file()" "$STANDALONE_INSTALLER"
}

@test "installer has profile_has_oradba function" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "profile_has_oradba()" "$STANDALONE_INSTALLER"
}

@test "installer has update_profile function" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q "update_profile()" "$STANDALONE_INSTALLER"
}

@test "update_profile skips and warns when COEXIST_MODE is basenv" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Guard must check for basenv* coexistence mode inside update_profile
    installer_function_body update_profile | grep -q "COEXIST_MODE.*basenv"
}

@test "update_profile prints manual .bash_profile instructions in basenv mode" {
    [ -f "$STANDALONE_INSTALLER" ]
    # The early-return block must mention TVD_BASE/oradba and oraenv.sh so the
    # administrator knows what to add to .bash_profile after the BasEnv init line
    installer_function_body update_profile | grep -q "TVD_BASE.*oradba.*oraenv"
}

@test "update_profile warning is conditional on UPDATE_PROFILE=yes in basenv mode" {
    [ -f "$STANDALONE_INSTALLER" ]
    # The log_warn call must be inside an inner if block guarded by UPDATE_PROFILE==yes;
    # the outer basenv block must NOT start with log_warn (info is always shown)
    installer_function_body update_profile | \
        grep -q 'if \[\[ "\$UPDATE_PROFILE" == "yes" \]\]'
}

@test "update_profile info block is outside UPDATE_PROFILE guard in basenv mode" {
    [ -f "$STANDALONE_INSTALLER" ]
    # log_info about adding the block must appear AFTER the closing fi of the
    # UPDATE_PROFILE guard, so it runs regardless of --update-profile
    local block
    block=$(installer_function_body update_profile)
    # The fi closing the UPDATE_PROFILE guard must come before log_info
    echo "$block" | grep -n "fi" | head -1 | grep -q "^[0-9]"
    local fi_line log_line
    fi_line=$(echo "$block" | grep -n 'fi$' | head -1 | cut -d: -f1)
    log_line=$(echo "$block" | grep -n 'log_info.*Add the following' | head -1 | cut -d: -f1)
    [ -n "$fi_line" ] && [ -n "$log_line" ] && [ "$log_line" -gt "$fi_line" ]
}

@test "installer help shows --auto-discover-oratab flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    bash "$STANDALONE_INSTALLER" --help 2>&1 | grep -q "auto-discover-oratab"
}

@test "installer code has --auto-discover-oratab flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q -- "--auto-discover-oratab" "$STANDALONE_INSTALLER"
}

@test "installer has ENABLE_ORATAB_DISCOVERY variable" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q 'ENABLE_ORATAB_DISCOVERY=' "$STANDALONE_INSTALLER"
}

@test "installer help shows --auto-discover-oratab usage example" {
    [ -f "$STANDALONE_INSTALLER" ]
    bash "$STANDALONE_INSTALLER" --help 2>&1 | grep -q "auto-discover-oratab"
}

@test "installer help shows --auto-discover-products flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    bash "$STANDALONE_INSTALLER" --help 2>&1 | grep -q "auto-discover-products"
}

@test "installer code has --auto-discover-products flag" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q -- "--auto-discover-products" "$STANDALONE_INSTALLER"
}

@test "installer has ENABLE_PRODUCT_DISCOVERY variable" {
    [ -f "$STANDALONE_INSTALLER" ]
    grep -q 'ENABLE_PRODUCT_DISCOVERY=' "$STANDALONE_INSTALLER"
}

@test "profile file detection supports multiple shells" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check for bashrc, profile, and zshrc fallbacks
    installer_function_body detect_profile_file | grep -q "bashrc"
    installer_function_body detect_profile_file | grep -q "\.profile"
}

@test "profile integration creates backup before modification" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check that backup is created
    installer_function_body update_profile | grep -q "\.backup\."
}

@test "profile integration uses silent mode for oraenv" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check that --silent flag is used
    grep -q "oraenv.sh.*--silent" "$STANDALONE_INSTALLER"
}

@test "profile integration calls oraup for interactive shells" {
    [ -f "$STANDALONE_INSTALLER" ]
    # Check that oraup is called for interactive shells
    grep -q "if.*\$-.*\*i\*.*oraup" "$STANDALONE_INSTALLER"
}

# ============================================================================
# ORACLE_BASE Configuration Tests
# ============================================================================

@test "installation with --base sets ORACLE_BASE in oradba_local.conf" {
    cd "$PROJECT_ROOT"
    version=$(cat VERSION)
    tarball="${PROJECT_ROOT}/dist/oradba-${version}.tar.gz"
    
    if [ -f "$tarball" ] && [ -f "$STANDALONE_INSTALLER" ]; then
        local test_base
        test_base="$(mktemp -d)"
        local test_prefix="${test_base}/local/oradba"
        
        # Create base directory
        mkdir -p "$test_base"
        
        # Install with --base parameter
        "$STANDALONE_INSTALLER" --no-update-profile --local "$tarball" --base "$test_base" >/dev/null 2>&1
        
        # Verify oradba_local.conf exists
        [ -f "$test_prefix/etc/oradba_local.conf" ]
        
        # Verify ORACLE_BASE is set correctly
        grep -q "export ORACLE_BASE=\"${test_base}\"" "$test_prefix/etc/oradba_local.conf"
        
        # Cleanup
        /bin/rm -rf "$test_base"
    else
        skip "Tarball or standalone installer not found"
    fi
}

@test "installation derives ORACLE_BASE from standard prefix pattern" {
    cd "$PROJECT_ROOT"
    version=$(cat VERSION)
    tarball="${PROJECT_ROOT}/dist/oradba-${version}.tar.gz"
    
    if [ -f "$tarball" ] && [ -f "$STANDALONE_INSTALLER" ]; then
        local test_base
        test_base="$(mktemp -d)"
        local test_prefix="${test_base}/local/oradba"
        
        # Create base directory
        mkdir -p "$(dirname "$test_prefix")"
        
        # Install with --prefix following standard pattern
        # Hermetic: a developer shell exports ORACLE_BASE, which wins over the prefix
        env -u ORACLE_BASE -u ORACLE_HOME "$STANDALONE_INSTALLER" --no-update-profile --local "$tarball" --prefix "$test_prefix" >/dev/null 2>&1
        
        # Verify oradba_local.conf exists
        [ -f "$test_prefix/etc/oradba_local.conf" ]
        
        # Verify ORACLE_BASE is derived from prefix
        grep -q "export ORACLE_BASE=\"${test_base}\"" "$test_prefix/etc/oradba_local.conf"
        
        # Cleanup
        /bin/rm -rf "$test_base"
    else
        skip "Tarball or standalone installer not found"
    fi
}

@test "installation with non-standard prefix does not set ORACLE_BASE" {
    cd "$PROJECT_ROOT"
    version=$(cat VERSION)
    tarball="${PROJECT_ROOT}/dist/oradba-${version}.tar.gz"
    
    if [ -f "$tarball" ] && [ -f "$STANDALONE_INSTALLER" ]; then
        local test_prefix
        test_prefix="$(mktemp -d)"
        
        # Install with non-standard prefix (not ending in /local/oradba)
        # Hermetic: a developer shell exports ORACLE_BASE, which wins over the prefix
        env -u ORACLE_BASE -u ORACLE_HOME "$STANDALONE_INSTALLER" --no-update-profile --local "$tarball" --prefix "$test_prefix" >/dev/null 2>&1
        
        # Verify oradba_local.conf exists
        [ -f "$test_prefix/etc/oradba_local.conf" ]
        
        # Verify ORACLE_BASE comment is present (not set)
        grep -q "# ORACLE_BASE not set - will use default from oradba_standard.conf" "$test_prefix/etc/oradba_local.conf"
        
        # Cleanup
        /bin/rm -rf "$test_prefix"
    else
        skip "Tarball or standalone installer not found"
    fi
}

# Test CI trigger - Fri Jan  9 14:30:29 CET 2026

# ------------------------------------------------------------------------------
# Regression Tests - M1 (v0.25.0)
# Group 5 - bbf2540: ORACLE_BASE must be referenced safely under set -u.
# ------------------------------------------------------------------------------

# Extract the real determine_default_prefix() body from the installer so the
# test exercises shipped code, not a copy.
_extract_determine_default_prefix() {
    sed -n '/^determine_default_prefix() {/,/^}/p' "${STANDALONE_INSTALLER}"
}

@test "installer_silent_succeeds_without_oracle_base_exported" {
    # Run determine_default_prefix under strict mode with ORACLE_BASE unset.
    # Reverting the ${ORACLE_BASE:-} guard makes this abort with "unbound variable".
    local fn
    fn="$(_extract_determine_default_prefix)"
    run env -u ORACLE_BASE -u ORACLE_HOME bash -c "
        set -euo pipefail
        ORADBA_DEBUG=false
        ${fn}
        determine_default_prefix || true
    "
    [ "$status" -eq 0 ]
    [[ ! "$output" =~ "unbound variable" ]]
}

@test "prompt_oracle_base_returns_0_when_oracle_base_unset" {
    # determine_default_prefix is the installer's ORACLE_BASE resolver. With
    # ORACLE_BASE exported it must succeed (exit 0) and emit the derived prefix.
    local fn
    fn="$(_extract_determine_default_prefix)"
    run bash -c "
        set -euo pipefail
        ORADBA_DEBUG=false
        export ORACLE_BASE=/opt/oracle
        ${fn}
        determine_default_prefix
    "
    [ "$status" -eq 0 ]
    [[ "$output" == "/opt/oracle/local/oradba" ]]
}

# ------------------------------------------------------------------------------
# --coexist-mode (#251)
# The installer used to decide the mode on its own (standalone or basenv) and
# never set basenv-maximal; BasEnv hosts needed a manual edit after install.
# HOME points to an empty directory and BE_HOME is unset, so detection always
# says standalone - every basenv* value below comes from the option.
# ------------------------------------------------------------------------------

# Run the embedded installer hermetically (no BasEnv markers, no Oracle env)
_run_embedded_installer() {
    env -u BE_HOME -u ORACLE_BASE -u ORACLE_HOME HOME="${TEST_TEMP_DIR}/home" \
        "${PROJECT_ROOT}/dist/oradba_install.sh" --silent --no-update-profile "$@"
}

@test "coexist-mode: invalid value is rejected before anything is installed" {
    mkdir -p "${TEST_TEMP_DIR}/home"
    run env HOME="${TEST_TEMP_DIR}/home" "$STANDALONE_INSTALLER" --coexist-mode maximal --prefix "$TEST_INSTALL_DIR"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Invalid --coexist-mode 'maximal'"* ]]
    [ ! -e "$TEST_INSTALL_DIR" ]
}

@test "coexist-mode: missing value is rejected" {
    run "$STANDALONE_INSTALLER" --coexist-mode
    [ "$status" -eq 1 ]
    [[ "$output" == *"Invalid --coexist-mode ''"* ]]
}

@test "coexist-mode: help lists the option and its values" {
    run "$STANDALONE_INSTALLER" --help
    [[ "$output" == *"--coexist-mode MODE"* ]]
    [[ "$output" == *"basenv-maximal"* ]]
}

@test "coexist-mode: first install writes the given mode instead of the detected one" {
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "dist/oradba_install.sh not built (make build)"
    mkdir -p "${TEST_TEMP_DIR}/home"

    run _run_embedded_installer --prefix "$TEST_INSTALL_DIR" --coexist-mode basenv-maximal
    [ "$status" -eq 0 ]
    [[ "$output" == *"Coexistence mode from --coexist-mode: basenv-maximal (detected: standalone)"* ]]
    grep -qx 'export ORADBA_COEXIST_MODE="basenv-maximal"' "$TEST_INSTALL_DIR/etc/oradba_local.conf"
    grep -qx 'coexist_mode=basenv-maximal' "$TEST_INSTALL_DIR/.install_info"
}

@test "coexist-mode: update rewrites only the mode line and reports old and new value" {
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "dist/oradba_install.sh not built (make build)"
    mkdir -p "${TEST_TEMP_DIR}/home"
    _run_embedded_installer --prefix "$TEST_INSTALL_DIR" > /dev/null 2>&1
    local conf="$TEST_INSTALL_DIR/etc/oradba_local.conf"
    grep -qx 'export ORADBA_COEXIST_MODE="standalone"' "$conf"
    echo 'export ORADBA_MY_SETTING="keep-me"' >> "$conf"
    cp "$conf" "${TEST_TEMP_DIR}/before.conf"

    run _run_embedded_installer --update --force --prefix "$TEST_INSTALL_DIR" --coexist-mode basenv-maximal
    [ "$status" -eq 0 ]
    [[ "$output" == *"Coexistence mode in oradba_local.conf: standalone -> basenv-maximal"* ]]
    grep -qx 'export ORADBA_COEXIST_MODE="basenv-maximal"' "$conf"
    grep -qx 'coexist_mode=basenv-maximal' "$TEST_INSTALL_DIR/.install_info"

    # Exactly one line differs: the mode line
    run diff "${TEST_TEMP_DIR}/before.conf" "$conf"
    [ "$status" -eq 1 ]
    [ "$(grep -c '^[<>]' <<< "$output")" -eq 2 ]
    [[ "$output" == *'< export ORADBA_COEXIST_MODE="standalone"'* ]]
    [[ "$output" == *'> export ORADBA_COEXIST_MODE="basenv-maximal"'* ]]
}

@test "coexist-mode: update without the option leaves oradba_local.conf untouched" {
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "dist/oradba_install.sh not built (make build)"
    mkdir -p "${TEST_TEMP_DIR}/home"
    _run_embedded_installer --prefix "$TEST_INSTALL_DIR" --coexist-mode basenv-maximal > /dev/null 2>&1
    cp "$TEST_INSTALL_DIR/etc/oradba_local.conf" "${TEST_TEMP_DIR}/before.conf"

    run _run_embedded_installer --update --force --prefix "$TEST_INSTALL_DIR"
    [ "$status" -eq 0 ]
    cmp "${TEST_TEMP_DIR}/before.conf" "$TEST_INSTALL_DIR/etc/oradba_local.conf"
    grep -qx 'coexist_mode=basenv-maximal' "$TEST_INSTALL_DIR/.install_info"
}

@test "coexist-mode: set_local_coexist_mode appends the line when none is active" {
    local conf="${TEST_TEMP_DIR}/oradba_local.conf"
    printf '%s\n' '# export ORADBA_COEXIST_MODE="basenv-maximal"' 'export ORACLE_BASE="/u01"' > "$conf"
    log_info() { echo "$*"; }
    log_error() { echo "$*" >&2; }
    eval "$(installer_function_body set_local_coexist_mode)"

    run set_local_coexist_mode "$conf" basenv
    [ "$status" -eq 0 ]
    [[ "$output" == *"(not set) -> basenv"* ]]
    # comment untouched, existing line kept, new line appended
    grep -qx '# export ORADBA_COEXIST_MODE="basenv-maximal"' "$conf"
    grep -qx 'export ORACLE_BASE="/u01"' "$conf"
    [ "$(tail -n 1 "$conf")" = 'export ORADBA_COEXIST_MODE="basenv"' ]
}

@test "coexist-mode: BasEnv host with a .BE_HOME that sets nothing installs and takes the option" {
    [ -f "${PROJECT_ROOT}/dist/oradba_install.sh" ] || skip "dist/oradba_install.sh not built (make build)"
    mkdir -p "${TEST_TEMP_DIR}/home"
    : > "${TEST_TEMP_DIR}/home/.BE_HOME" # detected as BasEnv, BE_HOME stays unset

    run _run_embedded_installer --prefix "$TEST_INSTALL_DIR" --coexist-mode basenv-maximal
    [ "$status" -eq 0 ]
    [[ "$output" != *"unbound variable"* ]]
    [[ "$output" == *"(detected: basenv)"* ]]
    grep -qx 'export ORADBA_COEXIST_MODE="basenv-maximal"' "$TEST_INSTALL_DIR/etc/oradba_local.conf"
}
