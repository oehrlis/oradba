<!-- markdownlint-disable MD036 -->
# Development Guide

This guide provides comprehensive development information for OraDBA v0.21.0 contributors.

## Quick Start for Developers

```bash
# Clone repository
git clone https://github.com/oehrlis/oradba.git
cd oradba

# View available commands
make help

# Run tests (smart selection, ~1-3 min)
make test

# Run all quality checks
make pre-commit

# Build installer
make build
```

## Architecture Overview

OraDBA v0.21.0 uses a modular, library-based architecture:

- **Registry API**: Unified interface for Oracle installation metadata (oratab + oradba_homes.conf)
- **Plugin System**: 9 product plugins (6 production + 3 stubs) with 13-function universal core interface
- **Plugin Standards**: Exit code contract (0/1/2), subshell isolation, no sentinel strings
- **Environment Management Libraries**: Parser, Builder, Validator, Config, Status, Changes
- **Core Libraries**: oradba_common.sh (logging/utilities), oradba_home_discovery.sh,
  oradba_database_discovery.sh, oradba_version_metadata.sh, oradba_db_functions.sh, oradba_aliases.sh
- **Oracle Homes Management**: Central registry with comprehensive metadata
- **Hierarchical Configuration**: 6-level configuration system with override capabilities

See [architecture.md](architecture.md) for detailed system design.

## Registry API and Plugin System

### Registry API (v0.20.0)

The Registry API (oradba_registry.sh) provides unified access to Oracle installations:

```bash
# Get all installations
oradba_registry_get_all

# Get specific installation
oradba_registry_get_by_name "FREE"

# Get installations by type
oradba_registry_get_by_type "database"

# Get only databases (from oratab)
oradba_registry_get_databases

# Extract specific field
oradba_registry_get_field "FREE" "home"
```

**Output Format** (colon-delimited):

```text
type:name:home:version:flags:order:alias:desc
```

### Plugin System (v0.20.0)

OraDBA supports 9 product types via plugins:

1. **database_plugin.sh** - Oracle Database (RDBMS)
2. **datasafe_plugin.sh** - Data Safe On-Premises Connectors
3. **client_plugin.sh** - Oracle Full Client
4. **iclient_plugin.sh** - Oracle Instant Client
5. **oud_plugin.sh** - Oracle Unified Directory  
6. **java_plugin.sh** - Oracle Java/JDK
7. **weblogic_plugin.sh** - WebLogic Server (stub)
8. **oms_plugin.sh** - Enterprise Manager OMS (stub)
9. **emagent_plugin.sh** - Enterprise Manager Agent (stub)

**Plugin Interface** (13 universal core functions):

```bash
plugin_detect_installation()      # 1. Auto-discover installations
plugin_validate_home()             # 2. Validate ORACLE_HOME
plugin_adjust_environment()        # 3. Adjust paths if needed
plugin_build_base_path()           # 4. Resolve ORACLE_BASE_HOME
plugin_build_env()                 # 5. Build environment variables
plugin_check_status()              # 6. Check service status
plugin_get_metadata()              # 7. Get version/edition
plugin_discover_instances()        # 8. Find instances for home
plugin_get_instance_list()         # 9. Enumerate instances/domains
plugin_supports_aliases()          # 10. Generate SID aliases?
plugin_build_bin_path()            # 11. Build PATH components
plugin_build_lib_path()            # 12. Build LD_LIBRARY_PATH components
plugin_get_config_section()        # 13. Get config section name
```

**Category-Specific** (when applicable):

```bash
plugin_should_show_listener()      # Show listener status?
plugin_check_listener_status()     # Check listener status per home
```

### Developing a New Plugin

To add support for a new Oracle product type:

1. **Create plugin file**: `src/lib/plugins/myproduct_plugin.sh`
2. **Implement 13 universal core functions** (see template below)
3. **Add tests**: `tests/test_myproduct_plugin.bats`
4. **Update validation**: Add to valid types in `src/lib/oradba_registry.sh`
5. **Update detection**: Add case to `detect_product_type()` in `src/lib/oradba_database_discovery.sh`

**Plugin Template**:

```bash
#!/usr/bin/env bash
# Plugin: myproduct_plugin.sh
# Product: My Oracle Product

# Plugin metadata
export plugin_name="myproduct"
export plugin_version="1.0.0"
export plugin_description="My Oracle Product plugin"

# 1. Auto-detect installations
plugin_detect_installation() {
    local base="${ORACLE_BASE:-/opt/oracle}"
    find "${base}/product" -maxdepth 1 -type d -name "myproduct*" 2>/dev/null
}

# 2. Validate home
plugin_validate_home() {
    local oracle_home="$1"
    [[ -x "${oracle_home}/bin/myproduct" ]]
}

# 3. Adjust environment (e.g., for subdirectories)
plugin_adjust_environment() {
    local oracle_home="$1"
    echo "${oracle_home}"  # or adjust if needed
}

# 4. Check status
plugin_check_status() {
    local oracle_home="$1"
    local instance_name="${2:-}"
    
    if "${oracle_home}/bin/myctl" status &>/dev/null; then
        echo "running"
    else
        echo "stopped"
    fi
}

# 5. Get metadata
plugin_get_metadata() {
    local oracle_home="$1"
    local version edition
    
    version=$("${oracle_home}/bin/myproduct" -version 2>&1 | awk '{print $NF}')
    edition="Standard"
    
    echo "${version}:${edition}:myproduct"
}

# 6. Show listener status?
plugin_should_show_listener() {
    return 1  # 0 = yes, 1 = no
}

# 7. Discover instances
plugin_discover_instances() {
    local oracle_home="$1"
    # Return list of instances/services for this home
    echo ""
}

# 8. Supports aliases?
plugin_supports_aliases() {
    return 1  # 0 = yes, 1 = no
}
```

**Testing Your Plugin**:

```bash
# Create test file
cat > tests/test_myproduct_plugin.bats <<'EOF'
#!/usr/bin/env bats

load test_helper

setup() {
    source src/lib/plugins/myproduct_plugin.sh
}

@test "plugin metadata is set" {
    [ -n "${plugin_name}" ]
    [ "${plugin_name}" = "myproduct" ]
}

@test "plugin_validate_home checks for myproduct binary" {
    # Test with mock directory structure
    # ...
}

# Add tests for all 8 functions
EOF

# Run tests
bats tests/test_myproduct_plugin.bats
```

## CI/CD Pipeline

```mermaid
flowchart LR
    Commit[Git Commit] --> CI[CI Workflow]
    CI --> Lint[Linting]
    CI --> Test[Smart Tests]
    CI --> Build[Build]
    
    Lint --> Pass{All Pass?}
    Test --> Pass
    Build --> Pass
    
    Pass -->|Yes| Merge[Merge to main]
    Pass -->|No| Fix[Fix Issues]
    
    Tag[Version Tag] --> Release[Release Workflow]
    Release --> FullTest[Full Tests]
    Release --> Docs[Generate Docs]
    Release --> Package[Build Package]
    
    FullTest --> Publish{All Pass?}
    Docs --> Publish
    Package --> Publish
    
    Publish -->|Yes| GitHub[GitHub Release]
    Publish -->|No| Notify[Notify Team]
```

The project uses GitHub Actions for continuous integration and automated releases.

### Workflows

**CI Workflow** (`.github/workflows/ci.yml`):

- Triggers on push and pull requests
- Runs linting (shellcheck, markdownlint)
- Executes smart test selection
- Builds installer
- Fast feedback (~3-5 minutes)

**Release Workflow** (`.github/workflows/release.yml`):

- Triggers on version tags (vX.Y.Z)
- Runs full test suite
- Generates documentation (PDF, HTML)
- Builds distribution packages
- Creates GitHub release
- Comprehensive validation (~10-15 minutes)

## Project Structure

```text
oradba/
├── .github/
│   └── workflows/              # GitHub Actions CI/CD
│       ├── ci.yml             # Continuous integration
│       ├── release.yml        # Release automation
│       └── docs.yml           # Documentation deployment
├── src/                        # Distribution files
│   ├── bin/                   # Executable scripts
│   │   ├── oraenv.sh          # Environment wrapper
│   │   ├── oradba_env.sh      # Main environment builder
│   │   ├── oradba_homes.sh    # Oracle Homes management
│   │   └── oraup.sh           # Status display
│   ├── lib/                   # Library functions
│   │   ├── plugins/           # Product-specific plugins
│   │   │   ├── plugin_interface.sh      # Interface definition
│   │   │   ├── database_plugin.sh       # Database (RDBMS)
│   │   │   ├── datasafe_plugin.sh       # Data Safe
│   │   │   ├── client_plugin.sh         # Full Client
│   │   │   ├── iclient_plugin.sh        # Instant Client
│   │   │   ├── oud_plugin.sh            # OUD
│   │   │   ├── java_plugin.sh           # Java/JDK
│   │   │   ├── weblogic_plugin.sh       # WebLogic (stub)
│   │   │   ├── oms_plugin.sh            # EM OMS (stub)
│   │   │   └── emagent_plugin.sh        # EM Agent (stub)
│   │   ├── oradba_registry.sh          # Registry API
│   │   ├── oradba_common.sh            # Core utilities & logging
│   │   ├── oradba_home_discovery.sh    # Oracle Home discovery
│   │   ├── oradba_database_discovery.sh # Database/instance discovery
│   │   ├── oradba_version_metadata.sh  # Version detection & metadata
│   │   ├── oradba_env_parser.sh        # Config parser
│   │   ├── oradba_env_builder.sh       # Environment builder
│   │   ├── oradba_env_validator.sh     # Validation
│   │   ├── oradba_env_config.sh        # Config management
│   │   ├── oradba_env_status.sh        # Status display
│   │   ├── oradba_env_changes.sh       # Change tracking
│   │   ├── oradba_db_functions.sh      # Database operations
│   │   └── oradba_aliases.sh           # Alias generation
│   ├── etc/                   # Configuration files
│   │   ├── oradba_core.conf           # Core settings
│   │   ├── oradba_standard.conf       # Standard settings
│   │   ├── oradba_homes.conf          # Oracle Homes registry
│   │   └── sid/                       # SID-specific configs
│   ├── sql/                   # SQL scripts
│   ├── rcv/                   # RMAN scripts
│   ├── templates/             # Template files
│   └── doc/                   # User documentation
├── tests/                      # Test suite (108+ plugin, 900+ core)
│   ├── test_database_plugin.bats      # Database tests (16)
│   ├── test_datasafe_plugin.bats      # DataSafe tests (17)
│   ├── test_client_plugin.bats        # Client tests (12)
│   ├── test_iclient_plugin.bats       # Instant Client tests (15)
│   ├── test_oud_plugin.bats           # OUD tests (15)
│   ├── test_java_plugin.bats          # Java tests (22)
│   ├── test_plugin_interface.bats     # Interface tests (24)
│   ├── test_oradba_registry.bats      # Registry API tests
│   ├── test_oradba_env.bats           # Environment tests
│   └── ...                            # Additional core tests
├── doc/                        # Developer documentation
│   ├── README.md              # Documentation index
│   ├── architecture.md        # System architecture
│   ├── development.md         # This file
│   ├── api.md                 # API reference
│   ├── automated_testing.md   # Testing guide
│   ├── images/                # Mermaid diagrams
│   │   ├── registry-api-flow.md
│   │   ├── plugin-system.md
│   │   └── ...
│   └── archive/               # Historical documentation
├── scripts/                    # Build and utility scripts
├── build/                      # Build artifacts (gitignored)
├── dist/                       # Distribution files (gitignored)
├── VERSION                     # Semantic version
├── CHANGELOG.md
├── README.md
└── LICENSE
```

## Core Components

### oraenv.sh - Environment Wrapper

Lightweight wrapper script that delegates to oradba_env.sh for environment setup.

**Usage:**

```bash
# Set environment for database SID
source oraenv.sh FREE

# Set environment for Oracle Home
source oraenv.sh dbhomeFree

# Interactive selection
source oraenv.sh

# Silent mode (for scripts)
source oraenv.sh FREE --silent
```

### oradba_env.sh - Main Environment Builder

Coordinates Environment Management libraries to build Oracle environment.

**Commands:**

```bash
# Show Oracle Home information
oradba_env.sh show FREE

# Check status of instance/service
oradba_env.sh status FREE

# Validate Oracle environment
oradba_env.sh validate FREE
```

### oradba_homes.sh - Oracle Homes Management

Manage Oracle installations with comprehensive metadata.

**Commands:**

```bash
# List all Oracle Homes
oradba_homes.sh list

# Show specific home details
oradba_homes.sh show dbhomeFree

# Add Oracle Home
oradba_homes.sh add --name jdk17 --path /opt/oracle/product/jdk-17 --type java

# Delete Oracle Home
oradba_homes.sh delete jdk17

# Export configuration
oradba_homes.sh export > oradba_homes_backup.csv

# Import configuration
oradba_homes.sh import oradba_homes_backup.csv
```

### Library Components

**Registry API** (`oradba_registry.sh`):

- Unified access to oratab and oradba_homes.conf
- Auto-synchronization of database entries
- Colon-delimited output format

**Environment Management Libraries**:

- `oradba_env_parser.sh` - Parse and merge 6 configuration levels
- `oradba_env_builder.sh` - Build Oracle environment variables
- `oradba_env_validator.sh` - Validate Oracle installations
- `oradba_env_config.sh` - Configuration management
- `oradba_env_status.sh` - Status display
- `oradba_env_changes.sh` - Change detection and tracking

**Core Utilities** (`oradba_common.sh`):

- Logging with `oradba_log()` (DEBUG, INFO, WARN, ERROR)
- Oracle utilities (`parse_oratab()`, `detect_product_type()`)
- Environment validation (`verify_oracle_env()`)
- PATH management (`oradba_dedupe_path()`)

**Database Operations** (`oradba_db_functions.sh`):

- Database start/stop/status
- Listener management
- Session queries
- SQL execution helpers

**Logging Best Practices**:

```bash
# Use oradba_log function
oradba_log INFO "Database started successfully"
oradba_log WARN "Archive log directory is 90% full"
oradba_log ERROR "Connection to database failed"
oradba_log DEBUG "SQL query: ${sql_query}"

# Configure log level
export ORADBA_LOG_LEVEL=DEBUG  # Show all messages
export ORADBA_LOG_LEVEL=WARN   # Show only WARN and ERROR
```

**Database Queries**:

```bash
# Use execute_db_query() helper
query="SELECT name FROM v\$database;"
db_name=$(execute_db_query "$query" "raw")

# For pipe-delimited output (extracts first line)
query="SELECT name || '|' || db_unique_name FROM v\$database;"
db_info=$(execute_db_query "$query" "delimited")

# With error handling
if ! result=$(execute_db_query "$query" "raw"); then
    oradba_log ERROR "Failed to query database"
    return 1
fi
```

### Logging Invariants

`oradba_log <LEVEL> <message>` is the single logging entry point. Two rules hold
for every caller:

- **Logging must never abort the caller.** Library and control scripts run under
  `set -euo pipefail`, so any unguarded redirect inside a log path turns a
  cosmetic problem into a fatal one. File writes go through
  `_oradba_log_to_file`, which creates the target directory on demand and drops
  the line silently when that fails. Never append to `${ORADBA_LOG_FILE}`
  directly.
- **`log_message` does not exist** in the library. It is defined only inside
  `src/templates/init.d/oradba`, which is self-contained. Scripts that source
  `oradba_common.sh` use `oradba_log`, with the same `<LEVEL> <message>`
  signature.

Scripts that set `ORADBA_LOG_FILE` themselves - `oradba_services.sh`,
`oradba_services_root.sh`, `oradba_dbctl.sh`, `oradba_lsnrctl.sh`,
`oradba_dsctl.sh`, `oradba_rman.sh` - bypass `init_logging` and therefore never
get its writability fallback. That is why the guard lives in the write path
rather than in the initialiser.

### Environment Variables Under `set -u`

Every script in `src/bin/` and every library in `src/lib/` runs under
`set -euo pipefail`. A bare reference to a variable the script does not set
itself aborts the run the moment the caller's environment lacks it:

```bash
# WRONG - aborts with "TNS_ADMIN: unbound variable" when the caller has no
# oradba environment loaded, which is exactly the case under systemd
if [[ -z "${TNS_ADMIN}" ]]; then

# RIGHT - same semantics, no abort
if [[ -z "${TNS_ADMIN:-}" ]]; then
```

`${VAR:-}` is behaviour-preserving for both `-z` and `-n`: an unset variable and
an empty one were always meant to be treated alike here. The only thing that
changes is that the script no longer dies.

This matters most for the boot path. An interactive shell has sourced the oradba
profile, so `ORACLE_HOME`, `ORACLE_SID` and `TNS_ADMIN` are all present and the
bug stays invisible. systemd starts through `su - oracle -c ...` with a minimal
environment, and the same code aborts. **Testing a service script from an
interactive session proves nothing about boot.**

The rule applies to **every** layer that gets sourced, not just the entry
script: `src/etc/*.conf`, `src/lib/*.sh` and the module include guards. A
config file is sourced into whatever shell the caller happens to be, so it can
assume nothing. An include guard of the form

```bash
[[ -n "${ORADBA_ENV_PARSER_LOADED}" ]] && return 0
```

aborts the caller on the very first load, which is when the variable is by
definition unset.

Since 1.0.3 the guard is applied to every `[[ ]]` test on a braced uppercase
variable across `src/etc/`, `src/lib/` and `src/bin/`. Adding `:-` to a
variable the script sets itself is a harmless no-op; leaving it off one that
the caller sets is a latent abort. Consistency is cheaper than case-by-case
judgement here.

### Configuration

OraDBA uses a hierarchical 6-level configuration system with priority-based overrides.

**Configuration Hierarchy** (lowest to highest priority):

1. **Core** (`oradba_core.conf`) - System defaults (read-only)
2. **Standard** (`oradba_standard.conf`) - Standard settings
3. **Local** (`oradba_local.conf`) - Site-specific (optional)
4. **Customer** (`oradba_customer.conf`) - User customizations (recommended)
5. **SID-specific** (`sid.<SID>.conf`) - Per-database overrides (optional)
6. **Environment variables** - Runtime overrides

**Key Configuration Files:**

```text
${ORADBA_PREFIX}/etc/
├── oradba_core.conf           # Core defaults (do not modify)
├── oradba_standard.conf       # Standard settings
├── oradba_local.conf          # Site-specific (optional)
├── oradba_customer.conf       # User customizations (create from template)
├── oradba_homes.conf          # Oracle Homes registry
├── sid._DEFAULT_.conf         # Default SID template
└── sid.<SID>.conf             # SID-specific overrides
```

**Key Settings:**

- `ORADBA_BASE` - OraDBA installation directory
- `ORADBA_PREFIX` - Configuration and data directory
- `ORATAB_FILE` - Path to oratab
- `ORADBA_LOG_LEVEL` - Logging level (DEBUG, INFO, WARN, ERROR)
- `ORADBA_SHOW_DUMMY_ENTRIES` - Show/hide dummy entries in oradba_homes.conf
- `PATH_DEDUPE_ENABLED` - Enable PATH deduplication (default: true)

**Creating Custom Configuration:**

```bash
# Copy template
cp ${ORADBA_PREFIX}/templates/etc/oradba_customer.conf.example \
   ${ORADBA_PREFIX}/etc/oradba_customer.conf

# Edit settings
vi ${ORADBA_PREFIX}/etc/oradba_customer.conf

# Create SID-specific config
cp ${ORADBA_PREFIX}/etc/sid._DEFAULT_.conf \
   ${ORADBA_PREFIX}/etc/sid.FREE.conf
```

## Available Make Targets

OraDBA uses Make for development automation. Run `make help` to see all available targets.

**Common Commands:**

```bash
# Testing
make test              # Smart test selection (fast, ~1-3 min)
make test-full         # All BATS tests (comprehensive, ~8-10 min)
make test-docker       # Docker-based integration tests (68 tests, ~3 min)
make test-docker-keep  # Docker tests + keep container for inspection
make test DRY_RUN=1    # Preview which tests would run

# Quality Checks
make lint              # Run all linters
make lint-shell        # ShellCheck only
make lint-markdown     # Markdown lint only
make format            # Auto-format shell scripts

# Building
make build             # Build installer and tarball
make docs              # Generate documentation
make docs-pdf          # PDF documentation
make docs-html         # HTML documentation

# Development Workflows
make pre-commit        # Quick checks before commit (smart tests + lint)
make ci                # Full CI pipeline (all tests + docs + build)
make clean             # Remove build artifacts
make clean-all         # Deep clean including test results

# Validation
make validate          # Validate configuration files
```

**Test-Related Targets:**

| Target                  | Tests Run                         | Duration   | Use Case                              |
|-------------------------|-----------------------------------|------------|---------------------------------------|
| `make test`             | Smart selection (BATS unit tests) | 1-3 min    | During development                    |
| `make test-full`        | 1711+ BATS unit tests             | 8-10 min   | Before commits/releases               |
| `make test-docker`      | 96+ Docker integration tests      | ~10 min    | Real database environment (releases)  |
| `make test-docker-keep` | 96+ tests + keep container        | ~10 min    | Test debugging and inspection         |
| `make pre-commit`       | Smart + lint                      | 2-4 min    | Pre-commit hook                       |
| `make ci`               | Full suite + build                | 10-15 min  | Complete validation                   |

**Environment Variables:**

- `DRY_RUN=1` - Preview without execution
- `VERBOSE=1` - Show detailed output
- `FULL=1` - Force full test run (alternative to `make test-full`)

## Naming Conventions

OraDBA follows consistent naming conventions for all files to ensure discoverability and maintainability.

### Bash Scripts

#### Core Utilities

Format: `oradba_<function>.sh`

Scripts that are part of the core OraDBA toolset use the `oradba_` prefix:

| Script               | Purpose                    | Location         |
|----------------------|----------------------------|------------------|
| `oradba_install.sh`  | Installation script        | `src/bin/`       |
| `oradba_check.sh`    | System checks              | `src/bin/`       |
| `oradba_version.sh`  | Version information        | `src/bin/`       |
| `oradba_validate.sh` | Installation validation    | `src/bin/`       |
| `oradba_help.sh`     | Help system                | `src/bin/`       |

#### Job Wrappers

Format: `<tool>_jobs.sh` or `<purpose>.sh`

Scripts that wrap or manage Oracle tools:

| Script          | Purpose                    | Location   |
|-----------------|----------------------------|------------|
| `exp_jobs.sh`   | DataPump export monitor    | `src/bin/` |
| `imp_jobs.sh`   | DataPump import monitor    | `src/bin/` |
| `rman_jobs.sh`  | RMAN job wrapper           | `src/bin/` |
| `longops.sh`    | Long operations monitor    | `src/bin/` |

#### Utility Scripts

Format: `<action>_<object>.sh` or `<descriptive_name>.sh`

General utility scripts follow descriptive naming:

| Script              | Purpose                    | Location   |
|---------------------|----------------------------|------------|
| `dbstatus.sh`       | Database status display    | `src/bin/` |
| `oraenv.sh`         | Environment setup          | `src/bin/` |
| `oraup.sh`          | Database status overview   | `src/bin/` |
| `sessionsql.sh`     | Enhanced SQL*Plus          | `src/bin/` |
| `get_seps_pwd.sh`   | Password extraction        | `src/bin/` |
| `sync_to_peers.sh`  | Peer synchronization       | `src/bin/` |
| `sync_from_peers.sh`| Peer synchronization       | `src/bin/` |

#### Peer Synchronization Scripts

The peer synchronization scripts use rsync over SSH to maintain file consistency
across multiple Oracle database hosts (RAC nodes, standby databases, etc.).

**sync_to_peers.sh** - Push files/folders from current host to peer hosts:

```bash
# Sync tnsnames.ora to all configured peers
sync_to_peers.sh $ORACLE_BASE/network/admin/tnsnames.ora

# Sync with verbose output and dry-run
sync_to_peers.sh -nv /opt/oracle/wallet
```

**sync_from_peers.sh** - Pull from source peer, then distribute to others:

```bash
# Fetch wallet from db01, then sync to all other peers
sync_from_peers.sh -p db01 /opt/oracle/wallet

# Fetch and distribute with custom remote path
sync_from_peers.sh -p db01 -r /backup/wallet /opt/oracle/wallet
```

**Configuration:**

Both scripts support the standard OraDBA configuration hierarchy:

1. Script-specific config: `${ORADBA_BASE}/etc/sync_to_peers.conf`
2. Alternative location: `${ETC_BASE}/sync_to_peers.conf` (if ETC_BASE set)
3. CLI config file: `-c <config_file>`
4. Environment variables: `PEER_HOSTS`, `SSH_USER`, `SSH_PORT`

Example configuration (copy from `src/templates/etc/`):

```bash
# Peer hosts to sync to/from
PEER_HOSTS=(db01 db02 db03)

# SSH settings
SSH_USER="oracle"
SSH_PORT="22"

# Additional rsync options
# RSYNC_OPTS="-az --exclude='*.log'"
```

See templates in `src/templates/etc/sync_*.conf.example` for full examples.

#### Configuration Files

Format: `<scope>_<purpose>.conf` or `sid.<SID>.conf`

| File                           | Purpose                    | Location              |
|--------------------------------|----------------------------|-----------------------|
| `oradba_core.conf`             | Core system configuration  | `src/etc/`            |
| `oradba_standard.conf`         | Standard configurations    | `src/etc/`            |
| `oradba_customer.conf.example` | Customer overrides         | `src/templates/etc/`  |
| `sid.<SID>.conf`               | SID-specific config        | `src/etc/`            |
| `sid._DEFAULT_.conf`           | Default SID template       | `src/etc/`            |

#### Library Files

Format: `<purpose>.sh`

Shared function libraries:

| File                     | Purpose                  | Location   |
|--------------------------|--------------------------|------------|
| `oradba_common.sh`       | Common utility functions | `src/lib/` |
| `oradba_aliases.sh`      | Alias generation         | `src/lib/` |
| `oradba_db_functions.sh` | Database functions       | `src/lib/` |

### SQL Scripts

Format: `<action>_<category>_<object>[_priv].sql`

**Components:**

- **action**: Operation verb (cr, dr, up, en, dis, gen) or omitted for queries
- **category**: Topic area (sec, aud, tde, dba, mon)
- **object**: What the script operates on
- **priv**: Required privilege level (\_dba, \_sys, \_aud) - optional

**Examples:**

| Script                    | Purpose                           |
|---------------------------|-----------------------------------|
| `sec_users_dba.sql`       | Show users (requires DBA)         |
| `cr_aud_policies.sql`     | Create audit policies             |
| `aud_sessions.sql`        | Show audit sessions               |
| `tde_keystore_sys.sql`    | TDE keystore info (requires SYS)  |
| `gen_aud_stmts.sql`       | Generate audit statements         |

**See full SQL naming conventions in:** [src/doc/08-sql-scripts.md](../src/doc/08-sql-scripts.md#naming-convention)

### RMAN Scripts

Format: `<action>_<scope>.rman`

| Script            | Purpose                    | Location   |
|-------------------|----------------------------|------------|
| `backup_full.rman`| Full backup script         | `src/rcv/` |

### Template Files

Format: `<purpose>_template.<ext>` or `<name>.<ext>.template`

| File                  | Purpose                    | Location          |
|-----------------------|----------------------------|-------------------|
| `script_template.sh`  | Bash script template       | `src/templates/`  |
| `header.sh`           | Bash script header         | `doc/templates/`  |
| `header.sql`          | SQL script header          | `doc/templates/`  |
| `header.rman`         | RMAN script header         | `doc/templates/`  |
| `header.conf`         | Config file header         | `doc/templates/`  |

### Test Files

Format: `test_<component>.bats`

BATS test files match the component they test:

| Test File                       | Tests                          | Location |
|---------------------------------|--------------------------------|----------|
| `test_oradba_common.bats`       | oradba_common.sh library       | `tests/` |
| `test_oraenv.bats`              | oraenv.sh script               | `tests/` |
| `test_oradba_aliases.bats`      | oradba_aliases.sh library      | `tests/` |
| `test_oradba_db_functions.bats` | oradba_db_functions.sh library | `tests/` |
| `test_oradba_help.bats`         | oradba_help.sh script          | `tests/` |

### Build Scripts

Format: `<action>_<object>.sh` or `<descriptive_name>.sh`

| Script                | Purpose                         | Location   |
|-----------------------|---------------------------------|------------|
| `build_installer.sh`  | Build self-extracting installer | `scripts/` |
| `validate_project.sh` | Validate project structure      | `scripts/` |

### Naming Best Practices

1. **Be Descriptive**: Names should clearly indicate purpose
2. **Use Snake Case**: `my_script.sh` not `myScript.sh` or `my-script.sh`
3. **Prefix Core Tools**: Use `oradba_` for core utilities
4. **Indicate Privilege**: Add `_dba`, `_sys`, `_aud` suffixes for SQL scripts requiring elevated privileges
5. **Group by Category**: Use prefixes like `sec_`, `aud_`, `tde_` for SQL scripts in specific domains
6. **Match Test Names**: Test files should match the component: `test_component.bats`

## Development Workflow

### 1. Making Changes

```bash
# Create feature branch
git checkout -b feature/my-feature

# Make changes
vim src/bin/oraenv.sh

# Test changes (smart selection)
make test

# See what tests would run
make test DRY_RUN=1
```

### 2. Testing

**Quick Testing (Recommended for development):**

```bash
# Smart test selection - runs only affected tests
make test

# Preview what would run
make test DRY_RUN=1

# Output:
# Selected 5 test file(s):
#   - test_installer.bats (always run)
#   - test_oradba_version.bats (always run)
#   - test_oraenv.bats (always run)
#   - test_oradba_common.bats (affected by your changes)
#   - test_oradba_aliases.bats (affected by your changes)
```

**Full Testing (Before commits/releases):**

```bash
# Run complete test suite (492 tests)
make test-full

# Pre-commit checks (smart tests + linting)
make pre-commit

# Complete CI pipeline (full tests + docs + build)
make ci
```

**Manual Testing:**

```bash
# Run specific test file
bats tests/test_oradba_common.bats

# Run with debug output
DEBUG=1 bats tests/test_oradba_common.bats

# Run legacy test runner
./tests/run_tests.sh
```

**Test Development:**

When adding new functionality:

1. Add test file: `tests/test_myfeature.bats`
2. Update `.testmap.yml` to map source files to your test
3. Verify mapping: `./scripts/select_tests.sh --dry-run --verbose`

Example mapping:

```yaml
mappings:
  src/bin/myfeature.sh:
    - test_myfeature.bats
```

### 3. Linting

```bash
# Run all linters
make lint

# Individual linters
make lint-shell      # ShellCheck for bash scripts
make lint-markdown   # Markdownlint for documentation

# Install tools if needed
brew install shellcheck markdownlint-cli  # macOS
sudo apt-get install shellcheck           # Ubuntu
npm install -g markdownlint-cli           # Markdown linting
```

### 4. Building

```bash
# Build self-extracting installer
./scripts/build_installer.sh

# Output files:
# - build/oradba-X.Y.Z.tar.gz  (tarball payload)
# - dist/oradba_install.sh     (self-extracting installer with embedded payload)

# Test installer locally
./dist/oradba_install.sh --prefix /tmp/oradba-test

# Test specific installation modes
./dist/oradba_install.sh --local build/oradba-X.Y.Z.tar.gz --prefix /tmp/test-local
./dist/oradba_install.sh --github --version X.Y.Z --prefix /tmp/test-github
```

## Build Process

### Installer Architecture

See **[Installation Flow diagram](images/installation-flow.md)** for a visual overview of the 3-mode
installation process (embedded, local, GitHub) with checksum verification and rollback support.

The installer uses a two-component architecture:

1. **Standalone Installer**: `src/bin/oradba_install.sh`
   - Contains all installation logic
   - Part of the distribution (installed to `$PREFIX/bin/`)
   - Can be used post-installation for updates and additional installs
   - Supports multiple installation modes: embedded, local, github

2. **Build Script**: `scripts/build_installer.sh`
   - Creates tarball payload from `src/` directory
   - Copies standalone installer to `dist/`
   - Injects VERSION number
   - Appends base64-encoded payload
   - Produces self-extracting installer

### Build Steps

```bash
# 1. Create tarball payload
tar -czf build/oradba-X.Y.Z.tar.gz src/*

# 2. Generate checksums
find src -type f | sha256sum > .oradba.checksum

# 3. Copy installer script
cp src/bin/oradba_install.sh dist/

# 4. Inject version
sed 's/__VERSION__/X.Y.Z/g' dist/oradba_install.sh

# 5. Append base64 payload
base64 < build/oradba-X.Y.Z.tar.gz >> dist/oradba_install.sh
```

### Installation Modes

The installer supports three modes:

1. **Embedded Mode** (default with payload):

   ```bash
   # Extracts base64 payload from installer itself
   ./dist/oradba_install.sh
   ```

2. **Local Mode** (air-gapped):

   ```bash
   # Uses local tarball file
   ./oradba_install.sh --local /path/to/oradba-X.Y.Z.tar.gz
   ```

3. **GitHub Mode**:

   ```bash
   # Downloads from GitHub releases
   ./oradba_install.sh --github [--version X.Y.Z]
   ```

### Post-Installation Usage

After installation, `$PREFIX/bin/oradba_install.sh` (without payload) can be used:

```bash
# Install to another location from local tarball
/opt/oradba/bin/oradba_install.sh --local /downloads/oradba.tar.gz --prefix /new/location

# Update existing installation
/opt/oradba/bin/oradba_install.sh --update --github

# Update from local tarball
/opt/oradba/bin/oradba_install.sh --update --local /path/to/new-version.tar.gz
```

## Update Process

### Update Flow

1. **Version Check**: Compare installed vs new version
2. **Backup**: Create timestamped backup of existing installation
3. **Preserve Config**: Save user configuration files
4. **Remove Old**: Delete old installation (backup remains)
5. **Install New**: Extract and install new version
6. **Restore Config**: Restore preserved configurations
7. **Verify**: Run integrity check
8. **Rollback or Cleanup**: Restore backup if failed, remove if successful

### Update Examples

```bash
# Update to latest from GitHub
./oradba_install.sh --update --github

# Update from local tarball
./oradba_install.sh --update --local oradba-0.7.0.tar.gz

# Force reinstall same version
./oradba_install.sh --update --force

# Update with specific GitHub version
./oradba_install.sh --update --github --version 0.7.0
```

### Configuration Preservation

The following files are preserved during updates:

- `.install_info` - Installation metadata
- `etc/oradba.conf` - Main configuration
- `templates/etc/oratab.example` - Custom oratab examples

### Rollback

If integrity verification fails, the installer automatically:

1. Removes failed installation
2. Restores backup
3. Exits with error code 1

Backup location: `$PREFIX.backup.YYYYMMDD_HHMMSS`

## Testing Guide

OraDBA uses a comprehensive testing strategy with multiple testing frameworks:

- **Plugin Tests**: 108+ tests for product-specific plugins (database, datasafe, client, iclient, oud, java)
- **Core Tests**: 900+ unit and integration tests for shell scripts
- **Docker-based Tests**: 68 automated integration tests against real Oracle databases
- **Smart Test Selection**: Runs only tests affected by changes (~1-3 min)

### Test Boundaries

Three levels, each with a clear place:

| Level | What | Runs | Where |
| --- | --- | --- | --- |
| Unit | One script or function, Oracle and network replaced by stubs (fake `ORACLE_HOME` with `sqlplus`/`datapatch`/`rman`, curl mock, GNU parallel stand-in) | `make test`, `make test-full`, CI on every PR | `tests/*.bats` |
| Integration | Installed OraDBA against a real database | `make test-docker` (26ai Free, about 10 min), release tags | `tests/docker_automated_tests.sh` |
| Live | A building block against real databases and homes that CI does not have (19c EE, RU changes, clones) | By hand, in throw-away containers with `--init` | Recorded under "Verified" in `doc/releases/v<VERSION>.md` |

Rules for assertions:

- Read a function with `function_body` / `if_block` from `tests/helpers/function_body.bash`, never with
  a fixed line window (`grep -A <N>`) - a window passes or fails silently when the code grows
- A check that is skipped in CI states why, and the reason is verified: the former "intermittent"
  skip of `oradba_rman.sh --parallel gnu` hid a deterministic failure (v1.2.3)
- Run Linux-only paths (GNU tools, root) in a container before calling them flaky

### Test Types

#### 1. Plugin Tests (108+ tests)

BATS tests for the 6 product-specific plugins:

- **database_plugin.sh**: 16 tests (detection, validation, metadata, status)
- **datasafe_plugin.sh**: 17 tests (connector detection, cmctl status)
- **client_plugin.sh**: 12 tests (full client validation)
- **iclient_plugin.sh**: 15 tests (instant client, no bin directory)
- **oud_plugin.sh**: 15 tests (Unified Directory, dsctl)
- **java_plugin.sh**: 22 tests (JDK/JRE detection, version normalization)
- **interface**: 24 tests (common plugin interface validation)

**Run plugin tests:**

```bash
# All plugin tests
bats tests/plugins/

# Specific plugin
bats tests/plugins/test_java_plugin.bats
```

#### 2. Core BATS Tests (900+ tests)

Comprehensive coverage of core OraDBA functionality:

- Registry API and environment management
- Configuration parsing and hierarchy
- Oracle Homes management
- Installation and upgrade scenarios
- Utility scripts and helpers

**Run core tests:**

```bash
make test              # Smart selection (runs only affected tests)
make test-full         # All plugin + core tests (~8-10 min)
make test DRY_RUN=1    # Preview what would run
```

#### 3. Docker-based Integration Tests (68 tests)

Automated testing against a real Oracle 26ai Free database in Docker containers:

- **68 comprehensive tests** with 98% pass rate (67 passing, 2 skipped)
- **Test execution**: ~3 minutes
- **Real database environment**: Tests actual Oracle integration
- **CI/CD ready**: Automatic cleanup and result persistence

**Coverage includes:**

- Installation & updates (8 tests)
- Environment loading (6 tests)
- Auto-discovery (3 tests)
- Oracle Homes management (7 tests)
- Extensions (3 tests)
- Service control - listener & database (12 tests)
- Database status (3 tests)
- Validation & checking tools (8 tests)
- Utility scripts (6 tests)
- Output formats (12 tests)
- Aliases & functions (8 tests)

**Run Docker tests:**

```bash
make test-docker       # Build + run all Docker integration tests
make test-docker-keep  # Run tests + keep container for inspection

# Or run directly
./tests/run_docker_tests.sh
./tests/run_docker_tests.sh --keep-container  # Keep container after tests
./tests/run_docker_tests.sh --no-build        # Skip build step
```

**Test results:**

- Saved to `tests/results/` on host (persist after container removal)
- Cleaned with `make clean-all`
- View results: `cat tests/results/oradba_test_results_*.log`

**Requirements:**

- Docker installed and running
- Oracle container image: `container-registry.oracle.com/database/free:latest`
- ~7GB disk space for image and container

### Smart Test Selection

OraDBA implements smart test selection to accelerate development by running only tests
affected by your changes.

**Quick Start:**

```bash
# Smart selection (default) - runs only affected tests
make test

# Show what would run without executing
make test DRY_RUN=1

# Run all tests
make test-full

# Pre-commit checks (smart tests + linting)
make pre-commit
```

**How It Works:**

1. Detects changed files using `git diff origin/main`
2. Consults `.testmap.yml` for source-to-test mappings
3. Always includes core tests (installer, version, oraenv)
4. Runs only selected test files
5. Falls back to full suite if detection fails

**Performance:**

| Scenario             | Full Suite          | Smart Selection   | Time Saved  |
|----------------------|---------------------|-------------------|-------------|
| Single script change | 1000+ tests (10min) | ~10 tests (1 min) | 9 minutes   |
| Library change       | 492 tests (8 min)   | ~50 tests (2 min) | 6 minutes   |
| Documentation only   | 492 tests (8 min)   | 3 tests (30 sec)  | 7.5 minutes |

**Configuration:**

Edit `.testmap.yml` to adjust mappings:

```yaml
# Always run these tests
always_run:
  - test_installer.bats
  - test_oradba_version.bats
  - test_oraenv.bats

# Map source files to test files
mappings:
  src/lib/oradba_common.sh:
    - test_oradba_common.bats
    - test_oradba_aliases.bats
  
  src/bin/oradba_dbctl.sh:
    - test_service_management.bats
```

For detailed technical documentation on smart test selection implementation,
see [archive/smart-test-selection.md](archive/smart-test-selection.md).

### BATS Testing Framework

BATS (Bash Automated Testing System) is used for all tests.

**Test Structure:**

```bash
#!/usr/bin/env bats

setup() {
    # Setup before each test
}

teardown() {
    # Cleanup after each test
}

@test "test description" {
    run command_to_test
    [ "$status" -eq 0 ]
    [[ "$output" =~ "expected output" ]]
}
```

**Common Assertions:**

- `[ "$status" -eq 0 ]` - Command succeeded
- `[ "$status" -ne 0 ]` - Command failed
- `[[ "$output" =~ "pattern" ]]` - Output matches pattern
- `[ -f "file" ]` - File exists
- `[ -d "dir" ]` - Directory exists

### Writing Tests

1. **Unit Tests** - Test individual functions

   ```bash
   @test "log_info outputs correct format" {
       run log_info "Test message"
       [ "$status" -eq 0 ]
       [[ "$output" =~ \[INFO\] ]]
   }
   ```

2. **Integration Tests** - Test script interactions

   ```bash
   @test "oraenv sets environment correctly" {
       source oraenv.sh TESTDB
       [ "$ORACLE_SID" = "TESTDB" ]
   }
   ```

3. **Mock Data** - Create temporary test data

   ```bash
   setup() {
       TEST_DIR=$(mktemp -d)
       cat > "$TEST_DIR/oratab" <<EOF
   TESTDB:/oracle/19c:N
   EOF
   }
   ```

## GitHub Actions Workflows

### CI Workflow

The CI workflow ([.github/workflows/ci.yml](.github/workflows/ci.yml)) is optimized
for fast feedback with smart test selection:

**Trigger:** Push/PR to main/develop branches

**Steps:**

1. **Change Detection**
   - Uses `dorny/paths-filter` to detect changed files
   - Determines which jobs need to run
   - Skips unnecessary steps for faster execution

2. **Linting**
   - ShellCheck for bash scripts
   - Markdownlint for documentation
   - Detects `#!/bin/sh` usage (requires `#!/usr/bin/env bash`)

3. **Smart Test Execution**
   - Runs only tests affected by changes
   - Uses `.testmap.yml` for mapping
   - Typically runs 5-50 tests instead of 492
   - Fast feedback in 1-3 minutes

4. **Build Validation**
   - Builds installer package
   - Verifies distribution files
   - Uploads artifacts

**Example Output:**

```text
Detecting changed files...
Scripts changed: true

Selecting tests to run...
Selected 5 test file(s):
- test_oradba_db_functions.bats
- test_installer.bats
- test_oradba_version.bats
- test_oraenv.bats
- test_service_management.bats

Running selected tests...
✓ All tests passed (67% reduction from full suite)
```

### Release Workflow

The release workflow ([.github/workflows/release.yml](.github/workflows/release.yml))
runs comprehensive validation before creating a release:

**Trigger:** Version tags (v*.*.*)

**Steps:**

1. **Full Test Suite** ⚠️
   - Runs all 1033 tests (no smart selection)
   - Ensures complete validation
   - Comprehensive quality check

2. **Linting**
   - Complete shellcheck validation
   - Markdown linting

3. **Build & Documentation**
   - Builds installer with version injection
   - Generates PDF/HTML documentation
   - Creates distribution tarball

4. **GitHub Release**
   - Creates release with artifacts
   - Uploads installer, docs, tarball
   - Auto-generates release notes

**Key Difference from CI:**

- CI uses **smart test selection** for speed
- Release uses **full test suite** for quality

### Dependency Review

- Runs on pull requests
- Security scanning
- Dependency vulnerability checks

### Documentation Workflow

The documentation workflow ([.github/workflows/docs.yml](.github/workflows/docs.yml))
deploys the OraDBA documentation to GitHub Pages.

**Trigger:** Push to main branch when:

- Documentation files change (`src/doc/**`)
- VERSION file changes (releases)
- MkDocs configuration changes (`mkdocs.yml`)
- Workflow itself changes

**Steps:**

1. **Build Documentation**
   - Installs MkDocs Material theme
   - Copies images from `doc/images/` to `src/doc/images/`
   - Builds static site with `mkdocs build --strict`
   - Uploads artifact for deployment

2. **Deploy to GitHub Pages**
   - Deploys only from main branch (not tags)
   - GitHub Pages environment protection enforced
   - Updates <https://oehrlis.github.io/oradba>

**Key Points:**

- ✅ Deploys when VERSION changes (releases)
- ✅ Deploys when documentation content changes
- ❌ Does NOT deploy from tags (GitHub Pages restriction)
- ✅ Manual dispatch available for emergency updates

**Release Documentation Flow:**

```text
1. Update VERSION → commit to main
2. Push to main → triggers docs workflow → deploys
3. Create & push tag → triggers release workflow
4. Documentation is already live before release artifacts
```

### Creating a Release

```bash
# Update version
echo "0.10.0" > VERSION

# Update changelog
vim CHANGELOG.md

# Update file headers (revision numbers)
# Update documentation

# Commit changes
git add VERSION CHANGELOG.md src/ doc/
git commit -m "chore: release v0.10.0"
git push origin main

# Documentation deploys now (VERSION changed)

# Create and push tag
git tag -a v0.10.0 -m "Release v0.10.0"
git push origin main --tags

# GitHub Actions will:
# 1. Run full test suite (492 tests)
# 2. Run all linters
# 3. Build installer and docs
# 4. Create GitHub release
# 5. Upload all artifacts
```

## Installer Architecture

### Build Process

The installer is created by `build_installer.sh`:

1. Creates tarball of src/ directory and documentation
2. Generates installer script with embedded base64 payload
3. Appends base64-encoded tarball to installer script
4. Makes installer executable

### Installer Features

- Self-contained (no external dependencies)
- Base64-encoded payload
- Customizable installation prefix
- Permission handling
- User ownership support
- Symbolic link creation

### Installer Usage

```bash
# Basic installation
./oradba_install.sh

# Custom prefix
./oradba_install.sh --prefix /usr/local/oradba

# As specific user
sudo ./oradba_install.sh --user oracle
```

## Versioning

This project follows [Semantic Versioning](https://semver.org/):

- **MAJOR** version: Incompatible API changes
- **MINOR** version: Backward-compatible functionality
- **PATCH** version: Backward-compatible bug fixes

Version is stored in `VERSION` file and used by:

- Installer script
- Release workflow
- Documentation

## Makefile Development Workflow

The project includes a comprehensive Makefile for automating development tasks.

### Available Targets

View all available targets with organized sections:

```bash
make help
```

### Development Tasks

**Testing:**

```bash
# Run all tests
make test

# Run unit tests only
make test-unit

# Run integration tests only
make test-integration

# Quick shortcut
make t
```

**Linting:**

```bash
# Run all linters (shell, markdown, scripts)
make lint

# Lint shell scripts with shellcheck
make lint-shell

# Check for common script issues
make lint-scripts

# Lint Markdown files
make lint-markdown

# Quick shortcut
make l
```

**Formatting:**

```bash
# Format all shell scripts with shfmt
make format

# Check if scripts are properly formatted
make format-check

# Quick shortcut
make f
```

**Validation:**

```bash
# Run all checks (lint + test)
make check

# Validate configuration files
make validate

# Run full CI pipeline locally
make ci
```

### Build & Distribution

```bash
# Build distribution archive
make build

# Build with dev suffix for testing (creates oradba-X.Y.Z-dev.tar.gz)
make build-dev

# Or with custom suffix
ORADBA_BUILD_SUFFIX="-rc1" make build

# Install OraDBA locally
make install

# Uninstall OraDBA
make uninstall

# Clean build artifacts
make clean

# Deep clean (including caches)
make clean-all

# Quick shortcut for build
make b
```

**Development Builds:**

When testing changes before a release, use `make build-dev` to create a build
with a `-dev` suffix. This suffix appears in:

- Tarball filename: `dist/oradba-0.14.0-dev.tar.gz`
- VERSION file inside the tarball (shows `0.14.0-dev`)
- Output of `oradba_version.sh` after installation

This makes it clear when you're running a development build versus a production
release. The workspace VERSION file remains unchanged (`0.14.0`).

### Version Management

**Bump Version:**

```bash
# Bump patch version (0.2.1 → 0.2.2)
make version-bump-patch

# Bump minor version (0.2.1 → 0.3.0)
make version-bump-minor

# Bump major version (0.2.1 → 1.0.0)
make version-bump-major

# Show current version
make version
```

**Git Operations:**

```bash
# Create git tag from VERSION file
make tag

# Show git status and current version
make status
```

### Release Process

**1. Check Release Readiness:**

```bash
make release-check
```

This command verifies:

- Working directory is clean (no uncommitted changes)
- Version tag doesn't already exist
- All tests pass
- All linting passes

**2. Prepare for Release:**

Before running release commands:

```bash
# Bump the version (choose appropriate level)
make version-bump-patch  # or minor/major

# Update CHANGELOG.md manually
vim CHANGELOG.md
# - Move [Unreleased] items to new version section
# - Add release date
# - Create new empty [Unreleased] section

# Commit version and changelog changes
git add VERSION CHANGELOG.md
git commit -m "chore: Release v$(cat VERSION)"
```

**3. Run Release Check:**

```bash
# Verify everything is ready
make release-check
```

If successful, you'll see:

```text
✓ Working directory clean
✓ Version tag available
✓ All checks passed
✓ Ready for release
```

**4. Create Release:**

```bash
# Create git tag
make tag

# Push to remote with tags
git push origin main --tags
```

**5. Automated GitHub Release:**

Once the tag is pushed, GitHub Actions will automatically:

- Build the distribution archive
- Create a GitHub release
- Upload artifacts
- Generate release notes

### Complete Release Example

```bash
# 1. Ensure working directory is clean
git status

# 2. Bump version
make version-bump-patch
# Updates VERSION file: 0.2.1 → 0.2.2

# 3. Update CHANGELOG.md
vim CHANGELOG.md
# Move [Unreleased] changes to [0.2.2] section
# Add release date
# Create new [Unreleased] section

# 4. Commit changes
git add VERSION CHANGELOG.md
git commit -m "chore: Release v0.2.2"

# 5. Verify release readiness
make release-check
# ✓ All checks passed

# 6. Create and push tag
make tag
git push origin main --tags

# 7. GitHub Actions creates the release automatically
# Monitor at: https://github.com/oehrlis/oradba/actions
```

### Pre-commit Checks

Run before committing code:

```bash
# Format code and run linters
make pre-commit
```

This runs:

1. Format all shell scripts
2. Lint shell scripts
3. Lint Markdown files
4. Check for common issues

### Pre-push Checks

Run before pushing to remote:

```bash
# Run full validation
make pre-push
```

This runs:

1. All linting
2. All tests

### Development Tools

**Check installed tools:**

```bash
make tools
```

Shows status of:

- shellcheck
- shfmt
- markdownlint
- bats
- git

**Setup development environment:**

```bash
# Install all required tools (macOS with Homebrew)
make setup-dev
```

### Project Information

```bash
# Show comprehensive project info
make info
```

Displays:

- Project name and version
- Directory structure
- File counts (scripts, libraries, SQL, tests)

### Quick Shortcuts

For faster development:

```bash
make t    # Test
make l    # Lint
make f    # Format
make b    # Build
make c    # Clean
```

## Running Tests and CI Locally

### Run All Tests

```bash
# Run complete test suite
make test

# Or directly with BATS
./tests/run_tests.sh

# Run specific test file
bats tests/test_oradba_common.bats
bats tests/test_installer.bats
```

### Run Linters (CI Checks)

```bash
# Run all linters (what CI runs)
make lint

# Or individually
make lint-shell      # ShellCheck on bash scripts
make lint-markdown   # Markdownlint on .md files
```

### Build Locally

```bash
# Build distribution and installer
make build

# Output files:
# - dist/oradba-X.Y.Z.tar.gz
# - dist/oradba_install.sh
```

### Generate Documentation

```bash
# Build PDF documentation
make docs

# Or build PDF directly
make docs-pdf        # Creates dist/oradba-user-guide.pdf

# Override Docker image used for pandoc
PANDOC_IMAGE=custom/pandoc:latest make docs-pdf
```

### Complete CI Pipeline Locally

```bash
# Run everything CI runs
make ci

# This runs:
# 1. Linting (shellcheck, markdownlint)
# 2. Tests (BATS)
# 3. Build (installer and docs)
```

## Release Process

### Overview

The release workflow ensures CI passes before creating releases. Releases are
triggered by pushing version tags and can also be manually dispatched.

**Workflow Triggers:**

1. **Tag Push** - Automatic release when version tag pushed (e.g., `v0.8.1`)
2. **Manual Dispatch** - Manual trigger via GitHub Actions UI

### Prerequisites

Before creating a release, ensure:

- [ ] All changes merged to `main` branch
- [ ] Local `main` branch is up to date: `git pull origin main`
- [ ] All tests pass locally: `make ci`
- [ ] CHANGELOG.md is updated with release notes

### Release Steps

#### 1. Update Version Files

```bash
# Update VERSION file
echo "0.8.2" > VERSION

# Update CHANGELOG.md with new version entry
# Add [0.8.2] - YYYY-MM-DD section with changes
```

#### 2. Commit Release Changes

```bash
git add VERSION CHANGELOG.md
git commit -m "chore: Release v0.8.2

Version bump: 0.8.1 → 0.8.2

Changes:
- Feature 1
- Bug fix 2
- Enhancement 3"
```

#### 3. Push and Wait for CI

```bash
# Push release commit to trigger CI
git push origin main

# ⏳ WAIT for CI to complete (2-3 minutes)
# Check: https://github.com/oehrlis/oradba/actions/workflows/ci.yml
# ✅ Wait for green checkmark before proceeding
```

**Why wait?** The release workflow verifies that CI passed for the tagged
commit. If you push the tag before CI completes, the release will fail.

#### 4. Create and Push Tag

Only after CI passes:

```bash
# Create annotated tag with release notes
git tag -a v0.8.2 -m "OraDBA v0.8.2

Summary of changes:
- Feature 1
- Bug fix 2  
- Enhancement 3

Full changelog: https://github.com/oehrlis/oradba/compare/v0.8.1...v0.8.2"

# Push tag to trigger release workflow
git push origin v0.8.2
```

#### 5. Verify Release

```bash
# Check release workflow status
gh run list --workflow=release.yml --limit 1

# View release when complete
gh release view v0.8.2

# Or visit:
# https://github.com/oehrlis/oradba/releases
```

**Expected artifacts:**

- `oradba-X.Y.Z.tar.gz` - Distribution tarball
- `oradba_install.sh` - Self-contained installer
- `oradba-user-guide.pdf` - PDF documentation

**Download URLs:**

```bash
# Latest release (recommended for users)
https://github.com/oehrlis/oradba/releases/latest/download/oradba_install.sh
https://github.com/oehrlis/oradba/releases/latest/download/oradba-user-guide.pdf

# Specific version
https://github.com/oehrlis/oradba/releases/download/v0.8.2/oradba_install.sh
https://github.com/oehrlis/oradba/releases/download/v0.8.2/oradba-0.8.2.tar.gz
```

### Manual Release (Alternative)

If automatic release fails or you prefer manual control:

```bash
# 1. Ensure commit is pushed and CI passed
git push origin main
# Wait for CI ✅

# 2. Create and push tag
git tag -a v0.8.2 -m "Release message..."
git push origin v0.8.2

# 3. Manually trigger release workflow
gh workflow run release.yml -f version=0.8.2

# 4. Monitor execution
gh run watch
```

### Build Release Locally

To test release artifacts before pushing:

```bash
# Build everything locally
make clean
make build

# Check artifacts
ls -lh dist/

# Expected files:
# - dist/oradba-X.Y.Z.tar.gz
# - dist/oradba_install.sh
# - dist/oradba-user-guide.pdf

# Test installer
./dist/oradba_install.sh --help
```

### Version Bumping

Quick version bump commands:

```bash
# Patch release (0.8.1 → 0.8.2)
make version-bump-patch

# Minor release (0.8.2 → 0.9.0)
make version-bump-minor

# Major release (0.9.0 → 1.0.0)
make version-bump-major

# View current version
make version
```

### Release Checklist

- [ ] All tests passing locally (`make ci`)
- [ ] VERSION file updated
- [ ] CHANGELOG.md updated with release notes
- [ ] Release commit created and pushed
- [ ] CI workflow completed successfully ✅
- [ ] Version tag created and pushed
- [ ] Release workflow completed successfully ✅
- [ ] Release artifacts verified (tarball, installer, docs)
- [ ] Release notes reviewed on GitHub

### Troubleshooting Releases

**Release failed: "No CI run found"**

Cause: Tag was pushed before CI completed.

```bash
# Delete and recreate tag after CI passes
git tag -d v0.8.2
git push origin :refs/tags/v0.8.2
# Wait for CI to pass ✅
git tag -a v0.8.2 -m "..."
git push origin v0.8.2
```

**Documentation missing from release**

The workflow generates documentation after building. If missing, check:

```bash
# Verify local build includes docs
make clean
make build
make docs
ls -lh dist/*.pdf dist/*.html

# Then manually upload to release
gh release upload v0.8.2 dist/oradba-user-guide.pdf
```

**Manual release needed**

```bash
# Trigger workflow manually with specific version
gh workflow run release.yml -f version=0.8.2
```

## Best Practices

### Bash Scripting

1. **Use strict mode**

   ```bash
   set -e  # Exit on error
   set -u  # Exit on undefined variable
   set -o pipefail  # Exit on pipe failure
   ```

2. **Quote variables**

   ```bash
   # Good
   echo "$variable"
   
   # Bad
   echo $variable
   ```

3. **Use local variables in functions**

   ```bash
   my_function() {
       local var="value"
       # Function body
   }
   ```

4. **Check command existence**

   ```bash
   if command_exists "oracle"; then
       # Use command
   fi
   ```

### Database Queries

**New in v0.13.2**: Use `execute_db_query()` for all SQL*Plus queries.

1. **Use execute_db_query() instead of inline sqlplus**

```bash
   # Good (v0.13.2+)
   query_database_name() {
       local query="SELECT name FROM v\$database;"
       execute_db_query "$query" "raw"
   }
   
   # Bad (old pattern - avoid)
   query_database_name() {
       result=$(sqlplus -s / as sysdba 2>/dev/null << 'EOF'
SET PAGESIZE 0 LINESIZE 500...
SELECT name FROM v$database;
EOF
)
       echo "$result" | grep -v "^SP2-"
   }
```

1. **Always escape dollar signs in SQL**

   ```bash
   # Good
   local query="SELECT name FROM v\$database;"
   local query="SELECT * FROM v\$instance WHERE instance_name = 'DB1';"
   
   # Bad (bash will interpret $database as variable)
   local query="SELECT name FROM v$database;"
   ```

2. **Use double quotes for queries with single quotes**

   ```bash
   # Good - double quotes, escape $
   local query="
   SELECT 
       name || '|' || status 
   FROM v\$instance 
   WHERE status = 'OPEN';"
   
   # Bad - single quotes with complex escaping
   local query='SELECT name || '\''|'\'' || status FROM v$instance'
   ```

3. **Choose appropriate format**

   - Use `raw` for multi-line output or single values
   - Use `delimited` for pipe-separated values (extracts first line only)

   ```bash
   # Raw format - get all output
   datafile_size=$(execute_db_query "
       SELECT ROUND(SUM(bytes)/1024/1024/1024, 2) 
       FROM v\$datafile;" "raw")
   
   # Delimited format - get first pipe-delimited line
   db_info=$(execute_db_query "
       SELECT 
           name || '|' || 
           db_unique_name || '|' || 
           dbid 
       FROM v\$database;" "delimited")
   ```

4. **Handle query failures properly**

   ```bash
   if ! result=$(execute_db_query "$query" "raw"); then
       oradba_log ERROR "Failed to query database"
       return 1
   fi
   
   # Or check result is non-empty
   result=$(execute_db_query "$query" "raw")
   if [[ -z "$result" ]]; then
       oradba_log WARN "Query returned no results"
       return 1
   fi
   ```

### Documentation

1. Add header comments to all scripts
2. Document function parameters and return values
3. Update README.md for user-visible changes
4. Keep CHANGELOG.md updated
5. For releases, create release notes in `doc/releases/v<VERSION>.md`
   - Follow format of existing release notes
   - Include installation instructions, what's new, and assets
   - Can be used to update GitHub releases: `gh release edit v<VERSION> --notes-file doc/releases/v<VERSION>.md`

### Release Documentation

Release notes are stored in `doc/releases/` for archival and easy GitHub release updates.

**Creating release notes:**

```bash
# During release preparation
cat > doc/releases/v0.10.2.md << 'EOF'
# oradba v0.10.2
...
EOF

# After release is published
gh release edit v0.10.2 --notes-file doc/releases/v0.10.2.md
```

**Location:** `doc/releases/`

**Files:**

- `README.md` - Documentation about the releases directory
- `v<MAJOR>.<MINOR>.<PATCH>.md` - Individual release notes

See [doc/releases/README.md](releases/README.md) for details.

### Testing

1. Write tests for new functionality
2. Test error conditions
3. Use meaningful test descriptions
4. Clean up test artifacts in teardown

## Troubleshooting

### Common Issues

**BATS not found:**

```bash
# macOS
brew install bats-core

# Ubuntu
sudo apt-get install bats
```

**Permission denied:**

```bash
chmod +x script.sh
```

**Tests failing:**

```bash
# Run with debug
DEBUG=1 ./tests/run_tests.sh

# Run specific test
bats -t tests/test_oradba_common.bats
```

## Resources

- [Bash Manual](https://www.gnu.org/software/bash/manual/)
- [BATS Documentation](https://bats-core.readthedocs.io/)
- [ShellCheck](https://www.shellcheck.net/)
- [Semantic Versioning](https://semver.org/)
- [Keep a Changelog](https://keepachangelog.com/)

## Getting Help

- Open an issue on GitHub
- Review existing documentation
- Check closed issues for solutions
- Read the test files for examples
