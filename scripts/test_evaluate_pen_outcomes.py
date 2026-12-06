"""Local synthetic pen journal fixtures, no patient records or network."""
from datetime import datetime, timezone
import json
from pathlib import Path
import tempfile
import unittest

import evaluate_pen_outcomes as study


def utc(minutes):
    return datetime.fromtimestamp(minutes * 60, timezone.utc).isoformat()


def observation(key="abc", minute=0, **changes):
    def curve(value):
        return [dict(offsetMinutes=m, glucoseMgdl=value if m == 60 else 100) for m in range(0, 121, 5)]
    row = dict(recordType="penObservation", schemaVersion=1, bolusUUID=key,
               loggedAt=utc(minute), committedAt=utc(minute + 0.01), referenceDate=utc(minute),
               insulinUnits=2, carbohydrateGrams=15, suggestedNowUnits=2, matchesSuggestion=True,
               status="matched", sensorID="S", mealKind="slow", mealDate=utc(minute),
               baseline=curve(90), scenario=curve(55))
    return dict(row, **changes)


class PenOutcomes(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.csv = self.root / "actual-glucose.csv"
        self.csv.write_text("date_utc,glucose_mgdl,source_identity,sensor_identity\n")

    def readings(self, times, values=None, sensor="S"):
        with self.csv.open("a") as handle:
            for t in times:
                value = (values or {}).get(t, 100)
                handle.write(f"{utc(t)},{value},sensor:{sensor},{sensor}\n")

    def write(self, kind, *rows):
        (self.root / ("synthetic." + kind + ".jsonl")).write_text("".join(json.dumps(r) + "\n" for r in rows))

    def evaluate(self):
        return study.evaluate(self.root, self.csv)["periods"]["all"]

    def test_matched_only_deduplicated_and_extra_detection(self):
        self.write("pen", observation(), observation(), observation("edited", status="differentDose",
                   insulinUnits=1, matchesSuggestion=False), observation("unavailable", status="unavailable"),
                   observation("bad", insulinUnits=3), observation("blocked", status="blocked"))
        self.readings(range(0, 301, 5), {60: 65, 200: 155})
        raw = study.evaluate(self.root, self.csv)
        self.assertEqual(raw["discarded"], {"duplicate_rows": 1})
        report = raw["periods"]["all"]
        self.assertEqual(report["excluded"], {"invalid_pair": 1})
        self.assertEqual(report["logged_by_status"]["differentDose"], 1)
        early = report["through_reference_plus_120"]
        self.assertEqual(early["n"], 1)
        self.assertEqual(early["below_3_9"]["newly_detected"], 1)
        self.assertEqual(early["below_3_9"]["baseline_missed"], 1)
        self.assertEqual(early["below_3_0"]["scenario_detected"], 0)
        self.assertEqual(early["treatment_coverage"], 0)
        self.assertEqual(report["early_with_no_later_treatment_seen"]["n"], 0)
        self.assertEqual(report["slow_meal_five_hours_observed"]["median_maximum_mgdl"], 155)
        self.assertNotIn("abc", json.dumps(raw))

    def test_interventions_and_absent_measured_low(self):
        self.write("pen", observation())
        self.readings(range(0, 301, 5))
        self.write("alerts", *(dict(recordType="alertObservation", at=utc(t), sensorID="S",
            treatmentsKnown=True, lastFood=utc(45 if t >= 45 else 0), lastBolus=utc(135 if t >= 135 else 0))
            for t in range(0, 301, 5)))
        report = self.evaluate()
        early = report["through_reference_plus_120"]
        self.assertEqual(early["below_3_9"]["scenario_without_measured_low"], 1)
        self.assertEqual((early["later_food"], early["later_bolus"], early["treatment_coverage"]), (1, 0, 1))
        self.assertEqual(report["five_hours_observed"]["later_bolus"], 1)
        self.assertEqual(report["early_with_no_later_treatment_seen"]["n"], 0)

    def test_off_grid_no_backdating_or_extra_minutes(self):
        row = observation(minute=3, referenceDate=utc(0))
        row["scenario"][1]["glucoseMgdl"] = 45
        self.write("pen", row)
        self.readings(range(0, 306, 5), {0: 50, 125: 50})
        self.write("alerts", *(dict(recordType="alertObservation", at=utc(t), sensorID="S",
            treatmentsKnown=True, lastFood=utc(3), lastBolus=utc(3)) for t in range(5, 121, 5)))
        report = self.evaluate()
        early = report["early_with_no_later_treatment_seen"]
        self.assertEqual(early["median_window_minutes"], 117)
        self.assertEqual(early["observed_below_3_9"], 0)
        self.assertEqual(early["below_3_0"]["scenario_without_measured_low"], 1)
        self.assertEqual(report["five_hours_observed"]["observed_below_3_9"], 1)

    def test_later_edited_bolus_counts_but_late_snapshot_does_not_leak(self):
        self.write("pen", observation(), observation("other", minute=45, status="differentDose",
                   matchesSuggestion=False, mealDate=None, carbohydrateGrams=0))
        self.readings(range(0, 301, 5))
        self.write("alerts", dict(recordType="alertObservation", at=utc(130), sensorID="S",
                                   treatmentsKnown=True, lastFood=utc(70)))
        report = self.evaluate()
        early = report["through_reference_plus_120"]
        self.assertEqual((early["n"], early["later_bolus"], early["later_food"]), (1, 1, 0))
        self.assertEqual(report["five_hours_observed"]["later_food"], 1)

    def test_no_gap_bridging_or_other_sensor_substitution(self):
        self.write("pen", observation())
        self.readings(range(0, 301, 5), sensor="B")
        self.readings([t for t in range(0, 301, 5) if t != 60])
        self.assertEqual(self.evaluate()["excluded"]["early_missing_or_gapped_cgm"], 1)
        self.readings([60])
        self.readings([60], {60: 45})
        self.assertEqual(self.evaluate()["through_reference_plus_120"]["n"], 0)

    def test_conflicting_bolus_invalid_grid_and_stale_anchor(self):
        self.write("pen", observation(), observation(insulinUnits=1), observation("short", scenario=[]),
                   observation("old", referenceDate=utc(-6)), observation("bad", matchesSuggestion=False))
        raw = study.evaluate(self.root, self.csv)
        self.assertEqual(raw["discarded"], {"conflicting_ids_excluded": 1})
        self.assertEqual(raw["periods"]["all"]["excluded"], {"invalid_pair": 3})

    def test_history_before_journal_and_separate_holdout(self):
        span = 14 * 1440
        self.write("pen", observation("A"), observation("cross", span - 60), observation("H", span))
        self.readings(range(-span, -span + 61, 5), {-span: 60})
        self.readings(range(0, 301, 5))
        self.readings(range(span, span + 301, 5), {span + 60: 65})
        periods = study.evaluate(self.root, self.csv, 0, "UTC")["periods"]
        before = periods["before"]
        self.assertEqual(before["history"]["covered_hours"], 1)
        self.assertEqual(before["history"]["night_00_to_06"]["n"], 13)
        self.assertEqual(before["logged_by_status"], {})
        self.assertIsNone(before["history"]["distinct_bolus_times_seen"])
        self.assertEqual(periods["after"]["excluded"]["early_crosses_period"], 1)
        self.assertEqual(periods["after"]["through_reference_plus_120"]["observed_below_3_9"], 0)
        self.assertEqual(periods["holdout"]["through_reference_plus_120"]["observed_below_3_9"], 1)


if __name__ == "__main__":
    unittest.main()
