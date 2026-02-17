## Daily Report Scheduler
##
## Asynchronous timer that runs inside the HTTP event loop and triggers
## daily report generation at a configured time (``REPORT_SCHEDULE_TIME``).
##
## The scheduler polls every ``SchedulerPollIntervalMs`` milliseconds
## to check whether the current wall-clock time has passed the configured
## schedule time. It only fires once per calendar day by tracking the
## last report date.

import std/[asyncdispatch, times, strutils]
import database, report_gen

const
  SchedulerPollIntervalMs = 60_000  ## Poll interval in milliseconds (60 s)


proc startScheduler*(db: Database, teamsUrl: string,
    scheduleTime: string) {.async.} =
  ## Start the daily report scheduler.
  ##
  ## Runs indefinitely, checking every ``SchedulerPollIntervalMs``
  ## milliseconds if the current time matches or exceeds the configured
  ## schedule time. Only fires once per day (tracks the last report date
  ## to avoid duplicates).
  ##
  ## Parameters:
  ##   db           - Database instance for reading alerts / writing reports
  ##   teamsUrl     - Microsoft Teams webhook URL (empty string to skip sending)
  ##   scheduleTime - Trigger time in ``HH:mm`` format (e.g. ``"18:00"``)
  stderr.writeLine("Scheduler started (report time: " & scheduleTime & ")")

  var lastReportDate = ""

  while true:
    await sleepAsync(SchedulerPollIntervalMs)

    let currentNow = now()
    let currentTime = currentNow.format("HH:mm")
    let currentDate = currentNow.format("yyyy-MM-dd")

    if currentTime >= scheduleTime and lastReportDate != currentDate:
      stderr.writeLine("Scheduler triggered report for " & currentDate)
      try:
        discard generateAndSendReport(db, teamsUrl, currentDate)
        lastReportDate = currentDate
      except CatchableError as e:
        stderr.writeLine("Scheduler report error: " & e.msg)
