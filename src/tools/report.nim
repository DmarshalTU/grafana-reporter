## Report Tools
##
## MCP tools for generating and sending daily alert reports.
##
## Registered tools:
##   ``generate_report`` - Generate a report for a given date, save it
##     to the database, and clean up source alerts. Does NOT send to
##     Teams. Useful for dry-run or archival.
##   ``send_report`` - Generate a report AND send it to the configured
##     Teams webhook. Requires ``TEAMS_WEBHOOK_URL`` to be set.

import std/[json, times, os]
import registry
import ../core/[protocol, database, report_gen]


proc registerReport*(reg: ToolRegistry, db: Database) =
  ## Register generate_report and send_report tools.

  # --- generate_report tool ---
  let genTool = MCPTool(
    name: "generate_report",
    description: "Generate a daily alert report for a given date. Saves the report to the database and cleans up source alerts. Does NOT send to Teams.",
    inputSchema: %*{
      "type": "object",
      "properties": {
        "date": {
          "type": "string",
          "description": "Date in YYYY-MM-DD format (defaults to today)"
        }
      }
    }
  )

  proc genHandler(args: JsonNode): JsonNode {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let date = args{"date"}.getStr(now().utc.format("yyyy-MM-dd"))
      let report = generateAndSendReport(db, "", date)
      return %*{
        "date": date,
        "report": report,
        "sent_to_teams": false
      }

  reg.register(genTool, genHandler)

  # --- send_report tool ---
  let sendTool = MCPTool(
    name: "send_report",
    description: "Generate a daily alert report and send it to Teams. Saves the report, sends to the configured Teams webhook, and cleans up source alerts.",
    inputSchema: %*{
      "type": "object",
      "properties": {
        "date": {
          "type": "string",
          "description": "Date in YYYY-MM-DD format (defaults to today)"
        }
      }
    }
  )

  proc sendHandler(args: JsonNode): JsonNode {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let date = args{"date"}.getStr(now().utc.format("yyyy-MM-dd"))
      let teamsUrl = getEnv("TEAMS_WEBHOOK_URL", "")
      if teamsUrl.len == 0:
        raise newException(ToolError, "TEAMS_WEBHOOK_URL environment variable not configured")
      let report = generateAndSendReport(db, teamsUrl, date)
      return %*{
        "date": date,
        "report": report,
        "sent_to_teams": true
      }

  reg.register(sendTool, sendHandler)
