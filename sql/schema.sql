-- Telecom Charging Monitor - database schema
-- Run as MySQL root:  sudo mysql < sql/schema.sql

CREATE DATABASE IF NOT EXISTS charging;
USE charging;

-- Subscribers (customers). Prepaid users have a balance that gets deducted.
CREATE TABLE IF NOT EXISTS subscribers (
    msisdn      VARCHAR(15)  PRIMARY KEY,               -- phone number, e.g. 923000000001
    name        VARCHAR(60)  NOT NULL,
    plan        ENUM('PREPAID','POSTPAID') NOT NULL,
    balance     DECIMAL(10,2) NOT NULL DEFAULT 0.00,
    status      ENUM('ACTIVE','SUSPENDED') NOT NULL DEFAULT 'ACTIVE',
    created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Every charging request becomes a transaction row.
-- No foreign key on msisdn on purpose: requests for unknown numbers must
-- still be recorded (as REJECTED) so we can investigate them later.
CREATE TABLE IF NOT EXISTS transactions (
    txn_id        BIGINT AUTO_INCREMENT PRIMARY KEY,
    msisdn        VARCHAR(15)  NOT NULL,
    service_type  ENUM('VOICE','SMS','DATA') NOT NULL,
    units         INT          NOT NULL,                -- minutes / messages / MB
    amount        DECIMAL(10,2) NOT NULL,
    status        ENUM('SUCCESS','FAILED','PENDING','REJECTED') NOT NULL,
    reason        VARCHAR(40)  NULL,                    -- why it was not SUCCESS
    created_at    DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    updated_at    DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3) ON UPDATE CURRENT_TIMESTAMP(3),
    INDEX idx_status_time (status, created_at),
    INDEX idx_msisdn (msisdn)
);

-- Seed 50 test subscribers: every 3rd is POSTPAID, every 10th is SUSPENDED,
-- balances are random so some prepaid users will run out of credit.
INSERT IGNORE INTO subscribers (msisdn, name, plan, balance, status)
WITH RECURSIVE seq AS (
    SELECT 1 AS n UNION ALL SELECT n + 1 FROM seq WHERE n < 50
)
SELECT CONCAT('92300', LPAD(n, 7, '0')),
       CONCAT('Test User ', n),
       IF(n % 3 = 0, 'POSTPAID', 'PREPAID'),
       ROUND(RAND() * 100, 2),
       IF(n % 10 = 0, 'SUSPENDED', 'ACTIVE')
FROM seq;
