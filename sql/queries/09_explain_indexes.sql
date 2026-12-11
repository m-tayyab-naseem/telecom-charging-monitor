-- Purpose: Why is a query fast or slow? EXPLAIN shows HOW MySQL will run it.
-- Job duty: "Monitor system performance" - slow queries are a classic cause of slow APIs
-- Concepts: EXPLAIN, indexes, full table scan
-- Usage:    ./tools/sql.sh 09
--
-- Read the "type" and "key" columns:
--   type=ALL    -> full table scan: reads EVERY row (slow on big tables)
--   type=range  -> uses an index to jump to just the matching rows
--   type=ref    -> index lookup on an exact value
--   key         -> which index was used (NULL = none)
--   rows        -> MySQL's estimate of rows it must read

-- 1) Uses index idx_status_time (status, created_at) - the stuck-PENDING check
EXPLAIN SELECT COUNT(*) FROM transactions
WHERE status = 'PENDING' AND created_at < NOW() - INTERVAL 10 MINUTE;

-- 2) Uses index idx_msisdn - the customer complaint lookup
EXPLAIN SELECT * FROM transactions WHERE msisdn = '923000000007';

-- 3) NO index on `reason` -> full table scan
EXPLAIN SELECT COUNT(*) FROM transactions WHERE reason = 'UPSTREAM_TIMEOUT';
