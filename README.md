## perf_lab Benchmark #1: Single-Column B-Tree Index

PostgreSQL switched from a `Parallel Seq Scan` to an `Index Scan` because `user_id = 42109` matched only 4 of 1,000,000 rows, letting the B-Tree jump straight to the target heap locations instead of reading the whole table. That cut execution buffers from `7483` to `10` (`27.393 ms` to `0.063 ms`), at the cost of a `12 MB` index that still needs regular `ANALYZE` and `VACUUM` hygiene to avoid bloat and write amplification.

- **Environment:** Arch Linux, PostgreSQL (`perf_lab`), 1,000,000 rows in `public.transactions`
- **Heap Size:** `59 MB`
- **Index Size:** `12 MB` (`index_transactions_user_id`, `btree`)
- **Before:** `Parallel Seq Scan` — `shared hit=7483`, `Execution Time: 27.393 ms`
- **After:** `Index Scan` — `shared hit=7 read=3`, `Execution Time: 0.063 ms`

## Benchmark #2: Low-Selectivity Trap & Redundant Composite Index

Tested two common indexing mistakes on the `transactions` table (`1,000,000` rows, `59 MB` heap): filtering on a low-selectivity column (`status = 'settled'`, ~90% of rows) and adding a composite B-Tree index on `(user_id, status)` alongside an existing single-column index on `(user_id)`.

| Query / Check | Plan Chosen | Buffers (`shared hit`) | Execution Time |
| :--- | :--- | :--- | :--- |
| `WHERE status = 'settled'` (before composite index) | `Seq Scan` (`900,000` rows, `100,000` filtered) | `7483` | `106.270 ms` |
| `WHERE user_id = 42109 AND status = 'settled'` | `Index Scan` via `index_transactions_user_id` (ignored composite index) | `10` | `0.062 ms` |
| `WHERE status = 'settled'` (after composite index) | `Seq Scan` (`900,000` rows, `100,000` filtered) | `7483` | `104.769 ms` |

### Key Takeaways
* **Low-selectivity trap:** Because `settled` matches ~90% of the table, random heap fetches via a B-Tree are slower than scanning the `59 MB` heap sequentially.
* **Leftmost-prefix rule:** A composite index on `(user_id, status)` cannot optimize a `status`-only filter because `user_id` is the leading column.
* **Index redundancy cost:** The planner ignored `index_transactions_user_status` (`14 MB`) and kept using `index_transactions_user_id` (`12 MB`), leaving pure write-amplification and storage overhead (`47 MB` total indexes on a `59 MB` table before dropping it).

### Action Taken
Dropped `index_transactions_user_status` (`DROP INDEX index_transactions_user_status;`) to reclaim `14 MB` and eliminate unused index maintenance overhead.



## Benchmark #3: Partial Index, VACUUM Churn & WAL Telemetry

Targeted the minority `'failed'` state (~10% of the `transactions` table, `100,000` of `1,000,000` rows) with a partial B-Tree index, then simulated MVCC dead-tuple churn via a bulk `UPDATE` and inspected `VACUUM` + WAL/checkpoint telemetry.

### Query Performance (Partial Index)

| Query / Check | Plan Chosen | Buffers | Execution Time |
| :--- | :--- | :--- | :--- |
| `WHERE status = 'failed'` (no partial index) | `Seq Scan` (`900,000` rows filtered) | `shared hit=7483` | `59.293 ms` |
| `WHERE status = 'failed'` (with `index_transactions_failed`) | `Bitmap Heap Scan` + `Bitmap Index Scan` | `shared hit=7483 read=386` | `33.723 ms` |

* **Footprint:** `index_transactions_failed` (`ON (user_id, id) WHERE status = 'failed'`) took only **`3104 kB`**, compared to `12 MB` for `index_transactions_user_id` and `14 MB` for the dropped composite index in Benchmark #2.
* **Caveat:** Because `amount` is not included in the index, PostgreSQL still performed a `Bitmap Heap Scan` (`7483` heap blocks) instead of an `Index-Only Scan`.

### MVCC Dead Tuples & `VACUUM (VERBOSE, ANALYZE)`

* **Dead-tuple spike:** Updating `amount = amount + 1` on `100,000` `'failed'` rows jumped `n_dead_tup` from `0` to `100,000`.
* **Heap shrinkage:** `VACUUM` removed all `100,000` dead tuples, leaving `0` dead rows, but **`pages: 0 removed, 8218 remain`** — standard `VACUUM` marks space reusable internally without returning disk blocks to the OS.
* **WAL & I/O cost:** `2` parallel vacuum workers swept all three indexes (`transactions_pkey`, `index_transactions_user_id`, `index_transactions_failed`), dirtied `1947` buffers, froze `7483` pages (`91.06%`), set `8218` pages all-visible, and generated `99,281,892 bytes` (~95 MB / ~99 MB) of WAL driven largely by `13,220` full-page images (FPIs).

### Live WAL & Checkpoint Telemetry

| Metric / View | Observed Value | Interpretation |
| :--- | :--- | :--- |
| `pg_ls_waldir()` | `15` files / `240 MB` | Normal footprint; no runaway WAL growth |
| `pg_stat_checkpointer` | `2004` timed / `5` requested (`write_ms=642016.00`, `sync_ms=120.00`, `buffers_written=24529`) | Healthy balance; WAL bursts aren't forcing frequent requested checkpoints |
| `pg_stat_bgwriter` | `buffers_clean=0`, `maxwritten_clean=0`, `buffers_alloc=15503` | `bgwriter` not pre-cleaning; checkpointer/backends absorb writes |
| `pg_stat_wal` | `2,579,848` records / `32,337` FPIs / `434,372,193` bytes / `46,501` `wal_buffers_full` | Bursty writes occasionally fill `wal_buffers` and trigger FPIs after checkpoints |
| `pg_replication_slots` | `0` rows | Nothing pinning WAL segments |
| `pg_stat_archiver` | `archived_count=0`, `failed_count=0` | No archiving backlog or failures |

## Benchmark #4: Covering Indexes (`INCLUDE`) & `Index-Only Scans`

Tested whether adding a covering B-Tree index (`ON (user_id) INCLUDE (amount, status)`) justifies its storage and write overhead for narrow point lookups on `transactions` (`1,000,000` rows, `~59 MB` heap), and measured what happens to `Heap Fetches` when updated rows clear the visibility map.

### Query Performance & Visibility Map Impact

| Scenario | Plan Chosen | `Heap Fetches` | Buffers (`shared hit`) | Execution Time |
| :--- | :--- | :--- | :--- | :--- |
| Baseline (`index_transactions_user_id`, `12 MB`) | `Index Scan` | N/A (heap always visited) | `10` | `0.134 ms` |
| Covering index (`index_transactions_user_id_cov`, `40 MB`) | `Index Only Scan` | `0` | `4` | `0.024 ms` |
| After `UPDATE` on 4 rows (`user_id = 42109`) | `Index Only Scan` | `8` | `8` | `0.052 ms` |

### Key Takeaways
* **Storage vs. latency trade-off:** The covering index consumed **`40 MB`** (more than 3× the `12 MB` single-column index and nearly 70% of the `~59 MB` heap) to shave **`0.110 ms`** off a 4-row point lookup—only worthwhile for wide range scans or high-QPS queries saturating `shared_buffers`.
* **Visibility map dependency:** Updating just 4 rows cleared the all-visible bit on their heap pages, doubling buffer hits (`4` → `8`), bumping `Heap Fetches` from `0` to `8`, and pushing execution time from `0.024 ms` to `0.052 ms` (`+0.028 ms`).
* **Index bloat watch:** `index_transactions_failed` also grew from `3104 kB` (Benchmark #3) to `6176 kB` under accumulated churn.

### Action Taken
Dropped `index_transactions_user_id_cov` (`DROP INDEX index_transactions_user_id_cov;`) to reclaim `40 MB` and prevent `INCLUDE (amount, status)` from blocking Heap-Only Tuple (HOT) updates in Benchmark #5.

