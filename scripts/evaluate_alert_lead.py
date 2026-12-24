"""Paired offline evaluation of local forecast-alert decisions. Outputs aggregates only."""
import argparse
from bisect import bisect_left, bisect_right
from collections import Counter, defaultdict
from dataclasses import dataclass, field, replace
from datetime import datetime
from zoneinfo import ZoneInfo
import json
import math
from pathlib import Path
from statistics import median

import evaluate_meal_forecast_signal as meal

GAP = 330
RECOVERY = 15 * 60
HOUR = 3600
DAY = 86400
EPOCH_2001 = 978307200
LOW = 3.9 / 0.0555
PREVENTIVE = 4.4 / 0.0555
# ISO journal stamps are rounded to milliseconds; SQLite may retain sub-milliseconds.
STAMP_TOLERANCE = 0.0010003
NON_OPPORTUNITIES = {"historicalBackfill", "invalidReading", "suppressedByCadence", "supersededReading"}
UNRELIABLE_REFERENCE = NON_OPPORTUNITIES | {"needsCalibration", "referenceNoLongerCurrent",
                                             "staleReading", "futureReading"}


@dataclass
class Decision:
    at: float
    reference: float
    sensor: str
    glucose: float
    threshold: float
    windows: dict
    reasons: set = field(default_factory=set)
    requested: float = None
    ordinary_eligible: bool = False
    last_food: float = None
    last_bolus: float = None
    slow: bool = None
    treatments_known: bool = False
    eligible_at: float = None
    gate_at: float = None
    gate_allowed: bool = False
    already: bool = False
    ml: dict = None


def time_problem(row, required, optional=()):
    for field in (*required, *optional):
        if row.get(field) is None and field not in required:
            continue
        try:
            meal.stamp(row.get(field))
        except (ValueError, TypeError, AttributeError, OverflowError, OSError):
            return "missing or invalid " + field


def records(paths, issues=None, validate=None, on_invalid=None):
    """Keep location and a fixed reason only. Never return the offending data."""
    def problem(path, number, reason, row=None):
        if issues is None:
            raise ValueError(f"{path.name}:{number}: {reason}") from None
        issues.append(dict(file=path.name, line=number, reason=reason))
        if on_invalid is not None:
            on_invalid(row if isinstance(row, dict) else {})

    for path in paths:
        number = 0
        try:
            with path.open("rb") as handle:
                for number, line in enumerate(handle, 1):
                    if not line.strip():
                        continue
                    try:
                        row = json.loads(line.decode("utf-8"))
                    except (ValueError, RecursionError):
                        problem(path, number, "invalid or truncated JSON")
                        continue
                    if not isinstance(row, dict):
                        problem(path, number, "expected a JSON object")
                        continue
                    reason = validate(row) if validate else None
                    if reason:
                        problem(path, number, reason, row)
                        continue
                    yield row
        except OSError:
            problem(path, number + 1, "cannot read journal")


def alert_problem(row):
    for field in ("readingID", "recordType"):
        if not isinstance(row.get(field), str) or not row[field]:
            return "missing or invalid " + field
    for field in ("sensorID", "reason", "mlModelID", "mlModelVersion"):
        if row.get(field) is not None and not isinstance(row[field], str):
            return "invalid " + field
    for field in ("currentMgdl", "highLimitMgdl"):
        value = row.get(field)
        if value is not None and not (type(value) in (float, int) and 0 < value < math.inf):
            return "invalid " + field
    if row["recordType"] not in ("alertObservation", "alertStage", "alertML"):
        return "invalid recordType"
    if row["recordType"] == "alertStage":
        if row.get("direction") not in ("high", "low") or not isinstance(row.get("stage"), str):
            return "invalid alert stage"
    windows = row.get("windows", [])
    if not isinstance(windows, list) or any(not isinstance(w, dict) or
            not isinstance(w.get("minutes"), int) for w in windows):
        return "invalid windows"
    return time_problem(row, ("at",), ("decisionAt", "reference", "lastFood", "lastBolus", "mlTrainedAt"))


def optional_time(value):
    return meal.stamp(value) if value else None


def prospective(paths, issues=None):
    """Join retries at their own decision time. Multiple journal deliveries are idempotent."""
    observations = {}
    stages = defaultdict(set)
    models = {}
    unavailable = Counter()
    for r in records(paths, issues, alert_problem):
        key = (r.get("sensorID"), r["readingID"], r.get("reference"), r.get("decisionAt") or r["at"])
        if r["recordType"] == "alertObservation":
            # A conflicting duplicate is not an opportunity with known inputs.
            if key in observations and observations[key] != r:
                observations[key] = None
            else:
                observations[key] = r
        elif r["recordType"] == "alertML":
            if key in models and models[key] != r:
                models[key] = None
            else:
                models[key] = r
        elif r["recordType"] == "alertStage":
            stages[key, r["direction"]].add((r["stage"], r.get("reason"), meal.stamp(r["at"])))
    decisions = defaultdict(list)
    for (key, direction), steps in stages.items():
        if key not in observations:
            unavailable[direction + ".missingObservation"] += 1
        for reason in {reason for _, reason, _ in steps if reason}:
            unavailable[direction + "." + reason] += 1
    for key, model in models.items():
        if key not in observations:
            unavailable["ml.missingObservation"] += 1
        elif model is None:
            unavailable["ml.conflictingDuplicate"] += 1
        elif model.get("reason"):
            unavailable["ml." + model["reason"]] += 1
    for key, r in observations.items():
        if r and r.get("reason"):
            unavailable["observation." + r["reason"]] += 1
        if not r or not key[0] or not key[2] or r.get("currentMgdl") is None:
            unavailable["missing_reference"] += 1
            continue
        for direction in ("high", "low"):
            steps = stages.get((key, direction), set())
            reasons = {reason for _, reason, _ in steps if reason}
            if r.get("reason"):
                reasons.add(r["reason"])
            requested = [at for stage, _, at in steps if stage == "requested"]
            limit = r.get("highLimitMgdl") if direction == "high" else LOW
            if not steps or limit is None:
                unavailable[direction + ".missingStageOrLimit"] += 1
                # Explicitly break exposure at this observation even if the missing stage lasts only a minute.
                decisions[direction].append(Decision(meal.stamp(key[3]), meal.stamp(key[2]), key[0],
                    r["currentMgdl"], limit, {}, reasons | {"missingStageOrLimit"}, ml=models.get(key)))
                continue
            d = Decision(meal.stamp(key[3]), meal.stamp(key[2]), key[0], r["currentMgdl"], limit,
                         {w["minutes"]: w for w in r.get("windows", [])}, reasons,
                         min(requested, default=None), any(s == "eligible" for s, _, _ in steps),
                         optional_time(r.get("lastFood")), optional_time(r.get("lastBolus")), r.get("slowMeal2To5h"),
                         r.get("treatmentsKnown") is True, min((at for s, _, at in steps if s == "eligible"), default=None))
            # Only the synchronous decision gates are shared between the two curves.
            # Later OS acceptance/failure does not retroactively change eligibility.
            gate_steps = [(s, reason, t) for s, reason, t in steps if s in ("eligible", "skipped")]
            d.gate_allowed = bool(gate_steps) and all(
                s == "eligible" or reason == "noCrossing" or (reason == "repeatLimit" and d.ordinary_eligible)
                for s, reason, _ in gate_steps)
            d.gate_at = max((t for _, _, t in gate_steps), default=d.at)
            d.already = r.get(direction + "Already") is True
            d.ml = models.get(key)
            decisions[direction].append(d)
    return decisions, unavailable


def legacy_low(forecast_dir, low_dir):
    """Accept an archived prior curve only if it reproduces the recorded safety decision."""
    forecasts, _, treatments, _ = meal.read(forecast_dir)
    indexed = defaultdict(list)
    for (_, sensor), rows in forecasts.items():
        for r in rows:
            indexed[sensor, round(r["ref"], 3)].append(r)
    decisions = []
    statuses = Counter()
    ordinary = {}
    seen = set()
    for r in records(sorted(low_dir.glob("*.jsonl"))):
        if r.get("policyVersion") != "minimum-now30-v2" or r.get("referenceDate") is None or not r.get("sensorID"):
            continue
        ref = r["referenceDate"] + EPOCH_2001
        at = r["computedAt"] + EPOCH_2001
        identity = r["sensorID"], ref, at, r["status"], r.get("detail")
        if identity in seen:
            continue
        seen.add(identity)
        statuses[r["status"]] += 1
        if r["status"] == "warningRequested":
            ordinary.setdefault((r["sensorID"], ref), at)
        if any(r.get(k) is None for k in ("minimumMgdl", "currentMgdl", "predicted30Mgdl")):
            continue
        # The live record gates on the real reading, whereas old JSON uses UTC milliseconds.
        matches = []
        for tick in {round(ref - 0.0005, 3), round(ref, 3), round(ref + 0.0005, 3)}:
            for curve in indexed[r["sensorID"], tick]:
                if abs(curve["ref"] - ref) > 0.001 or curve["now"] > at or curve["curve"][0] != r["currentMgdl"]:
                    continue
                start = meal.point(curve, at)
                end = meal.point(curve, at + 1800)
                if start is None or end is None:
                    continue
                middle = [v for i, v in enumerate(curve["curve"]) if at < curve["ref"] + 300*i < at + 1800]
                if (abs(min([start, end] + middle) - r["minimumMgdl"]) < 1e-4
                        and abs(curve["curve"][6] - r["predicted30Mgdl"]) < 1e-4):
                    matches.append(curve)
        if not matches or any(v["curve"] != matches[0]["curve"] for v in matches[1:]):
            continue
        curve = matches[0]
        windows = {}
        for horizon in (30, 45, 60):
            end = at + horizon * 60
            edge = meal.point(curve, end)
            values = [v for i, v in enumerate(curve["curve"]) if at < curve["ref"] + 300*i < end]
            cross = edge is not None and min([meal.point(curve, at), edge] + values) < PREVENTIVE
            windows[horizon] = dict(covered=edge is not None, low=cross)
        # Positive evidence of a recent slow meal is useful; absence in the archived curve
        # is ambiguous unless its treatment snapshot covers the whole five-hour interval.
        slow = any(kind == "carbohydrate" and duration == 300 and 2*HOUR <= at-t <= 5*HOUR
                   for t, kind, _, duration in curve["tx"])
        if not slow and (curve["window"] is None or curve["window"] > at-5*HOUR):
            slow = None
        reason = "noCrossing" if r["status"] == "noWarning" else r.get("detail")
        decisions.append(Decision(at, ref, r["sensorID"], r["currentMgdl"], LOW, windows,
                                  {reason} if reason else set(), at if r["status"] == "warningRequested" else None,
                                  r["status"] == "warningRequested", slow=slow))
    return decisions, statuses, ordinary, treatments


def outside(value, direction, threshold):
    return value > threshold if direction == "high" else value < threshold


def ml_key(d):
    m = d.ml or {}
    return (m.get("mlModelID"), m.get("mlModelVersion"))


def ml_windows(d):
    m = d.ml or {}
    if m.get("reason") or not all(ml_key(d)) or not m.get("at") or not m.get("mlTrainedAt"):
        return {}
    ready = meal.stamp(m["at"])
    if (meal.stamp(m["mlTrainedAt"]) > d.at or ready < d.at or ready - d.reference > GAP
            or m.get("currentMgdl") != d.glucose):
        return {}
    return {w["minutes"]: w for w in m.get("windows", [])}


def first_readings(rows):
    """First valid engine opportunity wins. Never borrow ML from a different decision."""
    first = {}
    for d in sorted(rows, key=lambda d: d.at):
        if not d.reasons & NON_OPPORTUNITIES:
            key = d.sensor, d.reference
            previous = first.get(key)
            if previous is None or (not any(w.get("covered") for w in previous.windows.values())
                                    and any(w.get("covered") for w in d.windows.values())):
                first[key] = d
    return list(first.values())


def segments(rows, horizon, common_horizons=None, model=None):
    """Contiguous paired decision exposure. A missing window/changed threshold breaks follow-up."""
    answer = []
    for sensor in sorted({r.sensor for r in rows}):
        block = []
        for d in sorted((r for r in rows if r.sensor == sensor), key=lambda r: r.at):
            if d.reasons & NON_OPPORTUNITIES:
                continue
            required = common_horizons or (horizon,)
            valid = (d.threshold is not None and 0 <= d.at - d.reference <= GAP
                     and all(d.windows.get(m, {}).get("covered", False) for m in required))
            if model is not None:
                mw = ml_windows(d)
                valid = (valid and ml_key(d) == model and all(mw.get(m, {}).get("covered") for m in required)
                         and (d.threshold == LOW or d.ml.get("highLimitMgdl") == d.threshold)
                         and d.gate_at is not None and d.gate_at - d.reference <= GAP)
            # Only what the app already knew can decide if an opportunity existed.
            # Later finalValue smoothing/revisions are outcomes, never an input veto.
            if block and (not valid or d.at - block[-1].at > GAP or d.threshold != block[-1].threshold):
                answer.append(block)
                block = []
            if valid:
                block.append(d)
        if block:
            answer.append(block)
    return answer


def outcome_channels(rows, exported):
    """Compare two sensor outcome definitions without borrowing a missing value from the other.

    For a sensor/time with retries the first accepted live reference is authoritative.
    Simultaneous conflicting inputs stay ambiguous. Later revisions are counted, but
    cannot rewrite what was first seen. No nearest-neighbour/five-minute substitution.
    """
    live = defaultdict(dict)
    counts = Counter({k: 0 for k in ("matched", "different", "missing_final", "ambiguous_final",
                                      "ambiguous_first_reference", "later_live_variants")})
    by_sensor = defaultdict(list)
    for d in rows:
        if (d.sensor and 0 <= d.at - d.reference <= GAP and 20 <= d.glucose <= 600
                and not (d.reasons & UNRELIABLE_REFERENCE)):
            by_sensor[d.sensor].append(d)
    for sensor, candidates in by_sensor.items():
        final = exported.get(sensor, {})
        times = sorted(final)
        ordered = sorted(candidates, key=lambda d: d.reference)
        i = 0
        while i < len(ordered):
            start = i
            ref = ordered[i].reference
            while i < len(ordered) and ordered[i].reference - ref <= STAMP_TOLERANCE:
                i += 1
            attempts = ordered[start:i]
            first_at = min(d.at for d in attempts)
            first = {d.glucose for d in attempts if d.at == first_at}
            live[sensor][ref] = first
            if any(d.glucose not in first for d in attempts if d.at > first_at):
                counts["later_live_variants"] += 1
            # An ambiguous first record is still present in actual_blocks(), so
            # crossing matching never bridges it. Count categories independently.
            if len(first) != 1:
                counts["ambiguous_first_reference"] += 1
            left = bisect_left(times, ref - STAMP_TOLERANCE)
            right = bisect_right(times, ref + STAMP_TOLERANCE)
            values = set()
            for t in times[left:right]:
                values.update(final[t])
            if not values:
                counts["missing_final"] += 1
            elif len(values) != 1:
                counts["ambiguous_final"] += 1
            elif len(first) == 1:
                counts["matched" if values == first else "different"] += 1
    counts["unique_first_reference_times"] = sum(len(v) for v in live.values())
    return live, dict(counts)


def actual_blocks(samples):
    blocks = []
    block = []
    for t, values in sorted(samples.items()):
        if block and (len(values) != 1 or t - block[-1][0] > GAP):
            blocks.append(block)
            block = []
        if len(values) == 1:
            block.append((t, next(iter(values))))
    if block:
        blocks.append(block)
    return blocks


def crossings(points, direction, threshold):
    """First measured crossing; re-arm only after 15 continuous minutes back on the other side."""
    recovered_since = None
    armed = False
    result = []
    for t, v in points:
        if outside(v, direction, threshold):
            if armed:
                result.append(t)
            armed = False
            recovered_since = None
        else:
            if recovered_since is None:
                recovered_since = t
            if t - recovered_since >= RECOVERY:
                armed = True
    return result


def signals(block, horizon, direction, residual, neutral=False, left_censored=False):
    """One hypothetical early message per run; ordinary requests always remain independent."""
    additions = []
    latched = left_censored
    clear_since = None
    ordinary = sorted({d.requested for d in block if d.requested is not None})
    for d in block:
        w = d.windows[horizon]
        curve = bool(w.get(direction))
        if residual:
            curve |= bool(w.get("residual" + direction.capitalize()))
        allowed = {"noCrossing"}
        if neutral and direction == "high":
            allowed.add("activeInsulinNoPositivePenSuggestion")
        measured = outside(d.glucose, direction, d.threshold)
        if measured or d.ordinary_eligible or d.requested is not None or "repeatLimit" in d.reasons:
            latched = True
            clear_since = None
        elif not curve:
            if clear_since is None:
                clear_since = d.at
            if d.at - clear_since >= RECOVERY:
                latched = False
        else:
            clear_since = None
            if not latched and d.reasons and d.reasons <= allowed:
                additions.append(d.at)
                latched = True
    return ordinary, additions


def model_signals(block, horizon, direction, mode):
    """Simulated requests on one paired timeline; each model keeps its own ready time."""
    ordinary = sorted({d.requested for d in block if d.requested is not None})
    def simulated(personal, supplement=False):
        result = []
        latched = True
        clear_since = None
        last_sent = None
        for i, d in enumerate(block):
            if personal:
                window = ml_windows(d)[horizon]
                now = max(meal.stamp(d.ml["at"]), d.gate_at)
                wants = bool(window.get(direction)) or d.ml.get(direction + "Already") is True
            else:
                now = max(d.at, d.gate_at)
                wants = bool(d.windows[horizon].get(direction)) or d.already
            if i + 1 < len(block) and now >= block[i + 1].at:
                continue
            measured = outside(d.glucose, direction, d.threshold)
            if mode == "first_possible":
                if d.gate_allowed and wants and not measured:
                    result.append(now)
                continue
            if measured or (supplement and d.ordinary_eligible):
                latched, clear_since = True, None
                continue
            if not wants:
                if clear_since is None:
                    clear_since = now
                if now - clear_since >= RECOVERY:
                    latched = False
                continue
            clear_since = None
            if latched or not d.gate_allowed or (last_sent is not None and now-last_sent < 30*60):
                continue
            if supplement:
                before = bisect_right(ordinary, now)
                if before and now-ordinary[before-1] < 30*60:
                    continue
            result.append(now)
            last_sent = now
            latched = True
        return result
    if mode == "ml_supplement":
        return ordinary, simulated(True, supplement=True)
    return simulated(False), simulated(True)


def lead(alerts, crossing, horizon, previous):
    i = bisect_left(alerts, max(previous, crossing - horizon * 60))
    if i < len(alerts) and alerts[i] < crossing:
        return (crossing - alerts[i]) / 60
    return None


def score(rows, samples, tx, direction, horizon, residual=False, neutral=False, common_horizons=None,
          model=None, mode=None, timezone=None):
    """Match all methods to first measured crossings in a fixed 60-minute assessment period."""
    exposures, day_counts = defaultdict(list), Counter()
    episodes, stage_pairs = [], []
    gaps = 0
    night_episodes = []
    possible_episodes = []
    uncovered = Counter(m for d in rows for m in (30, 45, 60) if not d.windows.get(m, {}).get("covered"))
    blocks = segments(rows, horizon, common_horizons, model)
    actual = {s: [(p, [t for t, _ in p]) for p in actual_blocks(v)] for s,v in samples.items()}
    for block in blocks:
        start, stop = block[0].at, block[-1].at
        if stop - start < HOUR:
            gaps += 1
            continue
        sensor = block[0].sensor
        times = [d.at for d in block]
        for points, measured_times in actual.get(sensor, ()):
            if points[-1][0] <= start or points[0][0] >= stop:
                continue
            lo, hi = max(start, points[0][0]), min(stop, points[-1][0])
            if hi - lo < HOUR:
                gaps += 1
                continue
            sub = block[bisect_left(times, lo):bisect_right(times, hi)]
            if not sub:
                continue
            sub_times = [d.at for d in sub]
            lo, hi = sub_times[0], sub_times[-1]
            if hi-lo < HOUR:
                gaps += 1
                continue
            if model is not None:
                baseline, extra = model_signals(sub, horizon, direction, mode)
                if mode == "ml_vs_engine":
                    possible = model_signals(sub, horizon, direction, "first_possible")
            else:
                baseline, extra = signals(sub, horizon, direction, residual, neutral, left_censored=True)
            predicted = [d.at for d in sub if d.windows[horizon].get(direction)]
            eligible = sorted(d.eligible_at if d.eligible_at is not None else d.at
                              for d in sub if d.ordinary_eligible)
            previous = lo
            visible = points[bisect_left(measured_times, lo-RECOVERY-GAP):bisect_right(measured_times, hi)]
            for t in crossings(visible, direction, block[0].threshold):
                first_opportunity = previous
                previous = max(previous, t + .001)
                if t < lo + HOUR:
                    continue
                # A forecast horizon bounds information available at decision time. Apply the
                # SAME outcome matching window to short and long forecasts even when CGM is late.
                b = lead(baseline, t, 60, first_opportunity)
                e = lead(extra, t, 60, first_opportunity)
                a = max(x for x in (b, e) if x is not None) if b is not None or e is not None else None
                if mode == "ml_vs_engine":
                    a = e
                best = max((x for x in (a, b) if x is not None), default=None)
                interval = t - (best*60 if best is not None else HOUR)
                start_idx = max(0, bisect_right(sub_times, interval) - 1)
                end_idx = bisect_right(sub_times, t)
                before = sub[start_idx:end_idx]
                if not before:
                    continue
                events = tx.get(sensor, set())
                complete = all(d.treatments_known for d in before)
                def intervened(kind):
                    if any(interval < time <= t and typ == kind for time, typ in events):
                        return True
                    return False if complete else None
                episodes.append((b, a, before[-1].slow, intervened("carbohydrate"), intervened("bolus")))
                if mode == "ml_vs_engine":
                    first_engine = lead(possible[0], t, 60, first_opportunity)
                    first_ml = lead(possible[1], t, 60, first_opportunity)
                    # These estimates only use shared actual safety gates. Message
                    # latching and repetition are measured by the separate policy.
                    possible_episodes.append((first_engine, first_ml, *episodes[-1][2:]))
                if timezone and datetime.fromtimestamp(t, timezone).hour < 6:
                    night_episodes.append(episodes[-1])
                stage_pairs.append((lead(predicted,t,60,first_opportunity),
                                    lead(eligible,t,60,first_opportunity), b))
            # The first hour initializes latching and gives every episode a full lookback.
            # Right-edge signals count as extra requests, not as false alerts without future CGM.
            cursor = lo + HOUR
            while cursor < hi:
                day = int(cursor // DAY)
                end = min(hi, (day + 1) * DAY)
                exposures[day].append((cursor,end))
                cursor = end
            for t in extra:
                if lo + HOUR <= t < hi:
                    day_counts[int(t // DAY)] += 1
            if mode == "ml_vs_engine":
                for t in baseline:
                    if lo + HOUR <= t < hi:
                        day_counts[int(t // DAY)] -= 1
    def summary(eps):
        paired = [a-b for b, a, *_ in eps if a is not None and b is not None]
        n = len(eps)
        out = dict(episodes=n, paired=len(paired), median_extra_minutes=round(median(paired),1) if paired else None,
                   newly_caught=sum(b is None and a is not None for b,a,*_ in eps),
                   lost_vs_baseline=sum(b is not None and a is None for b,a,*_ in eps),
                   missed=sum(a is None for _,a,*_ in eps), baseline_missed=sum(b is None for b,*_ in eps),
                   later_food=sum(food is True for _,_,_,food,_ in eps),
                   later_food_unknown=sum(food is None for _,_,_,food,_ in eps),
                   later_insulin=sum(insulin is True for _,_,_,_,insulin in eps),
                   later_insulin_unknown=sum(insulin is None for _,_,_,_,insulin in eps),
                   slow_meal_status_unknown=sum(slow is None for _,_,slow,_,_ in eps))
        for minutes in (15, 30):
            for prefix, index in [("", 1), ("baseline_", 0)]:
                count = sum(ep[index] is not None and ep[index] >= minutes for ep in eps)
                key = "at_least_" + str(minutes)
                out[prefix+key] = count
                out[prefix+"pct_"+key] = round(100*count/n,1) if n else None
        return out
    def median_minutes(values):
        return dict(n=len(values), median_minutes=round(median(values),2) if values else None)
    def stage_delay(i,j):
        return median_minutes([group[i]-group[j] for group in stage_pairs
                               if group[i] is not None and group[j] is not None and group[i] >= group[j]])
    days = []
    overlap_days = 0
    for day, intervals in exposures.items():
        ordered = sorted(intervals)
        if any(start < prev_end for (_,prev_end),(start,_) in zip(ordered, ordered[1:])):
            overlap_days += 1
            continue
        if sum(end-start for start,end in ordered) >= .9*DAY:
            days.append(day)
    result = dict(**summary(episodes), usable_days=len(days), overlapping_source_days=overlap_days,
                extra_requests_per_day=(round(sum(day_counts[d] for d in days)/len(days),2) if days else None),
                insufficient_overlap_segments=gaps,
                uncovered_decisions={m:uncovered[m] for m in (30,45,60)},
                stage_timing=dict(first_curve_to_eligible=stage_delay(0,1), eligible_to_requested=stage_delay(1,2),
                                  first_curve_to_requested=stage_delay(0,2),
                                  curve_lead=median_minutes([v for v,_,_ in stage_pairs if v is not None]),
                                  eligible_lead=median_minutes([v for _,v,_ in stage_pairs if v is not None]),
                                  requested_lead=median_minutes([v for _,_,v in stage_pairs if v is not None])),
                slow_2_to_5h=summary([e for e in episodes if e[2] is True]))
    if model is not None:
        # A prospective comparison of possible messages cannot establish system delivery.
        del result["stage_timing"]
        if mode == "ml_vs_engine":
            first = summary(possible_episodes)
            # Treatment annotations above refer to the first modelled message.
            result["first_possible"] = {k:v for k,v in first.items() if not k.startswith(("later_", "slow_"))}
        result["night_00_to_06"] = summary(night_episodes)
        result["night_00_to_06"]["paired_decisions"] = sum(
            timezone is not None and datetime.fromtimestamp(d.at, timezone).hour < 6 for b in blocks for d in b)
        result["slow_2_to_5h"]["paired_decisions"] = sum(d.slow is True for b in blocks for d in b)
        result["paired_decisions"] = sum(len(b) for b in blocks)
        result["observed_hours_after_warmup"] = round(sum(b-a for spans in exposures.values() for a,b in spans)/HOUR, 2)
        result["net_extra_requests_per_usable_week"] = (round(7*sum(day_counts[d] for d in days)/len(days), 2)
                                                        if days else None)
    return result


def legacy_request_leads(ordinary, samples):
    """Observed accepted low requests followed by first measured low before a CGM gap."""
    leads = []
    for sensor, observations in samples.items():
        requests = sorted({t for (s,_),t in ordinary.items() if s==sensor})
        for pts in actual_blocks(observations):
            previous = pts[0][0]
            for t in crossings(pts, "low", LOW):
                value = lead(requests, t, 30, previous)
                if value is not None:
                    leads.append(value)
                previous = t + .001
    return dict(matched_low_episodes=len(leads), median_minutes=round(median(leads),1) if leads else None)


def compare_personal(decisions, samples, tx, cutoff, timezone_name):
    zone = ZoneInfo(timezone_name)
    unique = {side: first_readings(decisions[side]) for side in ("high", "low")}
    attempted = [d for d in unique["low"] if d.ml is not None]
    split = cutoff if cutoff is not None else (min((d.at for d in attempted), default=0) + 14*DAY if attempted else None)
    model_keys = sorted({ml_key(d) for d in attempted if all(ml_key(d))})
    report = dict(holdout_start_unix=split, timezone=timezone_name, night_local_hours=[0, 6],
                  outcomes="first contemporaneous sensor value; ambiguous samples and gaps break follow-up",
                  weekly_cost="projected per seven UTC days with at least 90% paired exposure",
                  ml_rows=len(attempted), observations_without_ml=len(unique["low"])-len(attempted),
                  periods={})
    for side, rows in unique.items():
        for period in ("initial", "later"):
            group = [d for d in rows if split is not None and (d.at >= split) == (period == "later")]
            # First reference values in this period are the outcome. Never borrow predictions
            # or allow recovery, warning latches or a full lookback to cross the temporal split.
            live, _ = outcome_channels(group, samples)
            cohort = dict(first_readings=len(group), ml_attempts=sum(d.ml is not None for d in group),
                          ml_unavailable=dict(Counter(d.ml.get("reason") or "invalidMetadataOrTiming"
                              for d in group if d.ml is not None and not ml_windows(d))), models={})
            cohort["engine_evaluable_episodes"] = {
                h:score(group, live, tx, side, h)["episodes"] for h in (30, 45, 60)}
            for model in model_keys:
                relevant = [d for d in group if ml_key(d) == model]
                if not relevant:
                    continue
                methods = {}
                for h in (30, 45, 60):
                    covered = sum(ml_windows(d).get(h, {}).get("covered", False) for d in relevant)
                    methods[str(h)] = dict(model_attempts=len(relevant), ml_covered=covered,
                        ml_partial_or_unavailable=len(relevant)-covered)
                    for mode in ("ml_vs_engine", "ml_supplement"):
                        methods[str(h)][mode] = score(group, live, tx, side, h, model=model, mode=mode, timezone=zone)
                # Report the full engine-evaluable episode denominator for this model
                # generation, alongside paired complete episodes. Missing ML is unknown.
                only_model = [d if ml_key(d)==model else replace(d, windows={}) for d in group]
                for h in (30, 45, 60):
                    control = score(only_model, live, tx, side, h)
                    methods[str(h)]["engine_episodes_with_known_model"] = control["episodes"]
                cohort["models"][model[0]+"|"+model[1]] = methods
            report["periods"][side+"_"+period] = cohort
    return report


def evaluate(journal, actual_csv, old_forecasts=None, old_low=None, cutoff=None, timezone="Europe/Copenhagen"):
    if journal.is_dir():
        paths = sorted(journal.glob("*.alerts.jsonl")) or sorted(journal.glob("alert-observations.jsonl"))
    else:
        paths = [journal]
    issues = []
    decisions, reasons = prospective(paths, issues)
    # A missing alert can change both the threshold crossing and the repeat gate.
    # Do not publish paired scores from an incomplete timeline.
    if issues:
        return dict(status="unresolved", journal_issues=issues)
    readings = meal.exported_observations(actual_csv)
    samples = defaultdict(lambda: defaultdict(set))
    for (source,sensor), obs in readings.items():
        if source == "sensor:" + sensor:
            for t, values in obs.items():
                samples[sensor][t].update(values)
    tx = defaultdict(set)
    for direction_rows in decisions.values():
        for d in direction_rows:
            for t,k in [(d.last_food,"carbohydrate"),(d.last_bolus,"bolus")]:
                if t is not None and t <= d.at:
                    tx[d.sensor].add((t,k))
    first = min((d.at for rows in decisions.values() for d in rows), default=None)
    split = cutoff if cutoff is not None else (first + 14*DAY if first is not None else None)
    output = {"prospective_opportunities": {s:len(decisions[s]) for s in ("high","low")},
              "stage_reasons":dict(reasons), "holdout_start_unix":split,
              "outcome_window_minutes":60, "usable_day_minimum_observed_fraction":0.9}
    for side in ("high","low"):
        rows = decisions[side]
        for period, group in (("initial",[d for d in rows if d.at < split]),
                              ("later",[d for d in rows if d.at >= split])):
            def methods(common, outcomes):
                out = {}
                for m in common:
                    for residual, neutral in [(False,False),(True,False)] + ([(False,True)] if side=="high" else []):
                        name = f"{m}m" + ("+residual" if residual else "") + ("+neutral" if neutral else "")
                        out[name] = score(group, outcomes, tx, side, m, residual, neutral, common_horizons=common)
                return out
            live, comparison = outcome_channels(group, samples)
            key = side+"_"+period
            output[key] = methods((30,45,60), samples)
            sensitivity = dict(reference_comparison=comparison,
                               first_live_reference=methods((30,45,60), live))
            output.setdefault("outcome_sensitivity", {})[key] = sensitivity
            if any(not d.windows.get(60, {}).get("covered") for d in group):
                output[key+"_paired_30_45"] = methods((30,45), samples)
                sensitivity["first_live_reference_paired_30_45"] = methods((30,45), live)
    output["personal_model"] = compare_personal(decisions, samples, tx, cutoff, timezone)
    if old_forecasts and old_low:
        rows, statuses, ordinary, archived_tx = legacy_low(old_forecasts,old_low)
        historical_tx = defaultdict(set)
        for (source,sensor), events in archived_tx.items():
            if source == "sensor:" + sensor:
                historical_tx[sensor].update(events)
        live, comparison = outcome_channels(rows, samples)
        sensitivity = dict(reference_comparison=comparison,
            evidence="First qualified currentMgdl at archived decision references only; gaps are retained.",
            low={m:score(rows,live,historical_tx,"low",m,common_horizons=(30,45,60)) for m in (30,45,60)},
            low_paired_30_45={m:score(rows,live,historical_tx,"low",m,common_horizons=(30,45)) for m in (30,45)})
        output["legacy"] = dict(outcome_sensitivity=sensitivity, archived_low_status=dict(statuses), matched_curves=len(rows),
            accepted_request_outcomes=legacy_request_leads(ordinary,samples),
            comparable_windows={m:sum(d.windows[m]["covered"] for d in rows) for m in (30,45,60)},
            evidence="Historical home curves matched on recorded low-safety summaries; extra horizons are exploratory.",
            low={m:score(rows,samples,historical_tx,"low",m,common_horizons=(30,45,60)) for m in (30,45,60)},
            low_paired_30_45={m:score(rows,samples,historical_tx,"low",m,common_horizons=(30,45)) for m in (30,45)})
    return output


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("journal", type=Path, help="Local GlucoseForecastLog directory or exported alert-observations.jsonl")
    p.add_argument("actual_csv", type=Path)
    p.add_argument("--old-forecasts", type=Path)
    p.add_argument("--old-low", type=Path)
    p.add_argument("--holdout-start", type=meal.stamp, help="Preselected UTC ISO date/time; default first decision + 14 days")
    p.add_argument("--timezone", default="Europe/Copenhagen", help="IANA time zone for the night subgroup (00:00–06:00)")
    a=p.parse_args()
    print(json.dumps(evaluate(a.journal,a.actual_csv,a.old_forecasts,a.old_low,a.holdout_start,a.timezone),indent=2,sort_keys=True))
