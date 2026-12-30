-- Benchmark #4: Covering Indexes (INCLUDE) & Index-Only Scans
-- Database: perf_lab | Table: transactions (1,000,000 rows, ~59 MB heap)

-- Phase 1: Baseline on narrow point lookup (single-column index on user_id)
-- Result: Index Scan using index_transactions_user_id
--         Execution: 0.134 ms | Planning: 0.506 ms | Buffers: shared hit=10
EXPLAIN (ANALYZE, BUFFERS)
SELECT user_id, status, amount
FROM transactions
WHERE user_id = 42109;

-- Phase 2: Create covering B-Tree index with INCLUDE payload columns
-- Size: 40 MB (vs. 12 MB for index_transactions_user_id)
CREATE INDEX index_transactions_user_id_cov
ON transactions (user_id)
INCLUDE (amount, status);

ANALYZE transactions;

-- Re-run lookup after VACUUM in Benchmark #3 (visibility map all-visible)
-- Result: Index Only Scan | Heap Fetches: 0
--         Execution: 0.024 ms | Planning: 0.098 ms | Buffers: shared hit=4
EXPLAIN (ANALYZE, BUFFERS)
SELECT user_id, status, amount
FROM transactions
WHERE user_id = 42109;

-- Inspect index footprint
\di+

-- Phase 3: Dirty 4 rows to break visibility map all-visible bit
UPDATE transactions
SET amount = amount + 5
WHERE user_id = 42109;

-- Result: Still Index Only Scan, but Heap Fetches: 8
--         Execution: 0.052 ms | Planning: 0.062 ms | Buffers: shared hit=8
EXPLAIN (ANALYZE, BUFFERS)
SELECT user_id, status, amount
FROM transactions
WHERE user_id = 42109;

-- Phase 4: Cleanup (reclaim 40 MB & avoid blocking HOT updates in Benchmark #5)
DROP INDEX index_transactions_user_id_cov;
\di+

