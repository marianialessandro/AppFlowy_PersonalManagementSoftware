CREATE DATABASE IF NOT EXISTS `appflowy_finance` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_as_cs;

USE `appflowy_finance`;

CREATE TABLE IF NOT EXISTS `import_sheet` (
    spreadsheet_id VARCHAR(128) NOT NULL,
    gid integer NOT NULL,
    workbook_title VARCHAR(255) NOT NULL,
    tab_title VARCHAR(255) NOT NULL,
    PRIMARY KEY (spreadsheet_id, gid)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `import_batch` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    snapshot_key VARCHAR(128) NOT NULL UNIQUE,
    captured_at DATETIME(6) NOT NULL,
    imported_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `import_sheet_row` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    batch_id bigint NOT NULL,
    spreadsheet_id VARCHAR(128) NOT NULL,
    gid integer NOT NULL,
    source_row_number integer NOT NULL CHECK (source_row_number > 0),
    cells JSON NOT NULL CHECK (JSON_TYPE(cells) = 'OBJECT'),
    UNIQUE (batch_id, spreadsheet_id, gid, source_row_number),
    INDEX import_sheet_row_lookup_idx (spreadsheet_id, gid, batch_id, source_row_number),
    FOREIGN KEY (batch_id) REFERENCES `import_batch` (id),
    FOREIGN KEY (spreadsheet_id, gid) REFERENCES `import_sheet` (spreadsheet_id, gid)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `import_issue` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    source_row_id bigint NOT NULL,
    code VARCHAR(64) NOT NULL,
    detail text NOT NULL,
    resolved_at DATETIME(6),
    UNIQUE (source_row_id, code),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `account` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    currency CHAR(3) NOT NULL DEFAULT 'EUR' CHECK (REGEXP_LIKE(currency, '^[A-Z]{3}$', 'c')),
    UNIQUE (name, currency)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `category` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    direction VARCHAR(16) NOT NULL CHECK (direction IN ('expense', 'income', 'other')),
    name VARCHAR(255) NOT NULL,
    UNIQUE (direction, name)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `category_budget` (
    month_start DATE NOT NULL CHECK (DAYOFMONTH(month_start) = 1),
    category_id BIGINT NOT NULL,
    amount_eur DECIMAL(18, 2) NOT NULL CHECK (amount_eur > 0),
    PRIMARY KEY (month_start, category_id),
    FOREIGN KEY (category_id) REFERENCES `category` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `movement` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    booked_on date NOT NULL,
    description text NOT NULL,
    category_id bigint,
    amount_eur DECIMAL(18, 2) NOT NULL,
    account_id bigint,
    kind VARCHAR(24) NOT NULL CHECK (kind IN ('expense', 'income', 'refund', 'transfer', 'in_kind_income')),
    status VARCHAR(24) NOT NULL CHECK (status IN ('confirmed', 'estimated', 'planned', 'unreconciled', 'excluded')),
    is_savings_transfer boolean NOT NULL DEFAULT false,
    notes text,
    edit_version BIGINT NOT NULL DEFAULT 0,
    deleted_at DATETIME(6),
    CHECK (NOT is_savings_transfer OR kind = 'transfer'),
    INDEX movement_date_idx (booked_on),
    INDEX movement_account_date_idx (account_id, booked_on),
    INDEX movement_category_idx (category_id),
    FOREIGN KEY (category_id) REFERENCES `category` (id),
    FOREIGN KEY (account_id) REFERENCES `account` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `movement_source` (
    movement_id bigint NOT NULL,
    source_row_id bigint NOT NULL UNIQUE,
    PRIMARY KEY (movement_id, source_row_id),
    FOREIGN KEY (movement_id) REFERENCES `movement` (id),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `statement_line` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    account_id bigint NOT NULL,
    provider VARCHAR(64) NOT NULL CHECK (provider IN ('bpm', 'paypal')),
    booked_on date NOT NULL,
    booked_time time,
    value_on date,
    description text,
    counterparty text,
    provider_type text,
    provider_status text,
    currency CHAR(3) NOT NULL CHECK (REGEXP_LIKE(currency, '^[A-Z]{3}$', 'c')),
    gross_amount DECIMAL(20, 6),
    fee_amount DECIMAL(20, 6),
    net_amount DECIMAL(20, 6),
    statement_balance DECIMAL(20, 6),
    balance_impact text,
    external_id VARCHAR(255),
    external_reference text,
    subject_message text,
    consolidated_category text,
    consolidated_kind text,
    underlying_payment_category text,
    underlying_payment_id text,
    reconciliation_note text,
    notes text,
    in_budget boolean,
    INDEX statement_provider_reference_idx (account_id, provider, external_id),
    FOREIGN KEY (account_id) REFERENCES `account` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `statement_line_source` (
    statement_line_id bigint NOT NULL,
    source_row_id bigint NOT NULL UNIQUE,
    statement_row_reference text,
    PRIMARY KEY (statement_line_id, source_row_id),
    FOREIGN KEY (statement_line_id) REFERENCES `statement_line` (id),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `statement_reconciliation` (
    statement_line_id bigint NOT NULL,
    movement_id bigint NOT NULL,
    allocated_eur DECIMAL(18, 2),
    note text,
    PRIMARY KEY (statement_line_id, movement_id),
    INDEX statement_reconciliation_movement_idx (movement_id),
    FOREIGN KEY (statement_line_id) REFERENCES `statement_line` (id),
    FOREIGN KEY (movement_id) REFERENCES `movement` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `statement_line_link` (
    statement_line_id bigint NOT NULL,
    related_line_id bigint NOT NULL,
    relationship VARCHAR(64) NOT NULL,
    PRIMARY KEY (statement_line_id, related_line_id, relationship),
    CHECK (statement_line_id <> related_line_id),
    FOREIGN KEY (statement_line_id) REFERENCES `statement_line` (id),
    FOREIGN KEY (related_line_id) REFERENCES `statement_line` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `budget_period` (
    granularity VARCHAR(16) NOT NULL CHECK (granularity IN ('weekly', 'monthly')),
    starts_on date NOT NULL,
    ends_on date NOT NULL,
    expense_budget_eur DECIMAL(18, 2),
    historical_base_eur DECIMAL(18, 2),
    notes text,
    source_row_id bigint UNIQUE,
    PRIMARY KEY (granularity, starts_on),
    CHECK (ends_on >= starts_on),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `dashboard_preference` (
    id TINYINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    period_label text,
    custom_from date,
    custom_to date,
    account_id bigint,
    confirmed_only boolean NOT NULL DEFAULT false,
    category_from date,
    category_to date,
    CHECK (custom_to >= custom_from),
    CHECK (category_to >= category_from),
    FOREIGN KEY (account_id) REFERENCES `account` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `subscription` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(255) NOT NULL UNIQUE
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `subscription_member` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    subscription_id bigint NOT NULL,
    participant_label VARCHAR(255) NOT NULL,
    UNIQUE (subscription_id, participant_label),
    FOREIGN KEY (subscription_id) REFERENCES `subscription` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `subscription_term` (
    member_id bigint NOT NULL,
    year_number integer NOT NULL CHECK (year_number BETWEEN 1900 AND 9999),
    monthly_share_eur DECIMAL(24, 12) CHECK (monthly_share_eur >= 0),
    initially_covered_through date,
    initial_status text,
    is_own_share boolean NOT NULL DEFAULT false,
    source_row_id bigint UNIQUE,
    PRIMARY KEY (member_id, year_number),
    FOREIGN KEY (member_id) REFERENCES `subscription_member` (id),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `subscription_receipt` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    member_id bigint NOT NULL,
    received_on date,
    amount_eur DECIMAL(18, 2) NOT NULL,
    from_month date,
    through_month date,
    coverage text,
    recorded_in_movements boolean,
    movement_id bigint,
    notes text,
    source_row_id bigint UNIQUE,
    CHECK (from_month <= through_month),
    CHECK (extract(day FROM from_month) = 1 AND extract(day FROM through_month) = 1),
    INDEX subscription_receipt_member_idx (member_id, from_month, through_month),
    FOREIGN KEY (member_id) REFERENCES `subscription_member` (id),
    FOREIGN KEY (movement_id) REFERENCES `movement` (id),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `instrument` (
    isin CHAR(12) PRIMARY KEY CHECK (REGEXP_LIKE(isin, '^[A-Z]{2}[A-Z0-9]{9}[0-9]$', 'c')),
    name text NOT NULL,
    ticker text,
    price_source text
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `portfolio_target` (
    account_id bigint NOT NULL,
    isin CHAR(12) NOT NULL,
    target_weight DECIMAL(18, 12) CHECK (target_weight BETWEEN 0 AND 1),
    PRIMARY KEY (account_id, isin),
    FOREIGN KEY (account_id) REFERENCES `account` (id),
    FOREIGN KEY (isin) REFERENCES `instrument` (isin)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `security_purchase` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    account_id bigint NOT NULL,
    isin CHAR(12),
    instrument_label VARCHAR(255),
    executed_on date NOT NULL,
    kind VARCHAR(24) NOT NULL CHECK (kind IN ('purchase', 'bonus')),
    capital_eur DECIMAL(18, 2) CHECK (capital_eur >= 0),
    fee_eur DECIMAL(18, 2) CHECK (fee_eur >= 0),
    recorded_outlay_eur DECIMAL(18, 2) CHECK (recorded_outlay_eur >= 0),
    quantity DECIMAL(24, 12) CHECK (quantity > 0),
    capital_movement_id bigint,
    fee_movement_id bigint,
    source_reference text,
    source_row_id bigint UNIQUE,
    CHECK (isin IS NOT NULL OR instrument_label IS NOT NULL),
    INDEX security_purchase_position_idx (account_id, isin),
    FOREIGN KEY (account_id) REFERENCES `account` (id),
    FOREIGN KEY (isin) REFERENCES `instrument` (isin),
    FOREIGN KEY (capital_movement_id) REFERENCES `movement` (id),
    FOREIGN KEY (fee_movement_id) REFERENCES `movement` (id),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `security_price` (
    isin CHAR(12) NOT NULL,
    priced_at DATETIME(6) NOT NULL,
    provider VARCHAR(64) NOT NULL,
    price_eur DECIMAL(24, 10) NOT NULL CHECK (price_eur > 0),
    raw_quote text,
    PRIMARY KEY (isin, priced_at, provider),
    FOREIGN KEY (isin) REFERENCES `instrument` (isin)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `net_worth_snapshot` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    observed_on date NOT NULL,
    bpm_eur DECIMAL(18, 2),
    cash_and_other_eur DECIMAL(18, 2),
    broker_cash_eur DECIMAL(18, 2),
    securities_eur DECIMAL(18, 2),
    liabilities_eur DECIMAL(18, 2),
    confirmed_receivables_eur DECIMAL(18, 2),
    notes text,
    source_row_id bigint UNIQUE,
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `investment_plan` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    account_id bigint,
    name text NOT NULL,
    monthly_contribution_eur DECIMAL(18, 2),
    fee_per_order_eur DECIMAL(18, 2),
    FOREIGN KEY (account_id) REFERENCES `account` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `investment_plan_component` (
    plan_id bigint NOT NULL,
    component VARCHAR(128) NOT NULL,
    target_weight DECIMAL(18, 12) NOT NULL CHECK (target_weight BETWEEN 0 AND 1),
    PRIMARY KEY (plan_id, component),
    FOREIGN KEY (plan_id) REFERENCES `investment_plan` (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `plan_installment` (
    id BIGINT AUTO_INCREMENT PRIMARY KEY,
    plan_id bigint NOT NULL,
    component VARCHAR(128) NOT NULL,
    isin CHAR(12),
    planned_on date NOT NULL,
    planned_capital_eur DECIMAL(18, 2),
    planned_fee_eur DECIMAL(18, 2),
    notes text,
    source_row_id bigint UNIQUE,
    FOREIGN KEY (isin) REFERENCES `instrument` (isin),
    FOREIGN KEY (source_row_id) REFERENCES `import_sheet_row` (id),
    FOREIGN KEY (plan_id, component) REFERENCES `investment_plan_component` (plan_id, component)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `plan_execution` (
    installment_id bigint NOT NULL,
    purchase_id bigint NOT NULL UNIQUE,
    PRIMARY KEY (installment_id, purchase_id),
    FOREIGN KEY (installment_id) REFERENCES `plan_installment` (id),
    FOREIGN KEY (purchase_id) REFERENCES `security_purchase` (id)
) ENGINE=InnoDB;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW security_execution AS
SELECT p.*,
       capital_eur + fee_eur AS cost_including_fee_eur,
       CASE WHEN kind = 'bonus' THEN 0 ELSE COALESCE(recorded_outlay_eur, capital_eur + fee_eur) END AS cash_outlay_eur,
       (capital_eur + fee_eur) / NULLIF(quantity, 0) AS unit_cost_including_fee_eur
FROM security_purchase p;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW net_worth AS
SELECT s.*, bpm_eur + cash_and_other_eur + broker_cash_eur AS liquidity_eur,
       broker_cash_eur + securities_eur AS broker_total_eur,
       bpm_eur + cash_and_other_eur + broker_cash_eur + securities_eur
           - liabilities_eur + confirmed_receivables_eur AS net_worth_eur
FROM net_worth_snapshot s;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW plan_installment_result AS
SELECT i.*, count(p.id) AS execution_count, sum(p.capital_eur) AS actual_capital_eur,
       sum(p.fee_eur) AS actual_fee_eur
FROM plan_installment i
LEFT JOIN plan_execution e ON e.installment_id = i.id
LEFT JOIN security_purchase p ON p.id = e.purchase_id
GROUP BY i.id;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW subscription_month AS
WITH RECURSIVE months AS (
    SELECT 1 AS month_number
    UNION ALL
    SELECT month_number + 1 FROM months WHERE month_number < 12
), member_months AS (
    SELECT t.*, DATE_ADD(MAKEDATE(t.year_number, 1), INTERVAL (m.month_number - 1) MONTH) AS month_start
    FROM subscription_term t
    CROSS JOIN months m
)
SELECT m.member_id, m.year_number, m.month_start, m.monthly_share_eur,
       CASE
           WHEN m.is_own_share THEN 'Quota propria'
           WHEN LAST_DAY(m.month_start) <= m.initially_covered_through THEN 'Coperto'
           WHEN EXISTS (SELECT 1 FROM subscription_receipt r WHERE r.member_id = m.member_id AND m.month_start BETWEEN r.from_month AND r.through_month AND r.coverage = 'Completa') THEN 'Pagato'
           WHEN EXISTS (SELECT 1 FROM subscription_receipt r WHERE r.member_id = m.member_id AND m.month_start BETWEEN r.from_month AND r.through_month AND r.coverage = 'Parziale') THEN 'Parziale'
           WHEN m.initial_status = 'Da verificare' THEN 'Da verificare'
           ELSE 'Da pagare'
       END AS status
FROM member_months m;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW subscription_year AS
SELECT member_id, year_number,
       MAX(ROUND(monthly_share_eur * 12, 2)) AS annual_share_eur,
       CASE WHEN NOT MAX(status = 'Quota propria') THEN SUM(status IN ('Coperto', 'Pagato')) END AS months_covered,
       CASE WHEN NOT MAX(status = 'Quota propria') THEN ROUND(MAX(monthly_share_eur) * SUM(status NOT IN ('Coperto', 'Pagato')), 2) END AS undocumented_eur,
       MIN(CASE WHEN status NOT IN ('Coperto', 'Pagato', 'Quota propria') THEN month_start END) AS first_uncovered_month,
       MAX(status = 'Da verificare') AS needs_review
FROM subscription_month
GROUP BY member_id, year_number;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW portfolio_position AS
WITH holdings AS (
    SELECT account_id, isin,
           CASE WHEN COUNT(quantity) = COUNT(*) THEN SUM(quantity) END AS quantity,
           CASE WHEN COUNT(capital_eur) = COUNT(*) THEN SUM(capital_eur) END AS capital_eur,
           CASE WHEN COUNT(fee_eur) = COUNT(*) THEN SUM(fee_eur) END AS fee_eur
    FROM security_purchase
    WHERE isin IS NOT NULL
    GROUP BY account_id, isin
), measured AS (
    SELECT h.*, q.priced_at, q.provider, q.price_eur, ROUND(h.quantity * q.price_eur, 2) AS market_value_eur, t.target_weight
    FROM holdings h
    LEFT JOIN portfolio_target t USING (account_id, isin)
    LEFT JOIN LATERAL (
        SELECT priced_at, provider, price_eur
        FROM security_price
        WHERE isin = h.isin AND priced_at <= UTC_TIMESTAMP(6)
        ORDER BY priced_at DESC, provider
        LIMIT 1
    ) q ON TRUE
), weighted AS (
    SELECT *, CASE WHEN COUNT(market_value_eur) OVER w = COUNT(*) OVER w THEN market_value_eur / NULLIF(SUM(market_value_eur) OVER w, 0) END AS market_weight
    FROM measured
    WINDOW w AS (PARTITION BY account_id)
)
SELECT *, market_value_eur - capital_eur - fee_eur AS gain_after_fee_eur,
       (capital_eur + fee_eur) / NULLIF(quantity, 0) AS average_cost_eur,
       market_weight - target_weight AS weight_delta
FROM weighted;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW category_daily AS
SELECT booked_on, account_id, category_id, status,
       -SUM(CASE WHEN kind IN ('expense', 'refund') THEN amount_eur ELSE 0 END) AS net_expense_eur,
       SUM(CASE WHEN kind = 'income' THEN amount_eur ELSE 0 END) AS income_eur
FROM movement
WHERE deleted_at IS NULL AND kind IN ('expense', 'refund', 'income') AND status IN ('confirmed', 'estimated', 'planned', 'unreconciled')
GROUP BY booked_on, account_id, category_id, status;

CREATE OR REPLACE SQL SECURITY INVOKER VIEW period_summary AS
WITH totals AS (
    SELECT p.*,
           COUNT(CASE WHEN m.status IN ('confirmed', 'estimated') THEN 1 END) AS movement_count,
           -SUM(CASE WHEN m.kind = 'expense' AND m.status = 'confirmed' THEN m.amount_eur ELSE 0 END) AS confirmed_expense,
           -SUM(CASE WHEN m.kind = 'expense' AND m.status = 'estimated' THEN m.amount_eur ELSE 0 END) AS estimated_expense,
           SUM(CASE WHEN m.kind = 'refund' AND m.status IN ('confirmed', 'estimated') THEN m.amount_eur ELSE 0 END) AS refunds,
           SUM(CASE WHEN m.kind = 'income' AND m.status IN ('confirmed', 'estimated') THEN m.amount_eur ELSE 0 END) AS income,
           -SUM(CASE WHEN m.kind = 'expense' AND m.status = 'planned' THEN m.amount_eur ELSE 0 END) AS planned_expense,
           SUM(CASE WHEN m.kind = 'income' AND m.status = 'planned' THEN m.amount_eur ELSE 0 END) AS planned_income,
           -SUM(CASE WHEN m.kind = 'expense' AND m.status = 'unreconciled' THEN m.amount_eur ELSE 0 END) AS unreconciled_expense,
           -SUM(CASE WHEN m.is_savings_transfer AND m.status IN ('confirmed', 'estimated') THEN m.amount_eur ELSE 0 END) AS savings_paid,
           -SUM(CASE WHEN m.is_savings_transfer AND m.status = 'planned' THEN m.amount_eur ELSE 0 END) AS savings_planned
    FROM budget_period p
    LEFT JOIN movement m ON m.booked_on BETWEEN p.starts_on AND p.ends_on AND m.deleted_at IS NULL
    GROUP BY p.granularity, p.starts_on
), expenses AS (
    SELECT *, confirmed_expense + estimated_expense - refunds AS net_expense
    FROM totals
)
SELECT *, income - net_expense AS balance,
       income - net_expense - savings_paid AS balance_after_savings,
       income - net_expense - savings_paid + planned_income - planned_expense - savings_planned AS projected_balance,
       expense_budget_eur - net_expense AS remaining_budget_eur,
       historical_base_eur + confirmed_expense + estimated_expense + planned_expense AS historical_request_eur
FROM expenses;
