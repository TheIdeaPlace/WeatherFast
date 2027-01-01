"""The DETAILED FORECAST block of the Full Weather report. No wx, so it can be tested."""

HEADING = "DETAILED FORECAST"

# What pressing Enter on a row does
RETRY = "detailed-forecast-retry"
SHOW_WEEK = "detailed-forecast-show-week"
SHOW_LESS = "detailed-forecast-show-less"
ACTIONS = (RETRY, SHOW_WEEK, SHOW_LESS)

# Periods shown before the whole week: today and tonight, or tonight and tomorrow
SHORT_COUNT = 2


def section_lines(state, forecast=None, message="", unit="F", distance="mi",
                  show_week=False, now=None):
    """``(lines, row_actions)``, where ``row_actions`` maps an index within
    ``lines`` to what Enter does there.

    ``state`` is "off" (no section), "loading", "error" (``message`` is the
    reason), "none" (``message`` says there's no forecast here) or "ok".
    """
    if state == "off":
        return [], {}
    lines, actions = [HEADING], {}
    periods = forecast.current_periods(now) if state == "ok" else []
    if state == "loading":
        lines.append("Loading the detailed forecast...")
    elif state == "none":
        lines.append(message)
    elif not periods:  # failed, or every day in it is over
        lines.append("Couldn't load the detailed forecast.")
        if message:
            lines.append(f"Reason: {message}")
        actions[len(lines)] = RETRY
        lines.append("Press Enter here to try again.")
    else:
        lines.append(forecast.source_line(unit, distance, now))
        shown = periods if show_week else periods[:SHORT_COUNT]
        lines.extend(p.line(unit) for p in shown)
        if len(periods) > SHORT_COUNT:
            actions[len(lines)] = SHOW_LESS if show_week else SHOW_WEEK
            lines.append("Press Enter here to show less." if show_week
                         else "Press Enter here to show the whole week.")
    lines.append("")
    return lines, actions
