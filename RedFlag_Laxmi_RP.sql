-- =====================================================================
-- RedFlag — The Fraud Files | SQL Fraud Detection Submission
-- Student: Laxmi R P | Batch: DA/DS-1
-- Database: redflag | Engine: MySQL 8.0+
-- Dataset: 200,594 transactions | Period: 01 Jan 2024 – 28 Jun 2024
-- =====================================================================
-- HOW TO RUN
-- 1. Import redflag_transactions.sql into MySQL Workbench.
-- 2. Confirm: SELECT COUNT(*) FROM redflag.transactions;
-- 3. Open this file and execute each pattern section (or the full file).
-- 4. Review the result sets. A flagged record is a review lead, not proof
--    of criminal activity.
-- =====================================================================

USE redflag;

-- =====================================================================
-- PATTERN 1 · VELOCITY FRAUD
-- What I'm looking for:
-- Accounts making 30 or more transactions on one calendar day. Such
-- concentrated activity can indicate automation or account takeover.
-- Result from supplied data: 50 user-days flagged.
-- Examples: user 14556 (60 transactions, 2024-05-28);
--           user 14569 (60 transactions, 2024-04-03).
-- =====================================================================

SELECT
    user_id,
    DATE(txn_time) AS attack_date,
    COUNT(DISTINCT txn_id) AS daily_txn_count
FROM transactions
GROUP BY user_id, DATE(txn_time)
HAVING COUNT(DISTINCT txn_id) >= 30
ORDER BY daily_txn_count DESC, user_id;


-- =====================================================================
-- PATTERN 2 · ROUND-AMOUNT CLUSTERING
-- What I'm looking for:
-- Users with 15 or more transactions at exact round amounts commonly
-- associated with layering or movement of funds.
-- Result from supplied data: 25 users flagged.
-- Examples: users 14535, 14534 and 14533 each made 30 round-amount
-- transactions.
-- =====================================================================

SELECT
    user_id,
    COUNT(*) AS round_amount_txn_count,
    SUM(amount) AS round_amount_total
FROM transactions
WHERE amount IN (100, 200, 500, 1000, 2000, 5000, 10000)
GROUP BY user_id
HAVING COUNT(*) >= 15
ORDER BY round_amount_txn_count DESC, user_id;


-- =====================================================================
-- PATTERN 3 · CARD TESTING
-- What I'm looking for:
-- 30 or more transactions below ₹10 by the same user on one day.
-- Repeated low-value attempts can be used to test stolen payment
-- credentials before attempting larger payments.
-- Result from supplied data: 20 user-days flagged.
-- Examples: user 14556 (60 tiny transactions, 2024-05-28);
--           user 14569 (60 tiny transactions, 2024-04-03).
-- =====================================================================

SELECT
    user_id,
    DATE(txn_time) AS attack_date,
    COUNT(*) AS tiny_txn_count
FROM transactions
WHERE amount < 10
GROUP BY user_id, DATE(txn_time)
HAVING COUNT(*) >= 30
ORDER BY tiny_txn_count DESC, user_id;


-- =====================================================================
-- PATTERN 4 · FAILED-THEN-SUCCEEDED
-- What I'm looking for:
-- Users with 20 or more failed payment attempts. Repeated failures may
-- indicate scripted retries or attempts to validate payment credentials.
-- This is the simplified signature specified in the project brief.
-- Result from supplied data: 25 users flagged.
-- Examples: user 14595 (35 failures), user 14593 (34 failures).
-- =====================================================================

SELECT
    user_id,
    COUNT(*) AS failed_txn_count
FROM transactions
WHERE status = 'FAILED'
GROUP BY user_id
HAVING COUNT(*) >= 20
ORDER BY failed_txn_count DESC, user_id;


-- =====================================================================
-- PATTERN 5 · ODD-HOUR CONCENTRATION
-- What I'm looking for:
-- Users with at least 30 transactions overall and 80% or more of their
-- activity between 02:00 and 04:59 (hours 2, 3 and 4).
-- Result from supplied data: 20 users flagged.
-- Examples: user 14608 (58 of 63 transactions in the odd-hour window);
--           user 14606 (49 of 52).
-- =====================================================================

SELECT
    user_id,
    COUNT(*) AS total_txn_count,
    SUM(
        CASE
            WHEN HOUR(txn_time) BETWEEN 2 AND 4 THEN 1
            ELSE 0
        END
    ) AS odd_hour_txn_count,
    ROUND(
        100.0 * SUM(
            CASE
                WHEN HOUR(txn_time) BETWEEN 2 AND 4 THEN 1
                ELSE 0
            END
        ) / COUNT(*),
        2
    ) AS odd_hour_percentage
FROM transactions
GROUP BY user_id
HAVING COUNT(*) >= 30
   AND SUM(CASE WHEN HOUR(txn_time) BETWEEN 2 AND 4 THEN 1 ELSE 0 END)
       >= 0.80 * COUNT(*)
ORDER BY odd_hour_percentage DESC, user_id;


-- =====================================================================
-- PATTERN 6 · MULE ACCOUNTS
-- What I'm looking for:
-- At least five CREDIT transactions followed within 30 minutes by a
-- DEBIT from the same user, where the debit is at least 70% of the
-- incoming credit. EXISTS prevents multiple debit matches from
-- over-counting a single incoming credit.
-- Result from supplied data: 30 users flagged.
-- Examples: users 14645 and 14643 each had 15 qualifying pass-throughs.
-- =====================================================================

WITH qualifying_credits AS (
    SELECT
        c.user_id,
        c.txn_id AS credit_txn_id,
        c.txn_time AS credit_time,
        c.amount AS credit_amount
    FROM transactions AS c
    WHERE c.txn_type = 'CREDIT'
      AND EXISTS (
          SELECT 1
          FROM transactions AS d
          WHERE d.user_id = c.user_id
            AND d.txn_type = 'DEBIT'
            AND d.txn_time > c.txn_time
            AND d.txn_time <= DATE_ADD(c.txn_time, INTERVAL 30 MINUTE)
            AND d.amount >= 0.70 * c.amount
      )
)
SELECT
    user_id,
    COUNT(*) AS qualifying_pass_throughs
FROM qualifying_credits
GROUP BY user_id
HAVING COUNT(*) >= 5
ORDER BY qualifying_pass_throughs DESC, user_id;


-- =====================================================================
-- PATTERN 7 · REFUND ABUSE
-- What I'm looking for:
-- Accounts with at least 20 transactions and a refund ratio above 40%.
-- A high refund share can indicate refund exploitation or chargeback
-- abuse and should be reviewed with merchant and payment evidence.
-- Result from supplied data: 24 users flagged.
-- Examples: user 14662 (25 refunds from 39 transactions, 64.10%);
--           user 14670 (32 refunds from 50 transactions, 64.00%).
-- =====================================================================

SELECT
    user_id,
    COUNT(*) AS total_txn_count,
    SUM(CASE WHEN txn_type = 'REFUND' THEN 1 ELSE 0 END) AS refund_count,
    ROUND(
        100.0 * SUM(CASE WHEN txn_type = 'REFUND' THEN 1 ELSE 0 END)
        / COUNT(*),
        2
    ) AS refund_percentage
FROM transactions
GROUP BY user_id
HAVING COUNT(*) >= 20
   AND SUM(CASE WHEN txn_type = 'REFUND' THEN 1 ELSE 0 END)
       > 0.40 * COUNT(*)
ORDER BY refund_percentage DESC, user_id;


-- =====================================================================
-- PATTERN 8 · MERCHANT COLLUSION
-- What I'm looking for:
-- Merchants where the five highest-volume users account for more than
-- 60% of the merchant's total transaction value. User-level totals are
-- ranked within each merchant before the top-five share is calculated.
-- Result from supplied data: 15 merchants flagged.
-- Examples: merchant 12 (top-five share 99.91%);
--           merchant 8 (top-five share 99.87%).
-- =====================================================================

WITH user_merchant_volume AS (
    SELECT
        merchant_id,
        user_id,
        SUM(amount) AS user_volume
    FROM transactions
    GROUP BY merchant_id, user_id
),
ranked_users AS (
    SELECT
        merchant_id,
        user_id,
        user_volume,
        ROW_NUMBER() OVER (
            PARTITION BY merchant_id
            ORDER BY user_volume DESC, user_id
        ) AS user_rank
    FROM user_merchant_volume
),
merchant_totals AS (
    SELECT
        merchant_id,
        SUM(user_volume) AS merchant_volume
    FROM user_merchant_volume
    GROUP BY merchant_id
),
top_five AS (
    SELECT
        merchant_id,
        SUM(user_volume) AS top_five_volume
    FROM ranked_users
    WHERE user_rank <= 5
    GROUP BY merchant_id
)
SELECT
    mt.merchant_id,
    mt.merchant_volume,
    tf.top_five_volume,
    ROUND(100.0 * tf.top_five_volume / mt.merchant_volume, 2)
        AS top_five_share_percentage
FROM merchant_totals AS mt
JOIN top_five AS tf
    ON tf.merchant_id = mt.merchant_id
WHERE tf.top_five_volume > 0.60 * mt.merchant_volume
ORDER BY top_five_share_percentage DESC, mt.merchant_id;


-- =====================================================================
-- PATTERN 9 · JUST-UNDER-THRESHOLD / STRUCTURING
-- What I'm looking for:
-- Users with 10 or more transactions for exactly ₹9,999. Repeated
-- payments just below a ₹10,000 review threshold may indicate deliberate
-- transaction splitting (structuring).
-- Result from supplied data: 20 users flagged.
-- Examples: users 14690 and 14680 each had 25 such transactions.
-- =====================================================================

SELECT
    user_id,
    COUNT(*) AS just_under_threshold_count,
    SUM(amount) AS just_under_threshold_total
FROM transactions
WHERE amount = 9999.00
GROUP BY user_id
HAVING COUNT(*) >= 10
ORDER BY just_under_threshold_count DESC, user_id;


-- =====================================================================
-- PATTERN 10 · DORMANT-THEN-ACTIVE
-- What I'm looking for:
-- A 90-day-or-longer gap between consecutive transactions followed by
-- at least 15 transactions from the account after the gap.
-- LAG identifies the previous activity timestamp for each user.
-- Result from supplied data: 26 users flagged.
-- Examples: user 14526 (55 post-gap transactions); users 14708 and
-- 14701 (28 each).
-- =====================================================================

WITH ordered_transactions AS (
    SELECT
        user_id,
        txn_id,
        txn_time,
        LAG(txn_time) OVER (
            PARTITION BY user_id
            ORDER BY txn_time, txn_id
        ) AS previous_txn_time
    FROM transactions
),
dormant_gaps AS (
    SELECT
        user_id,
        txn_time AS reactivation_time
    FROM ordered_transactions
    WHERE previous_txn_time IS NOT NULL
      AND TIMESTAMPDIFF(DAY, previous_txn_time, txn_time) >= 90
),
post_gap_activity AS (
    SELECT
        dg.user_id,
        dg.reactivation_time,
        COUNT(t.txn_id) AS post_gap_txn_count
    FROM dormant_gaps AS dg
    JOIN transactions AS t
      ON t.user_id = dg.user_id
     AND t.txn_time >= dg.reactivation_time
    GROUP BY dg.user_id, dg.reactivation_time
)
SELECT
    user_id,
    MAX(post_gap_txn_count) AS post_gap_txn_count
FROM post_gap_activity
GROUP BY user_id
HAVING MAX(post_gap_txn_count) >= 15
ORDER BY post_gap_txn_count DESC, user_id;


-- =====================================================================
-- PATTERN 11 · VELOCITY SPIKE
-- What I'm looking for:
-- Users whose busiest month contains at least 20 transactions and is
-- at least five times their average monthly count. The average below
-- uses all six calendar months (Jan-Jun), including zero-activity
-- months, so the baseline is consistent across users.
-- Result from supplied data: 66 users flagged.
-- Note: this is above the brief's expected 35-45 range; the exact
-- six-month baseline is stated to make the interpretation transparent.
-- Examples: user 14522 (peak 39; six-month average 6.50);
--           user 14556 (peak 60; six-month average 10.00).
-- =====================================================================

WITH RECURSIVE months AS (
    SELECT DATE('2024-01-01') AS month_start
    UNION ALL
    SELECT DATE_ADD(month_start, INTERVAL 1 MONTH)
    FROM months
    WHERE month_start < DATE('2024-06-01')
),
all_users AS (
    SELECT DISTINCT user_id
    FROM transactions
),
monthly_counts AS (
    SELECT
        u.user_id,
        m.month_start,
        COUNT(t.txn_id) AS monthly_txn_count
    FROM all_users AS u
    CROSS JOIN months AS m
    LEFT JOIN transactions AS t
      ON t.user_id = u.user_id
     AND t.txn_time >= m.month_start
     AND t.txn_time < DATE_ADD(m.month_start, INTERVAL 1 MONTH)
    GROUP BY u.user_id, m.month_start
),
user_monthly_stats AS (
    SELECT
        user_id,
        AVG(monthly_txn_count) AS average_monthly_txns,
        MAX(monthly_txn_count) AS peak_monthly_txns
    FROM monthly_counts
    GROUP BY user_id
)
SELECT
    user_id,
    ROUND(average_monthly_txns, 2) AS average_monthly_txns,
    peak_monthly_txns,
    ROUND(peak_monthly_txns / NULLIF(average_monthly_txns, 0), 2)
        AS velocity_spike_ratio
FROM user_monthly_stats
WHERE peak_monthly_txns >= 20
  AND peak_monthly_txns >= 5 * average_monthly_txns
ORDER BY velocity_spike_ratio DESC, user_id;


-- =====================================================================
-- PATTERN 12 · GEOGRAPHIC IMPOSSIBILITY
-- What I'm looking for:
-- Consecutive transactions from the same user in different cities
-- within 60 minutes. This may indicate simultaneous account use.
-- Result from supplied data: 80 suspicious transaction pairs involving
-- 15 distinct users.
-- Example: user 14750 transacted in Visakhapatnam and then Delhi within
-- approximately 2 minutes.
-- =====================================================================

WITH ordered_transactions AS (
    SELECT
        user_id,
        txn_id,
        city,
        txn_time,
        LAG(city) OVER (
            PARTITION BY user_id
            ORDER BY txn_time, txn_id
        ) AS previous_city,
        LAG(txn_time) OVER (
            PARTITION BY user_id
            ORDER BY txn_time, txn_id
        ) AS previous_txn_time
    FROM transactions
)
SELECT
    user_id,
    previous_city,
    city AS current_city,
    previous_txn_time,
    txn_time AS current_txn_time,
    TIMESTAMPDIFF(MINUTE, previous_txn_time, txn_time)
        AS minutes_between
FROM ordered_transactions
WHERE previous_city IS NOT NULL
  AND city <> previous_city
  AND TIMESTAMPDIFF(MINUTE, previous_txn_time, txn_time)
      BETWEEN 0 AND 60
ORDER BY minutes_between, user_id;


-- =====================================================================
-- END OF REDFLAG DETECTION QUERIES
-- =====================================================================
