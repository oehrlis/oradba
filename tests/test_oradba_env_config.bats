#!/usr/bin/env bats
# ---------------------------------------------------------------------------
# OraDBA - Oracle Database Infrastructure and Security Automation
# ---------------------------------------------------------------------------
# Unit tests for oradba_env_config.sh
# Tests the configuration processor for section-based config files
# ---------------------------------------------------------------------------

# Setup and teardown
setup() {
    # Source common library first for oradba_log and other dependencies
    export ORADBA_BASE="${BATS_TEST_DIRNAME}/../src"
    source "${ORADBA_BASE}/lib/oradba_common.sh"
    source "${ORADBA_BASE}/lib/oradba_env_config.sh"
    
    # Create temporary test directory
    TEST_DIR="${BATS_TMPDIR}/test_config_$$"
    mkdir -p "${TEST_DIR}"
    
    # Set Oracle environment for testing
    export ORACLE_BASE="/u01/app/oracle"
    export ORACLE_HOME="/u01/app/oracle/product/19.0.0/dbhome_1"
    export ORACLE_SID="TESTDB"
}

teardown() {
    # Cleanup test directory
    rm -rf "${TEST_DIR}"
    
    # Unset test variables
    unset TEST_VAR TEST_ALIAS
}

# Test oradba_list_config_sections
@test "list_config_sections: should list all sections in config file" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
# Test config file
[DEFAULT]
EDITOR=vi

[RDBMS]
SQLPATH=/opt/oracle/sqlpath

[CLIENT]
NLS_LANG=AMERICAN_AMERICA.AL32UTF8
EOF
    
    run oradba_list_config_sections "${TEST_DIR}/test.conf"
    [ "$status" -eq 0 ]
    [[ "$output" =~ DEFAULT ]]
    [[ "$output" =~ RDBMS ]]
    [[ "$output" =~ CLIENT ]]
}

@test "list_config_sections: should handle file with no sections" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
# Config with no sections
EDITOR=vi
SQLPATH=/opt/oracle/sqlpath
EOF
    
    run oradba_list_config_sections "${TEST_DIR}/test.conf"
    [ "$status" -eq 0 ]
    [ "$output" = "" ]
}

@test "list_config_sections: should handle nonexistent file" {
    run oradba_list_config_sections "${TEST_DIR}/nonexistent.conf"
    [ "$status" -eq 1 ]
}

# Test oradba_apply_config_section
@test "apply_config_section: should export variables from section" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export TEST_VAR=testvalue
export TEST_NUMBER=42
EOF
    
    run oradba_apply_config_section "${TEST_DIR}/test.conf" "DEFAULT"
    [ "$status" -eq 0 ]
    
    # Variables should be exported
    oradba_apply_config_section "${TEST_DIR}/test.conf" "DEFAULT"
    [ "${TEST_VAR}" = "testvalue" ]
    [ "${TEST_NUMBER}" = "42" ]
}

@test "apply_config_section: should create aliases from section" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[RDBMS]
alias test_alias='echo hello'
EOF
    
    oradba_apply_config_section "${TEST_DIR}/test.conf" "RDBMS"
    
    # Check if alias was created using alias command directly
    shopt -s expand_aliases
    alias test_alias 2>&1 | grep -q "echo hello"
}

@test "apply_config_section: should expand variables" {
    cat > "${TEST_DIR}/test.conf" <<EOF
[RDBMS]
export TEST_VAR="\${ORACLE_HOME}/bin"
EOF
    
    oradba_apply_config_section "${TEST_DIR}/test.conf" "RDBMS"
    [[ "${TEST_VAR}" == "${ORACLE_HOME}/bin" ]]
}

@test "apply_config_section: should handle section not found" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export TEST_VAR=testvalue
EOF
    
    run oradba_apply_config_section "${TEST_DIR}/test.conf" "NONEXISTENT"
    [ "$status" -eq 0 ]  # Not an error, just no matches
}

@test "apply_config_section: should skip comments and empty lines" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
# This is a comment
export TEST_VAR=value1

# Another comment
export TEST_VAR2=value2
EOF
    
    oradba_apply_config_section "${TEST_DIR}/test.conf" "DEFAULT"
    [ "${TEST_VAR}" = "value1" ]
    [ "${TEST_VAR2}" = "value2" ]
}

@test "apply_config_section: should stop at next section" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export DEFAULT_VAR=default_value

[RDBMS]
export RDBMS_VAR=rdbms_value
EOF
    
    oradba_apply_config_section "${TEST_DIR}/test.conf" "DEFAULT"
    [ "${DEFAULT_VAR}" = "default_value" ]
    [ -z "${RDBMS_VAR}" ]  # Should not be set
}

# Test oradba_validate_config_file
@test "validate_config_file: should pass valid config" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export EDITOR=vi
alias ll='ls -la'

[RDBMS]
export SQLPATH=/opt/oracle/sqlpath
EOF
    
    run oradba_validate_config_file "${TEST_DIR}/test.conf"
    [ "$status" -eq 0 ]
}

@test "validate_config_file: should detect invalid section syntax" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT
export EDITOR=vi
EOF
    
    run oradba_validate_config_file "${TEST_DIR}/test.conf"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Invalid section" ]]
}

@test "validate_config_file: should detect invalid variable syntax" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
INVALID LINE WITHOUT EXPORT OR ALIAS
EOF
    
    run oradba_validate_config_file "${TEST_DIR}/test.conf"
    [ "$status" -eq 1 ]
    [[ "$output" =~ "Invalid syntax" ]]
}

@test "validate_config_file: should allow comments and empty lines" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
# This is a comment
[DEFAULT]

# Another comment
export EDITOR=vi

# End comment
EOF
    
    run oradba_validate_config_file "${TEST_DIR}/test.conf"
    [ "$status" -eq 0 ]
}

@test "validate_config_file: should handle nonexistent file" {
    run oradba_validate_config_file "${TEST_DIR}/nonexistent.conf"
    [ "$status" -eq 1 ]
}

# Test oradba_get_config_value
@test "get_config_value: should retrieve value from section" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export EDITOR=vi
export PAGER=less

[RDBMS]
export SQLPATH=/opt/oracle/sqlpath
EOF
    
    run oradba_get_config_value "${TEST_DIR}/test.conf" "DEFAULT" "EDITOR"
    [ "$status" -eq 0 ]
    [ "$output" = "vi" ]
}

@test "get_config_value: should handle variable not found" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export EDITOR=vi
EOF
    
    run oradba_get_config_value "${TEST_DIR}/test.conf" "DEFAULT" "NONEXISTENT"
    [ "$status" -eq 1 ]
}

@test "get_config_value: should handle section not found" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export EDITOR=vi
EOF
    
    run oradba_get_config_value "${TEST_DIR}/test.conf" "NONEXISTENT" "EDITOR"
    [ "$status" -eq 1 ]
}

@test "get_config_value: should extract value with spaces" {
    cat > "${TEST_DIR}/test.conf" <<'EOF'
[DEFAULT]
export TEST_VAR="value with spaces"
EOF
    
    run oradba_get_config_value "${TEST_DIR}/test.conf" "DEFAULT" "TEST_VAR"
    [ "$status" -eq 0 ]
    [ "$output" = "value with spaces" ]
}

# Test oradba_expand_variables
@test "expand_variables: should expand ORACLE_HOME" {
    run oradba_expand_variables '${ORACLE_HOME}/bin'
    [ "$status" -eq 0 ]
    [[ "$output" =~ /bin ]]
    [[ "$output" =~ ${ORACLE_HOME} ]]
}

@test "expand_variables: should expand ORACLE_SID" {
    run oradba_expand_variables '${ORACLE_SID}_backup'
    [ "$status" -eq 0 ]
    [[ "$output" =~ ${ORACLE_SID}_backup ]]
}

@test "expand_variables: should expand ORACLE_BASE" {
    run oradba_expand_variables '${ORACLE_BASE}/admin'
    [ "$status" -eq 0 ]
    [[ "$output" =~ /admin ]]
    [[ "$output" =~ ${ORACLE_BASE} ]]
}

@test "expand_variables: should handle string without variables" {
    run oradba_expand_variables 'plain_text'
    [ "$status" -eq 0 ]
    [ "$output" = "plain_text" ]
}

# Test oradba_apply_product_config
@test "apply_product_config: should apply DEFAULT and product sections" {
    # Create test config in temp directory (NOT in source!)
    mkdir -p "${TEST_DIR}/etc"
    cat > "${TEST_DIR}/etc/oradba_core.conf" <<'EOF'
[DEFAULT]
export DEFAULT_VAR=default_value

[RDBMS]
export RDBMS_VAR=rdbms_value
EOF
    
    # Temporarily point ORADBA_BASE to test directory
    local old_base="${ORADBA_BASE}"
    export ORADBA_BASE="${TEST_DIR}"
    
    oradba_apply_product_config "RDBMS" "TESTDB"
    [ "${DEFAULT_VAR}" = "default_value" ]
    [ "${RDBMS_VAR}" = "rdbms_value" ]
    
    # Restore original ORADBA_BASE
    export ORADBA_BASE="${old_base}"
}

@test "apply_product_config: should handle missing config files gracefully" {
    # Temporarily point ORADBA_BASE to test directory with no config files
    local old_base="${ORADBA_BASE}"
    export ORADBA_BASE="${TEST_DIR}"
    mkdir -p "${TEST_DIR}/etc"
    
    run oradba_apply_product_config "RDBMS" "TESTDB"
    [ "$status" -eq 0 ]  # Should not fail
    
    # Restore original ORADBA_BASE
    export ORADBA_BASE="${old_base}"
}

@test "apply_product_config: should apply SID-specific config if exists" {
    # Backup original file
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf" ]] && cp "${ORADBA_BASE}/etc/oradba_core.conf" "${ORADBA_BASE}/etc/oradba_core.conf.test_backup"
    
    # Create config files
    mkdir -p "${ORADBA_BASE}/etc/sid"
    cat > "${ORADBA_BASE}/etc/oradba_core.conf" <<'EOF'
[DEFAULT]
export CORE_VAR=core_value
EOF
    
    cat > "${ORADBA_BASE}/etc/sid/sid.TESTDB.conf" <<'EOF'
[DEFAULT]
export SID_SPECIFIC_VAR=sid_value
EOF
    
    oradba_apply_product_config "RDBMS" "TESTDB"
    [ "${CORE_VAR}" = "core_value" ]
    [ "${SID_SPECIFIC_VAR}" = "sid_value" ]
    
    # Cleanup
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" ]] && mv "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" "${ORADBA_BASE}/etc/oradba_core.conf" || git -C "${PROJECT_ROOT}" checkout HEAD -- src/etc/oradba_core.conf 2>/dev/null || true
    rm -rf "${ORADBA_BASE}/etc/sid"
}

# Test oradba_load_generic_configs
@test "load_generic_configs: should load configs in correct order" {
    # Backup original files
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf" ]] && cp "${ORADBA_BASE}/etc/oradba_core.conf" "${ORADBA_BASE}/etc/oradba_core.conf.test_backup"
    [[ -f "${ORADBA_BASE}/etc/oradba_standard.conf" ]] && cp "${ORADBA_BASE}/etc/oradba_standard.conf" "${ORADBA_BASE}/etc/oradba_standard.conf.test_backup"
    
    # Create config files with different priorities
    mkdir -p "${ORADBA_BASE}/etc"
    cat > "${ORADBA_BASE}/etc/oradba_core.conf" <<'EOF'
[DEFAULT]
export TEST_PRIORITY=core
EOF
    
    cat > "${ORADBA_BASE}/etc/oradba_standard.conf" <<'EOF'
[DEFAULT]
export TEST_PRIORITY=standard
EOF
    
    cat > "${ORADBA_BASE}/etc/oradba_local.conf" <<'EOF'
[DEFAULT]
export TEST_PRIORITY=local
EOF
    
    oradba_load_generic_configs "DEFAULT"
    # Later configs should override earlier ones
    [ "${TEST_PRIORITY}" = "local" ]
    
    # Cleanup
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" ]] && mv "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" "${ORADBA_BASE}/etc/oradba_core.conf" || git -C "${PROJECT_ROOT}" checkout HEAD -- src/etc/oradba_core.conf 2>/dev/null || true
    [[ -f "${ORADBA_BASE}/etc/oradba_standard.conf.test_backup" ]] && mv "${ORADBA_BASE}/etc/oradba_standard.conf.test_backup" "${ORADBA_BASE}/etc/oradba_standard.conf" || git -C "${PROJECT_ROOT}" checkout HEAD -- src/etc/oradba_standard.conf 2>/dev/null || true
    rm -f "${ORADBA_BASE}/etc/oradba_local.conf"
}

# Test product-specific sections
@test "apply_product_config: should handle all product types" {
    # Backup original file
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf" ]] && cp "${ORADBA_BASE}/etc/oradba_core.conf" "${ORADBA_BASE}/etc/oradba_core.conf.test_backup"
    
    mkdir -p "${ORADBA_BASE}/etc"
    
    for product in RDBMS CLIENT ICLIENT GRID ASM DATASAFE OUD WLS; do
        # Create config file for this product
        cat > "${ORADBA_BASE}/etc/oradba_core.conf" <<EOF
[${product}]
export ${product}_VAR=${product}_value
EOF
        
        # Apply product config
        oradba_apply_product_config "${product}" "TEST"
        
        # Check variable was set
        var_name="${product}_VAR"
        [ "${!var_name}" = "${product}_value" ]
        
        # Unset for next iteration
        unset "${product}_VAR"
    done
    
    # Cleanup
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" ]] && mv "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" "${ORADBA_BASE}/etc/oradba_core.conf" || git -C "${PROJECT_ROOT}" checkout HEAD -- src/etc/oradba_core.conf 2>/dev/null || true
}

# Integration test: Full configuration flow
@test "integration: should apply complete configuration hierarchy" {
    # Backup original file
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf" ]] && cp "${ORADBA_BASE}/etc/oradba_core.conf" "${ORADBA_BASE}/etc/oradba_core.conf.test_backup"
    
    mkdir -p "${ORADBA_BASE}/etc/sid"
    
    # Core config
    cat > "${ORADBA_BASE}/etc/oradba_core.conf" <<'EOF'
[DEFAULT]
export EDITOR=vi
export CORE_VAR=from_core

[RDBMS]
export SQLPATH=/core/sqlpath
export RDBMS_CORE=core_value
EOF
    
    # Local config (overrides core)
    cat > "${ORADBA_BASE}/etc/oradba_local.conf" <<'EOF'
[DEFAULT]
export EDITOR=vim

[RDBMS]
export SQLPATH=/local/sqlpath
EOF
    
    # SID-specific config (overrides all)
    cat > "${ORADBA_BASE}/etc/sid/sid.TESTDB.conf" <<'EOF'
[RDBMS]
export SQLPATH=/sid/sqlpath
export SID_SPECIFIC=sid_value
EOF
    
    oradba_apply_product_config "RDBMS" "TESTDB"
    
    # Check hierarchy: SID > local > core
    [ "${EDITOR}" = "vim" ]                    # From local (overrides core)
    [ "${SQLPATH}" = "/sid/sqlpath" ]          # From SID config (overrides all)
    [ "${CORE_VAR}" = "from_core" ]            # From core (not overridden)
    [ "${RDBMS_CORE}" = "core_value" ]         # From core RDBMS section
    [ "${SID_SPECIFIC}" = "sid_value" ]        # From SID config
    
    # Cleanup
    [[ -f "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" ]] && mv "${ORADBA_BASE}/etc/oradba_core.conf.test_backup" "${ORADBA_BASE}/etc/oradba_core.conf" || git -C "${PROJECT_ROOT}" checkout HEAD -- src/etc/oradba_core.conf 2>/dev/null || true
    rm -f "${ORADBA_BASE}/etc/oradba_local.conf"
    rm -rf "${ORADBA_BASE}/etc/sid"
}

# ------------------------------------------------------------------------------
# #180: files without [SECTION] headers are shell files, sourced whole by
# load_config - the section loader must not apply them line by line
# ------------------------------------------------------------------------------
@test "apply_config_section: file without sections is skipped, conditional export does not leak (#180)" {
    cat > "${TEST_DIR}/plain.conf" <<'EOF'
# shell-style config as shipped (oradba_standard.conf)
if [[ "never" == "true" ]]; then
    export TEST_VAR="leaked"
fi
EOF
    unset TEST_VAR
    oradba_apply_config_section "${TEST_DIR}/plain.conf" "DEFAULT"
    [ -z "${TEST_VAR:-}" ]
}

@test "apply_config_section: file without sections returns 0 and names itself in debug (#180)" {
    printf 'export TEST_VAR="x"\n' > "${TEST_DIR}/plain.conf"
    ORADBA_DEBUG=true run oradba_apply_config_section "${TEST_DIR}/plain.conf" "DEFAULT"
    [ "$status" -eq 0 ]
    # shellcheck disable=SC2076 # literal match, [SECTION] is not a character class
    [[ "$output" =~ "plain.conf has no [SECTION] headers" ]]
}

@test "apply_config_section: sectioned file still applies DEFAULT and product section (#180)" {
    cat > "${TEST_DIR}/sect.conf" <<'EOF'
[DEFAULT]
export TEST_VAR="default"
[RDBMS]
export TEST_ALIAS="rdbms"
EOF
    unset TEST_VAR TEST_ALIAS
    oradba_apply_config_section "${TEST_DIR}/sect.conf" "DEFAULT"
    oradba_apply_config_section "${TEST_DIR}/sect.conf" "RDBMS"
    [ "${TEST_VAR}" = "default" ]
    [ "${TEST_ALIAS}" = "rdbms" ]
}

@test "apply_config_section: shipped oradba_standard.conf is not applied per section (#180)" {
    local before="${PATH}"
    oradba_apply_config_section "${ORADBA_BASE}/etc/oradba_standard.conf" "DEFAULT"
    [ "${PATH}" = "${before}" ]
}
