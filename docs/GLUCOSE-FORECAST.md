## Forklar kurven på Hjem

Tryk på **Forklar kurven** for at se grundlag, måletid og de tilgængelige
værdier efter 30, 60 og 120 minutter. Visningen følger den valgte
horisont og lukker for svar om en ændret eller forældet prognose.
**Spørg om prognosen** har faste, lokale valg. Tilvalget med
[OpenAI](OPENAI-OG-PROGNOSE.md) kan fortolke et tidspunkt i en kort tekst.
Alle tal kommer fra den eksisterende kurve.

**Hvor præcis var prognosen?** læser ved åbning de seneste syv døgn
af gemte visninger på Hjem. Den sammenligner højst én gang pr. sensor,
referencetid og tidshorisont med den nærmeste senere måling på samme
sensor inden for 150 sekunder af måltidspunktet. Antal sammenligninger
og gennemsnitlig absolut afvigelse vises separat pr. tidshorisont.
Manglende par bidrager aldrig med nulfejl. Flere værdier kan komme
fra samme forløb. Resultatet ændrer hverken kurven eller alarmerne.

## Måltidsro og sikkerhedsprognose — 20. oktober 2026

Den valgfrie måltidsro ændrer ikke motorens punkter eller ML. Efter en ny,
verificeret sammenkoblet mad-/bolusregistrering bruger den den eksisterende
motorbaserede sikkerhedslæsning fra de gemte behandlinger. Perioden kan kun
starte ved gyldigt grundlag uden den eksisterende risiko for Snart lavt.
Senere beregninger genbruges fra den eksisterende gemte-CGM-alarmkæde; der
indføres ingen ny polling, Watch-prognose eller doseringsberegning.

Et tidligere valideret resultat må alene bygge bro til næste beregning med
uændret behandlings-/kilderevision, samme sensor, oprindelig gyldig reference
og den eksisterende 330-sekunders friskhed. Hele vinduet nu til nu+30 skal
stadig være dækket. Den nyeste målte glukose vurderes separat og kan straks
ophæve roen. Et gammelt asynkront resultat må ikke starte/stoppe en nyere
måltidsperiode. Manglende eller ændret grundlag giver almindelig alarmadfærd.
Se PROJECT-STATUS.md for funktionsafgrænsning, tests og fysisk testbehov.

Varighed kan vælges som 15, 30, 45, 60 eller 90 minutter. Telefon og Watch
validerer samme maksimum på 90 minutter; den oprindelige absolutte sluttid
bevares ved genstart, genlevering og ændret indstilling. Det er brugerens
valg, ikke en klinisk valideret personlig varighed. Et ældre Watch fra 4346
kan ikke bruge 90-minuttersperioder og falder tilbage til almindelige alarmer;
opdatér begge apps før afprøvning af den nye varighed.

Alarmindstillingerne viser den seneste gemte årsag, når en periode afvises
eller afsluttes. Visningen genberegner intet og ændrer ingen snoozes. En lille,
valgfri beslutningstid sikrer korrekt rækkefølge, også ved tilbagedateret mad;
ældre poster kan stadig læses. En aktiv eller igangværende vurdering skjuler
den gamle forklaring. Læse-/skrivefejl vises særskilt. Ingen ny notifikation.

# Local glucose forecast

The iPhone Home chart can show a separate, dotted estimate for the next 60 minutes, or 120 minutes when selected. Set **Settings → Home Screen → Glucose forecast** to Off to hide it. The values at +30 and +60 minutes (+120 when selected) are estimates, never sensor readings. The 120-minute horizon is more uncertain. The calculation assumes no new, unrecorded food or insulin after its starting reading. The chart itself does not calculate a dose; the separate, confirmation-gated pen calculator described below does.

Forecast points are never saved as BG readings or sent to Nightscout, Apple Health or Watch. From the post-4294 local-treatment change, the existing engine can also supply a separate bolus safety check and the new optional “Low soon” warning. Neither use writes forecast points as measurements, and ML never supplies the safety check or warning. Watch sensor ownership, Bluetooth recovery and workout runtime are unchanged. These checks use new glucose events, without polling or a keepalive timer.

## Presentation cancellation and prepared-history locking (18 October 2026)

Home presentation requests carry Swift task cancellation into the existing serial
GCD worker through a request-local token. Superseded work checks the token at
read/calculation/inference boundaries and before logging; cancellation is not
recorded as an unavailable-data attempt. Every queued request still resumes its
continuation once. An already executing database fetch or Core ML call finishes
before the next check; Home retains its existing generation/cancellation guard.
A cancelled, unlogged engine result is not added to the presentation cache.

The prepared-history store serializes its history file independently of its tiny
automatic-attempt file. Foreground cooldown checks therefore do not wait behind
history encoding, decoding or validation. Each file retains atomic writes and its
existing protection, backup, compatibility and cadence rules. Engine mathematics,
model training/approval and safety-forecast callers are unchanged. Deterministic
regression tests cover cancellation and file-lock contention; physical latency
and battery gains have not been measured.

## Preventive carbohydrate help in the iPhone calculator (after 4321)

The iPhone pen calculator can show a separate **Forebyggende kulhydrathjælp**
card. This experimental estimate uses the already completed, authoritative
120-minute safety forecast and the same frozen forecast ISF/carbohydrate ratio.
The pen dosing profile and ML do not supply this estimate. The existing engine,
bolus formula, CGM-estimated calculator COB, alarms and Watch are unchanged.

The helper inspects the next **30 minutes from calculation time**. For each
engine point (and interpolated window endpoints), it estimates how many grams
on the existing fast-food curve would reach the existing **4.4 mmol/L warning
margin**. The curve retains its existing 10-minute delay and 30-minute duration;
food is not backdated to the CGM reference. The largest required contribution
is rounded up to whole grams. Existing bolus and carbohydrate effects are
already in the forecast; neither IOB nor COB is subtracted a second time.
This is a what-if estimate at discrete points, not evidence that actual glucose
or the entire continuous curve stays above that margin. Both this helper and the Low soon alert now inspect the minimum throughout
the upcoming window. Their separate eligibility checks still apply.
A stable value below the warning margin does not trigger eating to a personal
6.8–6.9 mmol/L target.

Automatic quantities are limited to **1–15 g**. A requirement above 15 g is
withheld, never clipped; 15 g is this feature's output boundary, **not a maximum
amount for treating hypoglycaemia**. Current glucose below 3.9, a fall before
the modeled food effect, invalid/stale/incomplete inputs, missing forecast
parameters, sensor mismatch, or manual/untrended glucose produce explanations
without a quantity. Recently registered fast food prevents another automatic
quantity during the curve's delay plus duration (40 minutes); this does not
instruct the user to wait during a low and does not suppress any alarm.
A fresh input snapshot expires after 30 seconds, and the existing view clock
and button validation keep an expired quantity from being reused. A new
assessment is needed when an aging snapshot would change the quantity.

The button opens the **existing carb-only treatment editor**, fixed to fast,
actually eaten food. Amount and actual eating time remain editable; only
explicit Save registers a treatment through the existing durable journal.
The parent calculator's meal and insulin fields are preserved. Opening the
child also pauses automatic insulin filling for that draft until the user
explicitly copies a fresh dose suggestion, so the child's later COB commit
cannot automatically increase the existing insulin entry. The
new food is not entered as new meal grams to autofill a new insulin dose.
After saving, ordinary registered-treatment/COB rules still apply; this is
not a new special treatment type or a guarantee about subsequent insulin.

Immutable completed assessments and verified carb saves are recorded in a
separate local Application Support journal, with each assessment's timestamp,
source/revision, exact forecast parameters, points and observed input glucose.
The serial utility worker does not delay presentation or registration. Daily
JSONL files use protected storage, ordinary device backup, 400-day retention,
persistent record-ID deduplication and interrupted-tail recovery. The journal
is not another treatment store and exports/transmits nothing automatically.
It records calculator use, not continuous background outcomes. Later observed
values can be paired during local analysis; no efficacy claim is derived from
unit tests or from unobserved periods.

Conceptual reference: [Trio's advisory carbs-required feature](https://triodocs.org/configuration/settings/features/user-interface/#show-carbs-required-badge)
and [pinned Trio oref implementation](https://github.com/nightscout/Trio/blob/0b29cd53415e7f0e668677749cad8daf81c68c2f/trio-oref/lib/determine-basal/determine-basal.js#L1233-L1254).
No Trio code is copied. Its pump zero-temp credit and its separate COB subtraction
are not applicable to this pen forecast. This feature is not an automated insulin
system, a treatment algorithm for an existing low, or clinically validated
protection against hypoglycaemia. Follow-up requires actual prospective data
and review of the user's existing hypo plan; software tests establish only the
stated calculation and storage behavior.

## Home visual follow-up after 4309

The compact badge shows +30/+60 and, when selected, +120. Its ⓘ button opens
reference time, parameter source and the explanation of the ML band's coverage
at each horizon. The sheet freezes one presentation snapshot at opening;
subsequent readings do not mix newer values into that explanation. An updating
state hides numeric summaries in both the badge and the sheet, as before.
Large text wraps instead of shrinking, and the button has a minimum 44-point
height. Numbers follow the phone's locale; Danish Home labels and insulin
units use Danish text and E/E/t without changing shared therapy payloads.

Only Home's ML band is less prominent, with stronger treatment-label background
contrast. Forecast points, raw band values, validation, freshness, chart
publication and calculation behavior are unchanged. Synthetic simulator
fixtures cover normal text, accessibility3, mmol/L, mg/dL and the information
view. The new UI is not installed or physically verified on iPhone; no speed,
battery or accuracy improvement has been measured. Local validation is recorded
in PROJECT-STATUS.md; release remains a separate task.

## Home presentation during reloads

The live Home graph reserves the selected 60/120-minute future span independently
of whether a forecast is ready. A foreground refresh or a temporary unavailable
result therefore does not collapse and re-expand the time axis of glucose,
treatments and IOB/COB curves. Turning the forecast off, viewing history or using
the night layout removes this reservation. Compact/Watch/widget charts do not
opt into it. An empty reserved area is not a prediction: the existing freshness,
sensor, treatment and settings checks still decide whether forecast points can
be drawn. The historical 4289 behavior still allowed HealthKit synchronization
to make treatment inputs briefly incomplete on reentry. The post-4292 bounded
complete-snapshot rule is described below.

The original local follow-up to 4289 passed 1,184/1,184 XCTest tests, all
Python checks and both simulator builds on 2026-10-03. Its presentation
regression tests cover 60/120-minute loading/valid/unavailable transitions
and the off/history/non-main exclusions. Device logs establish transient
input unavailability; the visual result of the later 4293 fix still requires
direct observation on the user's iPhone.

## Historical follow-up to 4290: foreground reload presentation

The iPhone was read over the paired network connection and confirmed on 4290.
Its retained log contained a `dataUnavailable` result followed by a valid result
for the same reading 504 ms later. The app-start entries place this evidence at
startup; the log alone is not a recording of every warm-foreground render.
The values in this sample did not require a larger glucose axis. Consequently,
axis retention alone does not explain every reported disappearing curve.

The local follow-up separates a refresh request from an actual input revision.
Only a specifically identified read of previously complete Health inputs may
retain the last dated forecast for at most two seconds, marked **Updating…** with numeric
forecast summaries hidden. This is a bounded presentation state, never a new
valid prediction or a valid evidence-log record. Generic unavailable results,
changed treatments/settings/sources, pending saves and mismatched glucose or
sensor identities do not qualify. The normal input and freshness guards remain.
A writer commit confirms only the input generation captured when that save
began; newer child/main mutations remain pending. No previous forecast is
loaded from disk to conceal a cold-start data check.

Separately, the live chart retains overlay extrema and the common therapy scale
while curves reload. It retains geometry, not uncertain treatment points.
Disabling overlays, changing the visible range, explicit reset, history mode
or viewport expiry clears the relevant geometry; a new valid result supplies
its own extrema. Compact and Watch charts retain their existing behavior.

The forecast engine, imported treatment selection, sensor transport, Watch
runtime, alarms and evidence-log schema are unchanged. A one-shot expiry for
the short presentation state is not polling or a background forecast. Actual
validation and physical-check limitations are recorded in PROJECT-STATUS.md.

## Post-4292 foreground treatment and forecast presentation

The older two-second exception above is historical. A routine reread of an
already complete and recent Apple Health import may now retain the last
validated Home display for no more than 30 seconds. The same selected sources
must remain enabled, with no error or ambiguous records. Home keeps the last
complete treatment input snapshot while the import writes pages; the IOB/COB
figures continue to age from that snapshot. Partially imported pages and
uncommitted writes are not treated as a new complete dataset. Once insulin
and carbohydrate imports have both finished and their writes are durable,
the new treatment values and curves can advance together. The forecast is
shown only when it has been recalculated for that complete input generation
and the current glucose chart tail; otherwise it has an explicit unavailable
state rather than overlaying an older estimate. A
reread with no actual treatment change does not clear or rebuild them merely
because HealthKit checked for updates.

A first import, source change, stale prior sync, error, ambiguity, failed
save or reread longer than 30 seconds ends retention and shows the normal
unavailable state. A pending local treatment save retains the prior display
only until its success or failure is known; failure ends the hold. A newer
glucose chart tail can never be overlaid with an older forecast. New sensor
readings and alarms are independent of this presentation rule.

## Inputs and setup

The calculation starts from the newest downstream-valid CGM reading and a continuous recent history from the same sensor/source. Old readings, gaps, invalid samples, incomplete treatment imports or a pending treatment save make the forecast unavailable; missing data is never treated as zero.

Bolus and carbohydrate inputs come through the existing TherapyMetricsManager treatment selection. This preserves the selected HealthKit import source, Watch treatments once saved on iPhone, exact external identities, corrections, deletions and existing source precedence. Basal insulin recorded as a basal injection, including Tresiba, is not processed as a rapid-acting bolus; Watch now distinguishes **Bolus (hurtigtvirkende)** from **Basal (langtidsvirkende)**. Basal entries accept whole positive units up to the existing 200 U limit, without rounding; bolus still allows fractions. A basal entry is stored as `BasalInjection` and is excluded from bolus, IOB, COB and forecast inputs. The existing local-only durable receipt and UUID deduplication rules still apply. Older apps that cannot decode a new treatment type reject it without a saved receipt; Watch preserves the pending entry and shows that both apps need updating. Unknown persisted types leave the queue file intact and block new writes until a compatible version can read it. If Nightscout AID or CareLink owns an IOB/COB metric, the forecast does not silently substitute local treatment history. When Nightscout treatment import and HealthKit insulin/carbohydrate import are simultaneously enabled, their unrelated IDs cannot reliably prove that one dose has not been imported twice. The forecast is unavailable in that configuration rather than risking a double-counted dose. A treatment recorded after the last CGM measurement temporarily makes the estimate unavailable until a newer CGM reading anchors it.

Enter your own insulin sensitivity (ISF) and carbohydrate ratio in Home Screen settings. ISF is shown in the selected glucose unit and stored internally in mg/dL per unit; carbohydrate ratio is grams per unit. The manual pair is assumed constant over the forecast window; it does not represent a time-of-day profile. No personal value is inferred or supplied by the app. An incomplete pair prevents a forecast. Existing saved Nightscout profile snapshots cannot prove that their declared default profile was the one actually imported, because the profile importer historically allowed a fallback to an arbitrary store entry. This release therefore does not automatically use those snapshots as forecast settings. The deterministic engine requests no new HealthKit access; optional personal ML training additionally requests read access to historical blood glucose. The existing insulin/carbohydrate import remains configured separately in Apple Health settings.

## Model and limits

The local calculation is a small Swift adaptation of the *principles* in [LoopKit's prediction code at commit 1b09bddd22bd91fb81e4b074f7638bc9e987246e](https://github.com/LoopKit/LoopKit/tree/1b09bddd22bd91fb81e4b074f7638bc9e987246e), especially date-aligned treatment effects and short glucose momentum. The previous retrospective discrepancy contribution is explicitly disabled in this candidate. It is not a verbatim port of the full LoopKit algorithm and does not include its pump basal, zero-temp or dynamic carbohydrate absorption model. The [LoopKit MIT license](https://github.com/LoopKit/LoopKit/blob/1b09bddd22bd91fb81e4b074f7638bc9e987246e/LICENSE) and the existing xDrip therapy-model source notices apply to reused model formulas.

For each five-minute point, bolus and carbohydrate effects are the difference between the existing selected treatment curves at that point and at the latest CGM reading. Thus current IOB/COB is not multiplied by a constant. The recent measured glucose trajectory is adjusted for already modeled treatment effects before its residual trend is estimated from actual sample times. The 15-minute regression window (at least four readings spanning ten minutes, with the existing 30-second cadence tolerance) is independent from the new ten-minute momentum decay. Five-minute midpoint integration uses weights 0.75 and 0.25; after +10 minutes the accumulated residual contribution stays constant while treatment effects continue. A residual slope of +2 mg/dL/min therefore contributes +10 mg/dL by +10 minutes; the equivalent fall contributes −10 mg/dL. `correctionRate` is still calculated, but the shared compile-time configuration explicitly sets `correctionContributionEnabled = false` and `correctionWeight = 0`. There is no active 60-minute residual correction and no division by a zero correction duration. The overall history still needs six samples over at least 25 minutes within its 30-minute window; the existing freshness and maximum-gap limits remain 330 seconds. Values outside 20–600 mg/dL cause rejection, not clipping. The 60/120-minute horizon is unchanged. `GlucoseForecastEngine.configuration` is the single source of the constants used by both the engine and evidence log; the post-4294 engine version is `local-residual-momentum10-mealduration-v3`. The selected Fiasp/other insulin peak and insulin-action duration remain unchanged. Each confirmed carbohydrate entry can now supply its selected absorption duration; legacy entries use the normal four-hour duration.

The model assumes stable unmodeled background glucose/long-acting basal action. Missed or changed Tresiba, exercise, illness, stress, sensor lag and new food or insulin can invalidate that assumption. The forecast is exploratory until prospective device data establishes its error and coverage. No claim of Trio-equivalent accuracy is made.

## Personal ML model and corrected historical inputs in 4293

This local candidate keeps the existing Swift forecast engine authoritative. When a
validated device-local model is compatible with the current treatment sources and
therapy settings, it adds a bounded correction to each existing five-minute engine
point; otherwise the complete engine forecast remains visible. The engine's stored
points and its prospective baseline log are unchanged. ML never creates a
forecast when the engine has rejected its inputs. It does not write measured
glucose, therapy, alarms, HealthKit, Nightscout or Watch data. There is no model
import, Mac training pipeline, background polling or dose advice.

After 4292, training can read up to 365 days of xDrip glucose history directly
from Apple Health, in memory and read-only. Sources are discovered by an
"xDrip" name match and their bundle identifiers are frozen for the run;
identical same-time readings are deduplicated and conflicting same-time
readings are excluded. A source switch or a gap above the forecast engine's
limit divides replay into deterministic segments. A segment identity is
training provenance, not a physical sensor ID. Sensor changes without a
recorded source/gap cannot always be detected. Treatment history comes from
the selected Health insulin and carbohydrate sources, with insulin restricted
to explicitly classified boluses. Basal and unclassified insulin never become
bolus features. The first training attempt requests Health blood-glucose
**read** access; no new Health write access is requested. HealthKit does not
reveal read authorization, so an empty response is treated as missing data,
not as proof of denial or of zero treatments. The loader then tries the app's
own history under the same coverage rules. An explicit HealthKit query error or
timeout now stops history preparation instead of silently treating that source
as empty. A successful but empty read remains unknown, so local fallback still
requires its own complete evidence. The ML status shows the requested window,
raw per-source read counts/date spans and treatment-coverage gaps to distinguish
these cases on a later device run; it does not expose glucose or dose values.
The newest preparation result takes precedence over any older training error
in Settings; a prior failure can no longer mask a new read outcome.

Every historical example requires continuous glucose and separately proven
insulin and carbohydrate coverage for its whole treatment window. A day
without records from a selected therapy source is unknown coverage, not a
verified zero. Local fallback requires its full insulin/carbohydrate windows
to be after the respective Health import historyStart. Missing or unknown
coverage excludes the example. Historical Health samples are never copied
into the app's treatment store, BG database, statistics, Nightscout or Watch.
The model data-generation version changes, so older model packages and
checkpoints are never used with this history path. Settings shows completed
history days, completed model fits, self-check progress and usable-day/example
counts in Danish; final success appears only after the model decision.

After 4322, daily replay windows use a single immutable interval index per
source segment and treatment collection instead of filtering the entire history
for every day. Both time boundaries remain inclusive, duplicate timestamps and
original treatment order are retained, and the real-loader regression compares
features, engine trajectories, targets and provenance against the former filters.
This is an input lookup optimization: it changes no accepted data, coverage,
engine/feature version, training rules or model compatibility. Preparation speed
and battery use have not been measured on a physical iPhone.

The fixed 16-column feature contract uses raw glucose slopes, the existing
treatment curves, IOB/COB from bolus/carbohydrates only, and the local time at
the reference reading. Retrospective examples use all original glucose samples
inside each selected engine window; only the training anchors are spaced ten
minutes apart. Targets are nearest same-sensor readings within ±2 minutes,
with earlier readings winning ties. Historical treatment ingestion times and
past therapy settings are not reliably retained. The replay marks their
availability provenance **unknown** and applies one snapshot of current
settings; its self-check cannot prove live accuracy or freedom from all
retrospective information bias.

Create ML trains separate boosted-tree correction and expected-error models at
+30, +60 and +120 minutes, sequentially on the iPhone, either during an explicit foreground run or a system-granted background processing opportunity.
The error targets come from chronological out-of-sample complete-line
predictions. The last 28 calendar days ending on the latest usable day
are held apart: 14 for interval calibration and 14 for final self-check;
targets crossing boundaries are excluded. Training requires at least 60
calendar days with usable examples across all three horizons. Within each
period and horizon, A requires at least 30 usable days and 300 examples,
while B and C each require at least 10 usable days and 100 examples. A
candidate activates only if the complete ML line's MAE beats the engine at
all three horizons and does not worsen against a fairly comparable current
model. An incompatible model, failed training, partial package, nonfinite
result or any central point outside 20–600 mg/dL leaves the engine in use.
No trained model is committed to Git.

Corrections are capped at ±27 mg/dL at +30/+60/+120 and linearly interpolated
between knots, with zero correction at the reference. The engine's own
five-minute shape remains intact. The displayed interval targets 80% coverage
at **the three calibrated horizons** using deterministic nearest-rank
calibration of positive expected error; intermediate interval widths are
interpolated. This is neither a probability for the whole curve nor a
hypoglycemia safety limit. Settings → Home Screen → Personal forecast model
shows the current status, historical self-check and **Train now**. An explicit
foreground run pauses when the app leaves the foreground; automatic runs use
only a real system-granted `BGProcessingTask` lease. Model packages are written
in Application Support and activated through an atomic pointer only after all
six compiled models reload and validate. Create ML checkpoint directories are
protected and excluded from backup before training writes to them. Interrupted
sessions can resume only with the exact same immutable training inputs,
context, app build and training recipe, within 48 hours. Stale or incompatible
sessions are removed; unknown directories are preserved. Model retention keeps
the active package and one verified previous package.

These checks are software safeguards, not an observed improvement for this
person. A physical run must compare newly collected predictions with later
measured glucose and document any intervening meals, boluses or setting changes.
The exact tagged 4293 source passed 1,246/1,246 XCTest tests, all existing
Python controls and both iPhone/Watch simulator builds. Its signed IPA was
verified before upload, and Apple confirmed **Internal / Testing** on
2026-10-04. No model has yet been trained or exercised on the user's actual
iPhone, so future personal accuracy and the 80% interval target remain
unverified in physical use.

## Build 4294: usable-day training periods and diagnostics

In 4293, a large annual example count could still end in the generic
`mlNotEnoughHistory` message: its fixed 14-calendar-day B and C periods each
needed ten usable days, and the reason for rejection was hidden. The 4294
follow-up does **not** relax the minimum number of days, rows, walk-forward
residuals or calibration predictions. It reports the failing phase, horizon,
fold where applicable, actual and required counts, and the period's dates in
Danish. The preparation summary separates usable Health and app-history days
and reports same-time Health glucose timestamps merged or discarded as
conflicts. Thus an overall count such as 330 days cannot be mistaken for
proof that every training, calibration and self-check gate passed.

A usable day contains at least one complete valid training anchor with +30,
+60 and +120 targets after row-validity and boundary filtering. The latest
14 such days form C (self-check), the preceding 14 form B (band calibration),
and older days form A (training). Empty calendar days between selected days
are skipped, but the order is never shuffled. Targets must remain in their
anchor's period: the horizon **plus the existing two-minute match allowance**
is reserved at A/B and B/C boundaries and within chronological walk-forward
folds. Historical input windows may extend backward into the previous period;
targets may not extend forward into the next. The last C anchor must be at
most 48 hours old, and B plus C may span at most 60 calendar days. If either
freshness check fails, training is deferred with its measured limit shown.
The existing minimums remain 60 usable days overall; A needs at least 30
days and 300 rows per horizon, and B and C each need at least ten days and
100 rows per horizon. The separate walk-forward and valid calibration-output
minimums still apply.

For frozen xDrip Health sources, every otherwise valid raw glucose value at
the *same exact timestamp* is considered before choosing a source. If the
global maximum minus minimum exceeds **3.6 mg/dL**, that timestamp is
discarded for all sources. Otherwise, copies within each source bundle are
collapsed to that bundle's median; the number of repeated copies cannot
give one source more weight. The existing deterministic source choice and
segment boundary at a source change remain. Point-sample, single-reading,
finite-value and 20–600 mg/dL checks still apply. The data-generation/
feature version is advanced so packages and training checkpoints based on
the earlier duplicate policy cannot be reused.

The cleaned Health readings are compared at exactly overlapping timestamps
with Core Data's stored `finalValue`. Diagnostics report the comparison count
and the median and 95th percentile of the **absolute** difference in mg/dL;
neither dataset is changed. Differences alone cannot establish whether later
smoothing, recalibration or another cause is responsible. No personal
comparison statistic or training result is claimed until collected from the
user's iPhone. The correction model remains trained on A, and the error
model on chronological out-of-sample A residuals. Precisely those fitted
models are calibrated on B and evaluated on C; activation never retrains
them on either held-out period after the self-check. At the next weekly
training, previously held-out days may enter the then-current A period.

Local validation on 4 October 2026 passed **1,255/1,255 XCTest tests**, all
project Python controls, both iPhone and Watch simulator builds, and a separate
unsigned iPhoneOS/arm64 build that compiled the Create ML training path. The
latter produced an arm64 Mach-O iPhone app. The first full run had one faulty
new test fixture; the fixture was corrected and the entire suite passed on
rerun. Passing software checks does not prove that the original iPhone failure
is resolved or that personal accuracy has improved; the specific on-device
gate and outcome must be read from the new status display. The release process
repeated **1,255/1,255 XCTest tests** and both simulator builds on the exact
4294 source checkpoint; Apple confirmed **Internal / Testing** in the existing
Ole Internal group.

## After 4294: fair local ML self-check (step A)

The historical self-check now scores the engine, the finished ML line (with
the same whole-line fallback as live inference), and an unchanged-glucose
baseline against **the same complete C-period reference/actual pairs** at
each horizon. It shows the count, reference period, MAE and signed error
(prediction minus actual) for all three, and ML's MAE difference from the
unchanged baseline. A negative improvement means ML was worse. The activation
gate remains the existing comparison against the engine and a fairly
comparable prior model; this addition does not silently change model selection.

An explicit share action on the personal-model settings screen exposes a
device-local UTF-8 CSV with one row per C-period reference. It includes UTC
reference and matched-target times, source identity, effective engine/feature
version and treatment/ISF/ratio settings, reference glucose, engine and ML
values at +30/+60/+120, actual values, IOB/COB and bolus/carbohydrate sums
from the treatment window passed to the engine. The file is written for a
completed self-check even when the candidate is rejected, protected in
Application Support, and shared only on user action. An older or failed review
write cannot expose a mismatched CSV. This is sensitive health data; it is
not sent to Git, HealthKit, Nightscout, Watch or the network by the app.

Live Home and replay use the same event-time treatment-window filter and
unchanged forecast engine. Synthetic tests also exercise selected-source
filtering and exact-origin duplicate precedence before handing canonical
insulin units and carbohydrate grams to both paths. This proves parity *after
the chosen records and glucose samples are supplied*; it does not prove that
historical HealthKit and live Core Data contain identical observations,
source selections or settings. In particular, the historical loader
deliberately chooses direct HealthKit bolus/carbohydrate samples when their
selected sources are enabled, while live metrics use eligible imported Core
Data entries with local/remote origin-ID precedence. This source-level
difference is not covered by the synthetic motor-input parity test and is
not proof of a bug or of matching real iPhone inputs. Historical import availability is often
unknown, so replay continues to mark it as retrospective. The user's external
20 September–3 October replay rows are unavailable locally; the reported MAE
difference remains unexplained until matching per-reference inputs and targets
can be compared. Neither aggregate MAE nor daily treatment totals identify a
cause.

After a source-cutover backup is restored without its active source setup,
`therapyRestoreRequiresSourceSetup` keeps local therapy metrics, the forecast
and ML training unavailable until the selected source history and cutoff are
re-established. This is a fail-safe for an unknown treatment window, not a
zero-insulin or zero-carbohydrate result. Historical replay also rejects an
anchor whose treatment window contains a local entry created at an unknown time,
edited after the anchor, or now deleted when an earlier revision may have
existed. The earlier value cannot be reconstructed from the current row; these
anchors are omitted rather than evaluated with a falsely empty treatment set.

## Historical therapy and local-source cutover after 4297 (candidate)

The 4297 iPhone showed a 365-day history pass but zero historical Health insulin
and carbohydrate rows. A read-only check of that installed app's preferences on
5 October 2026 found a **valid** local-treatment cutover with both selected
mySugr bundle identifiers present; ongoing import was off as intended. Thus a
missing cutover is a reproducible failure mode, but is not the observed state
on that iPhone. The actual empty-history cause remains unverified.

The user-initiated training path had requested read access for blood glucose
alone. It now includes read-only requests for insulin delivery and dietary
carbohydrates even when ongoing treatment import is disabled. That omission is
a concrete code defect; whether it accounts for the zero rows on this iPhone
still requires a new on-device read. The history loader reports the cutover
state/date/source identifiers, effective ongoing-import flags, per-kind
executed/skipped query counts and reasons, requested periods, exact selected
bundle identifiers, and row counts returned by HealthKit before the source
filter, after the exact source filter, excluded by cutover, and accepted after
validation. A source query lists available source names and bundle identifiers
without changing the selected source. The live adapter counts raw **therapy**
rows before application filtering; glucose selection remains unchanged. Query
failure, cancellation, timeout and a successful empty response remain distinct.
An invalid stored cutover stops training with an explicit status before any
historical query. The 60-day, chronology, calibration and self-check thresholds
are unchanged.

On the next on-device run, skipped queries identify a missing/invalid setup;
executed queries with raw rows but no source matches identify a source-ID
mismatch. An executed query with zero raw rows is still ambiguous: HealthKit
does not reveal whether read access is denied or the source has no records.
No diagnosis of the user's actual HealthKit response is claimed until that
run's new status is collected.

Before a valid cutover, replay accepts treatments only from the saved Health
source. At or after the cutover it accepts confirmed local treatments only;
Health copies and later imported rows cannot count twice. Evidence for a
treatment window that crosses the cutover must exist on both sides for insulin
and carbohydrates separately. An unknown side is never treated as zero.

A previously self-checked model may remain usable across a documented, clean
transition to local logging if the **actual six-model package** is readable,
its existing approval remains valid, all non-source signature components and
model/engine/features/settings match, and its old source identifiers match the
saved cutover. This is a compatibility decision, not rewritten model metadata
or a claim that the model was retrained. The same result governs Settings and
live inference. A prospective check compares the old model's and engine's
+60-minute errors on paired readings from the same input snapshots. It needs
seven usable days after cutover; absent pairs or immature targets do not count
as zero error. If the old model is worse, its model-ID/cutover pair is disabled
durably. This check is limited to the transition model and does not establish
clinical accuracy or improvement at +30/+120 minutes.

The separate pen calculator can optionally reduce its curve-based COB using a
model-based **CGM-estimeret COB**. It reads a bounded glucose/treatment window
for that calculation only, models each rapid bolus's interval effect, allocates
positive residual to active meals and applies a minimum-absorption floor. The
calculator uses `min(curve COB, estimated COB)`; missing, inconsistent or noisy
history, an unknown relevant profile, manual/explicit fallback glucose, or a
changed snapshot leave curve COB in force with an explanation. This feature
does not alter Home COB, the forecast engine, ML, alarms or stored treatments.
It has not been verified as a clinically reliable measure of absorption.

The calculator's top COB chip now shows the calculation's `usedGrams`, from
the same frozen evidence as the dose and information sheet. A short line
identifies the CGM estimate only when it actually lowers curve COB; otherwise
it identifies the meal curve, including an estimate limited by that curve.
The information sheet keeps curve COB, the estimate, used COB and the concrete
fallback reason together. The oscillation explanation now describes why an
absorption estimate was unavailable. A missing/currently invalidated calculation
shows a dash, distinct from a known zero. This is presentation only: Home COB,
CGM absorption, dose calculation, autofill and safety checks are unchanged.

The combined local candidate passed 1,379/1,379 XCTest tests, all project
Python controls, both simulator builds and an unsigned iPhoneOS/arm64 build.
The exact Apple-numbered release checkpoint must be tested again. Synthetic
HealthKit answers cannot establish the actual iPhone's read permission or
sample/source counts.

## After 4294: local treatment data (step B)

Treatment logging can use local xDrip entries as the primary source after an
explicit, persisted cutoff. A final selected Health import completes before the
source switches. Earlier selected mySugr entries remain eligible by event time;
local entries are eligible from the cutoff, including after a restart or a
later backdated entry. A restored cutoff without its source setup fails closed.
Confirmed local bolus and carbohydrate entries are offered to HealthKit by the
existing local writer using a stable sync identifier and version. The local
entry remains authoritative if the Health write fails, and xDrip does not
reimport its own Health samples. See `HEALTHKIT-THERAPY-IMPORT.md` for the
source, retry and backup rules.

Carbohydrate entries carry a meal kind and a selected duration: quick 30,
normal 240, or slow 300 minutes. Older entries read as normal/240 minutes.
The selected duration flows through local COB, the existing engine treatment
curve and historical ML input. A planned meal is a separate, unconfirmed
entry; its time passing is not confirmation. It is excluded from actual COB,
the unconditional engine forecast, ML and safety decisions until the user
confirms it as eaten. Any separate dotted planned-food scenario is conditional
on that future meal, and must not be confused with the unconditional forecast.
New local entries retain event and creation/modification times so historical
replay can reject information unavailable at the anchor. Imported historical
Health entries still use event time where knowledge time is unprovable.
The changed treatment formation invalidates incompatible stored ML models and
checkpoints; the engine remains available while ML retrains.

### iPhone calculator scenario

The chart starts at the calculator’s latest valid sensor reading and covers
120 minutes. **Allerede registreret** uses the engine result already computed
for that snapshot. **Med din indtastning** adds the visible unlogged insulin
amount and carbohydrates using the same forecast sensitivity, carbohydrate
ratio, insulin curve and the selected food absorption time. An injection at
12:03 following a 12:00 reading has no effect on the earlier part of the curve.
A planned meal starts at its selected time. A split dose includes only the
amount shown for now, and the reminder excludes food already registered.

Changing the insulin field updates the temporary display without saving a
treatment. A matching personal prediction previously accepted for Home can
supply a separate reference at its own horizon using its existing presentation limits.
Scenario inputs never enter training, forecast evaluation, alarms or dose
calculation. A stale or mismatched snapshot cannot supply a scenario. The
two-hour window shows a model estimate and can end before the treatment effect
is complete. Software tests establish timing and isolation; predictive accuracy
requires separate validation against later observations.

### Slow meals and pizza reassessment on iPhone (December 2026)

The pizza notification opens the existing calculator for a fresh assessment. Its
meal is already recorded. When the calculator has a current, validated sensor
snapshot and can match the reminder's meal, it shows the observed CGM change
over the existing 15–20 minute window. This change can reflect insulin, activity
and other meals as well as the slow meal.

The two-hour chart can end before the slow meal curve does. A caption gives the
approximate percentage of that meal's modeled carbohydrate absorption beyond the
last plotted time. The draft uses the selected eating time. Reassessment uses
only the uniquely identified saved meal in the snapshot. The percentage comes
from the same carbohydrate curve used to draw the graph. It describes neither
fat/protein grams nor a remaining insulin dose. No additional queries, timers,
logged treatments or ML predictions are needed.

The comparison used [Trio 1.0.2](https://github.com/nightscout/Trio/releases/tag/v1.0.2)
and the Loop and LoopKit revisions pinned by [LoopWorkspace 3.14.14](https://github.com/LoopKit/LoopWorkspace/releases/tag/v3.14.14).
Trio spreads equivalents from explicitly entered fat and protein across later
times. xDrip's existing slow meal records supply carbohydrate grams, timing and
absorption duration. They do not measure either macronutrient. Adding equivalents
on top of the slow curve or interpreting CGM residuals as extra food could count
the same rise twice. A controlled crossover study found a later glucose effect
with higher-fat or higher-protein meals, but it does not supply an individual
six-hour trajectory from carbohydrate grams alone. [Meal study](https://pubmed.ncbi.nlm.nih.gov/24170749/) · [Trio source](https://github.com/nightscout/Trio/blob/0b29cd53415e7f0e668677749cad8daf81c68c2f/Trio/Sources/APS/Storage/CarbsStorage.swift) · [Trio meal settings](https://triodocs.org/configuration/settings/features/meal-settings/)

Loop previews an unlogged entry. LoopKit apportions observed insulin counteraction
to active carbohydrate entries and models remaining absorption. xDrip already
compares registered and draft inputs, selects a 300-minute slow curve, and can
use a bounded CGM-based COB estimate inside the pen calculator. The safety engine
uses its own registered-treatment baseline and the personal ML forecast is a
separate display reference. [Loop preview](https://github.com/LoopKit/Loop/blob/813f07cb18bf0d31c2dbd720b68703e454d9691e/Loop/View%20Models/BolusEntryViewModel.swift) · [LoopKit CarbMath](https://github.com/LoopKit/LoopKit/blob/a7b43f4d8e3cfcafe287c96303be13aff23492cd/LoopKit/CarbKit/CarbMath.swift) · [Loop meal review](https://loopkit.github.io/loopdocs/operation/features/ice/)

| Development priority after this change | Current support and decision for MDI | Safety, complexity and runtime cost |
| --- | --- | --- |
| 1. Evaluate dynamic absorption specifically for confirmed slow meals | Compare the existing curve and a single offline candidate on the same frozen inputs and future CGM readings. This also establishes a baseline for meal-specific learning. | Highest evidence value, moderate offline work, no phone runtime cost. |
| 2. Evaluate prevention of high glucose after those meals | The existing High Soon advisory already considers a rising trend, predicted high, a positive checked correction, IOB/COB and later low risk. Measure missed highs, unneeded prompts and lead time per meal before changing thresholds. | Useful for MDI. Offline review is inexpensive. Changing alarm decisions would need separate validation. |
| 3. Favorite meals | The existing yesterday shortcut copies grams and meal type. A named favorite could reuse those two fields for recurring meals. | Low risk and cost if user-selected. A prior dose should never be part of a preset. |
| 4. Personal meal learning | General ML already predicts glucose. Learning an individual meal response needs repeated comparable meals, a chronological holdout and reliable treatment provenance. | Higher data requirements and uncertain benefit. Start with retrospective meal review. |
| 5. UAM | An unexplained rise can have several causes. Trio uses UAM within a pump controller. A pen cannot retract an injection. | High ambiguity and risk of repeated corrections. No inferred meals, new alarms or pump-style microboluses. [Trio UAM](https://triodocs.org/configuration/settings/algorithm/smb-settings/) |

**Historical check.** The offline experiment replayed the production Swift
prediction and treatment curves on archived prospective inputs. One candidate
extended the slow absorption duration from 300 to 360 minutes while keeping
the carbohydrate amount, boluses, parameters and prediction horizon fixed.
Existing input timestamps were cut at the anchor. Later same-source, same-sensor
CGM served only as outcome labels under the existing evaluator's 150-second
match and strict post-computation rules. The recorded baseline was reproduced.
The retained slow-meal sample had insufficient independent meals and no matched
follow-up at the available horizons. There is no paired error estimate or
evidence of improved accuracy. Six hours of modeled *absorption* would not
validate six hours of *glucose prediction*.

Future comparison should freeze each candidate before scoring, separate days
and meals chronologically, use the same targets for both models, and report
independent meal count, coverage, bias, MAE and large errors per horizon.
Report intervening food and insulin separately and never feed those later events
back into an earlier prediction. The ordinary forecast CSV contains treatment
totals and a default duration. Per-meal classification requires frozen individual
treatments with their effective durations. Test locked-device notification
delivery, the cold-start tap and readability on a physical iPhone separately.

## After 4294: pen calculator and “Low soon” (step C)

The separate pen calculator uses `(COB + new unrecorded carbohydrates) / CR +
(glucose − target) / correction factor + 20-minute glucose change / correction
factor − IOB`. It shares the carbohydrate, glucose-correction, trend and active
insulin terms described by [Trio's bolus calculator](https://triodocs.org/usage/features/bolus-calculator/),
but uses the user's specified 20-minute change and a pen-specific workflow.
It has no loop control, superbolus, automatic dosing, or dependence on the ML
estimate. The measured trend covers the available continuous 15–20 minutes.
A fresh installation has blank pen settings. Valid existing local profiles retain
their settings and start date. Reconfirming unchanged settings updates a separate
review date. Food can be recorded independently of pen setup. The forecast's ISF/CR are separate and
never substitute for dose settings. A coherent, fresh local treatment snapshot
and verified source cutoff are required; unknown therapy data never become
zero IOB/COB. A stale or manual glucose value is identified with its time and
has no trend term. Already-recorded or backdated carbohydrate is included in
COB and not added again as a new meal.

The proposed amount is bounded at zero and the confirmed maximum and rounded
down to the pen step. The engine's unplanned-food 120-minute path is a read-only
safety check: a current or predicted glucose below 3.0 mmol/L blocks an
insulin proposal, and current glucose below 3.9 mmol/L displays “eat first”.
After 4411, an unavailable or held check suppresses the suggested amount
and prevents automatic entry or copying on both devices. A user can still
record an actual dose with valid pen settings and explicit confirmation.
The baseline check covers previously recorded treatment. The draft curve
is a separate simulation. A manual measurement retains its time through
source changes. A copied correction expires when its inputs change.
The phone rereads the data before saving an automatic or copied amount.
The Watch checks a suggestion with the phone before copying and confirming.
A review expires within 60 seconds, sooner at a profile boundary or the
forecast freshness limit. Slow absorption and splitting are separate choices.
Both devices must support the new review flow to use Watch suggestions.
The app
never administers insulin. For a slow meal, the optional default 70% now and
90-minute reminder starts a *new* calculation; it is not a guaranteed second
dose. These rules are software behavior, not demonstrated clinical accuracy.

“Low soon” is a new, separately switchable iPhone alert, initially enabled.
At each newly saved CGM reading, it requests a warning when the minimum of
its valid engine projection in **now through now + 30 minutes** is below
4.4 mmol/L while current measured glucose is at least 3.9 mmol/L. The full
five-minute engine grid must be valid, anchored to the newest saved reading
and cover the window; only the two window boundaries are linearly interpolated.
Past dips are excluded, even when the CGM reference is older than now. A dip
followed by recovery before +30 can now trigger a warning. The notification
shows the predicted minimum and approximate time to it. Repeated requests
are still limited to one per 30 minutes, with existing snooze/disable behavior. Its
calculation does not depend on Home visibility, chart horizon or ML and does
not include unconfirmed meals. It requires the completed local-treatment
source cutover and a complete current therapy snapshot; being enabled in
Settings alone does not prove it is ready to warn. Health-import completion
can trigger a coalesced retry for the same reading, without a new timer. The Apple Watch
receives only the ordinary forwarded iPhone notification; it does not compute
this alert. An accepted notification request proves scheduling, not that the
person saw or heard it.

The separate **Åbn beregner** notification action reuses the existing pending
calculator request, source-ownership checks and Home sheet. It opens a fresh
calculation; it carries no dose, carbohydrate quantity or treatment-save action.
The ordinary notification tap retains its snooze selection. Existing open
drafts are retained. A Low soon warning does not promise an available gram
estimate: carbohydrate advice keeps its own stricter checks, including recent
food, the modeled absorption delay and its output limit. No gram suggestion
is embedded in the notification.

**Højt om lidt** is a separate, optional early-high advisory, initially enabled
under Alerts. It uses the ordinary High alert's current scheduled threshold;
disabling/snoozing that rule or snoozing all alerts also suppresses this advice.
Current measured glucose must still be below the threshold, the raw 15-minute
slope must be positive, and the valid engine curve must exceed the threshold
within **now through now + 30 minutes**. A low below 4.4 mmol/L in that same
window suppresses high advice. This does not replace the ordinary measured-high
alarm or change any low-alarm thresholds.

A forecast crossing is insufficient: the same frozen, complete therapy/glucose
snapshot must produce a positive, rounded result from the existing confirmed
pen profile, with zero new carbohydrates, current CGM/trend, existing IOB/COB
and the calculator's existing CGM-COB estimate/fallback. Its normal 120-minute
forecast safety check must pass. Early-high advice also requires a complete
two-hour curve for the already recorded insulin and food, with no point below
3.9 mmol/L. The separate original 60-minute result is retained for Low soon
even when a later 120-minute point is invalid. Pure safety
computation does not queue behind optional Home/ML preparation. Before high
advice is consumed, captured source/settings, treatment/forecast revisions,
committed input, confirmed profile and snapshot age (at most 30 seconds) must
still match. A stale high context skips only high advice and never suppresses
existing Low soon completion. The next saved CGM reading evaluates again.

The notification flags a possible correction and includes the predicted high
and approximate time, **no dose**. A continuous run of qualifying readings on
the same sensor can produce a follow-up after 30 minutes. A fresh assessment
that no longer qualifies or a newly committed active bolus withdraws the old
notice and preserves the repeat limit. A gap or sensor change ends continuity.
Both default tap and “Åbn beregner” use the existing pending Home calculator
request; they retain open drafts, recheck source ownership and register nothing.
A fresh calculation is made when opened. Its own persisted 30-minute limit is
reserved before iOS scheduling and released on a matching scheduling failure.
Disabling the setting removes only this advisory's pending/delivered requests.
It uses normal notification sound, not a new critical alarm or override-mute
path. Delivery depends on iOS notification settings and on the phone receiving
the CGM readings; Watch only receives normal notification forwarding. A saved
scheduling request does not establish actual delivery or clinical benefit.

New local evaluation records identify policy `minimum-now30-v2`, window
boundaries, minimum value and minimum time. The existing `predicted30Mgdl`
field still means reference + 30; old JSONL records remain readable with absent
new fields. The 30-day display remains descriptive across versions, not a
before/after efficacy comparison. More qualifying forecast dips do not prove
fewer actual lows or better clinical outcomes. Compare missed episodes,
warning requests without a later recorded low and coverage prospectively;
physical locked-iPhone/Watch delivery still needs verification. The descriptive 30-day statistics distinguish planned
warning requests, sustained recorded lows and periods that cannot be judged
because readings or evaluations are missing. Low episodes require at least
15 minutes below 3.9 mmol/L, with no inter-reading gap over 5.5 minutes;
a normal reading or a longer gap ends an episode. The ML display is capped
at the engine curve when glucose is below 5.0 mmol/L and falling, or the
new warning is active. This presentation cap does not change the engine or
the recorded ML model.

## Validation boundary

### Pen calculator and planned meals in 4296

The iPhone pen calculator recalculates its existing suggestion when its inputs change and
on the existing screen clock as treatment effects and the time-based profile age. A
suggestion in 4296 was copied into the insulin field only by an explicit tap; the
follow-up after 4313 below changes meal entry on iPhone. Logging records the
user-entered insulin and carbohydrate amounts independently of whether a current
suggestion exists; insulin under a warning or without a completed calculation needs an
explicit confirmation. The local write-ahead journal binds each attempt's UUIDs to its
amounts and timestamps, so an uncertain save cannot be retried as a different dose.
The calculator does not deliver insulin.

New, unrecorded carbohydrates contribute to the existing dose calculation even when
the meal is planned for later. They do not become consumed COB, ML input or a safety
forecast treatment until the user confirms eating. Insulin logged with a plan is an
actual bolus at registration time and continues to contribute to IOB if the plan is
cancelled. A planned 🍕 meal uses the already configured percentage only for the
suggestion; after meal confirmation a new calculation uses the meal through COB and
does not add the original grams again. Meal linkage, the selected 🍕 reminder interval
and stable one-time notification identities are kept in local Application Support
metadata; Core Data remains the treatment source. Notification scheduling failures
are reported separately from a verified treatment save. Scheduling is not proof of
delivery or of the person seeing a reminder.

An explicit selection can use a particular CGM reading without a reliable 20-minute
trend, or a manual glucose value, with trend contribution zero and without the
existing forecast check. This does not make unknown IOB/COB equal zero. The selected
reading keeps its original measurement time and sensor identity. The pinned-CGM
choice resets when a newer fresh reading has a usable trend; a manual entry remains
selected until the user chooses CGM or closes the calculator.
This fallback is local to the calculator and does not change stored CGM readings,
forecast history, ML or alarms. It does not establish that a dose is clinically safe.

The exact 4296 checkpoint passed 1,346 XCTest tests, 157 Python tests, 54
synthetic Watch checks, both simulator builds and an unsigned iPhoneOS/arm64
build. The exported five-bundle IPA was verified before the internal TestFlight
upload. A physical iPhone and Watch have not yet verified the calculator flow
or actual notification delivery.

Unit tests cover model curves, timing, units, stale and gapped data, treatment selection, source ownership and missing settings. Real-world accuracy must be assessed at +30, +60 and +120 minutes separately against measured glucose, an unchanged-value baseline and a simple short trend. Inputs must be frozen at prediction time; later meals, insulin, corrections and changed settings must be reported separately. Historical xDrip treatment rows do not consistently retain a “known to the app at this time” timestamp, so a retrospective replay cannot prove that it avoided future information. Prospective snapshots or an external dataset with that provenance are needed before reporting comparative accuracy.

Future extensions may evaluate proven profile provenance, activity, heart rate, sleep and medication effects. The Watch workout that keeps the sensor connection alive must not be interpreted as exercise.


### iPhone meal-dose autofill after 4313

Entering new carbohydrates on iPhone now fills the insulin field from the existing
current, valid pen suggestion, including the final planned-meal/🍕 split. It does
not calculate a second dose or record treatment. Empty opening and 🍕 reassessment
keep explicit-copy behavior; the shared Watch service retains its existing behavior.
A user edit, including explicit zero or clearing, owns the insulin field. An explicit
selection of the current suggestion resumes automatic filling for a new meal.

An invalidated automatic dose is cleared until the latest calculation completes;
Log waits during that automatic refresh. A missing calculation never supplies zero.
Blocked suggestions fill no insulin, while carbohydrate-only registration remains
possible after a completed block. Manual logging remains independent of calculation
availability, with the existing warning confirmation. Frozen confirmation/save drafts
retain their original amounts, timestamps and operation identities. Formula, profile,
CGM-COB, rounding, safety checks and journal/storage are unchanged. Physical iPhone
interaction has not yet been verified for this change. Software validation and the
authorised release outcome are recorded separately in PROJECT-STATUS.md.

### iPhone calculator presentation — 21 October 2026

The existing insulin card precedes carbohydrates, with explicit E/g headings.
Ordinary opening and reopening leave both fields unfocused; explicit focus actions
and pizza reassessment's insulin focus remain unchanged. This is presentation only:
meal-dose autofill, drafts, validation, calculations and treatment logging retain
their existing behavior. Hosted-screen checks and rendered simulator observations
are recorded in PROJECT-STATUS.md; no physical-device behavior is claimed.

### Watch registration completion and meal reminder opening after 4330

After a confirmed Watch registration has been durably queued, the calculator
finishes that submitted draft and clears its quantities. A quantity/time receipt
retains the exact operation identity and distinguishes waiting for iPhone from
confirmed iPhone storage. Failed or uncertain storage preserves inputs; a later
phone receipt updates only its matching receipt, never a newer draft. The queue,
operation format, calculation, confirmation and treatment persistence are unchanged.

Meal reminder opening resolves the saved meal UUID directly instead of searching
only the most recent four hours. A valid 240-minute pizza reminder, or a later tap,
can therefore open the existing fresh recalculation. Deleted or changed meals show
status instead of opening an unrelated/new entry. Unavailable storage and a busy
presentation retain the pending request; existing dismissal/foreground events
resume it without adding polling. An already open draft is preserved. Tapping a
reminder does not log food or insulin, and the pizza recalculation still uses the
registered meal through current COB rather than re-entering its original grams.

Automated validation and release evidence are recorded in PROJECT-STATUS.md.
Actual notification delivery and the new Watch interaction still require physical
follow-up; no local installation was performed as part of this change.

### Foreground reminder routing after 4335

Root and Treatments now pass the newly active scene phase directly into the
existing pending-request handlers. Pending planned-meal, pizza and basal taps
wait for real UI readiness, then use the existing Treatments presentation.
A passive observer on an already blocking UIKit presentation container retries
the existing request after actual removal; it adds no polling, timer, forced
dismissal or replacement presentation delegate. Read-error notices do not
immediately loop when closed. Basal acknowledges only actual editor appearance,
and repeated taps preserve the visible draft without reopening it on dismissal.
No treatment is written or marked eaten merely by navigation. Calculator rules,
notification scheduling/content and sensor/alert paths remain unchanged.
Hosted root/sheet regression tests and the negative reproduction are documented
in PROJECT-STATUS.md; physical notification-to-editor latency remains unverified.

## Prospective evidence log and export

A completed Home calculation supplies an immutable value snapshot to a separate serial IO worker. It never sends Core Data objects between queues or rereads settings while writing. Rendering does not wait for disk IO. The Home evidence log adds no timer or continuous background calculation; the separate “Low soon” event-driven calculation is described above. Off means no Home forecast attempt is logged. Cache hits do not duplicate the engine record; a newly selected ML model can supply its own first presentation record.

Daily JSON Lines files live in **Application Support/GlucoseForecastLog**. The first valid result for each source/reference identity, configured horizon and engine version is retained unchanged, including across restarts and later setting changes. The UI still recomputes normally when its inputs change. Unavailable results have a separate record type and reason; they cannot block a later valid result. Identical failures are throttled to one per reference/reason/horizon/engine in a ten-minute UTC bucket. Unknown reference dates stay null, and unknown parameters/treatment counts are not zero.

Snapshots include app/schema/engine versions; stable source, sensor and reference identities; reference and completion times; every five-minute prediction in mg/dL; ISF, carbohydrate ratio and selected model/durations; the engine's actual constants; treatment-window bounds and bolus/carbohydrate counts and sums; exact value-based calculation inputs; and their SHA-256 fingerprint. The fingerprint is diagnostic, not an anonymization guarantee. Source identity currently uses `sensor:<sensorID>` from the existing adapter; actual-glucose data must use this same identity and the exact sensor ID.

Retention keeps at most **400 UTC calendar days** (today and the preceding 399 days). Cleanup runs on the worker once per day when logging or exporting; it reads directory metadata, not the entire history. At most two daily deduplication indexes are retained in memory. A partial last line can be recovered without damaging previous complete lines. File failures report only a fixed diagnostic category, without health data, and do not fail the forecast or glucose UI. Unknown/corrupt complete records remain in the original file and are diagnosed when skipped during CSV export.

Files use iOS `completeUntilFirstUserAuthentication` protection and are explicitly included in normal device backup, subject to the user's device backup settings. They are not added to xDrip's separate application-specific backup format. No automatic transmission to HealthKit, Nightscout, Watch, network or Git occurs. Restoring via normal device backup needs physical verification; unit tests cannot prove an actual iCloud/device restore.

Use **Settings → Home Screen → Eksportér prognoselog / Export forecast log**.
The same action prepares and shares `forecast.csv`, `actual-glucose.csv` and
`coverage.txt` together. The forecast CSV retains its existing format. Actuals
are a read-only export of retained, valid `finalValue` measurements with their
original times and sensor identities, including measurements hidden only by the
five-minute display cadence. Both CSVs use UTF-8, explicit UTC timestamps and
mg/dL. Actual values reflect their stored finalValue at export, including any
already persisted historical smoothing/calibration; they are not evidence of
the first value originally displayed. No value is recalculated or written back.

Export runs on the existing serial log worker. Actual measurements are fetched
in bounded pages from a private Core Data context pinned to one persistent-store
generation, so saves or cleanup during the read cannot shift page contents.
The requested interval covers exported forecast points and the evaluator's
±150-second matching tolerance, capped at export time. No future measurements
are invented. The share sheet receives files only after the entire export has
succeeded. A database read error fails the export instead of reporting zero
measurements. Files stay local until the user selects a sharing destination.

`coverage.txt` records the requested and retained time span, counts and missing
or invalid identity/value exclusions. A time span is not evidence of continuous
coverage: the evaluator still counts missing targets and rejects conflicting
same-time readings. Valid duplicate/conflicting readings are preserved for that
check. Sensorless rows cannot be reassigned to a known sensor. Current local
retention may be shorter than the 400-day forecast log; deleted actuals cannot
be recovered by this export. Export does not change retention settings or read
HealthKit. Temporary completed exports older than 24 hours are pruned on a
subsequent explicit export, without a new timer. The original engine-only CSV
API remains compatible.

### Engine schemas 1/2 and presentation schema 3

The original `forecast`/`unavailable` records remain intact. A separate
`presentation` record in the **same log** captures engine points, the ML centre
before the low-glucose display cap, and the centre accepted for Home rendering.
Here “before cap” already includes the existing ±27 mg/dL correction clamp and
ML validity checks; it is not unrestricted regressor output. No additional
inference, forecast, polling or background task is introduced.

Inputs/settings and `computedAt` are frozen by the adapter after inference.
Home adds `presentedAt` only when that same result passes the current
source/input/freshness/chart-tail gates and the current Home chart is visible.
Cancelled, hidden and superseded results are not presented evidence. Delayed
chart catch-up can publish the frozen result later without recomputation. This
records acceptance for rendering, not proof that a person looked at the screen.
The first presentation per source/sensor/reference/horizon/engine/model is
immutable, including across restart; engine fallback has a distinct identity
and cannot block later ML evidence. Later setting changes still update the UI.

Missing ML has blank model, ML and cap fields, with the engine as the displayed
value. It is never substituted into ML accuracy statistics. Old records remain
readable, but cannot retrospectively establish what ML displayed. The selected
60-minute horizon supplies no invented +120 prediction.

The existing columns are retained, with five presentation columns appended:

```csv
schema_version,record_type,engine_version,app_version,app_build,source_identity,sensor_identity,reference_identity,reference_date_utc,computed_at_utc,horizon_minutes,reference_glucose_mgdl,offset_minutes,prediction_mgdl,reason,isf_mgdl_per_unit,carb_ratio_grams_per_unit,insulin_model,insulin_peak_minutes,insulin_duration_minutes,carb_duration_minutes,treatment_window_start_utc,treatment_window_end_utc,bolus_count,bolus_units,carb_count,carb_grams,input_fingerprint,engine_constants_json,model_id,ml_prediction_mgdl,displayed_prediction_mgdl,low_glucose_cap_applied,presented_at_utc
```

`prediction_mgdl` always means the engine. `ml_prediction_mgdl` is the pre-display-cap ML centre, `displayed_prediction_mgdl` the final centre, and `low_glucose_cap_applied` is true only at points the cap changed (false for unchanged ML, blank when ML is unavailable). A valid forecast/presentation has one row per point, including offset zero, with repeated snapshot metadata. `horizon_minutes` is the configured 60/120-minute horizon; `offset_minutes` is that row's displacement from `reference_date_utc`. Unavailable records have one row with a reason and blank point fields. Missing values are empty cells, never substituted zero. Dates are ISO 8601 UTC with millisecond precision and `Z`; numeric values use a decimal point independent of device locale. Commas, quotes and CR/LF are quoted/escaped, with CRLF row endings. Constants are a properly escaped JSON cell. JSONL additionally retains the detailed input samples/treatments; the CSV carries their fingerprint and summaries.

## Local evaluation

Run locally, without network access:

```sh
python3 -B scripts/evaluate-glucose-forecast.py \
  --forecast-csv forecast.csv --glucose-csv actual-glucose.csv \
  --output-json forecast-report.json
```

The UTF-8 actual-glucose CSV must contain:

```csv
date_utc,glucose_mgdl,source_identity,sensor_identity
```

All actuals are measured glucose in mg/dL, with explicit UTC times and the exact matching source/sensor identities. Do not assign a new sensor's readings to an older sensor. Invalid/nonfinite/out-of-range actuals and conflicting values at the same source/sensor/time are counted and excluded.

The evaluator assesses +30, +60 and +120 separately, grouped by engine version and configured horizon. Target time is **referenceDate + offset**, not computedAt + offset. It reports the actual remaining lead time from `computedAt`, and excludes points whose target or matched actual was already past at completion. Matching is nearest valid measured glucose within ±150 seconds; ties use the earlier measurement. There is no interpolation and no matching across sensor identities. Forecast and unchanged-reference baseline use exactly the same matched pair.

The evaluator now accepts engine schemas 1 **and 2**, fixing the rejection of
current schema-2 exports, and accepts schema-3 presentation rows. Report schema
2 retains legacy engine results and adds `presentation_results` grouped by
model ID, engine version and configured horizon. At each evaluated offset,
engine, pre-cap ML, displayed and unchanged-reference metrics use exactly the
same ML-available reference/actual pairs. Engine-only fallback is counted and
scored separately. Model groups are not pooled into a ranking.

Each variant also reports point counts in `low_points` and `high_points`.
The fixed comparison bands use <70 and >180 mg/dL per the
[ADA CGM range definitions](https://doi.org/10.2337/dc26-S006).
The report records the two exclusive cutoffs in `point_ranges_mgdl`.
For each band, hits, missed points, false positives and correct negatives
partition the same matched pairs used for absolute error. A zero count
with no pairs provides no evidence about performance. These counts describe
individual timestamps. Adjacent forecasts can overlap. They cannot establish
independent episodes, delivered alerts or the safety of a treatment decision.
The evaluation runs offline and leaves all personal alarm settings unchanged.

For presentations, both the scheduled target and matched actual must be strictly
after **both** `computedAt` and `presentedAt`. The report gives target and actual
lead times from each timestamp, periods/counts, cap counts and missing follow-up
reasons. Conflicting immutable metadata or inconsistent cap/value fields are
rejected. No later result can replace a previously recorded prediction.

Reports include comparable counts, MAE, signed bias (positive means overprediction), errors at least 3 mmol/L, matching/lead-time distributions, missing reference/sensor information, missing subsequent measurements, missing forecast points and unavailable reasons. Conversion follows the app's existing 18.01801801801802 mg/dL per mmol/L. Units are explicit. The tool does not tune personal settings or suggest doses.

**Availability is limited to retained records:** first-valid deduplication and error throttling mean the CSV cannot count every Home calculation attempt. It reports valid versus unavailable retained records, not a percentage of all daily sensor minutes. Home-based logging does not establish continuous full-day coverage. It cannot identify later meals/insulin without separate event data, so prospective accuracy must be interpreted with that limitation.

After roughly 14 usable days, export through the same Home Screen settings
entry and share all three files together. Use the two exported CSVs in the
command above and read `coverage.txt` for data limitations. Fourteen calendar
days alone do not guarantee sufficient matched examples, particularly with
little Home usage, short measurement retention or model changes. Export does
not upload data or alter the active model, training, forecasts or dosing.

## Evidence for this candidate

The user supplied an external replay of 4286 (217 days; 64,091 predictions) reporting +30/+60/+120 MAE 0.90/1.45/2.04 mmol/L for 4286, 0.82/1.28/1.79 for unchanged glucose, and 0.77/1.24/1.76 for disabled correction, ten-minute decay and user-selected personal settings. The replay code/data are **not in this repository and these numbers have not been reproduced here**. Their stated separate tuning/test periods and input-availability rules are externally reported provenance, not independently verified findings. The small reported +120-minute difference does not prove future or universal accuracy.

Software tests verify calculations, guards, Watch treatment semantics, logging and evaluator mechanics. They do not establish clinical or real-world predictive accuracy. No personal ISF, ratio, insulin preset or absorption time from the external analysis is hardcoded, automatically changed or made a default. Forward validation must use newly collected frozen snapshots and subsequent measured glucose. Physical follow-up includes basal confirmation/receipt on both devices (including an older paired version), export/share, persistence after restart/restore, and the existing Home forecast visibility behavior. The implementation itself did not authorize release/upload. The subsequent explicit user upload request on 2026-10-03 authorizes the internal TestFlight process, with a newly selected build number and fresh validation of its exact release tree. See PROJECT-STATUS.md for actual release status.


## Software validation for the unreleased candidate

On 2026-10-03, the final local `scripts/local-build.sh release-test` run passed
**1,182/1,182 XCTest tests** (zero failures/skips), **157 Python tests** and
**54 synthetic self-checks**. Both unsigned iPhone and Watch simulator builds
passed with Xcode 27.0 (27A266a). This includes 17 log tests, eight Watch basal
tests and 18 evaluator tests, as well as the existing suite. A real Swift CSV
was also read by the Python evaluator against synthetic known-answer glucose.
These are software results, not reproduced external replay or patient accuracy.

Evidence is in
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261003T171157Z-47158/`.
The tested candidate consists of local changes above HEAD
`bbfc66803033dd2e063954d3dd277ba0d7a6b1c7`; the source manifest records their
hashes. `docs/PROJECT-STATUS.md` records the scope and remaining physical checks.
iOS hardware file-protection behavior and real device backup/restore cannot be
proven by CoreSimulator; the configured protection class and backup flags are
tested. No upload or installation on a physical device was performed.


## Automatic background ML training after 4311

The 4361 device diagnostic established a concrete size rejection: 134,507,654
encoded bytes exceeded the 134,217,728-byte guard. The targeted correction
permits up to 256 MiB for prepared history, consistently across save, load and
ID-checked removal. Automatic-attempt records retain their previous 128 MiB
bound. JSON precision/schema and all existing row, chronology, context, build
and model-approval requirements stay unchanged. Historical diagnostics retain
their recorded 128 MiB limit; presentation uses each record's own limit.
A larger permitted reload can consume more memory; this is not a physical
training or memory-pressure verification, nor a guarantee that every conceivable
200,000-row encoding fits the bounded file size.
Local verification passed 1,946 XCTest, 198 Python tests, 30 + 24 synthetic
Watch checks, both simulator builds and unsigned Release iPhoneOS/arm64.
A 120,000-row synthetic snapshot larger than 128 MiB round-trips with an
identical full-precision training fingerprint and supports ID-checked removal.
Over-limit rejection preserves the prior file, while legacy diagnostics and
automatic-attempt limits remain covered. A physical training run after
installation of the correction is still required.

Prepared-history save diagnostics after 4360 retain the exact failed stage
(directory setup, encoding, byte-limit check, atomic write or backup exclusion),
known encoded bytes and the applicable limit. Only sanitized technical
error domain/code, attempt time and app build are retained separately from the
history file and shown in the existing settings screen. Status/cooldown updates
and restart do not discard the last failure; a successful later snapshot save
clears it. No health values, paths or error descriptions are stored there.
Diagnostic persistence is best effort and never replaces the original failure.
The diagnostic itself does not change training or model approval. The later
size correction addresses the demonstrated guard failure; completion on the
physical phone still requires a new training attempt.

Local correction after 4359 (8 November 2026): cancelling foreground history
preparation releases only that exact unfinished attempt's persisted retry marker.
A real read, coverage, validation or storage failure keeps its existing cooldown,
including a failure overlapping background cancellation. Local fetch failures
retain only their technical error domain/code on the existing cancellation token,
so backgrounding cannot make them appear to be an ordinary interruption.
The compare-and-remove
checks context, start time and incomplete state under the attempt-file lock;
newer or completed attempts are preserved. In-memory deferral uses the actual
retry deadline, so a status check 23 hours after failure does not add another
24 hours. Cached ready inputs remain throttled to avoid decoding them for every
forecast. An already eligible pending iOS request is retained when its desired
date is overdue, subject to the existing power/network/cooldown requirements.

The exact screen message “Automatisk træning afventer næste forsøg” originates
before preparation/training, after a missing/unusable prepared input and an
outstanding persisted retry deadline. It does not establish whether iOS denied
runtime or why the preceding attempt stopped. The active model's date and usable
day count describe that model, not the latest preparation. These code paths do
not establish which preceding attempt stopped on the physical device.

Ordinary unlocked foreground use prepares a complete immutable history snapshot
through the existing HealthKit/app loader and replay. This preparation can start
one day before a compatible model becomes seven days old. The snapshot contains
value types, frozen settings, feature order, reference/target dates and the exact
examples used by the existing trainer. No Core Data objects cross queues. The
protected snapshot is stored locally in Application Support, excluded from
backup, limited to 256 MiB and 200,000 rows, and rejected after 48 hours or when
the latest reference is over 48 hours old. Source context, engine/features,
app build and time zone must still match. Historical provenance limitations,
60-day requirements, chronological splits and all approval gates are unchanged.

One registered `BGProcessingTask` requests external power, requires no network,
and supplies an earliest start time. iOS chooses whether and when it runs;
this is an approximately weekly opportunity, not a guaranteed weekly execution.
The background entry waits for existing model-load readiness, reads only the
prepared protected snapshot, and never asks HealthKit for authorization or
reads locked HealthKit history. It uses the existing sequential Create ML
trainer, calibration, self-check and atomic model installation on its separate
low-priority worker. Foreground forecast work, sensor collection, alarm delivery
and Watch communication retain their existing paths. **Train now** remains an
explicit immediate foreground action.

An interrupted task cancels the training lease and retains fingerprint-bound
Create ML sessions for a later run. Public Create ML session restore/resume is
used; a completed-fit shortcut is accepted only if its final checkpoint reloads
as a valid regressor. System expiration or process termination requests a retry
no earlier than one hour; a failed attempt or unavailable prepared snapshot has
a 24-hour retry delay. Completed training or a completed self-check rejection
uses a seven-day cadence. The existing compatible model remains active after
failed/interrupted/rejected training. Disabled forecasting or an invalid source
configuration removes this task's pending request. Repeated app activations,
duplicated callbacks and process restarts do not create parallel jobs or reset
the durable cadence. A missing/stale snapshot needs fresh preparation during
ordinary unlocked app use; no background mechanism fabricates missing history.

Software validation and physical evidence are recorded in PROJECT-STATUS.md.
Synthetic tests cover snapshot validation/protection, durable cadence, actual
background-entry handoff, expiration/readiness and repeated callbacks. A local
macOS Create ML probe produced checkpoints at iterations 5/10/15/20 and resumed
with an identical prediction; final-checkpoint construction failed on that Mac,
so the session-resume fallback was exercised. This is not an iPhone background
runtime measurement. The paired phone was inspected read-only at build 4311;
no local installation or background training was performed. Overnight locked-
phone completion, iOS scheduling/expiration and battery/runtime effects remain
for physical follow-up after TestFlight installation. No new prediction
accuracy is claimed, and engine mathematics, ML features/approval criteria,
dosing rules, HealthKit import/export, alarms and Libre/Watch are unchanged.

## Watch availability and dose read failures after 4324

New combined Watch logs retain the event time recorded on the Watch. Their
local created/modified timestamps use the accepted iPhone save attempt instead,
so replay cannot use a delayed Watch treatment before it reached the phone's
accepted logging path. A source-rejected attempt creates no treatment; a later
successful attempt uses that later time. Existing receipts and journal checks
preserve the stored timestamps across retries and do not rewrite edited or
deleted treatments. Older already-stored timestamps are not repaired without
reliable arrival evidence. This change does not establish improved ML accuracy.

The dose snapshot distinguishes a thrown CGM database read from a successful
empty/filtered result. Both consistency reads must succeed, including for an
explicitly manual or confirmed untrended glucose input. An actual read error
returns a specific Danish unavailable reason; successful missing history still
permits the existing explicit manual calculation with valid therapy inputs.
Engine mathematics, ML features, dose formula and safety limits are unchanged.

## Indstillingsnavigation — 18. oktober 2026

Home-indstillinger har nu en særskilt sektion for blodsukkerprognosen med
horisont, prognosens ISF/kulhydratfaktor, personlig model og eksport. Rækkerne
bevarer deres eksisterende værdier, handlinger og synlighed, også når
prognosevisning er slået fra. Behandling og pen giver samlet adgang til den
eksisterende doseringsprofil/påmindelser, hurtige kulhydrater og de lokale
behandlingskurver. Penprofilen og prognosens manuelle parametre er fortsat
adskilte. Ingen prognose-, dosis- eller modelberegning er ændret.
Test- og fysisk kontrolstatus står i PROJECT-STATUS.md.
