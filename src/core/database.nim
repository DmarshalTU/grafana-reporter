## SQLite Database Operations
##
## Manages storage of Grafana alerts and generated reports.
## Two tables with different lifecycles:
## - alerts: temporary storage, deleted after report generation
## - reports: permanent storage, compact summary data

import std/[json, options, strutils, times]
import db_connector/db_sqlite

type
  AlertRow* = object
    id*: int64
    receivedAt*: string
    status*: string
    alertName*: string
    instance*: string
    labelsJson*: string
    annotationsJson*: string
    startsAt*: string
    endsAt*: string
    fingerprint*: string
    generatorUrl*: string
    valuesJson*: string

  ReportRow* = object
    id*: int64
    reportDate*: string
    totalAlerts*: int
    firingCount*: int
    resolvedCount*: int
    topAlertsJson*: string
    reportText*: string
    generatedAt*: string
    sentToTeams*: bool
    sentAt*: string

  Database* = ref object
    conn*: DbConn


proc initDatabase*(dbPath: string): Database =
  ## Initialize the SQLite database and create tables if they don't exist.
  ## Enables WAL mode for concurrent read access.
  let conn = open(dbPath, "", "", "")

  conn.exec(sql"PRAGMA journal_mode=WAL")

  conn.exec(sql"""
    CREATE TABLE IF NOT EXISTS alerts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      received_at TEXT NOT NULL,
      status TEXT NOT NULL,
      alert_name TEXT NOT NULL,
      instance TEXT DEFAULT '',
      labels_json TEXT DEFAULT '{}',
      annotations_json TEXT DEFAULT '{}',
      starts_at TEXT DEFAULT '',
      ends_at TEXT DEFAULT '',
      fingerprint TEXT DEFAULT '',
      generator_url TEXT DEFAULT '',
      values_json TEXT DEFAULT '{}'
    )
  """)

  conn.exec(sql"""
    CREATE TABLE IF NOT EXISTS reports (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      report_date TEXT NOT NULL UNIQUE,
      total_alerts INTEGER DEFAULT 0,
      firing_count INTEGER DEFAULT 0,
      resolved_count INTEGER DEFAULT 0,
      top_alerts_json TEXT DEFAULT '{}',
      report_text TEXT DEFAULT '',
      generated_at TEXT NOT NULL,
      sent_to_teams INTEGER DEFAULT 0,
      sent_at TEXT DEFAULT ''
    )
  """)

  conn.exec(sql"CREATE INDEX IF NOT EXISTS idx_alerts_received ON alerts(received_at)")

  result = Database(conn: conn)


proc insertAlert*(db: Database, status, alertName, instance, labelsJson,
    annotationsJson, startsAt, endsAt, fingerprint, generatorUrl,
    valuesJson: string) =
  ## Insert a single alert into the temporary alerts table.
  let receivedAt = now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
  db.conn.exec(sql"""
    INSERT INTO alerts (received_at, status, alert_name, instance, labels_json,
      annotations_json, starts_at, ends_at, fingerprint, generator_url, values_json)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
  """, receivedAt, status, alertName, instance, labelsJson, annotationsJson,
    startsAt, endsAt, fingerprint, generatorUrl, valuesJson)


proc queryAlertsByDate*(db: Database, date: string): seq[AlertRow] =
  ## Query all alerts for a given date (YYYY-MM-DD format).
  let datePattern = date & "%"
  let rows = db.conn.getAllRows(sql"""
    SELECT id, received_at, status, alert_name, instance, labels_json,
      annotations_json, starts_at, ends_at, fingerprint, generator_url, values_json
    FROM alerts WHERE received_at LIKE ? ORDER BY received_at ASC
  """, datePattern)

  for row in rows:
    result.add(AlertRow(
      id: parseBiggestInt(row[0]),
      receivedAt: row[1],
      status: row[2],
      alertName: row[3],
      instance: row[4],
      labelsJson: row[5],
      annotationsJson: row[6],
      startsAt: row[7],
      endsAt: row[8],
      fingerprint: row[9],
      generatorUrl: row[10],
      valuesJson: row[11]
    ))


proc getAlertStats*(db: Database, date: string): JsonNode =
  ## Get alert statistics for a given date: total, firing, resolved, top alerts.
  let datePattern = date & "%"

  let totalRow = db.conn.getRow(
    sql"SELECT COUNT(*) FROM alerts WHERE received_at LIKE ?", datePattern)
  let firingRow = db.conn.getRow(
    sql"SELECT COUNT(*) FROM alerts WHERE received_at LIKE ? AND status = 'firing'",
    datePattern)
  let resolvedRow = db.conn.getRow(
    sql"SELECT COUNT(*) FROM alerts WHERE received_at LIKE ? AND status = 'resolved'",
    datePattern)

  let topRows = db.conn.getAllRows(sql"""
    SELECT alert_name, COUNT(*) as cnt FROM alerts
    WHERE received_at LIKE ? GROUP BY alert_name ORDER BY cnt DESC LIMIT 20
  """, datePattern)

  var topAlerts = newJObject()
  for row in topRows:
    topAlerts[row[0]] = %parseInt(row[1])

  %*{
    "total": parseInt(totalRow[0]),
    "firing": parseInt(firingRow[0]),
    "resolved": parseInt(resolvedRow[0]),
    "top_alerts": topAlerts
  }


proc insertReport*(db: Database, reportDate: string, totalAlerts, firingCount,
    resolvedCount: int, topAlertsJson, reportText: string,
    sentToTeams: bool) =
  ## Save a generated report to the permanent reports table.
  let generatedAt = now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
  let sentAt = if sentToTeams: generatedAt else: ""
  let sentFlag = if sentToTeams: "1" else: "0"
  db.conn.exec(sql"""
    INSERT OR REPLACE INTO reports (report_date, total_alerts, firing_count,
      resolved_count, top_alerts_json, report_text, generated_at, sent_to_teams, sent_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
  """, reportDate, $totalAlerts, $firingCount, $resolvedCount, topAlertsJson,
    reportText, generatedAt, sentFlag, sentAt)


proc updateReportSent*(db: Database, reportDate: string) =
  ## Mark a report as sent to Teams.
  let sentAt = now().utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")
  db.conn.exec(sql"""
    UPDATE reports SET sent_to_teams = 1, sent_at = ? WHERE report_date = ?
  """, sentAt, reportDate)


proc deleteAlertsByDate*(db: Database, date: string) =
  ## Delete all alerts for a given date (cleanup after report generation).
  db.conn.exec(sql"DELETE FROM alerts WHERE received_at LIKE ?", date & "%")


proc getReport*(db: Database, date: string): Option[ReportRow] =
  ## Retrieve a stored report by date.
  let row = db.conn.getRow(sql"""
    SELECT id, report_date, total_alerts, firing_count, resolved_count,
      top_alerts_json, report_text, generated_at, sent_to_teams, sent_at
    FROM reports WHERE report_date = ?
  """, date)

  if row[0].len > 0:
    some(ReportRow(
      id: parseBiggestInt(row[0]),
      reportDate: row[1],
      totalAlerts: parseInt(row[2]),
      firingCount: parseInt(row[3]),
      resolvedCount: parseInt(row[4]),
      topAlertsJson: row[5],
      reportText: row[6],
      generatedAt: row[7],
      sentToTeams: row[8] == "1",
      sentAt: row[9]
    ))
  else:
    none(ReportRow)


proc closeDatabase*(db: Database) =
  db.conn.close()
