"""Offline paired meal replay on prospectively archived xDrip engine forecasts.

This evaluates threshold-crossing components, never a delivered alarm or a dose.
Run with a private directory of GlucoseForecastLog daily JSONL files.
"""
import argparse
import csv
from bisect import bisect_left, bisect_right
from collections import Counter, defaultdict
from datetime import datetime
import json
import math
from pathlib import Path
from statistics import median

ENGINE = "local-residual-momentum10-mealduration-v3"
HIGH = 180.0
MIN_RESIDUAL = 9.0
MAX_GAP = 330
MINUTE = 60


def stamp(value):
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if parsed.utcoffset() is None:
        raise ValueError("A timestamp must include its UTC offset")
    return parsed.timestamp()


def point(row, at):
    """Piecewise linear interpolation within the original archived grid."""
    minutes = (at - row["ref"]) / MINUTE
    values = row["curve"]
    if not 0 <= minutes <= 5 * (len(values) - 1):
        return None
    i = int(minutes // 5)
    if i == len(values) - 1:
        return values[i]
    return values[i] + (values[i + 1] - values[i]) * (minutes / 5 - i)


def decode(row):
    inputs = row.get("inputs") or {}
    sensor = row.get("sensorIdentity")
    if not sensor or not row.get("sourceIdentity") or not row.get("referenceDate"):
        return None
    ref = stamp(row["referenceDate"])
    now = stamp(row["computedAt"])
    samples = {stamp(s["date"]): s["glucoseMgdl"] for s in inputs.get("glucose", ())
               if s.get("sensorIdentity") == sensor and 20 <= s["glucoseMgdl"] <= 600
               and stamp(s["date"]) <= min(now, ref)}
    treatments = Counter((stamp(t["date"]), t["kind"], t["amount"], t.get("carbohydrateDurationMinutes"))
                         for t in inputs.get("treatments", ()) if stamp(t["date"]) <= min(now, ref))
    points = row.get("points", [])
    valid = (row["recordType"] == "forecast" and row.get("engineVersion") == ENGINE
             and not row.get("reason") and 0 <= now - ref <= MAX_GAP
             and len(points) >= 13 and len(points) - 1 == row["horizonMinutes"] // 5
             and ref in samples and samples[ref] == row["referenceGlucoseMgdl"]
             and points[0]["glucoseMgdl"] == samples[ref]
             and all(p["offsetMinutes"] == i * 5 and 20 <= p["glucoseMgdl"] <= 600
                     for i, p in enumerate(points)))
    summary = row.get("treatmentSummary") or {}
    return dict(ref=ref, now=now, key=(row["sourceIdentity"], sensor), samples=samples,
                tx=treatments, valid=valid, build=row["appBuild"],
                window=stamp(summary["windowStart"]) if summary.get("windowStart") else None,
                params=(row.get("parameters"), row.get("constants")),
                curve=[p["glucoseMgdl"] for p in points])


def read(directory):
    forecasts = defaultdict(list)
    observations = defaultdict(lambda: defaultdict(set))
    treatments = defaultdict(set)
    counts = Counter()
    for path in sorted(directory.glob("*.jsonl")):
        with path.open() as handle:
            for line in handle:
                raw = json.loads(line)
                counts["records"] += 1
                r = decode(raw)
                if not r:
                    continue
                key = r["key"]
                # Future snapshots may supply outcomes/retrospective annotations only.
                for t, value in r["samples"].items():
                    observations[key][t].add(value)
                treatments[key].update((t, kind) for t, kind, _, _ in r["tx"])
                if r["valid"]:
                    forecasts[key].append(r)
                    counts["valid_engine_snapshots"] += 1
                    if r["build"] == "4377":
                        counts["valid_engine_snapshots_4377"] += 1
    for rows in forecasts.values():
        rows.sort(key=lambda r: (r["now"], r["ref"]))
    return forecasts, observations, treatments, counts


def aligned(earlier, current):
    """Exclude observable edits/backfills as well as newly registered treatments."""
    if earlier["params"] != current["params"] or None in (earlier["window"], current["window"]):
        return False
    start = max(earlier["window"], current["window"])
    if start > earlier["ref"]:
        return False
    return (Counter({t: n for t, n in earlier["tx"].items() if t[0] >= start})
            == Counter({t: n for t, n in current["tx"].items() if t[0] >= start}))


def assess(anchor, current):
    if anchor["key"] != current["key"] or not aligned(anchor, current):
        return None
    # Two distinct timely readings with about five minutes between them, both
    # observed AFTER the anchor forecast was produced and known at this decision.
    last = current["ref"]
    previous = [t for t in current["samples"] if 4 * MINUTE <= last - t <= 6 * MINUTE
                and t > anchor["now"]]
    if not previous or current["samples"][last] >= HIGH:
        return None
    first = min(previous, key=lambda t: (abs(last - t - 5 * MINUTE), t))
    prior = [point(anchor, t) for t in (first, last)]
    if None in prior:
        return None
    errors = [current["samples"][t] - p for t, p in zip((first, last), prior)]
    now = current["now"]
    end = now + 30 * MINUTE
    values = [point(current, now), point(current, end)]
    if None in values:
        return None
    values.extend(v for i, v in enumerate(current["curve"]) if now < last + i * 5 * MINUTE < end)
    peak = max(values)
    baseline = peak > HIGH
    augmented = baseline or (min(errors) >= MIN_RESIDUAL and peak + min(errors) > HIGH)
    return baseline, augmented


def outcome(samples, times, now, known):
    """Only score a complete next 30 min. Never interpolate a high across a gap."""
    end = now + 30 * MINUTE
    first = bisect_right(times, now) - 1
    stop = bisect_left(times, end)
    if first < 0 or stop >= len(times):
        return None
    window = times[first:stop + 1]
    if (window[0] != known or any(len(samples[t]) != 1 for t in window)
            or any(t2 - t1 > MAX_GAP for t1, t2 in zip(window, window[1:]))):
        return None
    return next(((t - now) / MINUTE for t in window if now < t <= end and next(iter(samples[t])) > HIGH),
                math.inf)


def summarize(episodes):
    summary = {"eligible": len(episodes), "incomplete_outcome": sum(e["lead"] is None for e in episodes)}
    scored = [e for e in episodes if e["lead"] is not None]
    summary.update(scored=len(scored), with_observed_high=sum(math.isfinite(e["lead"]) for e in scored),
                   with_later_food=sum(e["food"] for e in scored), with_later_bolus=sum(e["bolus"] for e in scored))
    for label in ("baseline_peak_only", "peak_plus_residual"):
        leads = [e["lead"] for e in scored if e[label] and math.isfinite(e["lead"])]
        summary[label] = dict(detected=len(leads), missed=summary["with_observed_high"] - len(leads),
                              alerts_without_observed_high=sum(e[label] and math.isinf(e["lead"]) for e in scored),
                              median_lead_minutes=round(median(leads), 1) if leads else None)
    return summary


def exported_observations(path):
    result = defaultdict(lambda: defaultdict(set))
    with path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            key = row["source_identity"], row["sensor_identity"]
            value = float(row["glucose_mgdl"])
            if all(key) and 20 <= value <= 600:
                result[key][stamp(row["date_utc"])].add(value)
    return result


def evaluate(directory, actual_csv=None):
    forecasts, observations, treatments, counts = read(directory)
    if actual_csv is not None:
        observations = exported_observations(actual_csv)
    anchors = []
    for key, rows in forecasts.items():
        seen = set()
        for row in rows:
            meals = {(t, duration) for t, kind, _, duration in row["tx"]
                     if kind == "carbohydrate" and duration in (240, 300) and 0 <= row["now"] - t <= 10 * MINUTE}
            for t, duration in sorted(meals):
                if t not in seen:
                    anchors.append((t, duration, key, row))
                    seen.add(t)
    episodes = []
    reserved_until = -math.inf
    times = {key: sorted(samples) for key, samples in observations.items()}
    for t, duration, key, anchor in sorted(anchors, key=lambda a: (a[0], a[3]["now"])):
        if t < reserved_until:
            counts["overlapping_meal_anchors"] += 1
            continue
        reserved_until = t + 120 * MINUTE
        counts["independent_meal_windows"] += 1
        counts["slow_meal_windows"] += int(duration == 300)
        # One prospective opportunity per independent meal, chosen by the clock and
        # validity only. Do not select based on residual magnitude or future outcome.
        paired = False
        attempted = False
        intermediate = set()
        for current in forecasts[key]:
            if current["now"] < t + 15 * MINUTE:
                continue
            if current["now"] > t + 60 * MINUTE:
                break
            attempted = True
            intermediate.update(kind for date, kind, _, _ in current["tx"] if anchor["ref"] < date <= current["ref"])
            result = assess(anchor, current)
            if result is None:
                continue
            now = current["now"]
            end = now + 30 * MINUTE
            kinds = {kind for date, kind in treatments[key] if now < date <= end}
            episodes.append(dict(slow=duration == 300, build=current["build"],
                                 baseline_peak_only=result[0], peak_plus_residual=result[1],
                                 food="carbohydrate" in kinds, bolus="bolus" in kinds,
                                 lead=outcome(observations[key], times.get(key, []), now, current["ref"])))
            paired = True
            break
        if not paired:
            counts["without_comparable_decision"] += 1
            counts["without_decision_time_forecast"] += int(not attempted)
            counts["unpaired_with_intermediate_food"] += int("carbohydrate" in intermediate)
            counts["unpaired_with_intermediate_bolus"] += int("bolus" in intermediate)
    return dict(coverage=dict(counts), all=summarize(episodes),
                slow=summarize([e for e in episodes if e["slow"]]),
                reported_4377=summarize([e for e in episodes if e["build"] == "4377"]),
                no_observed_intervention=summarize([e for e in episodes if not e["food"] and not e["bolus"]]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--actual-csv", type=Path, help="Paired actual-glucose.csv, used only for outcome scoring")
    args = parser.parse_args()
    if not any(args.directory.glob("*.jsonl")):
        parser.error("Expected GlucoseForecastLog daily JSONL files")
    print(json.dumps(evaluate(args.directory, args.actual_csv), sort_keys=True, indent=2))
