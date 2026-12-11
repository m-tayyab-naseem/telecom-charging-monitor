-- Purpose: Transaction traffic minute by minute - spot spikes, drops and failure bursts
-- Job duty: "Support monitoring of transaction traffic and system performance"
-- Concepts: DATE_FORMAT to bucket time, conditional aggregation with CASE WHEN
-- Usage:    ./tools/sql.sh 04
--           ./tools/sql.sh 04 minutes=120

SET @minutes = IFNULL(@minutes, 30);

SELECT DATE_FORMAT(created_at, '%m-%d %H:%i')                    AS minute,
       COUNT(*)                                                   AS total,
       -- "conditional aggregation": count only rows matching a condition
       SUM(CASE WHEN status = 'SUCCESS'  THEN 1 ELSE 0 END)       AS success,
       SUM(CASE WHEN status = 'REJECTED' THEN 1 ELSE 0 END)       AS rejected,
       SUM(CASE WHEN status = 'FAILED'   THEN 1 ELSE 0 END)       AS failed,
       SUM(CASE WHEN status = 'PENDING'  THEN 1 ELSE 0 END)       AS pending,
       ROUND(SUM(CASE WHEN status = 'FAILED' THEN 1 ELSE 0 END) * 100 / COUNT(*), 1) AS fail_pct
FROM   transactions
WHERE  created_at >= NOW() - INTERVAL @minutes MINUTE
GROUP  BY minute
ORDER  BY minute;
