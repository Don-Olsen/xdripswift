# Forecast warning lead time

The existing iPhone warning shows the time from the actual decision to the first modeled threshold crossing. It interpolates on the validated five-minute engine grid. A threshold touch followed by a reversal has no crossing time. A measured value already below the preventive threshold is labeled separately. Low Soon uses its existing preventive threshold (4.4 mmol/L) and can distinguish a subsequent crossing below 3.9 mmol/L. The high threshold comes from the scheduled alarm rule.

## Local observations

On each eligible persisted sensor reading the normal alert route runs first, regardless of the visible screen. The utility queue then examines the already calculated safety curve for 30, 45 and 60 minutes from the decision clock. A compatible longer safety result can supply the suffix. A late reading shortens coverage. The journal distinguishes incomplete windows, the active rule’s actual veto or suppression reason, eligibility, the call to add a notification and its eventual system callback. A system acceptance cannot identify which screen presented a notification. During independent Watch use, phone-side observations require the reading to reach the phone in time. Later backfill has its own status.

The experiment compares the longer window alone with one additional signal. It compares two actual readings about five minutes apart to the same previously saved curve with matching sensor, input source and treatment revision. Both differences must exceed or equal 9 mg/dL in the same direction. The most recent movement, five-minute change and 15-minute slope must agree. The smaller absolute difference ramps into the experimental curve over 15 minutes. A restart needs a new prior curve. The rule takes inspiration from the observed-versus-expected glucose change used in [Trio predictions](https://triodocs.org/usage/interface/).

Windows, thresholds and vetoes are recorded even when the candidate cannot generate a signal. A neutral high orientation is evaluated separately when active insulin and the lack of a positive pen suggestion explain the veto. All candidate methods run silently. The settings, control of measured alarms, ordinary warnings and their existing snooze intervals are independent of this evaluation.

## Replaying a local export

Choose the existing forecast evaluation export in Settings → Home Screen → Eksportér prognoselog. Save the files in a private local folder. The export includes `alert-observations.jsonl` when available and `actual-glucose.csv` with the later measured values. Run:

```sh
python3 -B scripts/evaluate_alert_lead.py /private/path/alert-observations.jsonl /private/path/actual-glucose.csv
```

The report separates high and low. First actual crossings use the contemporaneous high threshold and the measured low boundary of 3.9 mmol/L. An episode rearms after 15 continuous minutes back within the threshold. Conflicting readings, gaps over 330 seconds, changes of threshold and incomplete exposure limit what can be scored. The primary horizon comparison uses the same episodes for all horizons, with a supplementary comparison for 30 and 45 when only those windows are covered. Median additional lead uses episodes both methods caught. The denominators for 15- and 30-minute coverage include missed episodes. Simulated extra requests per day require jointly observable exposure. Later observed food, insulin and the slow-meal subgroup are labeled separately. A crossing prevented by an intervention cannot be identified as a false warning from CGM alone.

The frozen observations determine what the app knew at the time. Later CGM reprocessing can change a stored glucose value and the first measured crossing. Report stored final CGM and the earliest available contemporaneous CGM as separate outcome analyses. Neither outcome changes a prior decision. Record later data corrections, missing follow-up and ambiguous sensor/time matches.

By default the initial period is the first 14 days from the first prospective decision, followed by a separate holdout period. An explicitly preselected UTC boundary may be supplied with `--holdout-start`. Evaluate high and low independently. Older local journals can contribute only where the original inputs and decisions can be reconstructed. Their low-warning status `warningRequested` records iOS acceptance; retrospective lead uses the archived decision clock. Absence of the historical high threshold or pen/suppression state precludes replaying the full high warning. Individual journal records, glucose exports and private results belong outside Git.

## Checking physical delivery

On Home, hold the alarm/snooze icon, choose **Test prognosevarsel om 15 sek.**, and lock the phone. The labeled local notification uses the high advisory’s sound and notification center, has no treatment actions and does not enter the evaluation. Record the device which displayed it separately from any genuine sensor-triggered event.
