-- -----------------------------------------------------------------------------
-- OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
-- -----------------------------------------------------------------------------
-- Name......: aud_splunk_at_detection_remove.sql
-- Author....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
-- Editor....: Stefan Oehrli
-- Date......: 2026.12.13
-- Revision..: v0.1.0
-- Usage.....: aud_splunk_at_detection_remove.sql
-- Purpose...: Remove everything aud_splunk_at_detection_setup.sql created
--             (Splunk archive timestamp management, Audit Trail Detection K-AT).
--             Pairs every AUDIT with its NOAUDIT: the audit policy
--             ODB_SPLUNK_SESSION_AUD is disabled (NOAUDIT POLICY) for every
--             entity it is enabled for and then dropped (DROP AUDIT POLICY).
--
--             Removes, in this order:
--               1. Scheduler job SPLUNK_AT_SYNC
--               2. NOAUDIT POLICY ODB_SPLUNK_SESSION_AUD (all enabled entities)
--               3. DROP AUDIT POLICY ODB_SPLUNK_SESSION_AUD
--               4. Logon trigger TRG_SPLUNK_SESSION_CTX
--               5. Procedure SYS.SYNC_ARCHIVE_TS_FROM_AUDIT
--
--             Every step is idempotent: an object that does not exist is
--             reported as "not found", never skipped silently.
--
-- Notes.....: Run as SYSDBA or user with AUDIT_ADMIN role in target PDB.
--             The last archive timestamp of DBMS_AUDIT_MGMT is NOT touched.
--             The Splunk user itself is NOT touched.
--
-- Connect...: sqlplus / as sysdba
--             ALTER SESSION SET CONTAINER = AUDITPDB1;
--
-- Reference.: src/sql/aud_splunk_at_detection_setup.sql (counterpart)
--             CHANGELOG.md 1.1.3 (Fixed: Splunk archive timestamp sync computes in UTC)
-- License...: Apache License Version 2.0, January 2004 as shown
--             at http://www.apache.org/licenses/
-- -----------------------------------------------------------------------------

SET FEEDBACK OFF
SET VERIFY OFF

-- Configure spool
DEFINE LOGDIR = '.'
DEFINE TIMESTAMP = 'UNKNOWN'
DEFINE DBSID = 'UNKNOWN'

WHENEVER OSERROR CONTINUE
HOST echo "DEFINE LOGDIR = '${ORADBA_LOG:-.}'" > /tmp/oradba_logdir_${USER}.sql 2>/dev/null || echo "DEFINE LOGDIR = '.'" > /tmp/oradba_logdir_${USER}.sql
@@/tmp/oradba_logdir_${USER}.sql
HOST rm -f /tmp/oradba_logdir_${USER}.sql
WHENEVER OSERROR EXIT FAILURE

COLUMN logts NEW_VALUE TIMESTAMP NOPRINT
COLUMN logsid NEW_VALUE DBSID NOPRINT
SELECT TO_CHAR(SYSDATE, 'YYYYMMDD_HH24MISS') AS logts,
       LOWER(SYS_CONTEXT('USERENV', 'INSTANCE_NAME')) AS logsid
FROM DUAL;

SPOOL &LOGDIR./aud_splunk_at_detection_remove_&DBSID._&TIMESTAMP..log
SET SERVEROUTPUT ON
SET LINESIZE 160 PAGESIZE 200

DECLARE

  -- Types
  TYPE t_enabled_rec IS RECORD (
    enabled_option audit_unified_enabled_policies.enabled_option%TYPE,
    entity_name    audit_unified_enabled_policies.entity_name%TYPE,
    entity_type    audit_unified_enabled_policies.entity_type%TYPE
  );
  TYPE t_enabled_tab IS TABLE OF t_enabled_rec;

  -- Variables
  l_count       PLS_INTEGER;
  l_sql         VARCHAR2(4000);
  l_enabled     t_enabled_tab;
  l_plain_done  BOOLEAN := FALSE;

BEGIN

  sys.dbms_output.put_line('=============================================================');
  sys.dbms_output.put_line('Splunk K-AT Remove: NOAUDIT + DROP of ODB_SPLUNK_SESSION_AUD');
  sys.dbms_output.put_line('=============================================================');

  -- ------------------------------------------------------------------
  -- Step 1: Drop scheduler job (stops further archive timestamp syncs)
  -- ------------------------------------------------------------------
  sys.dbms_output.put('Step 1: Drop scheduler job SPLUNK_AT_SYNC... ');
  SELECT COUNT(*) INTO l_count
  FROM   dba_scheduler_jobs
  WHERE  owner = 'SYS' AND job_name = 'SPLUNK_AT_SYNC';
  IF l_count > 0 THEN
    sys.dbms_scheduler.drop_job(job_name => 'SYS.SPLUNK_AT_SYNC', force => TRUE);
    sys.dbms_output.put_line('dropped');
  ELSE
    sys.dbms_output.put_line('not found');
  END IF;

  -- ------------------------------------------------------------------
  -- Step 2: NOAUDIT POLICY for every entity the policy is enabled for
  --         (counterpart of AUDIT POLICY ... BY <splunk user> in setup)
  --         ENABLED_OPTION decides the form:
  --           BY USER         -> NOAUDIT POLICY ... BY <user>
  --           BY GRANTED ROLE -> NOAUDIT POLICY ... BY USERS WITH GRANTED ROLES <role>
  --           EXCEPT USER     -> NOAUDIT POLICY ... (no clause; NOAUDIT has no
  --                              EXCEPT form, one row per excepted user, run once)
  --           ALL USERS       -> NOAUDIT POLICY ... (no clause, run once)
  --         The rows are collected first, NOAUDIT changes the view.
  -- ------------------------------------------------------------------
  sys.dbms_output.put_line('Step 2: NOAUDIT POLICY ODB_SPLUNK_SESSION_AUD...');
  l_count := 0;
  SELECT enabled_option, entity_name, entity_type
  BULK COLLECT INTO l_enabled
  FROM   audit_unified_enabled_policies
  WHERE  policy_name = 'ODB_SPLUNK_SESSION_AUD';
  FOR i IN 1 .. l_enabled.COUNT LOOP
    l_sql := NULL;
    IF l_enabled(i).enabled_option LIKE 'EXCEPT%'
       OR l_enabled(i).entity_name = 'ALL USERS' THEN
      IF NOT l_plain_done THEN
        l_sql := 'NOAUDIT POLICY ODB_SPLUNK_SESSION_AUD';
        l_plain_done := TRUE;
      END IF;
    ELSIF l_enabled(i).enabled_option = 'BY GRANTED ROLE'
          OR l_enabled(i).entity_type = 'ROLE' THEN
      l_sql := 'NOAUDIT POLICY ODB_SPLUNK_SESSION_AUD BY USERS WITH GRANTED ROLES '
            || sys.dbms_assert.enquote_name(l_enabled(i).entity_name);
    ELSE
      l_sql := 'NOAUDIT POLICY ODB_SPLUNK_SESSION_AUD BY '
            || sys.dbms_assert.enquote_name(l_enabled(i).entity_name);
    END IF;
    IF l_sql IS NOT NULL THEN
      sys.dbms_output.put_line('         ' || l_sql);
      EXECUTE IMMEDIATE l_sql;
      l_count := l_count + 1;
    END IF;
  END LOOP;
  IF l_count = 0 THEN
    sys.dbms_output.put_line('         policy not enabled for any entity');
  END IF;

  -- ------------------------------------------------------------------
  -- Step 3: DROP AUDIT POLICY (counterpart of CREATE AUDIT POLICY)
  -- ------------------------------------------------------------------
  sys.dbms_output.put('Step 3: DROP AUDIT POLICY ODB_SPLUNK_SESSION_AUD... ');
  SELECT COUNT(*) INTO l_count
  FROM   audit_unified_policies
  WHERE  policy_name = 'ODB_SPLUNK_SESSION_AUD';
  IF l_count > 0 THEN
    EXECUTE IMMEDIATE 'DROP AUDIT POLICY ODB_SPLUNK_SESSION_AUD';
    sys.dbms_output.put_line('dropped');
  ELSE
    sys.dbms_output.put_line('not found');
  END IF;

  -- ------------------------------------------------------------------
  -- Step 4: Drop logon trigger
  -- ------------------------------------------------------------------
  sys.dbms_output.put('Step 4: Drop logon trigger TRG_SPLUNK_SESSION_CTX... ');
  SELECT COUNT(*) INTO l_count
  FROM   dba_triggers
  WHERE  trigger_name = 'TRG_SPLUNK_SESSION_CTX';
  IF l_count > 0 THEN
    EXECUTE IMMEDIATE 'DROP TRIGGER trg_splunk_session_ctx';
    sys.dbms_output.put_line('dropped');
  ELSE
    sys.dbms_output.put_line('not found');
  END IF;

  -- ------------------------------------------------------------------
  -- Step 5: Drop sync procedure
  -- ------------------------------------------------------------------
  sys.dbms_output.put('Step 5: Drop procedure SYS.SYNC_ARCHIVE_TS_FROM_AUDIT... ');
  SELECT COUNT(*) INTO l_count
  FROM   dba_objects
  WHERE  owner = 'SYS' AND object_name = 'SYNC_ARCHIVE_TS_FROM_AUDIT'
  AND    object_type = 'PROCEDURE';
  IF l_count > 0 THEN
    EXECUTE IMMEDIATE 'DROP PROCEDURE sys.sync_archive_ts_from_audit';
    sys.dbms_output.put_line('dropped');
  ELSE
    sys.dbms_output.put_line('not found');
  END IF;

  sys.dbms_output.put_line('=============================================================');
  sys.dbms_output.put_line('K-AT Remove complete.');
  sys.dbms_output.put_line('=============================================================');

END;
/

-- ------------------------------------------------------------------
-- Verification: every query below must return no rows
-- ------------------------------------------------------------------
PROMPT
PROMPT >> Remaining audit policy (expect no rows):
SELECT policy_name, enabled_option, entity_name
FROM   audit_unified_enabled_policies
WHERE  policy_name = 'ODB_SPLUNK_SESSION_AUD';
SELECT DISTINCT policy_name
FROM   audit_unified_policies
WHERE  policy_name = 'ODB_SPLUNK_SESSION_AUD';

PROMPT
PROMPT >> Remaining trigger, procedure, job (expect no rows):
SELECT trigger_name FROM dba_triggers WHERE trigger_name = 'TRG_SPLUNK_SESSION_CTX';
SELECT object_name FROM dba_objects
WHERE  owner = 'SYS' AND object_name = 'SYNC_ARCHIVE_TS_FROM_AUDIT';
SELECT job_name FROM dba_scheduler_jobs WHERE job_name = 'SPLUNK_AT_SYNC';

SPOOL OFF
-- EOF -------------------------------------------------------------------------
