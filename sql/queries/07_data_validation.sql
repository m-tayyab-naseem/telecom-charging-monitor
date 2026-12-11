-- Purpose: Data integrity checks. Each block finds rows that BREAK a rule.
--          An empty result means the data is healthy.
-- Job duty: "Perform basic SQL queries to retrieve and VALIDATE data"
-- Concepts: UNION ALL (stack results), CASE as a lookup, LEFT JOIN ... IS NULL
-- Usage:    ./tools/sql.sh 07

SELECT 'negative balance'            AS check_name, msisdn AS ref, balance AS detail
FROM   subscribers
WHERE  balance < 0

UNION ALL   -- append the next query's rows under the previous ones
SELECT 'amount does not match rate', txn_id,
       CONCAT(amount, ' expected ',
              units * CASE service_type WHEN 'VOICE' THEN 1.50 WHEN 'SMS' THEN 0.50 ELSE 0.10 END)
FROM   transactions
WHERE  amount <> units * CASE service_type WHEN 'VOICE' THEN 1.50 WHEN 'SMS' THEN 0.50 ELSE 0.10 END

UNION ALL
SELECT 'SUCCESS but has a reason', txn_id, reason
FROM   transactions
WHERE  status = 'SUCCESS' AND reason IS NOT NULL

UNION ALL
SELECT 'not SUCCESS but no reason', txn_id, status
FROM   transactions
WHERE  status <> 'SUCCESS' AND reason IS NULL

UNION ALL   -- money taken from a number we don't even know = serious billing bug
SELECT 'SUCCESS for unknown number', t.txn_id, t.msisdn
FROM   transactions t
LEFT   JOIN subscribers s ON s.msisdn = t.msisdn
WHERE  t.status = 'SUCCESS' AND s.msisdn IS NULL;
