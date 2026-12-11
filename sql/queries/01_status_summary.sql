-- Purpose: How are transactions doing? Count and % per status
-- Job duty: "Monitor daily system activities and transaction processing"
-- Concepts: WHERE, GROUP BY, COUNT, SUM, window function SUM() OVER ()
-- Usage:    ./tools/sql.sh 01                 (last 60 min)
--           ./tools/sql.sh 01 minutes=1440    (last 24 hours)

SET @minutes = IFNULL(@minutes, 60);

SELECT status,
       COUNT(*)                                          AS txns,
       -- SUM(COUNT(*)) OVER () = grand total across ALL groups (a "window function"),
       -- so each row can show its share of the total
       ROUND(COUNT(*) * 100 / SUM(COUNT(*)) OVER (), 1)  AS pct,
       SUM(amount)                                       AS amount
FROM   transactions
WHERE  created_at >= NOW() - INTERVAL @minutes MINUTE    -- filter rows BEFORE grouping
GROUP  BY status                                         -- one output row per status
ORDER  BY txns DESC;
