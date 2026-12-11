-- Purpose: Which phone numbers cause the most non-success transactions, and why?
-- Job duty: "Identify and report system irregularities"
-- Concepts: LEFT JOIN, COALESCE, GROUP_CONCAT
-- Usage:    ./tools/sql.sh 06
--           ./tools/sql.sh 06 minutes=1440
--
-- INNER JOIN would DROP transactions for numbers that are not in `subscribers`.
-- LEFT JOIN keeps every transaction; the subscriber columns are just NULL when
-- there is no match - which is exactly how we spot unknown numbers.

SET @minutes = IFNULL(@minutes, 60);

SELECT t.msisdn,
       COALESCE(s.status, 'NOT A SUBSCRIBER')            AS account,   -- first non-NULL value
       s.plan,
       s.balance,
       COUNT(*)                                           AS problems,
       GROUP_CONCAT(DISTINCT t.reason ORDER BY t.reason)  AS reasons    -- list in one cell
FROM   transactions t
LEFT   JOIN subscribers s ON s.msisdn = t.msisdn
WHERE  t.status <> 'SUCCESS'
  AND  t.created_at >= NOW() - INTERVAL @minutes MINUTE
GROUP  BY t.msisdn, s.status, s.plan, s.balance
ORDER  BY problems DESC
LIMIT  10;
