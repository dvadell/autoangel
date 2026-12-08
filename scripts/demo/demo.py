#!/usr/bin/env python3
"""Autoangel demo: play a Series into a running Engine, then check what it found.

  demo.py play  synthetic|nab   push the data (history first, then the live part)
  demo.py check synthetic|nab   compare the Engine's anomalies with the known ones
  demo.py run   synthetic|nab   play, then check; exit 1 when the check fails

The data carries its own timestamps (POST /api/v1/push/json takes `timestamp` in
milliseconds). It is shifted so it ends "now", which keeps it inside the Engine's
retention. Standard library only.

  synthetic  A daily wave with noise and three planted problems: a spike, a level
             shift and a dropout. We know the right answer, so this is the proof.
  nab        Real NYC taxi rides from the Numenta Anomaly Benchmark (NAB), with
             marked real events (the marathon, Thanksgiving). This is the show.

Settings come from the environment: AUTOANGEL_DEMO_INGEST_URL (default
http://127.0.0.1:9400), AUTOANGEL_DEMO_INGEST_TOKEN (default ingest-dev),
AUTOANGEL_DEMO_SETTLE (seconds to wait between history and live part, default 40),
AUTOANGEL_DEMO_PSQL (a command that runs SQL from stdin and prints rows, default:
psql on AUTOANGEL_TEST_DB_URL, or `podman exec` into the test database container).
"""

import csv
import datetime as dt
import http.client
import json
import math
import os
import random
import shlex
import shutil
import subprocess
import sys
import time
import urllib.request
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "data")
NAB_RAW = "https://raw.githubusercontent.com/numenta/NAB/master"
UTC = dt.timezone.utc
RATE = 40  # samples per second; the Engine's default limit is 50 (burst 200)


def ms(when):
    return int(when.timestamp() * 1000)


def utc(text):
    return dt.datetime.strptime(text[:19], "%Y-%m-%d %H:%M:%S").replace(tzinfo=UTC)


# --- datasets ---------------------------------------------------------------------------


def synthetic():
    """Returns (name, points, train_count, truth). Points are (ts_ms, value)."""
    rng = random.Random(42)
    step = dt.timedelta(minutes=10)
    now = dt.datetime.now(UTC).replace(second=0, microsecond=0)
    start = (now - dt.timedelta(days=14)).replace(hour=0, minute=0)
    count = 14 * 144
    points = []
    for i in range(count):
        t = start + i * step
        hour = t.hour + t.minute / 60
        value = 100 + 40 * math.sin(2 * math.pi * (hour - 9) / 24) + rng.gauss(0, 3)
        points.append([t, value])

    def at(day, hour):
        return int((day * 24 + hour) * 6)

    truth = []
    i = at(11, 14)  # a spike: 4 samples, 3 times too high
    for k in range(i, i + 4):
        points[k][1] *= 3
    truth.append(("spike", points[i][0], points[i + 3][0]))
    i = at(12, 6)  # a level shift: +60 from here to the end of the data
    for k in range(i, count):
        points[k][1] += 60
    truth.append(("level shift", points[i][0], points[i + 11][0]))
    i = at(13, 11)  # a dropout: 6 samples near zero
    for k in range(i, i + 6):
        points[k][1] = 2 + rng.random()
    truth.append(("dropout", points[i][0], points[i + 5][0]))

    train = at(10, 0)
    out = [(ms(t), round(v, 3)) for t, v in points]
    truth = [(label, ms(a), ms(b)) for label, a, b in truth]
    return "demo_synthetic_requests", out, train, truth


def fetch(path):
    os.makedirs(CACHE, exist_ok=True)
    target = os.path.join(CACHE, path.replace("/", "_"))
    if not os.path.exists(target):
        print(f"downloading {path} from NAB ...")
        with urllib.request.urlopen(f"{NAB_RAW}/{path}", timeout=60) as response:
            data = response.read()
        with open(target, "wb") as handle:
            handle.write(data)
    return target


def nab():
    """NYC taxi rides, 2014-10-06 to 2014-12-01, shifted to end now."""
    first, last = utc("2014-10-06 00:00:00"), utc("2014-12-01 00:00:00")
    train_until = utc("2014-10-29 00:00:00")  # before the first marked event
    rows = []
    with open(fetch("data/realKnownCause/nyc_taxi.csv"), newline="") as handle:
        for row in csv.DictReader(handle):
            t = utc(row["timestamp"])
            if first <= t < last:
                rows.append((t, float(row["value"])))
    with open(fetch("labels/combined_windows.json")) as handle:
        windows = json.load(handle)["realKnownCause/nyc_taxi.csv"]
    names = ["NYC marathon", "Thanksgiving", "Christmas", "New Year", "Blizzard"]
    shift = dt.datetime.now(UTC).replace(second=0, microsecond=0) - rows[-1][0]
    points = [(ms(t + shift), v) for t, v in rows]
    train = sum(1 for t, _ in rows if t < train_until)
    truth = []
    for label, (a, b) in zip(names, windows):
        a, b = utc(a), utc(b)
        if a >= train_until and b <= last:
            truth.append((label, ms(a + shift), ms(b + shift)))
    return "demo_nyc_taxi_rides", points, train, truth


DATASETS = {"synthetic": synthetic, "nab": nab}

# --- play -------------------------------------------------------------------------------


class Pusher:
    def __init__(self):
        url = urllib.parse.urlparse(os.environ.get("AUTOANGEL_DEMO_INGEST_URL", "http://127.0.0.1:9400"))
        self.host, self.port = url.hostname, url.port or 80
        self.token = os.environ.get("AUTOANGEL_DEMO_INGEST_TOKEN", "ingest-dev")
        self.conn = http.client.HTTPConnection(self.host, self.port, timeout=30)

    def push(self, name, ts, value, dataset):
        body = json.dumps(
            {"name": name, "value": value, "timestamp": ts, "labels": {"source": "demo", "dataset": dataset}}
        )
        headers = {"Authorization": f"Bearer {self.token}", "Content-Type": "application/json"}
        for attempt in range(20):
            self.conn.request("POST", "/api/v1/push/json", body, headers)
            response = self.conn.getresponse()
            text = response.read().decode()
            if response.status in (200, 202):
                return
            if response.status in (429, 503):
                time.sleep(0.5 * (attempt + 1))
                continue
            sys.exit(f"push failed: HTTP {response.status} {text}")
        sys.exit("push failed: the Engine kept refusing (rate limit or overload)")


def send(pusher, name, points, dataset, label, refresh=False):
    started = time.time()
    for n, (ts, value) in enumerate(points, 1):
        pusher.push(name, ts, value, dataset)
        if n % RATE == 0:
            wait = n / RATE - (time.time() - started)
            if wait > 0:
                time.sleep(wait)
        if refresh and n % 100 == 0:
            refresh_hourly()
        if n % 500 == 0 or n == len(points):
            print(f"  {label}: {n}/{len(points)}")


def refresh_hourly():
    # The hourly summary the Engine reads for patterns is refreshed once an hour by
    # the database. The demo plays days in minutes, so it refreshes it itself.
    sql("CALL refresh_continuous_aggregate('samples_1h', NULL, NULL);")


def truth_path(dataset):
    os.makedirs(CACHE, exist_ok=True)
    return os.path.join(CACHE, f"truth_{dataset}.json")


def play(dataset):
    name, points, train, truth = DATASETS[dataset]()
    print(f"{dataset}: {len(points)} samples as {name}, {train} of them history")
    pusher = Pusher()
    send(pusher, name, points[:train], dataset, "history")
    time.sleep(5)  # let the Engine write the history to the database
    refresh_hourly()
    settle = float(os.environ.get("AUTOANGEL_DEMO_SETTLE", "30"))
    print(f"waiting {settle:.0f}s so the Engine can find the daily pattern ...")
    time.sleep(settle)
    send(pusher, name, points[train:], dataset, "live", refresh=True)
    time.sleep(10)  # let the Engine write its last results
    with open(truth_path(dataset), "w") as handle:
        json.dump({"name": name, "truth": truth, "live_from": points[train][0]}, handle)
    return name, truth, points[train][0]


# --- check ------------------------------------------------------------------------------


def sql(query):
    custom = os.environ.get("AUTOANGEL_DEMO_PSQL")
    if custom:
        cmd = shlex.split(custom)
    elif os.environ.get("AUTOANGEL_TEST_DB_URL") and shutil.which("psql"):
        url = os.environ["AUTOANGEL_TEST_DB_URL"].replace("ecto://", "postgresql://", 1)
        cmd = ["psql", url, "-tA", "-F", ","]
    else:
        container = os.environ.get("AUTOANGEL_TEST_DB_CONTAINER", "autoangel-test-db")
        engine = os.environ.get("CONTAINER_CLI") or shutil.which("podman") or "/opt/podman/bin/podman"
        cmd = [engine, "exec", "-i", container, "psql", "-U", "autoangel", "-d", "autoangel", "-h", "127.0.0.1", "-tA", "-F", ","]
    result = subprocess.run(cmd, input=query, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"could not read the database: {result.stderr.strip()}")
    return [line.split(",") for line in result.stdout.splitlines() if line]


def check(dataset, name=None, truth=None, live_from=0):
    if truth is None:
        with open(truth_path(dataset)) as handle:
            saved = json.load(handle)
        name, truth, live_from = saved["name"], saved["truth"], saved["live_from"]
    rows = sql(
        "SELECT extract(epoch FROM a.start_time)::bigint * 1000, a.status, round(coalesce(a.score,0)::numeric,1), "
        "a.kind, coalesce(a.baseline_type, '-'), round(coalesce(a.observed,0)::numeric,1), "
        "round(coalesce(a.expected_lower,0)::numeric,1), round(coalesce(a.expected_upper,0)::numeric,1) "
        f"FROM anomalies a JOIN series s ON s.id = a.series_id WHERE s.name = '{name}' ORDER BY a.start_time;"
    )
    found = [(int(r[0]), r[1], r[2], *r[3:8]) for r in rows]
    slack = 30 * 60 * 1000
    print(f"\n{dataset}: the Engine recorded {len(found)} anomalies")
    missed = 0
    used = set()
    for label, a, b in truth:
        hits = [f for f in found if a - slack <= f[0] <= b + slack]
        used.update(h[0] for h in hits)
        stamp = dt.datetime.fromtimestamp(a / 1000, UTC).strftime("%Y-%m-%d %H:%M")
        if hits:
            lag = (hits[0][0] - a) / 60000
            kinds = ", ".join(sorted({h[3] for h in hits}))
            print(
                f"  FOUND   {label:<12} at {stamp} UTC "
                f"(first flag {lag:+.0f} min, score {hits[0][2]}, {kinds})"
            )
        else:
            missed += 1
            print(f"  MISSED  {label:<12} at {stamp} UTC")
    early = [f for f in found if f[0] < live_from]  # while it was still learning
    if early:
        print(f"  ({len(early)} anomalies came during the history, while it was still learning; not counted)")
    extra = [f for f in found if f[0] not in used and f[0] >= live_from]
    # NAB marks wide windows around real events, so anything inside one is a hit.
    if dataset == "nab":
        extra = [f for f in extra if not any(a <= f[0] <= b for _, a, b in truth)]
    for f in extra:
        stamp = dt.datetime.fromtimestamp(f[0] / 1000, UTC).strftime("%Y-%m-%d %H:%M")
        kind, baseline, observed, lower, upper = f[3:8]
        print(
            f"  EXTRA   {kind} at {stamp} UTC (score {f[2]}, {baseline}, "
            f"value {observed} vs {lower}..{upper}) is not a planted or marked one"
        )
    strict = dataset == "synthetic"
    ok = missed == 0 and (not strict or not extra)
    print(("PASS" if ok else "FAIL") + f": {len(truth) - missed}/{len(truth)} found, {len(extra)} extra")
    return ok


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("play", "check", "run") or sys.argv[2] not in DATASETS:
        sys.exit(__doc__)
    action, dataset = sys.argv[1:]
    if action == "play":
        play(dataset)
    elif action == "check":
        sys.exit(0 if check(dataset) else 1)
    else:
        name, truth, live_from = play(dataset)
        sys.exit(0 if check(dataset, name, truth, live_from) else 1)


if __name__ == "__main__":
    main()
