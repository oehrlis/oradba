-- -----------------------------------------------------------------------------
-- OraDBA - Oracle Database Infrastructure and Security, 5630 Muri, Switzerland
-- -----------------------------------------------------------------------------
-- Name......: aud_policies_drop_aud.sql
-- Author....: Stefan Oehrli (oes) stefan.oehrli@oradba.ch
-- Editor....: Stefan Oehrli
-- Date......: 2026.02.11
-- Revision..: 0.21.0
-- Usage.....: 
-- Purpose...: Disable all audit policies and drop all non-Oracle maintained policies
-- Notes.....: 
-- Reference.: 
-- Reference.: https://github.com/oehrlis/oradba
-- License...: Apache License Version 2.0, January 2004 as shown
--             at http://www.apache.org/licenses/
-- -----------------------------------------------------------------------------

SET SERVEROUTPUT ON
SET LINESIZE 160 PAGESIZE 200
COL policy_name FOR A40
COL entity_name FOR A30
COL comments FOR A80

-- Configure spool directory and filename components
DEFINE LOGDIR = '.'
DEFINE TIMESTAMP = 'UNKNOWN'
DEFINE DBSID = 'UNKNOWN'

-- Try to get log directory from environment (silently fall back to current dir)
WHENEVER OSERROR CONTINUE
HOST echo "DEFINE LOGDIR = '${ORADBA_LOG:-.}'" > /tmp/oradba_logdir_${USER}.sql 2>/dev/null || echo "DEFINE LOGDIR = '.'" > /tmp/oradba_logdir_${USER}.sql
@@/tmp/oradba_logdir_${USER}.sql
HOST rm -f /tmp/oradba_logdir_${USER}.sql
WHENEVER OSERROR EXIT FAILURE

-- Get timestamp and database SID
COLUMN logts NEW_VALUE TIMESTAMP NOPRINT
COLUMN logsid NEW_VALUE DBSID NOPRINT
SELECT TO_CHAR(SYSDATE, 'YYYYMMDD_HH24MISS') AS logts,
       LOWER(SYS_CONTEXT('USERENV', 'INSTANCE_NAME')) AS logsid
FROM DUAL;


SPOOL &LOGDIR./aud_policies_drop_aud_&DBSID._&TIMESTAMP..log
SHOW con_name

-- List enabled audit policies
SELECT * FROM audit_unified_enabled_policies;

-- Disable all policies which are not from AVDF identified by policy name 'ORA_AV$'
-- ENABLED_OPTION decides the form (same logic as aud_splunk_at_detection_remove.sql):
--   BY USER         -> NOAUDIT POLICY ... BY <user>
--   BY GRANTED ROLE -> NOAUDIT POLICY ... BY USERS WITH GRANTED ROLES <role>
--   EXCEPT USER     -> NOAUDIT POLICY ... (no clause; NOAUDIT has no EXCEPT form and
--                      the view holds one row per excepted user, so run it once)
--   ALL USERS       -> NOAUDIT POLICY ... (no clause, run once)
-- The rows are collected first, because every NOAUDIT changes the view.
DECLARE
    TYPE t_enabled_rec IS RECORD (
        policy_name    audit_unified_enabled_policies.policy_name%TYPE,
        enabled_option audit_unified_enabled_policies.enabled_option%TYPE,
        entity_name    audit_unified_enabled_policies.entity_name%TYPE,
        entity_type    audit_unified_enabled_policies.entity_type%TYPE
    );
    TYPE t_enabled_tab IS TABLE OF t_enabled_rec;
    TYPE t_done_tab    IS TABLE OF BOOLEAN INDEX BY VARCHAR2(128);
    l_enabled   t_enabled_tab;
    l_plain     t_done_tab;
    v_sql       VARCHAR2(4000);
BEGIN
    SELECT policy_name, enabled_option, entity_name, entity_type
    BULK COLLECT INTO l_enabled
    FROM audit_unified_enabled_policies
    WHERE policy_name NOT LIKE 'ORA_AV$%' OR entity_name IN ('SYSDG','SYSBACKUP')
    ORDER BY policy_name;

    FOR i IN 1 .. l_enabled.COUNT LOOP
        v_sql := NULL;
        IF l_enabled(i).enabled_option LIKE 'EXCEPT%'
           OR l_enabled(i).entity_name = 'ALL USERS' THEN
            IF NOT l_plain.EXISTS(l_enabled(i).policy_name) THEN
                v_sql := 'NOAUDIT POLICY '
                    || sys.dbms_assert.enquote_name(l_enabled(i).policy_name);
                l_plain(l_enabled(i).policy_name) := TRUE;
            END IF;
        ELSIF l_enabled(i).enabled_option = 'BY GRANTED ROLE'
              OR l_enabled(i).entity_type = 'ROLE' THEN
            v_sql := 'NOAUDIT POLICY '
                || sys.dbms_assert.enquote_name(l_enabled(i).policy_name)
                || ' BY USERS WITH GRANTED ROLES '
                || sys.dbms_assert.enquote_name(l_enabled(i).entity_name);
        ELSE
            v_sql := 'NOAUDIT POLICY '
                || sys.dbms_assert.enquote_name(l_enabled(i).policy_name)
                || ' BY '
                || sys.dbms_assert.enquote_name(l_enabled(i).entity_name);
        END IF;
        IF v_sql IS NOT NULL THEN
            -- display NOAUDIT statement
            dbms_output.put_line('INFO : execute '||v_sql);
            --- execute NOAUDIT statement
            EXECUTE IMMEDIATE v_sql;
        END IF;
    END LOOP;
END;
/

-- workaround for BUG 30769454 Policy Created For Some Actions Are Not Showing In Audit_Unified_Policies
DECLARE
    v_sql       VARCHAR2(4000);
BEGIN
    FOR r_audit_unified_enabled_policies IN (
            SELECT object_name, object_type FROM dba_objects
            WHERE object_type = 'UNIFIED AUDIT POLICY' AND 
            object_name NOT IN (SELECT policy_name FROM audit_unified_enabled_policies WHERE policy_name NOT LIKE 'ORA_AV$%')
            ORDER BY object_name) LOOP    
        v_sql := 'NOAUDIT POLICY '
                || sys.dbms_assert.enquote_name(r_audit_unified_enabled_policies.object_name);
        -- display NOAUDIT statement
        dbms_output.put_line('INFO : execute '||v_sql);
        --- execute NOAUDIT statement
        EXECUTE IMMEDIATE v_sql;
    END LOOP;
END;
/

-- List enabled audit policies
SELECT * FROM audit_unified_enabled_policies;

-- List audit policies not maintained by Oracle
SELECT policy_name, common, oracle_supplied FROM audit_unified_policies
WHERE oracle_supplied<>'YES' GROUP BY policy_name, common, oracle_supplied;

-- Drop all audit policies which are not provided by Oracle. Either where
-- oracle_supplied<>'YES' AND policy_name NOT LIKE 'ORA_AV$'
DECLARE
    v_sql       VARCHAR2(4000);
BEGIN
    FOR r_audit_unified_enabled_policies IN (SELECT policy_name, common FROM audit_unified_policies WHERE oracle_supplied<>'YES' AND policy_name NOT LIKE 'ORA_AV$%' GROUP BY policy_name, common ) LOOP      
        v_sql := 'DROP AUDIT POLICY '
            || sys.dbms_assert.enquote_name(r_audit_unified_enabled_policies.policy_name);
        -- display DROP AUDIT statement
        dbms_output.put_line('INFO : execute '||v_sql);
        --- execute DROP AUDIT statement
        EXECUTE IMMEDIATE v_sql;
    END LOOP;
END;
/

-- workaround for BUG 30769454 Policy Created For Some Actions Are Not Showing In Audit_Unified_Policies
DECLARE
    v_sql       VARCHAR2(4000);
BEGIN
    FOR r_audit_unified_enabled_policies IN (
            SELECT object_name, object_type FROM dba_objects
            WHERE object_type = 'UNIFIED AUDIT POLICY' AND 
            object_name NOT IN (SELECT policy_name FROM audit_unified_policies WHERE oracle_supplied<>'YES' AND policy_name NOT LIKE 'ORA_AV$%' )
            ORDER BY object_name) LOOP    
        v_sql := 'NOAUDIT POLICY '
                || sys.dbms_assert.enquote_name(r_audit_unified_enabled_policies.object_name);
        -- display NOAUDIT statement
        dbms_output.put_line('INFO : execute '||v_sql);
        --- execute NOAUDIT statement
        EXECUTE IMMEDIATE v_sql;
    END LOOP;
END;
/

-- List audit policies not maintained by Oracle
SELECT policy_name, common, oracle_supplied FROM audit_unified_policies
WHERE oracle_supplied<>'YES' GROUP BY policy_name, common, oracle_supplied;

-- List Oracle maintained audit policies
SELECT policy_name, common, oracle_supplied FROM audit_unified_policies
WHERE oracle_supplied='YES' GROUP BY policy_name, common, oracle_supplied;

SPOOL off
-- EOF -------------------------------------------------------------------------