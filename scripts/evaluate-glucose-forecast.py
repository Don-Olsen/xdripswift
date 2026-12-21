#!/usr/bin/env python3
"""Offline prospective forecast evaluation. Never downloads data or changes app data.

Inputs (UTF-8 CSV, RFC 4180 quoting):
  forecast: xDrip Home Screen > Export forecast log, schema_version=1, 2 or 3.
  glucose: date_utc,glucose_mgdl,source_identity,sensor_identity
Timestamps must be ISO 8601 UTC (Z or +00:00); glucose must be mg/dL.
Source and sensor identities must match the forecast export exactly. Blank sensor
identity cannot establish a match and is reported, never combined across sensors.

For each +30/+60/+120 point, target = referenceDate + offset. Compare forecast
and unchanged-reference baseline with the SAME nearest valid actual reading
within +/-150 seconds of target. Equal-distance ties use the earlier reading.
No interpolation. Actuals outside 20..600 mg/dL or nonfinite are excluded and
reported. Conflicting actual values at one source/sensor/time are all excluded.
Target and matched actual must both be strictly after computedAt; otherwise the
point is reported as retrospective, never scored as a future forecast. Presentation
records additionally require target and actual to be strictly after presentedAt.
Engine, ML before the display cap, displayed and unchanged-reference errors use
the SAME matched ML-available pairs; engine fallback is reported separately.

Positive bias means overprediction; a large error is >=3 mmol/L (using the
app's conversion 18.01801801801802 mg/dL per mmol/L). Range counts classify
the single matched point at each offset, never an episode or a delivered alarm.
Separate results by engine,
configured horizon, and evaluated offset. Availability describes retained logged
records, not all Home refreshes or continuous day coverage. The logger preserves
one first valid result and throttles identical unavailable records; this export
cannot reconstruct every calculation attempt, later meals, or later insulin.
"""
from __future__ import annotations

import argparse
import bisect
import csv
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
import json
import math
from pathlib import Path
import statistics
from typing import TextIO

MGDL_PER_MMOLL = 18.01801801801802
MATCH_TOLERANCE_SECONDS = 150
LARGE_ERROR_MMOLL = 3.0
LOW_MGDL = 70
HIGH_MGDL = 180
EVALUATION_OFFSETS = (30, 60, 120)
FORECAST_FIELDS = {
    "schema_version", "record_type", "engine_version", "source_identity", "sensor_identity",
    "reference_identity", "reference_date_utc", "computed_at_utc", "horizon_minutes",
    "reference_glucose_mgdl", "offset_minutes", "prediction_mgdl", "reason",
}
PRESENTATION_FIELDS = {
    "model_id", "ml_prediction_mgdl", "displayed_prediction_mgdl",
    "low_glucose_cap_applied", "presented_at_utc",
}
POINT_FIELDS = {"offset_minutes", "prediction_mgdl", "ml_prediction_mgdl",
                "displayed_prediction_mgdl", "low_glucose_cap_applied"}
GLUCOSE_FIELDS = {"date_utc", "glucose_mgdl", "source_identity", "sensor_identity"}


class InputError(ValueError):
    pass


def utc(value: str, field_name: str) -> datetime:
    try:
        result = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if result.tzinfo is None or result.utcoffset() != timedelta(0):
            raise ValueError("not UTC")
        return result.astimezone(timezone.utc)
    except (ValueError, TypeError) as exc:
        raise InputError(f"{field_name} must be an explicit ISO 8601 UTC timestamp") from exc


def number(value: str, field_name: str) -> float:
    try:
        result = float(value)
        if not math.isfinite(result):
            raise ValueError("not finite")
        return result
    except (ValueError, TypeError) as exc:
        raise InputError(f"{field_name} must contain a finite number") from exc


def integer(value: str, field_name: str) -> int:
    value_float = number(value, field_name)
    if not value_float.is_integer():
        raise InputError(f"{field_name} must be an integer")
    return int(value_float)


def rows(handle: TextIO, required: set[str]):
    reader = csv.DictReader(handle)
    if reader.fieldnames is None or not required.issubset(reader.fieldnames):
        raise InputError("Missing CSV columns: " + ", ".join(sorted(required - set(reader.fieldnames or []))))
    if len(reader.fieldnames) != len(set(reader.fieldnames)):
        raise InputError("Duplicate CSV column names")
    for row in reader:
        if None in row or any(value is None for value in row.values()):
            raise InputError(f"CSV line {reader.line_num} has an incorrect column count")
        yield row


@dataclass
class Forecast:
    engine: str
    horizon: int
    reference_identity: str
    source: str
    sensor: str
    reference: datetime
    computed: datetime
    glucose: float
    points: dict[int, float] = field(default_factory=dict)


@dataclass
class Presentation(Forecast):
    model: str | None = None
    presented: datetime | None = None
    ml_points: dict[int, float] = field(default_factory=dict)
    displayed_points: dict[int, float] = field(default_factory=dict)
    capped_points: dict[int, bool] = field(default_factory=dict)
    metadata: tuple = ()


def glucose_number(value: str, field_name: str) -> float:
    result = number(value, field_name)
    if not 20 <= result <= 600:
        raise InputError(f"{field_name} outside 20..600 mg/dL")
    return result


def read_forecasts(handle: TextIO):
    forecasts: dict[tuple, Forecast] = {}
    presentations: dict[tuple, Presentation] = {}
    unavailable: dict[tuple, dict] = {}
    duplicate_point_rows = duplicate_presentation_rows = 0
    for row in rows(handle, FORECAST_FIELDS):
        schema = row["schema_version"]
        if schema not in ("1", "2", "3"):
            raise InputError("Unsupported forecast schema_version")
        is_presentation = row["record_type"] == "presentation"
        if is_presentation:
            if schema != "3":
                raise InputError("Presentation records require schema_version 3")
            if not PRESENTATION_FIELDS.issubset(row):
                raise InputError("Presentation record is missing presentation CSV columns")
        elif any(row.get(name, "") for name in PRESENTATION_FIELDS):
            raise InputError("Only presentation records may contain presentation fields")
        engine = row["engine_version"]
        if not engine:
            raise InputError("engine_version is missing")
        horizon = integer(row["horizon_minutes"], "horizon_minutes")
        computed = utc(row["computed_at_utc"], "computed_at_utc")
        source, sensor = row["source_identity"], row["sensor_identity"]
        identity = row["reference_identity"]
        reference = utc(row["reference_date_utc"], "reference_date_utc") if row["reference_date_utc"] else None
        if row["record_type"] == "unavailable":
            if not row["reason"] or row["prediction_mgdl"] or row["offset_minutes"]:
                raise InputError("Unavailable record needs a reason and no prediction point")
            key = (engine, horizon, identity, source, sensor, reference, computed, row["reason"])
            unavailable[key] = {"engine": engine, "horizon": horizon, "reason": row["reason"],
                                "computed": computed, "reference": reference}
            continue
        if row["record_type"] not in ("forecast", "presentation"):
            raise InputError("Unknown record_type")
        if horizon not in (60, 120):
            raise InputError("Valid forecast horizon_minutes must be 60 or 120")
        if reference is None or not identity or row["reason"]:
            raise InputError("Forecast needs reference identity/date and no unavailable reason")
        if reference > computed:
            raise InputError("Forecast reference date cannot be after computed_at_utc")
        glucose = glucose_number(row["reference_glucose_mgdl"], "reference_glucose_mgdl")
        prediction = glucose_number(row["prediction_mgdl"], "prediction_mgdl")
        offset = integer(row["offset_minutes"], "offset_minutes")
        if offset < 0 or offset > horizon or offset % 5:
            raise InputError("Prediction offset must be a five-minute point within its horizon")
        if is_presentation:
            presented = utc(row["presented_at_utc"], "presented_at_utc")
            if presented < computed:
                raise InputError("presented_at_utc cannot be before computed_at_utc")
            model = row["model_id"] or None
            displayed = glucose_number(row["displayed_prediction_mgdl"], "displayed_prediction_mgdl")
            ml = capped = None
            if model is not None:
                ml = glucose_number(row["ml_prediction_mgdl"], "ml_prediction_mgdl")
                if row["low_glucose_cap_applied"] not in ("true", "false"):
                    raise InputError("ML presentation needs an explicit true/false low_glucose_cap_applied")
                capped = row["low_glucose_cap_applied"] == "true"
                if (capped and not displayed == prediction < ml) or (not capped and displayed != ml):
                    raise InputError("Inconsistent displayed prediction and low-glucose cap fields")
            elif row["ml_prediction_mgdl"] or row["low_glucose_cap_applied"] or displayed != prediction:
                raise InputError("Engine fallback requires blank model/ML/cap and displayed equal to engine")
            key = (engine, horizon, identity, source, sensor, model)
            metadata = tuple(sorted((name, value) for name, value in row.items() if name not in POINT_FIELDS))
            previous = presentations.get(key)
            if previous is None:
                previous = Presentation(engine, horizon, identity, source, sensor, reference, computed, glucose,
                                        model=model, presented=presented, metadata=metadata)
                presentations[key] = previous
            elif previous.metadata != metadata:
                raise InputError("Conflicting immutable presentation metadata for one reference/source/sensor/horizon/engine/model")
            if offset in previous.points:
                if (previous.points[offset], previous.ml_points.get(offset), previous.displayed_points[offset],
                        previous.capped_points.get(offset)) != (prediction, ml, displayed, capped):
                    raise InputError("Conflicting presentation points for one immutable record")
                duplicate_presentation_rows += 1
            previous.points[offset] = prediction
            previous.displayed_points[offset] = displayed
            if ml is not None:
                previous.ml_points[offset] = ml
                previous.capped_points[offset] = capped
            continue
        # Preserve legacy forecast identity/conflict handling independently of
        # presentation records: their engine values may come from a later calculation.
        key = (engine, horizon, identity)
        candidate = Forecast(engine, horizon, identity, source, sensor, reference, computed, glucose)
        previous = forecasts.get(key)
        if previous is None:
            forecasts[key] = candidate
            previous = candidate
        elif (previous.source, previous.sensor, previous.reference, previous.computed, previous.glucose) != (
                source, sensor, reference, computed, glucose):
            raise InputError("Conflicting immutable forecast metadata for the same reference/horizon/engine")
        if offset in previous.points:
            if previous.points[offset] != prediction:
                raise InputError("Conflicting forecast points for one immutable record")
            duplicate_point_rows += 1
        previous.points[offset] = prediction
    for forecast in [*forecasts.values(), *presentations.values()]:
        if 0 not in forecast.points or forecast.points[0] != forecast.glucose:
            raise InputError("Forecast offset zero must match reference_glucose_mgdl")
        if isinstance(forecast, Presentation) and (
                forecast.displayed_points[0] != forecast.glucose or
                (forecast.model is not None and forecast.ml_points[0] != forecast.glucose)):
            raise InputError("Presentation ML/displayed offset zero must match reference_glucose_mgdl")
    return (list(forecasts.values()), list(unavailable.values()), list(presentations.values()),
            duplicate_point_rows, duplicate_presentation_rows)


def read_glucose(handle: TextIO):
    records: dict[tuple, float] = {}
    conflicts: set[tuple] = set()
    counts = {"input_rows": 0, "invalid_rows": 0, "duplicate_rows": 0, "conflicting_timestamps": 0}
    for row in rows(handle, GLUCOSE_FIELDS):
        counts["input_rows"] += 1
        try:
            date = utc(row["date_utc"], "date_utc")
            value = number(row["glucose_mgdl"], "glucose_mgdl")
            if not 20 <= value <= 600 or not row["source_identity"] or not row["sensor_identity"]:
                raise InputError("Invalid glucose or source/sensor identity")
        except InputError:
            counts["invalid_rows"] += 1
            continue
        key = (row["source_identity"], row["sensor_identity"], date)
        if key in conflicts:
            continue
        if key in records:
            if records[key] == value:
                counts["duplicate_rows"] += 1
            else:
                del records[key]
                conflicts.add(key)
            continue
        records[key] = value
    counts["conflicting_timestamps"] = len(conflicts)
    grouped: dict[tuple, list[tuple[datetime, float]]] = {}
    for (source, sensor, date), value in records.items():
        grouped.setdefault((source, sensor), []).append((date, value))
    for values in grouped.values():
        values.sort()
    counts["valid_unique_readings"] = len(records)
    return {key: ([item[0] for item in values], values) for key, values in grouped.items()}, counts


def nearest(actuals, source: str, sensor: str, target: datetime):
    dates, values = actuals.get((source, sensor), ([], []))
    index = bisect.bisect_left(dates, target)
    candidates = values[max(0, index - 1):index + 1]
    if not candidates:
        return None
    result = min(candidates, key=lambda value: (abs((value[0] - target).total_seconds()), value[0]))
    return result if abs((result[0] - target).total_seconds()) <= MATCH_TOLERANCE_SECONDS else None


def distribution(values: list[float]):
    return {"count": len(values), "minimum": min(values) if values else None,
            "mean": statistics.fmean(values) if values else None, "maximum": max(values) if values else None}


def paired_metrics(pairs: list[tuple[float, float]]):
    """Keep predictions and outcomes paired until both error and range are scored."""
    def range_counts(in_range):
        hits = missed = false_positives = correct_negatives = 0
        for prediction, actual in pairs:
            if in_range(actual):
                if in_range(prediction):
                    hits += 1
                else:
                    missed += 1
            elif in_range(prediction):
                false_positives += 1
            else:
                correct_negatives += 1
        return {"hits": hits, "missed": missed, "false_positives": false_positives,
                "correct_negatives": correct_negatives}

    errors = [prediction - actual for prediction, actual in pairs]
    threshold = LARGE_ERROR_MMOLL * MGDL_PER_MMOLL
    count = len(errors)
    mae = statistics.fmean(abs(value) for value in errors) if errors else None
    bias = statistics.fmean(errors) if errors else None
    large = sum(abs(value) >= threshold for value in errors)
    return {"count": count, "mae_mgdl": mae, "mae_mmoll": mae / MGDL_PER_MMOLL if mae is not None else None,
            "bias_mgdl": bias, "bias_mmoll": bias / MGDL_PER_MMOLL if bias is not None else None,
            "large_error_count": large, "large_error_percent": large / count * 100 if count else None,
            "low_points": range_counts(lambda value: value < LOW_MGDL),
            "high_points": range_counts(lambda value: value > HIGH_MGDL)}


def time_span(values: list[datetime]):
    return {"first_utc": min(values).isoformat() if values else None,
            "last_utc": max(values).isoformat() if values else None,
            "utc_dates": len({value.date() for value in values})}


def evaluate_presentations(presentations: list[Presentation], actuals):
    """Evaluate each immutable model cohort without selecting different variant pairs."""
    results, availability = [], []
    configurations = sorted({(x.engine, x.horizon, x.model) for x in presentations},
                            key=lambda item: (item[0], item[1], item[2] is not None, item[2] or ""))
    for engine, horizon, model in configurations:
        records = [x for x in presentations if (x.engine, x.horizon, x.model) == (engine, horizon, model)]
        group = {"engine_version": engine, "horizon_minutes": horizon, "model_id": model}
        ml_available = sum(bool(x.ml_points) for x in records)
        availability.append({**group, "presentation_records": len(records),
                             "ml_available_records": ml_available,
                             "ml_unavailable_records": len(records) - ml_available,
                             "ml_unavailable_reason": "not_recorded" if ml_available < len(records) else None,
                             "reference_period": time_span([x.reference for x in records]),
                             "computed_period": time_span([x.computed for x in records]),
                             "presented_period": time_span([x.presented for x in records])})
        for offset in EVALUATION_OFFSETS:
            if offset > horizon:
                continue
            counts = {"presentation_records": len(records), "missing_prediction_point": 0,
                      "target_not_after_computed_at": 0, "target_not_after_presented_at": 0,
                      "missing_source_or_sensor_identity": 0, "missing_followup_measurement": 0,
                      "matched_actual_not_after_computed_at": 0, "matched_actual_not_after_presented_at": 0,
                      "ml_available_points": 0, "ml_unavailable_points": 0,
                      "low_glucose_cap_applied_points": 0, "low_glucose_cap_applied_comparable_pairs": 0}
            pairs = {name: [] for name in ("engine", "ml", "displayed", "unchanged_reference")}
            fallback_pairs = {name: [] for name in ("engine", "displayed", "unchanged_reference")}
            target_computed, target_presented, actual_computed, actual_presented = [], [], [], []
            match_offsets, matched_dates, references, presented_dates = [], [], [], []
            fallback_dates, fallback_actual_computed, fallback_actual_presented = [], [], []
            for record in records:
                if offset not in record.points:
                    counts["missing_prediction_point"] += 1
                    continue
                has_ml = offset in record.ml_points
                counts["ml_available_points" if has_ml else "ml_unavailable_points"] += 1
                capped = record.capped_points.get(offset, False)
                counts["low_glucose_cap_applied_points"] += int(capped)
                try:
                    target = record.reference + timedelta(minutes=offset)
                except OverflowError as exc:
                    raise InputError("Forecast target date is outside the supported date range") from exc
                if target <= record.computed:
                    counts["target_not_after_computed_at"] += 1
                    continue
                if target <= record.presented:
                    counts["target_not_after_presented_at"] += 1
                    continue
                if not record.source or not record.sensor:
                    counts["missing_source_or_sensor_identity"] += 1
                    continue
                actual = nearest(actuals, record.source, record.sensor, target)
                if actual is None:
                    counts["missing_followup_measurement"] += 1
                    continue
                if actual[0] <= record.computed:
                    counts["matched_actual_not_after_computed_at"] += 1
                    continue
                if actual[0] <= record.presented:
                    counts["matched_actual_not_after_presented_at"] += 1
                    continue
                compared = pairs if has_ml else fallback_pairs
                compared["engine"].append((record.points[offset], actual[1]))
                compared["displayed"].append((record.displayed_points[offset], actual[1]))
                compared["unchanged_reference"].append((record.glucose, actual[1]))
                if not has_ml:
                    fallback_dates.append(actual[0])
                    fallback_actual_computed.append((actual[0] - record.computed).total_seconds() / 60)
                    fallback_actual_presented.append((actual[0] - record.presented).total_seconds() / 60)
                    continue
                compared["ml"].append((record.ml_points[offset], actual[1]))
                counts["low_glucose_cap_applied_comparable_pairs"] += int(capped)
                target_computed.append((target - record.computed).total_seconds() / 60)
                target_presented.append((target - record.presented).total_seconds() / 60)
                actual_computed.append((actual[0] - record.computed).total_seconds() / 60)
                actual_presented.append((actual[0] - record.presented).total_seconds() / 60)
                match_offsets.append((actual[0] - target).total_seconds())
                matched_dates.append(actual[0]); references.append(record.reference); presented_dates.append(record.presented)
            results.append({**group, "offset_minutes": offset, **counts,
                            "comparable_presentations": len(pairs["ml"]),
                            **{name: paired_metrics(values) for name, values in pairs.items()},
                            "target_lead_minutes_from_computed_at": distribution(target_computed),
                            "target_lead_minutes_from_presented_at": distribution(target_presented),
                            "actual_lead_minutes_from_computed_at": distribution(actual_computed),
                            "actual_lead_minutes_from_presented_at": distribution(actual_presented),
                            "matched_actual_offset_seconds_from_target": distribution(match_offsets),
                            "matched_actual_period": time_span(matched_dates),
                            "comparable_reference_period": time_span(references),
                            "comparable_presented_period": time_span(presented_dates),
                            "engine_fallback": {
                                "comparable_presentations": len(fallback_pairs["engine"]),
                                **{name: paired_metrics(values) for name, values in fallback_pairs.items()},
                                "matched_actual_period": time_span(fallback_dates),
                                "actual_lead_minutes_from_computed_at": distribution(fallback_actual_computed),
                                "actual_lead_minutes_from_presented_at": distribution(fallback_actual_presented)}})
    return results, availability


def evaluate(forecast_handle: TextIO, glucose_handle: TextIO):
    forecasts, unavailable, presentations, duplicate_rows, duplicate_presentation_rows = read_forecasts(forecast_handle)
    actuals, actual_counts = read_glucose(glucose_handle)
    configurations = sorted({(x.engine, x.horizon) for x in forecasts} |
                            {(x["engine"], x["horizon"]) for x in unavailable})
    results, availability = [], []
    for engine, horizon in configurations:
        valid = [x for x in forecasts if x.engine == engine and x.horizon == horizon]
        invalid = [x for x in unavailable if x["engine"] == engine and x["horizon"] == horizon]
        reasons: dict[str, int] = {}
        for record in invalid:
            reasons[record["reason"]] = reasons.get(record["reason"], 0) + 1
        recorded = len(valid) + len(invalid)
        availability.append({"engine_version": engine, "horizon_minutes": horizon,
                             "valid_logged_records": len(valid), "unavailable_logged_records": len(invalid),
                             "unavailable_without_reference": sum(x["reference"] is None for x in invalid),
                             "unavailable_by_reason": reasons,
                             "valid_percent_of_retained_records": len(valid) / recorded * 100 if recorded else None})
        # An unavailable invalidHorizon record is evidence, not a supported
        # prediction configuration. Keep its count/reason above without inventing
        # scored offsets, and do not let it make the entire export unreadable.
        if horizon not in (60, 120):
            continue
        for offset in EVALUATION_OFFSETS:
            if offset > horizon:
                continue
            counts = {"forecast_records": len(valid), "missing_prediction_point": 0,
                      "target_not_after_computed_at": 0, "missing_source_or_sensor_identity": 0,
                      "missing_followup_measurement": 0, "matched_actual_not_after_computed_at": 0}
            pairs, baseline_pairs, leads, match_offsets = [], [], [], []
            for forecast in valid:
                if offset not in forecast.points:
                    counts["missing_prediction_point"] += 1
                    continue
                try:
                    target = forecast.reference + timedelta(minutes=offset)
                except OverflowError as exc:
                    raise InputError("Forecast target date is outside the supported date range") from exc
                if target <= forecast.computed:
                    counts["target_not_after_computed_at"] += 1
                    continue
                if not forecast.source or not forecast.sensor:
                    counts["missing_source_or_sensor_identity"] += 1
                    continue
                actual = nearest(actuals, forecast.source, forecast.sensor, target)
                if actual is None:
                    counts["missing_followup_measurement"] += 1
                    continue
                if actual[0] <= forecast.computed:
                    counts["matched_actual_not_after_computed_at"] += 1
                    continue
                pairs.append((forecast.points[offset], actual[1]))
                baseline_pairs.append((forecast.glucose, actual[1]))
                leads.append((target - forecast.computed).total_seconds() / 60)
                match_offsets.append((actual[0] - target).total_seconds())
            results.append({"engine_version": engine, "horizon_minutes": horizon, "offset_minutes": offset,
                            **counts, "comparable_forecasts": len(pairs),
                            "forecast": paired_metrics(pairs), "unchanged_reference": paired_metrics(baseline_pairs),
                            "actual_lead_minutes_from_computed_at": distribution(leads),
                            "matched_actual_offset_seconds_from_target": distribution(match_offsets)})
    presentation_results, presentation_availability = evaluate_presentations(presentations, actuals)
    times = [x.computed for x in forecasts + presentations] + [x["computed"] for x in unavailable]
    return {"report_schema_version": 2, "match_tolerance_seconds": MATCH_TOLERANCE_SECONDS,
            "match_tie_rule": "earlier valid reading", "mgdl_per_mmoll": MGDL_PER_MMOLL,
            "large_absolute_error_threshold_mmoll": LARGE_ERROR_MMOLL,
            "point_ranges_mgdl": {"low_below": LOW_MGDL, "high_above": HIGH_MGDL},
            "bias_definition": "forecast minus actual; positive means overprediction",
            "legacy_actual_lead_definition": "In results, actual_lead_minutes_from_computed_at is target minus computed_at; presentation_results separates target and matched-actual leads.",
            "duplicate_forecast_point_rows_ignored": duplicate_rows,
            "duplicate_presentation_point_rows_ignored": duplicate_presentation_rows,
            "glucose_input": actual_counts, "availability": availability, "results": results,
            "presentation_availability": presentation_availability,
            "presentation_results": presentation_results,
            "logged_time_span": {"first_computed_at_utc": min(times).isoformat() if times else None,
                                 "last_computed_at_utc": max(times).isoformat() if times else None,
                                 "utc_dates_with_records": len({x.date() for x in times})},
            "limitations": [
                "Availability counts retained first-valid and throttled unavailable records, not every calculation attempt.",
                "Presentation comparisons use only ML-available pairs; engine fallback is counted and scored separately.",
                "Low and high counts refer to matched time points. They do not measure episodes, alarms, or treatment outcomes.",
                "ML means the existing correction-guarded centre before the low-glucose display cap, not raw model output.",
                "Presentation timestamps record acceptance for Home chart rendering, not proof that a person saw the chart.",
                "ML-unavailable records do not identify why ML was unavailable; absence is never treated as zero error.",
                "Legacy engine forecasts do not establish that their predictions were displayed or that ML was available.",
                "Home-driven forecasts do not establish continuous 24-hour calculation or logging coverage.",
                "No interpolation, sensor mixing, parameter optimization, or dose recommendation is performed.",
                "Later meals, insulin, exercise and treatment corrections are not identified by these two CSV inputs.",
                "Software fixtures and reported external replay results do not establish future real-world accuracy."]}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--forecast-csv", type=Path, required=True)
    parser.add_argument("--glucose-csv", type=Path, required=True)
    parser.add_argument("--output-json", type=Path, help="Optional local report; otherwise print summary JSON")
    args = parser.parse_args(argv)
    try:
        if args.output_json:
            for input_path in (args.forecast_csv, args.glucose_csv):
                if args.output_json.resolve() == input_path.resolve() or (
                        args.output_json.exists() and input_path.exists() and args.output_json.samefile(input_path)):
                    raise InputError("Output report must not overwrite either input CSV")
        with args.forecast_csv.open(encoding="utf-8-sig", newline="") as forecast, \
                args.glucose_csv.open(encoding="utf-8-sig", newline="") as glucose:
            report = evaluate(forecast, glucose)
        rendered = json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n"
        if args.output_json:
            args.output_json.write_text(rendered, encoding="utf-8")
        else:
            print(rendered, end="")
    except (OSError, InputError, csv.Error) as exc:
        parser.exit(2, f"Forecast evaluation failed: {exc}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
