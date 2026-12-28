EXPLAIN (ANALYZE, BUFFERS) SELECT id, amount, user_id FROM transactions WHERE status = 'settled';
CREATE INDEX index_transactions_user_status ON transactions (user_id, status);
ANALYZE transactions;
EXPLAIN (ANALYZE, BUFFERS) SELECT id, amount, status FROM transactions WHERE user_id = 42109 AND status = 'settled';
EXPLAIN (ANALYZE, BUFFERS) SELECT id, amount, status FROM transactions WHERE status ='settled';
DROP INDEX index_transactions_user_status;
