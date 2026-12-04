"""Synthetic fixtures for the paired offline meal-signal study."""
import json
from datetime import datetime, timezone
from pathlib import Path
import tempfile
import unittest

import evaluate_meal_forecast_signal as replay


def iso(minutes):
    return datetime.fromtimestamp(minutes * 60, tz=timezone.utc).isoformat()


def row(minutes, glucose, future, *, tx=None, reported=None, duration=300):
    if tx is None:
        tx = [(0, "carbohydrate", 40, duration)]
    g = [{"date": iso(i), "glucoseMgdl": value, "sensorIdentity": "test"}
         for i, value in glucose.items()]
    return {"recordType": "forecast", "appBuild": "4377", "engineVersion": replay.ENGINE,
            "sourceIdentity": "test-source", "sensorIdentity": "test",
            "computedAt": iso(minutes if reported is None else reported),
            "referenceDate": iso(minutes), "referenceGlucoseMgdl": glucose[minutes],
            "horizonMinutes": 60, "parameters": {}, "constants": {},
            "points": [{"offsetMinutes": i * 5, "glucoseMgdl": v} for i, v in enumerate([glucose[minutes]] + [future] * 12)],
            "treatmentSummary": {"windowStart": iso(-240)},
            "inputs": {"glucose": g, "treatments": [
                {"date": iso(t), "kind": k, "amount": a, "carbohydrateDurationMinutes": d} for t, k, a, d in tx]}}


def samples(high_at=35):
    return {i: (190 if i == high_at else 135) for i in range(0, 51, 5)}


class MealForecastSignalTests(unittest.TestCase):
    def setUp(self):
        self.anchor = row(0, {0: 110}, 120)
        self.current = row(15, {10: 135, 15: 135}, 170)

    def test_strictly_prospective_repeated_residuals_and_original_horizon(self):
        earlier = replay.decode(self.anchor)
        current = replay.decode(self.current)
        self.assertEqual(replay.assess(earlier, current), (False, True))
        current["samples"][600] = 125
        self.assertEqual(replay.assess(earlier, current), (False, False))
        earlier["now"] = 600
        self.assertIsNone(replay.assess(earlier, current))
        self.assertIsNone(replay.point(earlier, 61 * 60))

    def test_changed_source_parameters_and_added_or_revised_treatments_invalidate_pair(self):
        anchor = replay.decode(self.anchor)
        for tx in [[(0, "carbohydrate", 60, 300)], [],
                   [(0, "carbohydrate", 40, 300), (10, "bolus", 2, None)]]:
            current = replay.decode(row(15, {10: 135, 15: 135}, 170, tx=tx))
            self.assertIsNone(replay.assess(anchor, current))
        current = replay.decode(self.current)
        current["params"] = ({"changed": True}, {})
        self.assertIsNone(replay.assess(anchor, current))
        current = replay.decode(self.current)
        current["key"] = ("another", "sensor")
        self.assertIsNone(replay.assess(anchor, current))

    def test_gaps_conflicts_and_no_window_remain_unknown(self):
        observed = {t * 60: {v} for t, v in samples().items()}
        def measure():
            return replay.outcome(observed, sorted(observed), 15 * 60, 15 * 60)
        self.assertEqual(measure(), 20)
        observed[35 * 60].add(140)
        self.assertIsNone(measure())
        del observed[35 * 60]
        self.assertIsNone(measure())
        self.assertIsNone(replay.outcome({}, [], 15 * 60, 15 * 60))

    def test_replay_shared_episode_later_intervention_and_build(self):
        # The post-decision snapshot supplies measured outcomes and annotations only.
        later = row(45, samples(), 265, tx=[(0, "carbohydrate", 40, 300),
                       (31, "carbohydrate", 15, 240), (32, "bolus", 1, None)])
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder / "test.jsonl").write_text("\n".join(map(json.dumps, [later, self.current, self.anchor])))
            stats = replay.evaluate(folder)
        self.assertEqual(stats["coverage"]["independent_meal_windows"], 1)
        self.assertEqual(stats["reported_4377"]["scored"], 1)
        self.assertEqual(stats["all"]["baseline_peak_only"]["missed"], 1)
        self.assertEqual(stats["all"]["peak_plus_residual"]["median_lead_minutes"], 20)
        self.assertEqual(stats["all"]["with_later_food"], 1)
        self.assertEqual(stats["all"]["with_later_bolus"], 1)

    def test_intermediate_food_excludes_pair_and_is_counted_once(self):
        changed = [(0, "carbohydrate", 40, 300), (12, "carbohydrate", 15, 240)]
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder / "test.jsonl").write_text("\n".join(map(json.dumps, [self.anchor,
                row(15, {10: 135, 15: 135}, 170, tx=changed),
                row(20, {15: 135, 20: 135}, 170, tx=changed)])))
            stats = replay.evaluate(folder)
        self.assertEqual(stats["coverage"]["without_comparable_decision"], 1)
        self.assertEqual(stats["coverage"]["unpaired_with_intermediate_food"], 1)
        self.assertEqual(stats["all"]["eligible"], 0)

    def test_outcome_csv_cannot_change_forecast_decision(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder / "day.jsonl").write_text("\n".join(map(json.dumps, [self.anchor, self.current])))
            path = folder / "actual.csv"
            def run(high):
                path.write_text("date_utc,glucose_mgdl,source_identity,sensor_identity\n" +
                    "".join(f"{iso(t)},{v},test-source,test\n" for t, v in samples(high).items()))
                return replay.evaluate(folder, path)["all"]
            self.assertEqual(run(35)["peak_plus_residual"]["detected"], 1)
            self.assertEqual(run(100)["peak_plus_residual"]["alerts_without_observed_high"], 1)


if __name__ == "__main__":
    unittest.main()
