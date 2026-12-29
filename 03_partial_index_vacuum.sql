-- Benchmark #3: Partial Index, MVCC Dead Tuple Churn, VACUUM & WAL Telemetry
-- Database: perf_lab | Table: transactions (1,000,000 rows, ~59 MB heap)

-- Phase 1: Baseline on minority state ('failed', ~10% of table)
-- Result: Seq Scan (59.293 ms, Buffers: shared hit=7483, Rows Removed by Filter: 900000)
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, user_id, amount
FROM transactions
WHERE status = 'failed';

-- Phase 2: Create partial B-Tree index restricted to 'failed' rows
-- Index size: 3104 kB (vs. 14 MB for full composite index in Benchmark #2)
CREATE INDEX index_transactions_failed
ON transactions (user_id, id)
WHERE status = 'failed';

ANALYZE transactions;

-- Re-run minority-state query
-- Result: Bitmap Heap Scan + Bitmap Index Scan (33.723 ms, shared hit=7483 read=386)
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, user_id, amount
FROM transactions
WHERE status = 'failed';

-- Verify index footprint
\di+

-- Phase 3: Trigger MVCC dead tuples & run VACUUM (VERBOSE, ANALYZE)
SELECT n_live_tup, n_dead_tup, last_autovacuum
FROM pg_stat_user_tables
WHERE relname = 'transactions';

UPDATE transactions
SET amount = amount + 1
WHERE status = 'failed';

-- Expected: n_dead_tup = 100000
SELECT n_live_tup, n_dead_tup, last_autovacuum
FROM pg_stat_user_tables
WHERE relname = 'transactions';

-- Result: 100000 tuples removed, 0 pages removed (8218 remain),
--         2 parallel workers, 1947 buffers dirtied, ~99 MB WAL (13220 FPIs)
VACUUM (VERBOSE, ANALYZE) transactions;

-- Phase 4: Live WAL, Checkpoint & Archiver Telemetry
SELECT count(*) AS wal_files,
       pg_size_pretty(sum(size)) AS total_wal_size
FROM pg_ls_waldir();

SELECT num_timed,
       num_requested,
       round(write_time::numeric, 2) AS write_ms,
       round(sync_time::numeric, 2) AS sync_ms,
       buffers_written,
       stats_reset
FROM pg_stat_checkpointer;

SELECT buffers_clean, maxwritten_clean, buffers_alloc
FROM pg_stat_bgwriter;

SELECT wal_records, wal_fpi, wal_bytes, wal_buffers_full
FROM pg_stat_wal;

SELECT slot_name, active, wal_status,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained_lag
FROM pg_replication_slots;

SELECT archived_count, failed_count, last_archived_time, last_failed_time
FROM pg_stat_archiver;

