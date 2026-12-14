# Splunk Archive Timestamp Management

Design note for the Splunk archive timestamp scripts. Everything below is taken from the scripts, their comments
and the CHANGELOG (v1.1.3). Facts that the repository does not contain are marked `<TBD: ...>`.

## Problem

The unified audit trail is purged with `DBMS_AUDIT_MGMT` using the last archive timestamp
(`use_last_archive_timestamp = YES` on the purge job). Records newer than that timestamp are kept. Splunk reads
`UNIFIED_AUDIT_TRAIL` over JDBC; the archive timestamp must therefore never be set past what Splunk has already
collected, and the audit trail must not grow without bound when Splunk stops reading.

Both variants set the timestamp from an hourly Oracle Scheduler job, never move it backwards, and fall back to a
rolling window when there is no fresh Splunk signal.

## Variants

<!-- markdownlint-disable MD060 -->

| Variant | Script | Signal | Fresh | Fallback |
|---------|--------|--------|-------|----------|
| K-WD (Watchdog) | `aud_splunk_checkpoint_setup.sql` | Splunk writes `MAX(EVENT_TIMESTAMP)` to table `SPLUNK_CHECKPOINT` | less than 4 h old | rolling window (V-RW) |
| K-AT (Audit Trail Detection) | `aud_splunk_at_detection_setup.sql` | Oracle audits Splunk SELECTs on `UNIFIED_AUDIT_TRAIL` | SELECT within 4 h | rolling window (V-RW) |

<!-- markdownlint-restore -->

K-WD needs a Splunk account that may write (`INSERT`, `UPDATE` on `SPLUNK_CHECKPOINT`). K-AT is for a read-only
Splunk account and needs no write access.

## K-WD: checkpoint

- Procedure `sync_archive_timestamp` (`AUTHID DEFINER`), job `SPLUNK_ARCHIVE_TS_SYNC` (`FREQ=HOURLY;INTERVAL=1`).
- Boundary in checkpoint mode: `MIN(last_read_ts)` over all collectors updated within the stale threshold, minus a
  safety margin (default 15 min). `MIN` protects the slowest collector.
- Fallback mode: UTC now minus `FALLBACK_DAYS` (default 30).

## K-AT: audit trail detection

- Policy `ODB_SPLUNK_SESSION_AUD` (`ACTIONS SELECT ON audsys.unified_audit_trail`), enabled `BY <splunk user>`.
  Option B in the script (`ACTIONS ALL`) is kept as a commented fallback with higher audit volume.
- Logon trigger `TRG_SPLUNK_SESSION_CTX` sets `CLIENT_IDENTIFIER` and module `SPLUNK_DBX` for the Splunk user.
- Procedure `sys.sync_archive_ts_from_audit` (`AUTHID DEFINER`), job `SPLUNK_AT_SYNC` (`FREQ=HOURLY;BYMINUTE=30`).
- Detection mode (SELECT within `p_stale_hours`, default 4 h):
  `archive_ts = max_splunk_select_ts - collection_interval - safety` (defaults 60 min and 15 min).
- Fallback mode: UTC now minus `FALLBACK_DAYS` (default 30).
- Verification queries ("Step 0") are printed by the setup script; the audit record format must be checked in the
  target environment before production use (see Check notes below).

## Time zone handling (v1.1.3)

`DBMS_AUDIT_MGMT.SET_LAST_ARCHIVE_TIMESTAMP` reads the value as UTC for the unified trail and drops the offset of a
`TIMESTAMP WITH TIME ZONE`. Before v1.1.3 this shifted the boundary by one hour on a UTC+1 server, rejected fresh
checkpoints as future timestamps (ORA-46410 on 26ai) and made the never-backwards check compare shifted with true
values. Since v1.1.3 both procedures compute with plain `TIMESTAMP` values in UTC (`SYS_EXTRACT_UTC`,
`EVENT_TIMESTAMP_UTC`) and compare against the UTC value of the current boundary. The retention job
`DAILY_UNIFIED_AUDIT_TIMESTAMP` in `aud_init_jobs_aud.sql` received the same fix. Installed procedures and jobs
keep the old code until the setup script is re-run or the job re-created.

The v1.1.3 fix is documented as lab-verified on 23.26.3 for fallback, checkpoint and detection mode. The retention
job fix is documented as lab-verified on 19.27 and 23.26.3.

### Open points

- 19c test: the UTC fixes of the two Splunk procedures are not tested on 19c. The CHANGELOG names 23.26.3 only for
  them. `<TBD: 19c lab run of K-WD and K-AT in fallback, checkpoint and detection mode>`.
- Zone loss in the fallback: `SYSTIMESTAMP - NUMTODSINTERVAL(...)` loses the time zone in the fallback path. Observed
  as a 1 h offset at UTC+1. Not yet fixed; a lab proof (reproduction at UTC+1 with the exact expression and the value
  `DBMS_AUDIT_MGMT` stores) is required before changing the code.
  `<TBD: lab proof, affected statements, fix>`.

## Cleanup

K-AT: `aud_splunk_at_detection_remove.sql` runs `NOAUDIT POLICY ODB_SPLUNK_SESSION_AUD`, `DROP AUDIT POLICY`, and
drops the logon trigger, the procedure and the job. It does not touch the last archive timestamp or the Splunk
user.

K-WD: `<TBD: no cleanup script exists for SPLUNK_CHECKPOINT, sync_archive_timestamp, SPLUNK_ARCHIVE_TS_SYNC and
the grant to the Splunk user>`. The setup creates no audit policy, so the AUDIT/NOAUDIT pairing does not apply.

## Check notes

The detection variant relies on audit records for Splunk SELECTs. After the first test connection run, as SYSDBA:

```sql
SELECT event_timestamp, action_name, object_schema, object_name, client_identifier, dbusername
FROM   unified_audit_trail
WHERE  dbusername = 'SPLUNK_READER' AND action_name = 'SELECT'
ORDER  BY event_timestamp DESC FETCH FIRST 5 ROWS ONLY;
```

If `OBJECT_NAME` is not `UNIFIED_AUDIT_TRAIL`, add a filter on the actual name to the procedure or switch to
policy Option B. `<TBD: observed audit record format per Oracle release>`.

Test the sync manually and inspect the result:

```sql
EXEC sys.sync_archive_ts_from_audit;
SELECT * FROM dba_audit_mgmt_last_arch_ts;
```

## Not in the repository

- Design discussion `doc/notes/splunkt-chat.md` (referenced in the K-AT header) does not exist.
  `<TBD: decide whether to restore it or drop the reference>`.
- Splunk DB Connect input configuration: `<TBD: not covered by the scripts>`.
