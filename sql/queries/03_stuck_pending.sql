-- Purpose: Which transactions are stuck in PENDING, and for how long?
-- Job duty: "Investigate pending transactions" - these get escalated to the technical team
-- Concepts: TIMESTAMPDIFF, table alias (t), ORDER BY oldest first, LIMIT
-- Usage:    ./tools/sql.sh 03
--           ./tools/sql.sh 03 older_than=30

SET @older_than = IFNULL(@older_than, 10);

SELECT t.txn_id,
       t.msisdn,
       t.service_type,
       t.amount,
       t.created_at,
       TIMESTAMPDIFF(MINUTE, t.created_at, NOW()) AS age_min,
       t.reason
FROM   transactions t                      -- "t" is a short alias for the table
WHERE  t.status = 'PENDING'
  AND  t.created_at < NOW() - INTERVAL @older_than MINUTE
ORDER  BY t.created_at                     -- oldest first: they hurt the most
LIMIT  50;
