-- Purpose: Business impact - money charged vs money "at risk" (FAILED or stuck PENDING)
-- Job duty: telecom charging & billing - this is the number managers care about
-- Concepts: SUM with CASE, percentages, GROUP BY service
-- Usage:    ./tools/sql.sh 08
--           ./tools/sql.sh 08 hours=24
--
-- "Revenue leakage" = service delivered (or attempted) but not charged.
-- REJECTED is NOT leakage: the customer was correctly refused service.

SET @hours = IFNULL(@hours, 1);

SELECT service_type,
       COUNT(*)                                                               AS txns,
       SUM(CASE WHEN status = 'SUCCESS'              THEN amount ELSE 0 END)   AS charged,
       SUM(CASE WHEN status IN ('FAILED', 'PENDING') THEN amount ELSE 0 END)   AS at_risk,
       ROUND(SUM(CASE WHEN status IN ('FAILED', 'PENDING') THEN amount ELSE 0 END) * 100
             / NULLIF(SUM(CASE WHEN status IN ('SUCCESS', 'FAILED', 'PENDING') THEN amount ELSE 0 END), 0), 1)
                                                                               AS at_risk_pct
FROM   transactions
WHERE  created_at >= NOW() - INTERVAL @hours HOUR
GROUP  BY service_type
ORDER  BY at_risk DESC;
-- NULLIF(x, 0) turns 0 into NULL, so we never divide by zero
