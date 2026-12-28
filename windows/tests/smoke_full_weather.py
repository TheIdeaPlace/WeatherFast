"""Quick check of the built WeatherFast.exe: is the forecast really from today?

Starts the app with a throwaway settings folder, opens Full Weather with the
keyboard, and reads the lists through UI Automation, which is what a screen
reader is given. The Windows build workflow runs it on every
build. It needs Windows, a desktop and the internet, so the unit test run
doesn't pick it up (its name doesn't start with "test").

    python smoke_full_weather.py path\\to\\WeatherFast.exe
    python smoke_full_weather.py path\\to\\WeatherFast.exe --expect-old-bug

The second form is for 3.2.2 and earlier: it passes only if the forecast starts
in the past, which shows that this check would have caught it.
"""

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

# Honolulu and Kiritimati are 24 hours apart, so at any moment at least one of
# them has a different date from UTC, which is what the runner's clock uses.
DATE_CITIES = {
    "Honolulu, Hawaii, United States": (21.3069, -157.8583, "Pacific/Honolulu"),
    "Kiritimati, Kiribati": (1.8721, -157.4278, "Pacific/Kiritimati"),
}
# Whichever is nearest 1 PM gives sunlight values that can't be midnight's zero.
SUN_CITIES = {
    "Honolulu, Hawaii, United States": DATE_CITIES["Honolulu, Hawaii, United States"],
    "Quito, Ecuador": (-0.1807, -78.4678, "America/Guayaquil"),
    "Nairobi, Kenya": (-1.2921, 36.8219, "Africa/Nairobi"),
    "Colombo, Sri Lanka": (6.9271, 79.8612, "Asia/Colombo"),
    "Singapore": (1.3521, 103.8198, "Asia/Singapore"),
    "Sydney, New South Wales, Australia": (-33.8688, 151.2093, "Australia/Sydney"),
    "Kiritimati, Kiribati": DATE_CITIES["Kiritimati, Kiribati"],
}
DAYS_AHEAD = 16
HEADING = re.compile(r"^[A-Z' ]+$")
DAY_LINE = re.compile(r"^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun) [A-Z][a-z]{2} \d\d: ")


def day_name(day):
    return day.strftime("%a %b %d")


def section(lines, name):
    """The rows after a heading, up to the next heading or the credit line."""
    if name not in lines:
        return []
    rows = []
    for line in lines[lines.index(name) + 1:]:
        if HEADING.match(line) or line.startswith("Data by "):
            break
        rows.append(line)
    return rows


def number_in(lines, label):
    for line in lines:
        m = re.match(rf"\s*{re.escape(label)}: (-?[\d.]+)", line)
        if m:
            return float(m.group(1))
    return None


def nearest_to_one_pm(cities, now):
    def gap(name):
        local = now.astimezone(ZoneInfo(cities[name][2]))
        return abs(local.hour * 60 + local.minute - 13 * 60)
    return min(cities, key=gap)


def sunlight(lat, lon):
    """(reading time, this hour's values, midnight's values), asked separately."""
    query = urllib.parse.urlencode({
        "latitude": lat, "longitude": lon, "timezone": "auto", "forecast_days": 1,
        "current": "temperature_2m", "hourly": "uv_index,shortwave_radiation"})
    with urllib.request.urlopen(f"https://api.open-meteo.com/v1/forecast?{query}",
                                timeout=30) as resp:
        data = json.load(resp)
    reading, hourly = data["current"]["time"], data["hourly"]
    i = hourly["time"].index(reading[:13] + ":00")
    keys = ("uv_index", "shortwave_radiation")
    return reading, [hourly[k][i] for k in keys], [hourly[k][0] for k in keys]


class Results:
    def __init__(self):
        self.failed = []
        self.lines = []

    def say(self, text):
        print(text, flush=True)
        self.lines.append(text)

    def check(self, ok, text):
        self.say(f"{'PASS' if ok else 'FAIL'}: {text}")
        if not ok:
            self.failed.append(text)
        return ok


class App:
    """WeatherFast, driven by keyboard and read by UI Automation."""

    def __init__(self, exe, cities, config):
        from pywinauto import Desktop, keyboard
        self.desktop, self.keyboard = Desktop(backend="uia"), keyboard
        self.names = list(cities)
        self.appdata = tempfile.mkdtemp(prefix="weatherfast-smoke-")
        folder = os.path.join(self.appdata, "WeatherFast")
        os.makedirs(folder)
        for name, content in (("city.json", {n: [c[0], c[1]] for n, c in cities.items()}),
                              ("config.json", config)):
            with open(os.path.join(folder, name), "w", encoding="utf-8") as f:
                json.dump(content, f)
        self.process = subprocess.Popen([exe], env={**os.environ, "APPDATA": self.appdata})
        self.main = self.window(r"My Cities - WeatherFast", 60)

    def window(self, title, timeout=30):
        """This app's visible window whose whole title matches, by its handle."""
        import win32gui
        import win32process
        found = []

        def look(handle, _):
            if (win32gui.IsWindowVisible(handle)
                    and win32process.GetWindowThreadProcessId(handle)[1] == self.process.pid
                    and re.fullmatch(title, win32gui.GetWindowText(handle))):
                found.append(handle)
            return True

        self.wait(lambda: win32gui.EnumWindows(look, None) or found, timeout,
                  f"a window titled {title}")
        return self.desktop.window(handle=found[0]).wrapper_object()

    def wait(self, ready, timeout, what):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if self.process.poll() is not None:
                raise RuntimeError(f"WeatherFast closed (code {self.process.returncode})")
            result = ready()
            if result:
                return result
            time.sleep(0.25)
        raise RuntimeError(f"Waited {timeout} seconds for {what}")

    def press(self, window, keys):
        window.set_focus()
        self.keyboard.send_keys(keys, pause=0.05)

    def read(self, window, list_name):
        """Every row of a named list, as UI Automation gives it."""
        for box in window.descendants(control_type="List"):
            if box.element_info.name == list_name:
                return [row.element_info.name
                        for row in box.children(control_type="ListItem")]
        return []

    def read_when(self, window, list_name, ready, timeout, what):
        return self.wait(lambda: (lambda rows: rows if rows and ready(rows) else None)(
            self.read(window, list_name)), timeout, what)

    def open_full_weather(self, city):
        self.press(self.main, "{HOME}" + "{DOWN}" * self.names.index(city) + "{ENTER}")
        self.window(re.escape(f"{city} - Full Weather - WeatherFast"))
        for attempt in range(4):
            rows = self.read_when(
                self.main, "Weather report",
                lambda r: any(x.startswith(("Data by ", "Error:")) for x in r), 60,
                f"{city}'s report")
            errors = [r for r in rows if r.startswith("Error:")]
            if not errors:
                return rows
            print(f"  {errors[0]} Trying again.", flush=True)
            time.sleep(20)
            self.press(self.main, "{F5}")
            time.sleep(5)
        raise RuntimeError(f"No weather for {city}")

    def press_button(self, window, name):
        for button in window.descendants(control_type="Button"):
            if button.element_info.name == name:
                button.invoke()
                return
        raise RuntimeError(f"No {name} button")

    def close(self):
        self.process.kill()


def check_forecast_days(app, results, city, zone):
    before = datetime.now(ZoneInfo(zone)).date()
    lines = app.open_full_weather(city)
    if datetime.now(ZoneInfo(zone)).date() != before:  # midnight passed meanwhile
        app.press(app.main, "{ESC}")
        return check_forecast_days(app, results, city, zone)
    today = before
    daily = [r for r in section(lines, "DAILY") if DAY_LINE.match(r)]
    utc = datetime.now(timezone.utc).date()
    results.say(f"\n{city}. Today there is {day_name(today)}; on this PC it's {day_name(utc)} UTC.")
    if not results.check(bool(daily), "Full Weather lists a daily forecast"):
        results.say("\n".join(f"    {r}" for r in lines))
        return False
    results.say(f"  First day: {daily[0]}")
    results.say(f"  Second day: {daily[1] if len(daily) > 1 else 'none'}")
    results.say(f"  Last day: {daily[-1]}")
    starts_today = results.check(daily[0].startswith(day_name(today) + ":"),
                                 "the daily forecast starts today")
    expected = [day_name(today + timedelta(days=n)) for n in range(DAYS_AHEAD)]
    results.check([r.split(":")[0] for r in daily] == expected,
                  f"it's {DAYS_AHEAD} days in order, with none in the past ({len(daily)} listed)")

    for back in range(1, 8):
        app.press_button(app.main, "Prev Day")
        day = today - timedelta(days=back)
        label = f"-{back} day" + ("s" if back > 1 else "")
        rows = app.read_when(app.main, "Weather report", lambda r: f"{day} ({label})" in r,
                             10, f"Prev Day to show {day}")
        if back in (1, 7):
            summary = section(rows, "SUMMARY")
            hours = section(rows, "HOURLY")
            results.say(f"  Prev Day {back}: {summary[0] if summary else 'no summary'}")
            results.check(bool(summary) and summary[0].startswith(day_name(day) + ":")
                          and "High" in summary[0] and len(hours) == 24,
                          f"Prev Day goes back to {day_name(day)}, with 24 hours")
    app.press_button(app.main, "Today")
    app.read_when(app.main, "Weather report", lambda r: "DAILY" in r, 10, "Today to come back")
    app.press(app.main, "{ESC}")
    app.window("My Cities - WeatherFast")
    return starts_today


def check_this_hour(app, results, city, lat, lon):
    lines = app.open_full_weather(city)
    reading, now, midnight = sunlight(lat, lon)
    results.say(f"\n{city}. The latest reading there is from {reading[11:]}.")
    if reading.endswith(":00"):
        results.say("  It's exactly on the hour, when even the old code got this right.")
    results.say(f"  Open-Meteo, this hour: UV {now[0]}, sunlight {now[1]}. "
                f"At midnight: UV {midnight[0]}, sunlight {midnight[1]}.")
    uv = number_in(lines, "UV Index")
    results.say(f"  Full Weather: UV Index: {uv}")
    results.check(uv is not None and uv > 0 and abs(uv - now[0]) < 0.06,
                  "Full Weather's UV Index is this hour's")

    app.press(app.main, "%wd")  # Alt+W, D: Weather menu, My Data
    dialog = app.window(re.escape(f"My Data - {city}"))
    rows = app.read_when(dialog, "My data", lambda r: r[0] != "Loading...", 60, "My Data")
    results.say("  My Data: " + "; ".join(r.strip() for r in rows))
    for label, want in (("UV Index", now[0]), ("Shortwave Radiation", now[1])):
        got = number_in(rows, label)
        results.check(got is not None and got > 0 and abs(got - want) < 0.06,
                      f"My Data's {label} is this hour's, not midnight's")
    app.press(dialog, "{ESC}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("exe")
    parser.add_argument("--expect-old-bug", action="store_true")
    args = parser.parse_args()

    sunny = nearest_to_one_pm(SUN_CITIES, datetime.now(timezone.utc))
    cities = {**DATE_CITIES, sunny: SUN_CITIES[sunny]}
    config = {"current": {"uv_index": True},
              "options": {"auto_check_updates": False,
                          "mydata_selection": ["uv_index", "shortwave_radiation"]}}
    results = Results()
    app = App(os.path.abspath(args.exe), cities, config)
    try:
        started = [check_forecast_days(app, results, city, DATE_CITIES[city][2])
                   for city in DATE_CITIES]
        check_this_hour(app, results, sunny, *SUN_CITIES[sunny][:2])
    finally:
        app.close()

    if args.expect_old_bug:
        ok = not any(started)
        results.say("\nThe old bug is there, so this check catches it." if ok
                    else "\nThe old bug didn't show, so this check proves nothing.")
    else:
        ok = not results.failed
        results.say("\nEverything passed." if ok else f"\n{len(results.failed)} checks failed.")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as f:
            f.write("```\n" + "\n".join(results.lines).strip() + "\n```\n")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
