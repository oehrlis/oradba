# Database Operations

Database-specific operations including query execution, status checks, and database management.

---

## Functions

### `check_database_connection` {: #check-database-connection }

Check if database is accessible and return connection status

**Source:** `oradba_db_functions.sh`

**Returns:** 0 if connected, 1 if not

---

### `format_uptime` {: #format-uptime }

Format uptime from timestamp

**Source:** `oradba_db_functions.sh`

**Returns:** Formatted string like "2025-12-15 20:37 (0d 0h 8m)"

---

### `get_database_open_mode` {: #get-database-open-mode }

Get the current database open mode

**Source:** `oradba_db_functions.sh`

**Returns:** Canonical open mode string (OPEN|MOUNTED|NOMOUNT|STARTED|SHUTDOWN)

---

### `oradba_read_password` {: #oradba-read-password }

Read a database password from a file or stdin

**Source:** `oradba_db_lifecycle.sh`

**Arguments:**

- $1 - Password file (empty: none)
- $2 - "true" to read stdin

**Returns:** 0 when read, 1 on error (unreadable, empty, double quote),

**Output:** None (sets ORADBA_PASSWORD_VALUE); errors to log

!!! info "Notes"
    First line only, a trailing CR is removed. A file readable by
    group or others gets a WARN. Oracle passwords cannot contain a
    double quote; rejecting it also keeps the quoted SQL literal safe.

---

### `oradba_set_sid_env` {: #oradba-set-sid-env }

Set ORACLE_SID and the environment of a SID

**Source:** `oradba_db_lifecycle.sh`

**Arguments:**

- $1 - SID

**Returns:** 0 when ORACLE_HOME is a directory afterwards, 1 otherwise

**Output:** None

!!! info "Notes"
    oraenv.sh is sourced only when the SID is in oratab (ORATAB, or
    get_oratab_path). Otherwise - a new SID before dbca/duplicate, a
    container without oratab entry yet - the given ORACLE_HOME stays.

---

### `oradba_sql_error` {: #oradba-sql-error }

Extract the first ORA- or SP2- message from sqlplus output

**Source:** `oradba_db_lifecycle.sh`

**Arguments:**

- $1 - sqlplus output
- $2 - sqlplus exit code (shown when no message is found)

**Returns:** 0

**Output:** Message to stdout

---

### `oradba_sql_sysdba` {: #oradba-sql-sysdba }

Run a SQL block as SYSDBA with OS authentication

**Source:** `oradba_db_lifecycle.sh`

**Arguments:**

- $1 - SQL text

**Returns:** 0 on success, ORADBA_SQL_ERROR_RC (3) on a SQL or OS error,

**Output:** Query output to stdout (heading, feedback and paging off)

!!! info "Notes"
    A fixed exit code instead of SQL.SQLCODE: the shell sees the
    code modulo 256, so every ORA error that is a multiple of 256
    would exit 0 and read as success. -L: one logon attempt, no
    prompt without a terminal. The SQL goes over stdin, never argv.

---

### `query_database_info` {: #query-database-info }

Query v$database (available in MOUNT and higher)

**Source:** `oradba_db_functions.sh`

**Returns:** Pipe-separated values: DB_NAME|DB_UNIQUE_NAME|DBID|LOG_MODE|...

---

### `query_datafile_size` {: #query-datafile-size }

Query total datafile size (available in MOUNT and higher)

**Source:** `oradba_db_functions.sh`

**Returns:** Size in GB

---

### `query_instance_info` {: #query-instance-info }

Query v$instance and v$parameter (available in NOMOUNT and higher)

**Source:** `oradba_db_functions.sh`

**Returns:** Pipe-separated values: INSTANCE_NAME|STATUS|STARTUP_TIME|VERSION|...

---

### `query_memory_usage` {: #query-memory-usage }

Query current memory usage (available in MOUNT and OPEN)

**Source:** `oradba_db_functions.sh`

**Returns:** SGA|PGA in GB

---

### `query_pdb_info` {: #query-pdb-info }

Query pluggable database information (available in OPEN for CDB)

**Source:** `oradba_db_functions.sh`

**Returns:** PDB_NAME1(MODE1), PDB_NAME2(MODE2), ...

---

### `query_sessions_info` {: #query-sessions-info }

Query session information (available in MOUNT and OPEN)

**Source:** `oradba_db_functions.sh`

**Returns:** NON_ORACLE_USERS|NON_ORACLE_SESSIONS|ORACLE_USERS|ORACLE_SESSIONS

---

### `show_database_status` {: #show-database-status }

Display comprehensive database status based on open mode

**Source:** `oradba_db_functions.sh`

---
