use std::ffi::{c_char, CStr};
use std::path::PathBuf;
use std::sync::LazyLock;
use std::time::Duration;

use allo_isolate::Isolate;
use chrono::{Datelike, Months, NaiveDate};
use serde::Deserialize;
use serde_json::{json, Value};
use sqlx::mysql::{MySqlConnectOptions, MySqlSslMode};
use sqlx::{Connection, MySql, MySqlConnection, QueryBuilder};
use tokio::runtime::{Builder, Runtime};

static RUNTIME: LazyLock<std::io::Result<Runtime>> =
  LazyLock::new(|| Builder::new_multi_thread().worker_threads(2).enable_all().build());

#[derive(Deserialize)]
struct Request {
  config_path: PathBuf,
  #[serde(flatten)]
  action: Action,
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case")]
enum Action {
  Dashboard { month: String, limit: u16, #[serde(default)] filter: MovementFilter },
  SetBudget { month: String, category_id: i64, amount: String },
  RemoveBudget { month: String, category_id: i64 },
  Categories,
  Investments,
  CreateCategory { name: String, direction: String },
  Create { movement: Movement },
  Update { id: i64, version: i64, movement: Movement },
  Remove { id: i64, version: i64 },
  Restore { id: i64, version: i64 },
}

#[derive(Default, Deserialize)]
#[serde(default)]
struct MovementFilter {
  search: String,
  status: Option<String>,
  sort: MovementSort,
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "snake_case")]
enum MovementSort {
  #[default]
  Newest,
  Oldest,
  Amount,
}

#[derive(Deserialize)]
struct Movement {
  date: String,
  description: String,
  amount: String,
  account_id: Option<i64>,
  category_id: Option<i64>,
  kind: String,
  status: String,
  is_savings_transfer: bool,
  notes: Option<String>,
}

#[derive(Deserialize)]
struct Config {
  port: u16,
  ssl_ca: PathBuf,
  username: String,
  password: String,
}

#[no_mangle]
pub unsafe extern "C" fn appflowy_finance_request(port: i64, data: *const c_char) {
  let isolate = Isolate::new(port);
  let request = (!data.is_null()).then(|| unsafe { CStr::from_ptr(data) })
    .and_then(|input| serde_json::from_slice::<Request>(input.to_bytes()).ok());
  let Some(request) = request else {
    isolate.post(json!({"error": "invalid_request"}).to_string());
    return;
  };
  let Ok(runtime) = &*RUNTIME else {
    isolate.post(json!({"error": "unavailable"}).to_string());
    return;
  };
  runtime.spawn(async move {
    let response = match tokio::time::timeout(Duration::from_secs(8), run(request)).await {
      Ok(Ok(value)) => json!({"value": value}),
      Ok(Err(code)) => json!({"error": code}),
      Err(_) => json!({"error": "unavailable"}),
    };
    isolate.post(response.to_string());
  });
}

pub fn link() {
  std::hint::black_box(appflowy_finance_request as unsafe extern "C" fn(i64, *const c_char));
}

async fn run(request: Request) -> Result<Value, &'static str> {
  let settings = tokio::fs::read_to_string(request.config_path).await.map_err(|_| "not_configured")?;
  let config: Config = serde_json::from_str(&settings).map_err(|_| "not_configured")?;
  let options = MySqlConnectOptions::new()
    .host("127.0.0.1")
    .port(config.port)
    .username(&config.username)
    .password(&config.password)
    .database("appflowy_finance")
    .ssl_mode(MySqlSslMode::VerifyCa)
    .ssl_ca(config.ssl_ca);
  let mut connection = MySqlConnection::connect_with(&options).await.map_err(|_| "unavailable")?;
  match request.action {
    Action::Dashboard { month, limit, filter } => load(&mut connection, &month, limit, &filter).await,
    Action::SetBudget { month, category_id, amount } => set_budget(&mut connection, &month, category_id, &amount).await,
    Action::RemoveBudget { month, category_id } => remove_budget(&mut connection, &month, category_id).await,
    Action::Categories => Ok(json!({"choices": category_choices(&mut connection).await?})),
    Action::Investments => load_investments(&mut connection).await,
    Action::CreateCategory { name, direction } => create_category(&mut connection, &name, &direction).await,
    Action::Create { movement } => save(&mut connection, None, movement).await,
    Action::Update { id, version, movement } => save(&mut connection, Some((id, version)), movement).await,
    Action::Remove { id, version } => set_removed(&mut connection, id, version, true).await,
    Action::Restore { id, version } => set_removed(&mut connection, id, version, false).await,
  }
}

fn month_start(input: &str) -> Result<NaiveDate, &'static str> {
  let month = NaiveDate::parse_from_str(input, "%Y-%m-%d").map_err(|_| "invalid_request")?;
  if month.day() != 1 || !(1901..=9998).contains(&month.year()) {
    return Err("invalid_request");
  }
  Ok(month)
}

async fn load(connection: &mut MySqlConnection, month: &str, limit: u16, filter: &MovementFilter) -> Result<Value, &'static str> {
  let month = month_start(month)?;
  let history_start = month.checked_sub_months(Months::new(5)).ok_or("invalid_request")?;
  let end = month.checked_add_months(Months::new(1)).ok_or("invalid_request")?;
  let mut transaction = connection.begin().await.map_err(|_| "unavailable")?;
  let month = month.to_string();
  let end = end.to_string();

  let totals: Vec<String> = sqlx::query_scalar(
    "SELECT CAST(JSON_OBJECT(
       'month', month_key, 'income', income, 'expenses', expenses, 'savings', savings
     ) AS CHAR) FROM (
       SELECT DATE_FORMAT(booked_on, '%Y-%m-01') AS month_key,
         SUM(CASE WHEN kind = 'income' THEN amount_eur ELSE 0 END) AS income,
         -SUM(CASE WHEN kind IN ('expense', 'refund') THEN amount_eur ELSE 0 END) AS expenses,
         -SUM(CASE WHEN is_savings_transfer THEN amount_eur ELSE 0 END) AS savings
       FROM movement
       WHERE booked_on >= ? AND booked_on < ? AND deleted_at IS NULL AND status IN ('confirmed', 'estimated')
       GROUP BY month_key
     ) AS totals ORDER BY month_key"
  ).bind(history_start.to_string()).bind(&end).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;

  let categories: Vec<String> = sqlx::query_scalar(
    "SELECT CAST(JSON_OBJECT('id', c.id, 'name', c.name, 'amount', -SUM(m.amount_eur)) AS CHAR)
     FROM movement m LEFT JOIN category c ON c.id = m.category_id
     WHERE m.booked_on >= ? AND m.booked_on < ? AND m.deleted_at IS NULL AND m.status IN ('confirmed', 'estimated')
       AND m.kind IN ('expense', 'refund')
     GROUP BY c.id, c.name
     ORDER BY -SUM(m.amount_eur) DESC, c.name, c.id"
  ).bind(&month).bind(&end).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;

  let mut recent_query = QueryBuilder::<MySql>::new(
    "SELECT CAST(JSON_OBJECT(
       'id', m.id, 'version', m.edit_version, 'date', CAST(m.booked_on AS CHAR),
       'description', m.description, 'category', c.name, 'category_id', m.category_id,
       'account', a.name, 'account_id', m.account_id, 'amount', CAST(m.amount_eur AS CHAR),
       'kind', m.kind, 'status', m.status, 'savings', CAST(m.is_savings_transfer AS UNSIGNED), 'notes', m.notes
     ) AS CHAR)"
  );
  movement_filters(&mut recent_query, &month, &end, filter);
  recent_query.push(match filter.sort {
    MovementSort::Newest => " ORDER BY m.booked_on DESC, m.id DESC",
    MovementSort::Oldest => " ORDER BY m.booked_on, m.id",
    MovementSort::Amount => " ORDER BY ABS(m.amount_eur) DESC, m.booked_on DESC, m.id DESC",
  }).push(" LIMIT ").push_bind(limit.clamp(1, 2000));
  let recent: Vec<String> = recent_query.build_query_scalar().fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;

  let mut count_query = QueryBuilder::<MySql>::new("SELECT COUNT(*)");
  movement_filters(&mut count_query, &month, &end, filter);
  let count: i64 = count_query.build_query_scalar().fetch_one(&mut *transaction).await.map_err(|_| "query_failed")?;
  let budgets: Vec<String> = sqlx::query_scalar("SELECT CAST(JSON_OBJECT('category_id', category_id, 'amount', CAST(amount_eur AS CHAR)) AS CHAR) FROM category_budget WHERE month_start = ? ORDER BY category_id")
    .bind(&month).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;
  let accounts: Vec<String> = sqlx::query_scalar("SELECT CAST(JSON_OBJECT('id', id, 'name', name) AS CHAR) FROM account ORDER BY name, id")
    .fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;
  let choices = category_choices(&mut transaction).await?;
  transaction.commit().await.map_err(|_| "query_failed")?;
  Ok(json!({"months": objects(totals)?, "categories": objects(categories)?, "recent": objects(recent)?, "count": count, "accounts": objects(accounts)?, "choices": choices, "budgets": objects(budgets)?}))
}

async fn load_investments(connection: &mut MySqlConnection) -> Result<Value, &'static str> {
  let mut transaction = connection.begin().await.map_err(|_| "unavailable")?;
  let snapshot: Option<String> = sqlx::query_scalar(
    "SELECT CAST(JSON_OBJECT('date', CAST(observed_on AS CHAR), 'cash', broker_cash_eur,
       'securities', securities_eur, 'total', broker_total_eur) AS CHAR)
     FROM net_worth ORDER BY observed_on DESC, id DESC LIMIT 1"
  ).fetch_optional(&mut *transaction).await.map_err(|_| "query_failed")?;
  let positions: Vec<String> = sqlx::query_scalar(
    "SELECT CAST(JSON_OBJECT(
       'name', i.name, 'isin', p.isin, 'ticker', i.ticker, 'account', a.name, 'quantity', p.quantity,
       'price', p.price_eur, 'priced_on', CAST(DATE(p.priced_at) AS CHAR), 'capital', p.capital_eur,
       'value', p.market_value_eur
     ) AS CHAR)
     FROM portfolio_position p JOIN instrument i ON i.isin = p.isin JOIN account a ON a.id = p.account_id
     ORDER BY a.name, i.name, p.isin"
  ).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;
  let executions: Vec<String> = sqlx::query_scalar(
    "SELECT CAST(JSON_OBJECT(
       'date', CAST(p.executed_on AS CHAR), 'name', COALESCE(p.instrument_label, i.name, p.isin),
       'isin', p.isin, 'account', a.name, 'kind', p.kind, 'capital', p.capital_eur,
       'fee', p.fee_eur, 'quantity', p.quantity, 'outlay', p.cash_outlay_eur
     ) AS CHAR)
     FROM security_execution p LEFT JOIN instrument i ON i.isin = p.isin JOIN account a ON a.id = p.account_id
     ORDER BY p.executed_on DESC, p.id DESC"
  ).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;
  let plans: Vec<String> = sqlx::query_scalar(
    "SELECT CAST(JSON_OBJECT(
       'date', CAST(r.planned_on AS CHAR), 'plan', p.name, 'component', r.component,
       'instrument', COALESCE(i.ticker, i.name, r.isin), 'capital', r.planned_capital_eur,
       'actual', r.actual_capital_eur, 'completed', r.execution_count > 0
     ) AS CHAR)
     FROM plan_installment_result r JOIN investment_plan p ON p.id = r.plan_id
       LEFT JOIN instrument i ON i.isin = r.isin
     ORDER BY p.name, p.id, r.planned_on, r.id"
  ).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;
  transaction.commit().await.map_err(|_| "query_failed")?;
  let snapshot = snapshot.as_deref().map(serde_json::from_str::<Value>).transpose().map_err(|_| "query_failed")?;
  Ok(json!({"snapshot": snapshot, "positions": objects(positions)?, "executions": objects(executions)?, "plans": objects(plans)?}))
}

fn movement_filters(query: &mut QueryBuilder<'_, MySql>, start: &str, end: &str, filter: &MovementFilter) {
  query.push(" FROM movement m LEFT JOIN category c ON c.id = m.category_id LEFT JOIN account a ON a.id = m.account_id WHERE m.deleted_at IS NULL AND m.booked_on >= ")
    .push_bind(start.to_owned()).push(" AND m.booked_on < ").push_bind(end.to_owned());
  if let Some(status) = &filter.status {
    query.push(" AND m.status = ").push_bind(status.clone());
  }
  let search = filter.search.trim();
  if !search.is_empty() {
    query.push(" AND LOCATE(").push_bind(search.to_owned())
      .push(", CONCAT_WS(' ', m.description, c.name, a.name, m.notes) COLLATE utf8mb4_0900_ai_ci) > 0");
  }
}

async fn set_budget(connection: &mut MySqlConnection, month: &str, category_id: i64, amount: &str) -> Result<Value, &'static str> {
  let month = month_start(month)?.to_string();
  if !valid_amount(amount) || !amount.bytes().any(|c| (b'1'..=b'9').contains(&c)) || amount.starts_with('-') {
    return Err("invalid_request");
  }
  let expense_category: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM category WHERE id = ? AND direction = 'expense'")
    .bind(category_id).fetch_one(&mut *connection).await.map_err(|_| "query_failed")?;
  if expense_category != 1 {
    return Err("invalid_request");
  }
  sqlx::query("INSERT INTO category_budget (month_start, category_id, amount_eur) VALUES (?, ?, CAST(? AS DECIMAL(18, 2))) AS new_budget ON DUPLICATE KEY UPDATE amount_eur = new_budget.amount_eur")
    .bind(month).bind(category_id).bind(amount).execute(connection).await.map_err(|_| "write_failed")?;
  Ok(json!({}))
}

async fn remove_budget(connection: &mut MySqlConnection, month: &str, category_id: i64) -> Result<Value, &'static str> {
  let month = month_start(month)?.to_string();
  sqlx::query("DELETE FROM category_budget WHERE month_start = ? AND category_id = ?")
    .bind(month).bind(category_id).execute(connection).await.map_err(|_| "write_failed")?;
  Ok(json!({}))
}

async fn category_choices(connection: &mut MySqlConnection) -> Result<Vec<Value>, &'static str> {
  let rows: Vec<String> = sqlx::query_scalar("SELECT CAST(JSON_OBJECT('id', id, 'name', name, 'direction', direction) AS CHAR) FROM category ORDER BY name, id")
    .fetch_all(connection).await.map_err(|_| "query_failed")?;
  objects(rows)
}

async fn create_category(connection: &mut MySqlConnection, name: &str, direction: &str) -> Result<Value, &'static str> {
  let name = name.trim();
  if name.is_empty() || name.chars().count() > 255 || !matches!(direction, "expense" | "income" | "other") {
    return Err("invalid_request");
  }
  let result = sqlx::query("INSERT INTO category (name, direction) VALUES (?, ?)")
    .bind(name).bind(direction).execute(connection).await.map_err(|error| {
      match error.as_database_error() {
        Some(database_error) if database_error.is_unique_violation() => "duplicate_category",
        _ => "write_failed",
      }
    })?;
  Ok(json!({"id": result.last_insert_id(), "name": name, "direction": direction}))
}

async fn save(connection: &mut MySqlConnection, existing: Option<(i64, i64)>, movement: Movement) -> Result<Value, &'static str> {
  let date = NaiveDate::parse_from_str(&movement.date, "%Y-%m-%d").map_err(|_| "invalid_request")?;
  let description = movement.description.trim();
  let kind = movement.kind.as_str();
  let status = movement.status.as_str();
  if !(1901..=9998).contains(&date.year()) || description.is_empty() || !valid_amount(&movement.amount)
    || !matches!(kind, "income" | "expense" | "refund" | "transfer" | "in_kind_income")
    || !matches!(status, "confirmed" | "estimated" | "planned" | "unreconciled" | "excluded")
    || (movement.is_savings_transfer && kind != "transfer")
  {
    return Err("invalid_request");
  }

  let update = "UPDATE movement SET booked_on = ?, description = ?, category_id = ?, amount_eur = CAST(? AS DECIMAL(18, 2)), account_id = ?,
    kind = ?, status = ?, is_savings_transfer = ?, notes = ?, edit_version = edit_version + 1
    WHERE id = ? AND edit_version = ? AND deleted_at IS NULL";
  let insert = "INSERT INTO movement (booked_on, description, category_id, amount_eur, account_id, kind, status, is_savings_transfer, notes)
    VALUES (?, ?, ?, CAST(? AS DECIMAL(18, 2)), ?, ?, ?, ?, ?)";
  let query = sqlx::query(if existing.is_some() { update } else { insert })
    .bind(date.to_string()).bind(description).bind(movement.category_id).bind(movement.amount).bind(movement.account_id)
    .bind(kind).bind(status).bind(movement.is_savings_transfer).bind(movement.notes);
  let query = if let Some((id, version)) = existing { query.bind(id).bind(version) } else { query };
  let result = query.execute(connection).await.map_err(|_| "write_failed")?;
  if result.rows_affected() != 1 {
    return Err("stale_movement");
  }
  let id = existing.map(|(id, _)| id as u64).unwrap_or_else(|| result.last_insert_id());
  Ok(json!({"id": id}))
}

fn valid_amount(amount: &str) -> bool {
  let digits = amount.strip_prefix('-').unwrap_or(amount);
  let (whole, fraction) = digits.split_once('.').unwrap_or((digits, ""));
  !whole.is_empty() && whole.len() <= 16 && whole.bytes().all(|c| c.is_ascii_digit())
    && fraction.len() <= 2 && fraction.bytes().all(|c| c.is_ascii_digit())
}

async fn set_removed(connection: &mut MySqlConnection, id: i64, version: i64, remove: bool) -> Result<Value, &'static str> {
  let sql = if remove {
    "UPDATE movement SET deleted_at = UTC_TIMESTAMP(6), edit_version = edit_version + 1 WHERE id = ? AND edit_version = ? AND deleted_at IS NULL"
  } else {
    "UPDATE movement SET deleted_at = NULL, edit_version = edit_version + 1 WHERE id = ? AND edit_version = ? AND deleted_at IS NOT NULL"
  };
  let result = sqlx::query(sql).bind(id).bind(version).execute(connection).await.map_err(|_| "write_failed")?;
  if result.rows_affected() != 1 {
    return Err("stale_movement");
  }
  Ok(json!({"id": id}))
}

fn objects(rows: Vec<String>) -> Result<Vec<Value>, &'static str> {
  rows.iter().map(|row| serde_json::from_str(row).map_err(|_| "query_failed")).collect()
}
