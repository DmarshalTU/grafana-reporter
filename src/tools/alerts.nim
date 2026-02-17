## Alerts Tool
##
## MCP tool for querying stored Grafana alerts by date.
## Allows AI agents to inspect what alerts have been received.
##
## Registered tool:
##   ``list_alerts`` - Returns alert details (status, name, instance,
##   timestamps, labels) for a given date. Defaults to today when no
##   date parameter is supplied.

import std/[json, times]
import registry
import ../core/[protocol, database]


proc registerAlerts*(reg: ToolRegistry, db: Database) =
  ## Register the list_alerts tool with the tool registry.
  let tool = MCPTool(
    name: "list_alerts",
    description: "List Grafana alerts stored for a given date. Returns alert details including status, name, instance, and timestamps.",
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

  proc handler(args: JsonNode): JsonNode {.closure, gcsafe.} =
    {.cast(gcsafe).}:
      let date = args{"date"}.getStr(now().utc.format("yyyy-MM-dd"))
      let alerts = db.queryAlertsByDate(date)

      var arr = newJArray()
      for a in alerts:
        arr.add(%*{
          "id": a.id,
          "received_at": a.receivedAt,
          "status": a.status,
          "alert_name": a.alertName,
          "instance": a.instance,
          "labels": parseJson(a.labelsJson),
          "annotations": parseJson(a.annotationsJson),
          "starts_at": a.startsAt,
          "ends_at": a.endsAt,
          "fingerprint": a.fingerprint
        })

      return %*{
        "date": date,
        "count": alerts.len,
        "alerts": arr
      }

  reg.register(tool, handler)
