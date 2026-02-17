## Report Generator
##
## Generates daily alert reports from stored alerts, saves them to the
## reports table, optionally sends to Teams, and cleans up source alerts.
## Used by both the scheduler (automatic) and MCP tools (on-demand).

import std/[json, strformat]
import database, teams


proc generateReport*(db: Database, date: string): tuple[text: string, stats: JsonNode] =
  ## Generate a report for the given date without sending or cleaning up.
  ## Returns the report text and stats JSON.
  let stats = db.getAlertStats(date)
  let total = stats["total"].getInt()
  let firing = stats["firing"].getInt()
  let resolved = stats["resolved"].getInt()
  let topAlerts = stats["top_alerts"]

  var report = fmt"Daily Alert Report for {date}" & "\n"
  report &= fmt"Total: {total} | Firing: {firing} | Resolved: {resolved}" & "\n"

  if topAlerts.len > 0:
    report &= "\nTop Alerts:\n"
    for name, count in topAlerts.pairs:
      report &= fmt"  {name}: {count}" & "\n"

  result = (text: report, stats: stats)


proc generateAndSendReport*(db: Database, teamsUrl: string, date: string): string =
  ## Full report lifecycle: generate, save, send to Teams, cleanup source alerts.
  ##
  ## 1. Query day's alerts and build summary stats
  ## 2. Save report to reports table
  ## 3. Send Adaptive Card to Teams (if webhook URL configured)
  ## 4. Delete source alerts for the day
  ##
  ## Returns the report text.
  let (report, stats) = generateReport(db, date)
  let total = stats["total"].getInt()
  let firing = stats["firing"].getInt()
  let resolved = stats["resolved"].getInt()
  let topAlerts = stats["top_alerts"]

  if total == 0:
    stderr.writeLine("No alerts found for " & date & ", skipping report")
    return report

  # Save report to DB
  let topAlertsStr = $topAlerts
  let sentToTeams = teamsUrl.len > 0
  db.insertReport(date, total, firing, resolved, topAlertsStr, report,
    sentToTeams = false)

  # Send to Teams
  if teamsUrl.len > 0:
    let card = buildAdaptiveCard(date, total, firing, resolved, topAlerts)
    let sent = sendTeamsMessage(teamsUrl, card)
    if sent:
      db.updateReportSent(date)
      stderr.writeLine("Report sent to Teams for " & date)
    else:
      stderr.writeLine("Failed to send report to Teams for " & date)

  # Delete source alerts
  db.deleteAlertsByDate(date)
  stderr.writeLine("Cleaned up " & $total & " alerts for " & date)

  return report
