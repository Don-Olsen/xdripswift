"""Offline, aggregate-only comparison of recorded pen scenarios and later CGM.

One unit of analysis is a logged bolus, not an independent low episode. Windows
may overlap. A low forecast without a measured low is not proof of a false alarm.
"""
import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
from datetime import datetime
import json
import math
from pathlib import Path
from statistics import median
from zoneinfo import ZoneInfo

import evaluate_alert_lead as alerts
import evaluate_meal_forecast_signal as meal

DAY, HOUR, GAP = alerts.DAY, alerts.HOUR, alerts.GAP
TOL = alerts.STAMP_TOLERANCE


def observations(directory):
    by_id, counts = {}, Counter()
    for row in alerts.records(sorted(directory.glob("*.pen.jsonl"))):
        key = row.get("bolusUUID")
        if row.get("recordType") != "penObservation" or row.get("schemaVersion") != 1 or not key:
            counts["unknown_record"] += 1
        elif key not in by_id:
            by_id[key] = row
        elif by_id[key] == row:
            counts["duplicate_rows"] += 1
        elif by_id[key] is not None:
            counts["conflicting_ids_excluded"] += 1
            by_id[key] = None
    return [r for r in by_id.values() if r], counts


def predictions(row, start):
    """Minimum from the injection to the *original* end, never 120 min from now."""
    ref = meal.stamp(row["referenceDate"])
    units = row["insulinUnits"]
    if (row["matchesSuggestion"] is not True or not row["sensorID"] or
            not (math.isfinite(units) and units > 0 and
                 abs(units - row["suggestedNowUnits"]) < 1e-8) or
            not 0 <= start - ref <= GAP or meal.stamp(row["committedAt"]) < start - TOL):
        raise ValueError("Invalid decision")
    curves = []
    for name in ("baseline", "scenario"):
        grid = row[name]
        values = [p["glucoseMgdl"] for p in grid]
        if ([p["offsetMinutes"] for p in grid] != list(range(0, 121, 5)) or
                not all(20 <= g <= 600 for g in values)):
            raise ValueError("Incomplete curve")
        curves.append(values)
    if curves[0][0] != curves[1][0]:
        raise ValueError("Different anchor")
    first = math.ceil((start - ref) / 300)
    # The treatment begins exactly at start, including when it falls between grid points.
    onset = meal.point({"ref": ref, "curve": curves[0]}, start)
    minima = [min(onset, min(c[first:])) for c in curves]
    return ref + 2 * HOUR, minima


def treatment_context(directory, boluses):
    # Last known treatment times are partial evidence, never a full treatment ledger.
    context = defaultdict(lambda: defaultdict(set))
    for row in boluses:
        series = context[row.get("sensorID")]
        at = meal.stamp(row["committedAt"])
        series["lastBolus"].add((meal.stamp(row["loggedAt"]), at))
        if row.get("mealDate") and row["status"] != "plannedMeal" and meal.stamp(row["mealDate"]) <= at:
            series["lastFood"].add((meal.stamp(row["mealDate"]), at))
    files = sorted(directory.glob("*.alerts.jsonl")) or sorted(directory.glob("alert-observations.jsonl"))
    for r in alerts.records(files):
        if r.get("recordType") != "alertObservation" or r.get("treatmentsKnown") is not True:
            continue
        at = meal.stamp(r["at"])
        series = context[r.get("sensorID")]
        series["known"].add(at)
        for key in ("lastFood", "lastBolus"):
            if r.get(key):
                t = meal.stamp(r[key])
                if t <= at:
                    series[key].add((t, at))
    return {s: {k: sorted(v) for k, v in series.items()} for s, series in context.items()}


def continuous(times, start, end):
    return (bool(times) and times[0] - start <= GAP and end - times[-1] <= GAP
            and all(b - a <= GAP for a, b in zip(times, times[1:])))


def window(series, start, end):
    return series[bisect_right(series, start):bisect_right(series, end)]


def measurement(sensor, context, start, end):
    times, samples = sensor
    selected = window(times, start, end)
    if not continuous(selected, start, end) or any(len(samples[t]) != 1 for t in selected):
        return None
    values = [next(iter(samples[t])) for t in selected]

    def later(key):
        events = window(context.get(key, []), (start + TOL, math.inf), (end, math.inf))
        return any(seen_at <= end for _, seen_at in events)

    return dict(minimum=min(values), maximum=max(values),
                later_food=later("lastFood"), later_bolus=later("lastBolus"),
                treatment_coverage=continuous(window(context.get("known", []), start, end), start, end))


def score(rows):
    stats = {"n": len(rows)}
    for key in ("later_food", "later_bolus", "treatment_coverage"):
        stats[key] = sum(r[key] for r in rows)
    for key in ("minimum", "maximum"):
        stats["median_" + key + "_mgdl"] = round(median(r[key] for r in rows), 2) if rows else None
    stats["observed_below_3_9"] = sum(r["minimum"] < alerts.LOW for r in rows)
    if rows and "predicted" in rows[0]:
        stats["median_window_minutes"] = round(median(r["minutes"] for r in rows), 2)
        for label, limit in (("below_3_9", alerts.LOW), ("below_3_0", 3.0 / 0.0555)):
            counts = Counter()
            for r in rows:
                actual = r["minimum"] < limit
                base, scenario = (v < limit for v in r["predicted"])
                for name, called in (("baseline", base), ("scenario", scenario)):
                    counts[name + "_detected"] += int(called and actual)
                    counts[name + "_missed"] += int(not called and actual)
                    counts[name + "_without_measured_low"] += int(called and not actual)
                counts["newly_detected"] += int(scenario and not base and actual)
                counts["lost_detection"] += int(base and not scenario and actual)
            stats[label] = dict(counts)
    return stats


def historical_context(sensors, context, lo, hi, zone):
    """Usable before collection began. Avoid adding overlapping sensor durations."""
    samples = defaultdict(list)
    for sensor, (_, values) in sensors.items():
        for t, readings in values.items():
            if lo <= t < hi:
                samples[t].extend((sensor, v) for v in readings)
    hours, previous = 0, None
    all_values, night = [], []
    for t, readings in sorted(samples.items()):
        if len(readings) != 1:
            previous = None
            continue
        sensor, v = readings[0]
        if previous and previous[0] == sensor and t - previous[1] <= GAP:
            hours += (t - previous[1]) / HOUR
        previous = sensor, t
        all_values.append(v)
        if datetime.fromtimestamp(t, zone).hour < 6:
            night.append(v)

    def describe(values):
        return dict(n=len(values), median_mgdl=median(values) if values else None,
                    pct_samples_below_3_9=round(100 * sum(v < alerts.LOW for v in values) / len(values), 2)
                    if values else None)

    def seen(kind):
        return len({t for series in context.values() for t, at in series.get(kind, []) if lo <= t <= at < hi})

    return dict(covered_hours=round(hours, 2), cgm=describe(all_values), night_00_to_06=describe(night),
                alert_treatment_snapshots=sum(lo <= t < hi for c in context.values() for t in c.get("known", [])), distinct_food_times_seen=seen("lastFood") or None,
                distinct_bolus_times_seen=seen("lastBolus") or None)


def report(rows, sensors, context, lo, hi, zone):
    statuses, exclusions = Counter(), Counter()
    early, late = [], []
    for row in rows:
        start = meal.stamp(row["loggedAt"])
        if not lo <= start < hi:
            continue
        status = row["status"]
        statuses[status] += 1
        if status != "matched":
            continue
        try:
            end, minima = predictions(row, start)
        except (KeyError, TypeError, ValueError, AttributeError):
            exclusions["invalid_pair"] += 1
            continue
        sensor = row["sensorID"]
        for name, until, target in (("early", end, early), ("five_hour", start + 5 * HOUR, late)):
            if until >= hi:
                exclusions[name + "_crosses_period"] += 1
                continue
            result = measurement(sensors.get(sensor, ([], {})), context.get(sensor, {}), start, until)
            if result is None:
                exclusions[name + "_missing_or_gapped_cgm"] += 1
                continue
            result["slow"] = row.get("mealKind") == "slow"
            if target is early:
                result.update(predicted=minima, minutes=(end - start) / 60)
            target.append(result)
    return dict(history=historical_context(sensors, context, lo, hi, zone),
                logged_by_status=dict(statuses), excluded=dict(exclusions),
                through_reference_plus_120=score(early),
                early_with_no_later_treatment_seen=score([r for r in early if r["treatment_coverage"]
                                                         and not r["later_food"] and not r["later_bolus"]]),
                five_hours_observed=score(late),
                slow_meal_five_hours_observed=score([r for r in late if r["slow"]]))


def evaluate(directory, actual_csv, change_at=None, timezone="Europe/Copenhagen"):
    if not directory.is_dir():
        raise NotADirectoryError(directory)
    rows, discarded = observations(directory)
    context = treatment_context(directory, rows)
    sensors = {sensor: (sorted(samples), samples)
               for (source, sensor), samples in meal.exported_observations(actual_csv).items()
               if source == "sensor:" + sensor}
    periods = {"all": (-math.inf, math.inf)}
    if change_at is not None:
        periods = {label: (change_at + i * 14 * DAY, change_at + (i + 1) * 14 * DAY)
                   for i, label in enumerate(("before", "after", "holdout"), -1)}
    return dict(discarded=dict(discarded), timezone=timezone,
                periods={name: report(rows, sensors, context, *bounds, ZoneInfo(timezone)) for name, bounds in periods.items()})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("journal", type=Path, help="Local GlucoseForecastLog directory")
    parser.add_argument("actual_csv", type=Path, help="Existing actual-glucose.csv export")
    parser.add_argument("--change-at", type=meal.stamp, help="ISO 8601 with UTC offset, for three 14-day periods")
    parser.add_argument("--timezone", default="Europe/Copenhagen", help="IANA zone for 00:00–06:00")
    args = parser.parse_args()
    print(json.dumps(evaluate(args.journal, args.actual_csv, args.change_at, args.timezone), indent=2, sort_keys=True))
