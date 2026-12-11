-- Purpose: Customer complaint investigation - one subscriber's account + recent transactions
--          e.g. "My call was blocked but I have balance" or "I was charged twice"
-- Job duty: "Assist in troubleshooting ... application-related issues"
-- Concepts: filtering by a key, two queries in one file, ORDER BY ... DESC LIMIT
-- Usage:    ./tools/sql.sh 05 msisdn=923000000007

SELECT 'Usage: ./tools/sql.sh 05 msisdn=923000000007' AS error FROM DUAL WHERE @msisdn IS NULL;

-- 1) The account
SELECT msisdn, name, plan, status AS account_status, balance, created_at
FROM   subscribers
WHERE  msisdn = @msisdn;

-- 2) The last 20 transactions, newest first
SELECT txn_id, created_at, service_type, units, amount, status, reason
FROM   transactions
WHERE  msisdn = @msisdn                 -- uses index idx_msisdn, fast even on big tables
ORDER  BY txn_id DESC
LIMIT  20;
