-- Purpose: Why are transactions failing? Breakdown by status, reason and service
-- Job duty: "Identify and investigate failed, pending and rejected transactions"
-- Concepts: IN (...), GROUP BY several columns, HAVING, MIN/MAX
-- Usage:    ./tools/sql.sh 02
--           ./tools/sql.sh 02 minutes=30 min_count=5

SET @minutes   = IFNULL(@minutes, 60);
SET @min_count = IFNULL(@min_count, 1);

SELECT status,
       reason,
       service_type,
       COUNT(*)        AS txns,
       MIN(created_at) AS first_seen,   -- when did this problem start?
       MAX(created_at) AS last_seen     -- is it still happening right now?
FROM   transactions
WHERE  status IN ('FAILED', 'REJECTED', 'PENDING')
  AND  created_at >= NOW() - INTERVAL @minutes MINUTE
GROUP  BY status, reason, service_type
HAVING COUNT(*) >= @min_count           -- HAVING filters groups AFTER grouping (WHERE can't)
ORDER  BY txns DESC;
