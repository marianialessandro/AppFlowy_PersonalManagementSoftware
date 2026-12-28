use std::convert::TryInto;
use std::ffi::{c_char, CStr};
use std::path::PathBuf;
use std::sync::LazyLock;
use std::time::Duration;

use allo_isolate::Isolate;
use chrono::NaiveDate;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sqlx::mysql::{MySqlConnectOptions, MySqlRow, MySqlSslMode};
use sqlx::{Connection, FromRow, MySqlConnection, Row};
use tokio::runtime::{Builder, Runtime};

static RUNTIME: LazyLock<std::io::Result<Runtime>> =
  LazyLock::new(|| Builder::new_multi_thread().worker_threads(2).enable_all().build());

const MEETING_FIELDS: &str =
  "id, context_id, CAST(meeting_date AS CHAR) AS meeting_date, title, project, area, meeting_type, participants, duration_minutes, summary, status, follow_up,
   CAST(COALESCE((SELECT JSON_ARRAYAGG(JSON_OBJECT('id', p.id, 'name', p.name))
     FROM meeting_participants mp JOIN participants p ON p.id = mp.participant_id
     WHERE mp.meeting_id = meetings.id), JSON_ARRAY()) AS CHAR) AS people";

#[derive(Deserialize)]
struct Config {
  port: u16,
  ssl_ca: PathBuf,
  database: String,
  username: String,
  password: String,
}

#[derive(Deserialize)]
struct Request {
  config_path: PathBuf,
  #[serde(flatten)]
  action: Action,
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "snake_case")]
enum Action {
  List,
  Participants { context_id: Option<i64> },
  SaveContextParticipants { context_id: i64, participant_ids: Vec<i64> },
  CreateParticipant { name: String },
  Contexts,
  CreateContext { parent_id: Option<i64>, name: String },
  ContextTemplate { context_id: i64 },
  SaveContextTemplate { context_id: i64, template: MeetingTemplate },
  Views,
  SaveView { view: MeetingView },
  DeleteView { view_id: i64 },
  Dashboard,
  Details { meeting_id: i64 },
  Documents,
  Save { meeting: Meeting, notes: Option<Value> },
  SaveEntry { meeting_id: i64, entry: RegisterEntry },
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
enum SortField {
  Date,
  Title,
  Context,
  Project,
  Status,
}

impl SortField {
  fn as_str(&self) -> &'static str {
    match self {
      Self::Date => "date",
      Self::Title => "title",
      Self::Context => "context",
      Self::Project => "project",
      Self::Status => "status",
    }
  }
}

#[derive(Deserialize, Serialize)]
struct MeetingView {
  id: Option<i64>,
  name: String,
  context_id: Option<i64>,
  project: Option<String>,
  status: Option<String>,
  view_options: Option<Value>,
  sort_field: SortField,
  sort_descending: bool,
  group_by_status: bool,
}

#[derive(Deserialize)]
struct MeetingTemplate {
  project: String,
  area: String,
  meeting_type: String,
  notes: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum EntryKind {
  Decision,
  Question,
}

#[derive(Deserialize)]
struct RegisterEntry {
  kind: EntryKind,
  id: Option<i64>,
  title: String,
  project: String,
  status: String,
  body: String,
  assignee: String,
}

#[derive(Deserialize, Serialize)]
struct Participant {
  id: i64,
  name: String,
}

#[derive(Deserialize, Serialize)]
struct Meeting {
  id: Option<i64>,
  context_id: i64,
  meeting_date: String,
  title: String,
  project: String,
  area: String,
  meeting_type: String,
  participants: String,
  #[serde(default)]
  people: Option<Vec<Participant>>,
  duration_minutes: Option<u16>,
  summary: String,
  status: String,
  follow_up: String,
}

impl FromRow<'_, MySqlRow> for Meeting {
  fn from_row(row: &MySqlRow) -> Result<Self, sqlx::Error> {
    let people: String = row.try_get("people")?;
    let people = serde_json::from_str(&people)
      .map_err(|error| sqlx::Error::ColumnDecode { index: "people".to_owned(), source: Box::new(error) })?;
    Ok(Self {
      id: Some(row.try_get("id")?),
      context_id: row.try_get("context_id")?,
      meeting_date: row.try_get("meeting_date")?,
      title: row.try_get("title")?,
      project: row.try_get("project")?,
      area: row.try_get("area")?,
      meeting_type: row.try_get("meeting_type")?,
      participants: row.try_get("participants")?,
      people: Some(people),
      duration_minutes: row.try_get("duration_minutes")?,
      summary: row.try_get("summary")?,
      status: row.try_get("status")?,
      follow_up: row.try_get("follow_up")?,
    })
  }
}

#[no_mangle]
pub unsafe extern "C" fn appflowy_meetings_request(port: i64, data: *const c_char) {
  let isolate = Isolate::new(port);
  if data.is_null() {
    isolate.post(json!({"error": "invalid_request"}).to_string());
    return;
  }

  let request = match serde_json::from_slice::<Request>(unsafe { CStr::from_ptr(data) }.to_bytes()) {
    Ok(request) => request,
    Err(_) => {
      isolate.post(json!({"error": "invalid_request"}).to_string());
      return;
    },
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
  std::hint::black_box(appflowy_meetings_request as unsafe extern "C" fn(i64, *const c_char));
}

async fn run(request: Request) -> Result<Value, &'static str> {
  let settings = tokio::fs::read_to_string(request.config_path).await.map_err(|_| "not_configured")?;
  let config: Config = serde_json::from_str(&settings).map_err(|_| "not_configured")?;
  let options = MySqlConnectOptions::new()
    .host("127.0.0.1")
    .port(config.port)
    .username(&config.username)
    .password(&config.password)
    .database(&config.database)
    .ssl_mode(MySqlSslMode::VerifyCa)
    .ssl_ca(config.ssl_ca);
  let mut connection = MySqlConnection::connect_with(&options).await.map_err(|_| "unavailable")?;

  match request.action {
    Action::List => {
      let sql = format!("SELECT {MEETING_FIELDS} FROM meetings ORDER BY meeting_date DESC, id DESC");
      let meetings: Vec<Meeting> = sqlx::query_as(&sql).fetch_all(&mut connection).await.map_err(|_| "query_failed")?;
      serde_json::to_value(meetings).map_err(|_| "query_failed")
    },
    Action::Participants { context_id } => {
      let rows: Vec<(i64, String)> = if let Some(context_id) = context_id {
        sqlx::query_as("SELECT p.id, p.name FROM context_participants cp JOIN participants p ON p.id = cp.participant_id WHERE cp.context_id = ? ORDER BY p.name, p.id")
          .bind(context_id).fetch_all(&mut connection).await
      } else {
        sqlx::query_as("SELECT id, name FROM participants ORDER BY name, id").fetch_all(&mut connection).await
      }.map_err(|_| "query_failed")?;
      Ok(Value::Array(rows.into_iter().map(|(id, name)| json!({ "id": id, "name": name })).collect()))
    },
    Action::SaveContextParticipants { context_id, participant_ids } => {
      save_context_participants(&mut connection, context_id, participant_ids).await.map(|()| Value::Null)
    },
    Action::CreateParticipant { name } => create_participant(&mut connection, &name).await,
    Action::Contexts => {
      let sql = "SELECT id, parent_id, name FROM meeting_contexts ORDER BY name, id";
      let contexts: Vec<(i64, Option<i64>, String)> = sqlx::query_as(sql).fetch_all(&mut connection).await.map_err(|_| "query_failed")?;
      Ok(Value::Array(contexts.into_iter().map(|(id, parent_id, name)| json!({"id": id, "parent_id": parent_id, "name": name})).collect()))
    },
    Action::CreateContext { parent_id, name } => create_context(&mut connection, parent_id, &name).await,
    Action::ContextTemplate { context_id } => {
      let template: Option<(String, String, String, String)> = sqlx::query_as("SELECT project, area, meeting_type, notes FROM context_meeting_templates WHERE context_id = ?")
        .bind(context_id).fetch_optional(&mut connection).await.map_err(|_| "query_failed")?;
      let (project, area, meeting_type, notes) = template.unwrap_or_default();
      Ok(json!({"project": project, "area": area, "meeting_type": meeting_type, "notes": notes}))
    },
    Action::SaveContextTemplate { context_id, template } => {
      sqlx::query("INSERT INTO context_meeting_templates (context_id, project, area, meeting_type, notes) VALUES (?, ?, ?, ?, ?) AS incoming ON DUPLICATE KEY UPDATE project = incoming.project, area = incoming.area, meeting_type = incoming.meeting_type, notes = incoming.notes")
        .bind(context_id).bind(template.project).bind(template.area).bind(template.meeting_type).bind(template.notes)
        .execute(&mut connection).await.map_err(context_error)?;
      Ok(Value::Null)
    },
    Action::Views => {
      let sql = "SELECT CAST(JSON_OBJECT('id', id, 'name', name, 'context_id', context_id, 'project', project, 'status', status, 'view_options', view_options, 'sort_field', sort_field, 'sort_descending', sort_descending, 'group_by_status', group_by_status) AS CHAR) FROM meeting_views ORDER BY id";
      sql_objects(sqlx::query_scalar(sql).fetch_all(&mut connection).await).map(Value::Array)
    },
    Action::SaveView { view } => save_view(&mut connection, view).await,
    Action::DeleteView { view_id } => {
      if view_id <= 1 {
        return Err("invalid_request");
      }
      sqlx::query("DELETE FROM meeting_views WHERE id = ?")
        .bind(view_id)
        .execute(&mut connection)
        .await
        .map_err(|_| "query_failed")?;
      Ok(Value::Null)
    },
    Action::Dashboard => {
      let sql = "SELECT CAST(JSON_OBJECT(
        'held', (SELECT COUNT(*) FROM meetings WHERE status = 'Svolta'),
        'scheduled', (SELECT COUNT(*) FROM meetings WHERE status = 'Programmata'),
        'pendingFollowUp', (SELECT COUNT(*) FROM meetings WHERE follow_up IN ('Da definire', 'Necessario')),
        'pendingDecisions', (SELECT COUNT(*) FROM meeting_decisions WHERE status IN ('Proposta', 'In valutazione')),
        'activeQuestions', (SELECT COUNT(*) FROM meeting_open_questions WHERE status IN ('Aperta', 'In approfondimento'))
      ) AS CHAR)";
      let rows = sql_objects(sqlx::query_scalar(sql).fetch_all(&mut connection).await)?;
      rows.into_iter().next().ok_or("query_failed")
    },
    Action::Details { meeting_id } => details(&mut connection, meeting_id).await,
    Action::Documents => {
      let sql = "SELECT CAST(JSON_OBJECT('title', title, 'kind', kind, 'body', body, 'url', source_url) AS CHAR) FROM meeting_documents WHERE kind <> 'minutes' ORDER BY kind DESC, title";
      sql_objects(sqlx::query_scalar(sql).fetch_all(&mut connection).await).map(|documents| json!(documents))
    },
    Action::Save { meeting, notes } => save_meeting(&mut connection, meeting, notes).await.map(|id| json!(id)),
    Action::SaveEntry { meeting_id, entry } => save_entry(&mut connection, meeting_id, entry).await.map(|_| Value::Null),
  }
}

async fn save_view(connection: &mut MySqlConnection, mut view: MeetingView) -> Result<Value, &'static str> {
  view.name = view.name.trim().to_owned();
  if view.name.is_empty() || view.name.chars().count() > 100 {
    return Err("invalid_request");
  }
  let sql = if view.id.is_some() {
    "UPDATE meeting_views SET name = ?, context_id = ?, project = ?, status = ?, view_options = COALESCE(?, view_options), sort_field = ?, sort_descending = ?, group_by_status = ? WHERE id = ?"
  } else {
    "INSERT INTO meeting_views (name, context_id, project, status, view_options, sort_field, sort_descending, group_by_status) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
  };
  let mut query = sqlx::query(sql)
    .bind(&view.name)
    .bind(view.context_id)
    .bind(&view.project)
    .bind(&view.status)
    .bind(view.view_options.as_ref().map(Value::to_string))
    .bind(view.sort_field.as_str())
    .bind(view.sort_descending)
    .bind(view.group_by_status);
  if let Some(id) = view.id {
    query = query.bind(id);
  }
  let result = query.execute(&mut *connection).await.map_err(|error| {
    match error.as_database_error() {
      Some(error) if error.is_unique_violation() => "duplicate_view",
      Some(error) if error.is_foreign_key_violation() => "context_not_found",
      _ => "query_failed",
    }
  })?;
  if result.rows_affected() == 0 {
    let exists: bool = sqlx::query_scalar("SELECT EXISTS(SELECT 1 FROM meeting_views WHERE id = ?)")
      .bind(view.id)
      .fetch_one(connection)
      .await
      .map_err(|_| "query_failed")?;
    if !exists {
      return Err("not_found");
    }
  }
  if view.id.is_none() {
    view.id = Some(result.last_insert_id().try_into().map_err(|_| "query_failed")?);
  }
  serde_json::to_value(view).map_err(|_| "query_failed")
}

async fn create_context(connection: &mut MySqlConnection, parent_id: Option<i64>, name: &str) -> Result<Value, &'static str> {
  let name = name.trim();
  if name.is_empty() || name.chars().count() > 255 {
    return Err("invalid_request");
  }
  let result = sqlx::query("INSERT INTO meeting_contexts (parent_id, name) VALUES (?, ?)")
    .bind(parent_id)
    .bind(name)
    .execute(connection)
    .await
    .map_err(context_error)?;
  Ok(json!({"id": result.last_insert_id(), "parent_id": parent_id, "name": name}))
}

fn context_error(error: sqlx::Error) -> &'static str {
  match error.as_database_error() {
    Some(error) if error.is_unique_violation() => "duplicate_context",
    Some(error) if error.is_foreign_key_violation() => "context_not_found",
    _ => "query_failed",
  }
}

async fn details(connection: &mut MySqlConnection, meeting_id: i64) -> Result<Value, &'static str> {
  let decisions_sql = "SELECT CAST(JSON_OBJECT('id', id, 'title', description, 'status', status, 'body', rationale, 'date', decision_date, 'project', project, 'url', reference_url) AS CHAR) FROM meeting_decisions WHERE meeting_id = ? ORDER BY id";
  let questions_sql = "SELECT CAST(JSON_OBJECT('id', id, 'title', description, 'status', status, 'body', resolution, 'assignee', assignee, 'date', resolved_date, 'project', project) AS CHAR) FROM meeting_open_questions WHERE meeting_id = ? ORDER BY id";
  let documents_sql = "SELECT CAST(JSON_OBJECT('title', title, 'kind', kind, 'body', body, 'url', source_url) AS CHAR) FROM meeting_documents WHERE meeting_id = ? ORDER BY kind, id";
  let sources_sql = "SELECT CAST(JSON_OBJECT('document', source_document_url, 'calendar', calendar_event_url, 'materials', materials_url) AS CHAR) FROM meetings WHERE id = ?";
  let decisions = sql_objects(sqlx::query_scalar(decisions_sql).bind(meeting_id).fetch_all(&mut *connection).await)?;
  let questions = sql_objects(sqlx::query_scalar(questions_sql).bind(meeting_id).fetch_all(&mut *connection).await)?;
  let documents = sql_objects(sqlx::query_scalar(documents_sql).bind(meeting_id).fetch_all(&mut *connection).await)?;
  let links = sql_objects(sqlx::query_scalar(sources_sql).bind(meeting_id).fetch_all(&mut *connection).await)?;
  let notes: Option<String> = sqlx::query_scalar("SELECT CAST(document AS CHAR) FROM meeting_notes WHERE meeting_id = ?")
    .bind(meeting_id)
    .fetch_optional(connection)
    .await
    .map_err(|_| "query_failed")?;
  let notes = notes.as_deref().map(serde_json::from_str::<Value>).transpose().map_err(|_| "query_failed")?;
  Ok(json!({"decisions": decisions, "questions": questions, "documents": documents, "links": links.first(), "notes": notes}))
}

fn sql_objects(result: Result<Vec<String>, sqlx::Error>) -> Result<Vec<Value>, &'static str> {
  result.map_err(|_| "query_failed")?.iter().map(|value| serde_json::from_str(value).map_err(|_| "query_failed")).collect()
}

async fn save_entry(connection: &mut MySqlConnection, meeting_id: i64, entry: RegisterEntry) -> Result<(), &'static str> {
  let title = entry.title.trim();
  if title.is_empty() {
    return Err("invalid_request");
  }
  let sql = match (&entry.kind, entry.id) {
    (EntryKind::Decision, None) =>
      "INSERT INTO meeting_decisions (description, project, status, rationale, meeting_id, decision_date) VALUES (?, ?, ?, ?, ?, CURRENT_DATE())",
    (EntryKind::Decision, Some(_)) =>
      "UPDATE meeting_decisions SET description = ?, project = ?, status = ?, rationale = ? WHERE meeting_id = ? AND id = ?",
    (EntryKind::Question, None) =>
      "INSERT INTO meeting_open_questions (description, project, status, resolution, assignee, meeting_id) VALUES (?, ?, ?, ?, ?, ?)",
    (EntryKind::Question, Some(_)) =>
      "UPDATE meeting_open_questions SET description = ?, project = ?, status = ?, resolution = ?, assignee = ? WHERE meeting_id = ? AND id = ?",
  };
  let mut query = sqlx::query(sql).bind(title).bind(entry.project).bind(entry.status).bind(entry.body);
  if matches!(entry.kind, EntryKind::Question) {
    query = query.bind(entry.assignee);
  }
  query = query.bind(meeting_id);
  if let Some(id) = entry.id {
    query = query.bind(id);
  }
  let result = query.execute(connection).await.map_err(|_| "query_failed")?;
  if result.rows_affected() == 0 {
    return Err("not_found");
  }
  Ok(())
}

async fn create_participant(connection: &mut MySqlConnection, name: &str) -> Result<Value, &'static str> {
  let name = name.trim();
  if name.is_empty() || name.chars().count() > 255 || name.contains([';', '\n', '\r']) {
    return Err("invalid_participant_name");
  }
  let result = sqlx::query("INSERT INTO participants (name) VALUES (?) ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id)")
    .bind(name).execute(&mut *connection).await.map_err(|_| "query_failed")?;
  let id: i64 = result.last_insert_id().try_into().map_err(|_| "query_failed")?;
  let name: String = sqlx::query_scalar("SELECT name FROM participants WHERE id = ?")
    .bind(id).fetch_one(connection).await.map_err(|_| "query_failed")?;
  Ok(json!({ "id": id, "name": name }))
}

async fn save_context_participants(connection: &mut MySqlConnection, context_id: i64, mut participant_ids: Vec<i64>) -> Result<(), &'static str> {
  participant_ids.sort_unstable();
  participant_ids.dedup();
  let mut transaction = connection.begin().await.map_err(|_| "query_failed")?;
  let context: Option<i64> = sqlx::query_scalar("SELECT id FROM meeting_contexts WHERE id = ? FOR UPDATE")
    .bind(context_id).fetch_optional(&mut *transaction).await.map_err(|_| "query_failed")?;
  if context.is_none() {
    return Err("context_not_found");
  }
  sqlx::query("DELETE FROM context_participants WHERE context_id = ?")
    .bind(context_id).execute(&mut *transaction).await.map_err(|_| "query_failed")?;
  let inserted = sqlx::query("INSERT INTO context_participants (context_id, participant_id) SELECT ?, p.id FROM JSON_TABLE(?, '$[*]' COLUMNS (id BIGINT PATH '$')) selected JOIN participants p ON p.id = selected.id")
    .bind(context_id).bind(json!(participant_ids).to_string())
    .execute(&mut *transaction).await.map_err(|_| "query_failed")?;
  if inserted.rows_affected() != participant_ids.len() as u64 {
    return Err("participant_not_found");
  }
  transaction.commit().await.map_err(|_| "query_failed")
}

async fn save_meeting(connection: &mut MySqlConnection, mut meeting: Meeting, notes: Option<Value>) -> Result<i64, &'static str> {
  if notes.as_ref().is_some_and(|notes| !notes.pointer("/document/children").is_some_and(Value::is_array)) {
    return Err("invalid_request");
  }
  let participant_ids = meeting.people.take().map(|people| {
    let mut ids: Vec<i64> = people.into_iter().map(|person| person.id).collect();
    ids.sort_unstable();
    ids.dedup();
    ids
  });
  let mut transaction = connection.begin().await.map_err(|_| "query_failed")?;
  let ids_json = participant_ids.as_ref().map(|ids| json!(ids).to_string());
  if let (Some(ids), Some(ids_json)) = (&participant_ids, &ids_json) {
    let names: Vec<String> = sqlx::query_scalar("SELECT p.name FROM participants p JOIN JSON_TABLE(?, '$[*]' COLUMNS (id BIGINT PATH '$')) selected ON selected.id = p.id ORDER BY p.name, p.id")
      .bind(ids_json).fetch_all(&mut *transaction).await.map_err(|_| "query_failed")?;
    if names.len() != ids.len() {
      return Err("participant_not_found");
    }
    meeting.participants = names.join("; ");
  }
  let id = save(&mut transaction, meeting).await?;
  if let Some(ids_json) = ids_json {
    sqlx::query("DELETE FROM meeting_participants WHERE meeting_id = ?")
      .bind(id).execute(&mut *transaction).await.map_err(|_| "query_failed")?;
    sqlx::query("INSERT INTO meeting_participants (meeting_id, participant_id) SELECT ?, selected.id FROM JSON_TABLE(?, '$[*]' COLUMNS (id BIGINT PATH '$')) selected")
      .bind(id).bind(ids_json).execute(&mut *transaction).await.map_err(|_| "query_failed")?;
  }
  if let Some(notes) = notes {
    sqlx::query("INSERT INTO meeting_notes (meeting_id, document) VALUES (?, ?) AS incoming ON DUPLICATE KEY UPDATE document = incoming.document")
      .bind(id).bind(notes.to_string()).execute(&mut *transaction).await.map_err(|_| "query_failed")?;
  }
  transaction.commit().await.map_err(|_| "query_failed")?;
  Ok(id)
}

async fn save(connection: &mut MySqlConnection, meeting: Meeting) -> Result<i64, &'static str> {
  let title = meeting.title.trim();
  if title.is_empty() || NaiveDate::parse_from_str(&meeting.meeting_date, "%Y-%m-%d").is_err() {
    return Err("invalid_request");
  }

  let sql = if meeting.id.is_some() {
    "UPDATE meetings SET context_id = ?, meeting_date = ?, title = ?, project = ?, area = ?, meeting_type = ?, participants = ?, duration_minutes = ?, summary = ?, status = ?, follow_up = ? WHERE id = ?"
  } else {
    "INSERT INTO meetings (context_id, meeting_date, title, project, area, meeting_type, participants, duration_minutes, summary, status, follow_up) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
  };
  let query = sqlx::query(sql)
    .bind(meeting.context_id)
    .bind(meeting.meeting_date)
    .bind(title)
    .bind(meeting.project)
    .bind(meeting.area)
    .bind(meeting.meeting_type)
    .bind(meeting.participants)
    .bind(meeting.duration_minutes)
    .bind(meeting.summary)
    .bind(meeting.status)
    .bind(meeting.follow_up);

  if let Some(id) = meeting.id {
    let result = query.bind(id).execute(connection).await.map_err(context_error)?;
    if result.rows_affected() == 0 {
      return Err("not_found");
    }
    return Ok(id);
  }

  let result = query.execute(connection).await.map_err(context_error)?;
  result.last_insert_id().try_into().map_err(|_| "query_failed")
}
