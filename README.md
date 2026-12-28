# perf_lab 

##Benchmark #1: Single-Column B-Tree Index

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

