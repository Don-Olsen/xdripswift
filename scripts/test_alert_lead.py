"""Synthetic episode comparisons. No patient records, system time or network."""
import json
from pathlib import Path
import tempfile
import unittest

import evaluate_alert_lead as study


def decision(minute, side="high", seen=(), reason="noCrossing", requested=False):
    at = minute * 60
    windows = {h: {"covered": True, side: h in seen} for h in (30, 45, 60)}
    return study.Decision(at, at, "S", 130, 180 if side == "high" else study.LOW,
                          windows, {reason}, at if requested else None, requested)


class AlertLeadTests(unittest.TestCase):
    def test_only_new_observation_triggered_after_recovery(self):
        for side in ("high", "low"):
            rows = [decision(m, side, (45,)) for m in (0, 5, 10)]
            rows.extend(decision(m, side) for m in (15, 20, 25, 30))
            rows.append(decision(35, side, (45,)))
            _, extra = study.signals(rows, 45, side, False)
            self.assertEqual(extra, [0, 35 * 60])

    def test_neutral_high_is_separate_and_other_vetoes_win(self):
        for reason in ("mealQuiet", "forecastLaterLow", "snoozed", "trendNotRising",
                       "noPositivePenSuggestion"):
            rows = [decision(0, seen=(45,), reason=reason)]
            self.assertEqual(study.signals(rows, 45, "high", False, True)[1], [])
        rows = [decision(0, seen=(45,), reason="activeInsulinNoPositivePenSuggestion")]
        self.assertEqual(study.signals(rows, 45, "high", False)[1], [])
        self.assertEqual(study.signals(rows, 45, "high", False, True)[1], [0])

    def test_residual_alone_does_not_change_ordinary_requests(self):
        for side in ("high", "low"):
            rows = [decision(0, side), decision(5, side, (30, 45), requested=True)]
            rows[0].windows[45]["residual" + side.capitalize()] = True
            rows[0].windows[45]["residualAvailable"] = True
            self.assertEqual(study.signals(rows, 45, side, False), ([300], []))
            self.assertEqual(study.signals(rows, 45, side, True), ([300], [0]))

    def test_sample_gaps_age_and_changed_threshold_break_the_comparison(self):
        rows = [decision(m) for m in (0, 5, 10, 15, 20)]
        rows[1].windows[60]["covered"] = False
        rows[2].reference -= 331
        rows[-1].threshold = 190
        blocks = study.segments(rows, 60)
        self.assertEqual([[r.at for r in b] for b in blocks], [[0], [900], [1200]])
        data = {0: {90}, 300: {105}, 360: {105, 117}, 420: {115}, 1000: {180}}
        self.assertEqual([len(b) for b in study.actual_blocks(data)], [2, 1, 1])

    def test_later_glucose_revision_never_vetoes_a_real_decision(self):
        rows = [decision(m, seen=(45,) if m == 90 else (), requested=(m == 110)) for m in range(0,181,5)]
        for d in rows:
            if 125*60 <= d.reference <= 135*60:
                d.glucose = 192
        final = {"S": {m*60: {192 if 125 <= m <= 135 else 130} for m in range(181)}}
        final["S"][90*60] = {135}  # At the decision it was 130.
        # The revised outcome alone can move the first measured crossing.
        final["S"][124*60] = {192}
        live, comparison = study.outcome_channels(rows, final)
        self.assertEqual(comparison["different"], 1)
        self.assertEqual(live["S"][90*60], {130})
        self.assertEqual(study.score(rows, final, {}, "high", 45)["paired"], 1)
        self.assertEqual(study.score(rows, final, {}, "high", 45)["median_extra_minutes"], 20)
        a = study.score(rows, final, {}, "high", 45)["stage_timing"]["requested_lead"]
        b = study.score(rows, live, {}, "high", 45)["stage_timing"]["requested_lead"]
        self.assertEqual((a["median_minutes"], b["median_minutes"]), (14, 15))

    def test_sensor_millisecond_match_retries_and_ambiguous_values(self):
        a,b,c = decision(0), decision(5), decision(10)
        retry = decision(1)
        retry.reference, retry.glucose = a.reference + .0007, 150
        ambiguous = decision(10)
        ambiguous.glucose = 172
        other = decision(15)
        other.sensor = "elsewhere"
        live, comparison = study.outcome_channels([retry, other, ambiguous, a, b, c], {
            "S": {.0009: {130}, 300.0008: {110}, 299.9991: {125}, 600.02: {130}},
            "elsewhere": {900: {170}}})
        self.assertEqual(live["S"], {0: {130}, 300: {130}, 600: {130,172}})
        self.assertEqual(comparison, dict(matched=1, different=1, ambiguous_final=1, missing_final=1,
            ambiguous_first_reference=1, later_live_variants=1, unique_first_reference_times=4))
        self.assertEqual([len(block) for block in study.actual_blocks(live["S"])], [2])

    def test_shared_skip_is_forwarded_without_a_direction_stage(self):
        base = dict(recordType="alertObservation", readingID="history", sensorID="S", currentMgdl=130,
            reference="2026-01-01T10:00:00Z", at="2026-01-01T10:02:00Z", reason="historicalBackfill")
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"alerts.jsonl"
            path.write_text(json.dumps(base))
            rows, counts = study.prospective([path])
        self.assertEqual(counts["observation.historicalBackfill"], 1)
        for side in ("high","low"):
            skipped = rows[side][0]
            self.assertIn("historicalBackfill", skipped.reasons)
            before, after = decision(0, side), decision(5, side)
            before.at = before.reference = skipped.at - 150
            after.at = after.reference = skipped.at + 150
            self.assertEqual(study.segments([before, skipped, after], 60), [[before,after]])
            self.assertFalse(study.outcome_channels([skipped], {})[0])

    def test_due_to_first_actual_sample_not_time_of_extremum(self):
        points = [(m*60, v) for m, v in enumerate([130]*20+[181, 190, 160, 181]+[160]*16+[182])]
        self.assertEqual(study.crossings(points, "high", 180), [1200, 2400])
        self.assertIsNone(study.lead([1200], 1200, 45, 0))

    def test_paired_episodes_and_post_signal_treatments(self):
        for side, hit in (("high", 195), ("low", 65)):
            rows = [decision(m, side, (45,) if m==90 else (), requested=(m==110)) for m in range(0,181,5)]
            actual = {"S": {m*60: {hit if 125<=m<=135 else 130} for m in range(181)}}
            for row in rows:
                row.glucose = next(iter(actual["S"][row.reference]))
                row.slow = True
                if hasattr(row, "treatments_known"):
                    row.treatments_known = True
            answer = study.score(rows, actual, {"S": {(96*60, "carbohydrate"),(100*60, "bolus")}}, side, 45)
            self.assertEqual((answer["episodes"], answer["paired"], answer["median_extra_minutes"]), (1, 1, 20))
            self.assertEqual((answer["at_least_30"], answer["baseline_at_least_30"]), (1, 0))
            self.assertEqual((answer["later_food"], answer["later_insulin"], answer["slow_2_to_5h"]["episodes"]), (1, 1, 1))
            self.assertIsNone(answer["extra_requests_per_day"])

    def test_an_alert_for_a_censored_episode_cannot_be_reused(self):
        rows = [decision(m, seen=(45,) if m==45 else ()) for m in range(0,151,5)]
        actual = {"S": {m*60: {185 if m in (50,75) else 130} for m in range(151)}}
        for row in rows:
            row.glucose = next(iter(actual["S"][row.reference]))
        result = study.score(rows, actual, {}, "high", 45)
        self.assertEqual(result["episodes"], 1)
        self.assertEqual(result["missed"], 1)

    def test_duplicate_rows_do_not_duplicate_requests_or_operations(self):
        observation = dict(recordType="alertObservation", readingID="r", sensorID="S",
            reference="2026-01-01T10:00:00Z", decisionAt="2026-01-01T10:01:00Z",
            at="2026-01-01T10:01:00Z", currentMgdl=155, highLimitMgdl=180, windows=[])
        eligible = {**observation, "recordType":"alertStage", "direction":"high", "stage":"eligible"}
        request = {**eligible, "stage":"requested", "at":"2026-01-01T10:01:03Z"}
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"alerts.jsonl"
            path.write_text("\n".join(map(json.dumps, [request, observation, eligible]*2)) + "\n")
            rows, _ = study.prospective([path])
        self.assertEqual(len(rows["high"]), 1)
        self.assertTrue(rows["high"][0].ordinary_eligible)
        self.assertEqual(rows["high"][0].requested - rows["high"][0].at, 3)


if __name__ == "__main__":
    unittest.main()
