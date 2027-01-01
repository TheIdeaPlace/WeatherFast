#!/usr/bin/env python3
"""Simulate WeatherFast iOS's Open-Meteo request patterns on the free API.

Replays what the iOS app sends for typical users (app opens, detail views,
Browse, Places of the World, Weather Around Me, Historical Weather, the
widget) in three versions:

  key-removed     today's code with the paid key removed (1 request at a time)
  key-removed-c5  the same, allowing 5 requests at a time (a one-line change)
  gated           key removed, at most 4 Open-Meteo requests in flight across the app
  proposed        gated, plus one batched fetch per open and batched Browse and Places

The free API refuses requests beyond about 5 in flight from one address
("Too many concurrent requests", HTTP 429), so each version also models the
app's retries: WeatherService.apiData retries a 429 after 0.5 s and 1.5 s;
Weather Around Me, the widget and Historical Weather don't retry today.

Each action is sent once, for real, to the free API. Every request's cost
comes from Open-Meteo's X-RateLimit-Cost header. Costs are deterministic, so
a user's day and month are the measured action costs times how often that
user does each action. Wall-clock time per action shows how the free servers
handle each version.

    python3 simulate.py                  # live run, paced under --budget calls a minute
    python3 simulate.py --dry-run        # cost formula only, no network

Results go to <output-root>/apibudget/run-<timestamp>/ (requests.csv,
actions.json, summary.md). Python standard library only.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import random
import sys
import threading
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
from datetime import date, datetime
from pathlib import Path
from typing import Optional
from urllib import error, parse, request

FORECAST = "https://api.open-meteo.com/v1/forecast"
ARCHIVE = "https://archive-api.open-meteo.com/v1/archive"
USER_AGENT = "WeatherFast-apibudget/1.0"
FREE_LIMITS = {"minute": 600, "hour": 5000, "day": 10000, "month": 300000}

# Variable lists copied from iOS WeatherService.swift, RegionalWeatherService.swift
# and WidgetWeatherFetcher.swift. Keep them in step with the app.
CURRENT = ("temperature_2m,relative_humidity_2m,apparent_temperature,is_day,precipitation,rain,"
           "showers,snowfall,weather_code,cloud_cover,pressure_msl,wind_speed_10m,"
           "wind_direction_10m,visibility,wind_gusts_10m,uv_index,dew_point_2m")
DAILY_FULL = ("temperature_2m_max,temperature_2m_min,apparent_temperature_max,apparent_temperature_min,"
              "sunrise,sunset,weather_code,precipitation_sum,rain_sum,snowfall_sum,"
              "precipitation_probability_max,uv_index_max,daylight_duration,sunshine_duration,"
              "wind_speed_10m_max,wind_direction_10m_dominant")
DAILY_LIGHT = "temperature_2m_max,temperature_2m_min,sunrise,sunset,weather_code,precipitation_sum"
HOURLY = ("temperature_2m,weather_code,precipitation,precipitation_probability,relative_humidity_2m,"
          "wind_speed_10m,wind_gusts_10m,uv_index,dew_point_2m,snowfall,cloud_cover")
BASIC_CURRENT = "temperature_2m,weather_code,cloud_cover,is_day,uv_index,wind_speed_10m,wind_direction_10m,pressure_msl"

PARAMS = {
    "full": {"current": CURRENT, "daily": DAILY_FULL, "hourly": HOURLY, "forecast_days": "16", "timezone": "auto"},
    "light": {"current": CURRENT, "daily": DAILY_LIGHT, "forecast_days": "3", "timezone": "auto"},
    "basic": {"current": BASIC_CURRENT, "daily": "temperature_2m_max,temperature_2m_min",
              "forecast_days": "1", "timezone": "auto"},
    "tile": {"current": "temperature_2m,weather_code", "timezone": "auto"},
    "daylight": {"daily": "daylight_duration", "past_days": "1", "forecast_days": "1", "timezone": "auto"},
    "widget": {"current": "temperature_2m,weather_code,is_day",
               "daily": "temperature_2m_max,temperature_2m_min,precipitation_probability_max,weather_code",
               "forecast_days": "5", "timezone": "auto"},
}
VARIABLE_KEYS = ("current", "hourly", "daily", "minutely_15")

@dataclass(frozen=True)
class Variant:
    concurrency: int          # WeatherService.maxConcurrentRequests
    gate: Optional[int]       # most Open-Meteo requests in flight across the app, or None
    batched: bool             # multi-location requests for opens, Browse, Places, Weather Around Me
    retry_everywhere: bool    # every path retries like apiData (not only WeatherService)


VARIANTS = {
    "key-removed": Variant(1, None, False, False),
    "key-removed-c5": Variant(5, None, False, False),
    "gated": Variant(5, 4, False, True),
    "proposed": Variant(5, 4, True, True),
}
APP_RETRY_WAITS = (0.5, 1.5)  # WeatherService.backoffNanoseconds
BATCH_SIZE = 50  # locations per multi-location request in the proposed version


@dataclass
class Req:
    base: str
    params: dict
    points: list  # [(lat, lon), ...]

    def url(self) -> str:
        q = dict(self.params)
        q["latitude"] = ",".join(f"{p[0]:.4f}" for p in self.points)
        q["longitude"] = ",".join(f"{p[1]:.4f}" for p in self.points)
        return self.base + "?" + parse.urlencode(q, safe=",")


@dataclass
class Result:
    status: int
    cost: float
    seconds: float
    remaining: Optional[float] = None
    attempts: int = 1
    first_status: Optional[int] = None
    reason: str = ""  # Open-Meteo's "reason" for a refusal, e.g. "Too many concurrent requests"


class AppClient:
    """How the app sends requests: an optional in-flight gate per Open-Meteo server (as
    OpenMeteo.gate(for:) in the app) and retries of 429 and 5xx. With `jitter`, each wait is
    stretched by up to a quarter at random, as OpenMeteo.backoffNanoseconds does."""

    def __init__(self, transport, gate: Optional[int], sleep=time.sleep, jitter: bool = False):
        self.transport, self.sleep, self.jitter = transport, sleep, jitter
        self.limit = gate
        self.gates = {}
        self.gates_lock = threading.Lock()

    def _gate(self, req: Req):
        if not self.limit:
            return None
        host = parse.urlsplit(req.base).hostname
        with self.gates_lock:
            return self.gates.setdefault(host, threading.Semaphore(self.limit))

    def get(self, req: Req, waits=()) -> Result:
        start = time.monotonic()
        first = None
        total_cost = 0.0
        gate = self._gate(req)
        for attempt in range(len(waits) + 1):
            if gate:
                with gate:
                    res = self.transport.get(req)
            else:
                res = self.transport.get(req)
            first = res.status if first is None else first
            total_cost += res.cost if res.status == 200 else 0.0
            # As OpenMeteo.isRetryable in the app: a 5xx, or a 429 that isn't a minute, hour or
            # day limit refusal.
            retryable = 500 <= res.status < 600 or (res.status == 429 and "limit exceeded" not in res.reason.lower())
            if not retryable or attempt == len(waits):
                break
            self.sleep(waits[attempt] * (random.uniform(1.0, 1.25) if self.jitter else 1.0))
        return Result(res.status, total_cost or res.cost, time.monotonic() - start, res.remaining,
                      attempt + 1, first, res.reason)


@dataclass
class Stage:
    """Requests sent with up to `concurrency` in flight. Stages of one action run side by side.
    `retries` are the waits before each retry of a refused request."""
    reqs: list
    concurrency: int
    retries: tuple = APP_RETRY_WAITS


def model_cost(req: Req) -> float:
    """Open-Meteo's documented weighting: each 10 variables and each 14 days count as one call, per location."""
    nvars = sum(len(req.params[k].split(",")) for k in VARIABLE_KEYS if k in req.params)
    if "start_date" in req.params:
        days = (date.fromisoformat(req.params["end_date"]) - date.fromisoformat(req.params["start_date"])).days + 1
    else:
        days = int(req.params.get("forecast_days", 7)) + int(req.params.get("past_days", 0))
    return max(1.0, nvars / 10) * max(1.0, days / 14) * len(req.points)


class ModelTransport:
    """No network: cost from the formula, zero time."""

    def get(self, req: Req) -> Result:
        return Result(200, model_cost(req), 0.0)


class LiveTransport:
    def __init__(self, timeout: float = 60):
        self.timeout = timeout

    def get(self, req: Req) -> Result:
        start = time.monotonic()
        rq = request.Request(req.url(), headers={"User-Agent": USER_AGENT})
        try:
            with request.urlopen(rq, timeout=self.timeout) as r:
                r.read()
                status, headers = r.status, r.headers
        except error.HTTPError as e:
            reason = ""
            try:
                reason = json.loads(e.read() or b"{}").get("reason", "")
            except ValueError:
                pass
            seconds = time.monotonic() - start
            cost = e.headers.get("X-RateLimit-Cost")
            return Result(e.code, float(cost) if cost else 0.0, seconds, None, reason=reason)
        except (error.URLError, TimeoutError, OSError):
            return Result(0, 0.0, time.monotonic() - start)
        seconds = time.monotonic() - start
        cost = headers.get("X-RateLimit-Cost")
        remaining = headers.get("X-RateLimit-Remaining")
        return Result(status, float(cost) if cost else model_cost(req), seconds,
                      float(remaining) if remaining else None)


def run_stage(client, stage: Stage) -> list:
    send = lambda r: client.get(r, stage.retries) if isinstance(client, AppClient) else client.get(r)
    if stage.concurrency <= 1:
        return [send(r) for r in stage.reqs]
    with ThreadPoolExecutor(max_workers=stage.concurrency) as ex:
        return list(ex.map(send, stage.reqs))


def run_action(transport, stages: list):
    """Runs an action's stages side by side. Returns (results per stage, wall seconds)."""
    start = time.monotonic()
    with ThreadPoolExecutor(max_workers=max(1, len(stages))) as ex:
        per_stage = list(ex.map(lambda s: run_stage(transport, s), stages))
    return per_stage, time.monotonic() - start


class Pacer:
    """Keeps this tool's own use under `budget` calls in any 60 seconds."""

    def __init__(self, budget: float, clock=time.monotonic, sleep=time.sleep):
        self.budget, self.clock, self.sleep = budget, clock, sleep
        self.window = deque()

    def wait_for(self, cost: float):
        while True:
            now = self.clock()
            while self.window and now - self.window[0][0] >= 60:
                self.window.popleft()
            used = sum(c for _, c in self.window)
            if not self.window or used + cost <= self.budget:
                return
            self.sleep(60 - (now - self.window[0][0]) + 0.5)

    def add(self, cost: float):
        self.window.append((self.clock(), cost))


def chunks(seq: list, n: int) -> list:
    return [seq[i:i + n] for i in range(0, len(seq), n)]


def ring(center, miles=50):
    """The 9 points Weather Around Me asks about: the city and 8 directions around it."""
    d = miles / 69.0
    lat, lon = center
    return [(lat, lon)] + [(lat + a * d, lon + b * d) for a, b in
                           [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]]


def action_stages(variant: str, action: str, data: dict) -> list:
    """What the app sends for one action, in one version. See the iOS code paths noted per action."""
    v = VARIANTS[variant]
    c = v.concurrency
    proposed = v.batched
    no_retry = APP_RETRY_WAITS if v.retry_everywhere else ()  # paths outside apiData
    cities = data["cities"]
    one = lambda kind, pts: Req(FORECAST, PARAMS[kind], pts)
    if action == "cold_open":
        # Today: refreshAllWeather light fetch (maxConcurrentRequests) while each list row's
        # .task upgrades to a full fetch (rows are not throttled). Proposed: one batched full fetch.
        if proposed:
            return [Stage([one("full", ch) for ch in chunks(cities, BATCH_SIZE)], c)]
        return [Stage([one("light", [p]) for p in cities], c),
                Stage([one("full", [p]) for p in cities], len(cities))]
    if action == "warm_open":
        # Back from the background after the 10-minute cache: only the light refresh runs.
        # Proposed: the same light refresh, batched.
        if proposed:
            return [Stage([one("light", ch) for ch in chunks(cities, BATCH_SIZE)], c)]
        return [Stage([one("light", [p]) for p in cities], c)]
    if action == "detail_open":
        # The daylight "more than yesterday" note when yesterday isn't cached. Same in every version.
        return [Stage([one("daylight", [cities[0]])], 1)]
    if action == "widget":
        return [Stage([one("widget", [cities[0]])], 1, no_retry)]
    if action in ("browse_list", "places"):
        pts = data["state"] if action == "browse_list" else data["places"]
        if proposed:
            return [Stage([one("basic", ch) for ch in chunks(pts, BATCH_SIZE)], c)]
        return [Stage([one("basic", [p]) for p in pts], c)]
    if action == "browse_city":
        return [Stage([one("full", [data["state"][0]])], 1)]
    if action == "around_me":
        # RegionalWeatherService starts all 9 tile requests at once (async let).
        pts = ring(cities[0])
        if proposed:
            return [Stage([one("tile", pts)], 1, no_retry)]
        return [Stage([one("tile", [p]) for p in pts], len(pts), no_retry)]
    if action == "historical":
        # Same Day Across Years: one archive request per year, 85 years back plus this year.
        today = date.today()
        reqs = []
        for year in range(today.year - 85, today.year + 1):
            day = f"{year:04d}-{today.month:02d}-{min(today.day, 28):02d}"
            reqs.append(Req(ARCHIVE, {"daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum",
                                      "start_date": day, "end_date": day, "timezone": "auto"},
                            [cities[0]]))
        return [Stage(reqs, 4 if v.gate else 5, no_retry)]
    raise ValueError(f"unknown action {action}")


# How often each kind of user does each action. Opens are split into cold launches
# (iOS had closed the app) and warm returns; the split is an assumption, stated in the summary.
PERSONAS = {
    "typical": {"description": "10 cities, 5 opens a day, Browse 10 times a month",
                "cities": 10,
                "per_day": {"cold_open": 3, "warm_open": 2, "detail_open": 2, "widget": 48},
                "per_month": {"browse_list": 10, "browse_city": 10}},
    "heavy": {"description": "20 cities, 30 opens a day, Places, Weather Around Me and Historical Weather weekly",
              "cities": 20,
              "per_day": {"cold_open": 10, "warm_open": 20, "detail_open": 10, "widget": 48},
              "per_month": {"browse_list": 10, "browse_city": 10, "places": 4, "around_me": 8, "historical": 4}},
}


def load_data(repo: Path, ncities: int) -> dict:
    us = json.loads((repo / "CityData" / "us-cities-cached.json").read_text(encoding="utf-8"))
    every = [(c["lat"], c["lon"]) for state in us.values() for c in state]
    cities = every[::max(1, len(every) // ncities)][:ncities]
    state = [(c["lat"], c["lon"]) for c in us["Wisconsin"]]
    places_doc = json.loads((repo / "CityData" / "places-of-the-world.json").read_text(encoding="utf-8"))
    biggest = max(places_doc["categories"], key=lambda cat: len(cat["places"]))
    places = [(p["lat"], p["lon"]) for p in biggest["places"]]
    return {"cities": cities, "state": state, "places": places, "places_name": biggest["name"]}


@dataclass
class ActionRecord:
    variant: str
    action: str
    ncities: int
    cost: float
    seconds: float
    requests: int
    refused_first: int   # refused on the first try
    failed: int          # still not answered after the app's retries
    rows: list = field(default_factory=list)


def measure(transport, pacer: Optional[Pacer], repo: Path, variants, log=print, sleep=time.sleep) -> dict:
    """Sends every action once per version and city count. Returns {(variant, action, ncities): ActionRecord}."""
    records = {}
    for persona in PERSONAS.values():
        data = load_data(repo, persona["cities"])
        actions = list(persona["per_day"]) + list(persona["per_month"])
        for variant in variants:
            for action in actions:
                key = (variant, action, persona["cities"])
                if key in records:
                    continue
                stages = action_stages(variant, action, data)
                expected = sum(model_cost(r) for s in stages for r in s.reqs)
                if pacer:
                    pacer.wait_for(expected)
                v = VARIANTS[variant]
                client = AppClient(transport, v.gate, sleep=sleep, jitter=v.gate is not None)
                per_stage, wall = run_action(client, stages)
                results = [res for stage in per_stage for res in stage]
                cost = sum(r.cost for r in results)
                if pacer:
                    pacer.add(cost)
                rows = [(variant, action, persona["cities"], len(req.points), res.first_status, res.status,
                         res.attempts, res.cost, round(res.seconds, 3), res.remaining, res.reason)
                        for stage, stage_res in zip(stages, per_stage)
                        for req, res in zip(stage.reqs, stage_res)]
                rec = ActionRecord(variant, action, persona["cities"], cost, wall, len(results),
                                   sum(1 for r in results if r.first_status == 429),
                                   sum(1 for r in results if r.status != 200), rows)
                records[key] = rec
                log(f"{variant:15} {action:12} {persona['cities']:2} cities: cost {cost:8.2f}, "
                    f"{wall:6.2f} s, {rec.requests} requests, {rec.refused_first} refused first try, "
                    f"{rec.failed} failed after retries")
    return records


def persona_totals(records: dict, name: str, variant: str) -> dict:
    p = PERSONAS[name]
    cost = lambda a: records[(variant, a, p["cities"])].cost
    day = sum(cost(a) * n for a, n in p["per_day"].items())
    month = day * 30 + sum(cost(a) * n for a, n in p["per_month"].items())
    return {"day": day, "month": month,
            "day_pct": day / FREE_LIMITS["day"] * 100, "month_pct": month / FREE_LIMITS["month"] * 100}


def burst_cost(records: dict, variant: str) -> float:
    """A heavy user's cold launch, then three Places categories, inside one minute."""
    n = PERSONAS["heavy"]["cities"]
    return records[(variant, "cold_open", n)].cost + 3 * records[(variant, "places", n)].cost


def summarize(records: dict, variants, places_name: str, live: bool) -> str:
    out = ["# WeatherFast free-tier simulation", "",
           f"Run: {datetime.now():%Y-%m-%d %H:%M}. Mode: {'live free API' if live else 'cost formula only (dry run)'}.", ""]
    for name, p in PERSONAS.items():
        out += [f"## {name.capitalize()} user: {p['description']}", "",
                "| Version | Calls a day | Share of free daily limit | Calls a month | Share of free monthly limit |",
                "|---|---|---|---|---|"]
        for v in variants:
            t = persona_totals(records, name, v)
            out.append(f"| {v} | {t['day']:,.0f} | {t['day_pct']:.1f}% | {t['month']:,.0f} | {t['month_pct']:.1f}% |")
        out.append("")
    out += ["## Each action", "",
            "| Version | Action | Cities | Cost | Seconds | Requests | Refused first try | Failed after retries |",
            "|---|---|---|---|---|---|---|---|"]
    for rec in records.values():
        out.append(f"| {rec.variant} | {rec.action} | {rec.ncities} | {rec.cost:.2f} | {rec.seconds:.2f} | "
                   f"{rec.requests} | {rec.refused_first} | {rec.failed} |")
    out += ["", "## Busiest minute", "",
            f"A heavy user's cold launch plus three '{places_name}' Places lists inside one minute, "
            f"against the free limit of {FREE_LIMITS['minute']} a minute:", ""]
    for v in variants:
        b = burst_cost(records, v)
        out.append(f"- {v}: {b:,.0f} ({'over' if b > FREE_LIMITS['minute'] else 'under'} the limit)")
    out += ["", "## Failures a user would see", "",
            "Requests still unanswered after the app's retries, per version, across every action above:", ""]
    for v in variants:
        recs = [r for r in records.values() if r.variant == v]
        reasons = {}
        for r in recs:
            for row in r.rows:
                if row[5] != 200:
                    reasons[row[10] or f"status {row[5]}"] = reasons.get(row[10] or f"status {row[5]}", 0) + 1
        why = "; ".join(f"{k}: {n}" for k, n in sorted(reasons.items())) or "none"
        out.append(f"- {v}: {sum(r.failed for r in recs)} of {sum(r.requests for r in recs)} requests failed; "
                   f"{sum(r.refused_first for r in recs)} were refused on the first try. Final refusals: {why}")
    out += ["", "## Assumptions", "",
            "- Opens are split into cold launches (light plus full fetch per city today) and warm returns "
            "(light fetch only today). Typical: 3 cold and 2 warm a day. Heavy: 10 cold and 20 warm.",
            "- The widget refreshes every 30 minutes (48 a day). It already uses the free API.",
            "- Costs per action are exact (from X-RateLimit-Cost); a day or month multiplies them by the counts above.",
            "- The simulator follows the app's request code as read; a TestFlight build with a usage screen confirms it on a device.",
            "- One live run sends about 1,500 calls. The free API allows 5,000 an hour per address, so leave an hour between runs."]
    return "\n".join(out) + "\n"


def default_output_root() -> Path:
    for candidate in (Path.home() / "Library/CloudStorage/OneDrive-Personal/RadarData",
                      Path(os.environ.get("OneDrive", "")) / "RadarData" if os.environ.get("OneDrive") else None):
        if candidate and candidate.is_dir():
            return candidate
    return Path.cwd() / "apibudget-output"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--dry-run", action="store_true", help="use the cost formula, send nothing")
    ap.add_argument("--budget", type=float, default=300, help="most calls this tool sends in any minute (default 300)")
    ap.add_argument("--variants", default=",".join(VARIANTS), help="comma-separated versions to run")
    ap.add_argument("--output-root", type=Path, default=None, help="results folder root (default: RadarData)")
    args = ap.parse_args(argv)

    repo = Path(__file__).resolve().parents[2]
    variants = [v for v in args.variants.split(",") if v]
    for v in variants:
        if v not in VARIANTS:
            ap.error(f"unknown version {v}; choose from {', '.join(VARIANTS)}")
    live = not args.dry_run
    transport = LiveTransport() if live else ModelTransport()
    pacer = Pacer(args.budget) if live else None
    records = measure(transport, pacer, repo, variants)

    run_dir = (args.output_root or default_output_root()) / "apibudget" / f"run-{datetime.now():%Y%m%d-%H%M%S}"
    run_dir.mkdir(parents=True, exist_ok=True)
    with open(run_dir / "requests.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["variant", "action", "persona_cities", "locations", "first_status", "final_status", "attempts",
                    "cost", "seconds", "minute_remaining", "reason"])
        for rec in records.values():
            w.writerows(rec.rows)
    (run_dir / "actions.json").write_text(json.dumps(
        [{k: v for k, v in vars(r).items() if k != "rows"} for r in records.values()], indent=2), encoding="utf-8")
    summary = summarize(records, variants, load_data(repo, 1)["places_name"], live)
    (run_dir / "summary.md").write_text(summary, encoding="utf-8")
    print(summary)
    print(f"Results: {run_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
