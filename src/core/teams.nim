## Teams Webhook Client
##
## Builds Adaptive Card messages and sends them to a Microsoft Teams
## incoming webhook URL. Used for delivering daily alert reports.
##
## The card format follows the Adaptive Card 1.4 schema wrapped in the
## Teams ``message`` envelope. The webhook URL is expected to be a
## standard Teams Incoming Webhook connector URL.
##
## Configuration:
##   Set the ``TEAMS_WEBHOOK_URL`` environment variable to your Teams
##   webhook URL. When empty, ``sendTeamsMessage`` returns ``false``
##   with a warning to stderr.

import std/[httpclient, json, strformat]


proc buildAdaptiveCard*(reportDate: string, totalAlerts, firingCount,
    resolvedCount: int, topAlerts: JsonNode): JsonNode =
  ## Build a Teams Adaptive Card for the daily alert report.
  ##
  ## The card contains:
  ## - Title with report date
  ## - Summary stats (total, firing, resolved)
  ## - Top alerts breakdown by name
  var factsArr = newJArray()
  factsArr.add(%*{"title": "Total Alerts", "value": $totalAlerts})
  factsArr.add(%*{"title": "Firing", "value": $firingCount})
  factsArr.add(%*{"title": "Resolved", "value": $resolvedCount})

  var bodyArr = newJArray()
  bodyArr.add(%*{
    "type": "TextBlock",
    "size": "Large",
    "weight": "Bolder",
    "text": fmt"Daily Alert Report - {reportDate}"
  })
  bodyArr.add(%*{
    "type": "FactSet",
    "facts": factsArr
  })

  # Add top alerts breakdown
  if topAlerts.len > 0:
    bodyArr.add(%*{
      "type": "TextBlock",
      "weight": "Bolder",
      "text": "Top Alerts by Name",
      "spacing": "Medium"
    })
    var alertFacts = newJArray()
    for name, count in topAlerts.pairs:
      alertFacts.add(%*{"title": name, "value": count.getStr($count.getInt())})
    bodyArr.add(%*{
      "type": "FactSet",
      "facts": alertFacts
    })

  # Wrap in Teams Adaptive Card message format
  %*{
    "type": "message",
    "attachments": [{
      "contentType": "application/vnd.microsoft.card.adaptive",
      "contentUrl": newJNull(),
      "content": {
        "$schema": "http://adaptivecards.io/schemas/adaptive-card.json",
        "type": "AdaptiveCard",
        "version": "1.4",
        "body": bodyArr
      }
    }]
  }


proc sendTeamsMessage*(webhookUrl: string, card: JsonNode): bool =
  ## Send an Adaptive Card to a Teams incoming webhook.
  ## Returns true if the message was sent successfully.
  if webhookUrl.len == 0:
    stderr.writeLine("Teams webhook URL not configured")
    return false

  try:
    let client = newHttpClient()
    defer: client.close()
    client.headers = newHttpHeaders([("Content-Type", "application/json")])
    let response = client.post(webhookUrl, body = $card)
    let success = response.code == Http200 or response.code == Http202
    if not success:
      stderr.writeLine(fmt"Teams webhook failed: {response.status}")
    return success
  except CatchableError as e:
    stderr.writeLine("Teams webhook error: " & e.msg)
    return false
