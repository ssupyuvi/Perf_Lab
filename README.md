# perf_lab — Benchmark #1: Single-Column B-Tree Index

PostgreSQL switched from a `Parallel Seq Scan` to an `Index Scan` because `user_id = 42109` matched only 4 of 1,000,000 rows, letting the B-Tree jump straight to the target heap locations instead of reading the whole table. That cut execution buffers from `7483` to `10` (`27.393 ms` to `0.063 ms`), at the cost of a `12 MB` index that still needs regular `ANALYZE` and `VACUUM` hygiene to avoid bloat and write amplification.

- **Environment:** Arch Linux, PostgreSQL (`perf_lab`), 1,000,000 rows in `public.transactions`
- **Heap Size:** `59 MB`
- **Index Size:** `12 MB` (`index_transactions_user_id`, `btree`)
- **Before:** `Parallel Seq Scan` — `shared hit=7483`, `Execution Time: 27.393 ms`
- **After:** `Index Scan` — `shared hit=7 read=3`, `Execution Time: 0.063 ms`
