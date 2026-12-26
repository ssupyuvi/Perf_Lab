CREATE TABLE transactions (id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY, user_id BIGINT NOT NULL, amount NUMERIC(12,2) NOT NULL, status TEXT NOT NULL);
INSERT INTO transactions (user_id, amount, status) SELECT (g % 250000) + 1, ((g % 50000) + 1) * 0.25, CASE WHEN g % 10 = 0 THEN 'failed' ELSE 'settled' END FROM generate_series(1, 1000000) AS g;
ANALYZE transactions;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, amount, status FROM transactions WHERE user_id = 42109;
CREATE INDEX index_transactions_user_id ON transactions (user_id);
ANALYZE transactions;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, amount, status FROM transactions WHERE user_id = 42109;
