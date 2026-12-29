import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { compareMeals } from "./compare-meals.mjs";

const outcome = (estimateG = 20, ms = 1000) => ({ estimateG, missed: 0, corrections: 0, ms });
const trial = (plate = 1, light = "day") => ({
  plate, light, referenceG: 20, items: 2, results: { A: outcome(), B: outcome() }
});

test("paired workflow comparison preserves errors and never rewards a faster wrong variant", () => {
  const rows = Array.from({ length: 20 }, (_, i) => {
    const row = trial(i + 1, i % 2 ? "day" : "dim");
    row.results.A = { ...outcome(), wrongVariants: 0, extraPhotos: 1 };
    row.results.B = { ...outcome(20, 800), wrongVariants: 0, extraPhotos: 0 };
    return row;
  });
  assert.deepEqual(compareMeals(rows.slice(1)).best, []);
  assert.deepEqual(compareMeals(rows).best, ["B"]);
  rows[0].results.B.wrongVariants = 1;
  assert.deepEqual(compareMeals(rows).best, []);
  rows[0].results.B = { error: "empty", wrongVariants: 1, extraPhotos: 2 };
  const report = compareMeals(rows);
  assert.equal(report.paired, 19);
  assert.equal(report.stats.B.wrongVariants, 1);
  assert.equal(report.stats.B.extraPhotos, 2);
  assert.equal(report.stats.A.extraPhotos, 20);
  assert.equal(report.stats.B.errors, 1);
  assert.deepEqual(report.best, []);
  for (const bad of [{ extraPhotos: null }, { wrongVariants: 3 }, { extraPhotos: -1 }, { wrongVariants: 0.1 }]) {
    assert.throws(() => compareMeals([{ ...rows[0], results: { A: rows[0].results.A, B: { ...rows[0].results.B, ...bad } } }]));
  }
  delete rows[0].results.B.extraPhotos;
  assert.throws(() => compareMeals(rows));
});

test("twenty shared captures report absolute gram errors, totals, median and nearest-rank p90", () => {
  const rows = Array.from({ length: 20 }, (_, i) => {
    const row = trial(i + 1, i % 2 ? "day" : "dim");
    row.results.A = { ...outcome(i % 2 ? 18 : 22, (20 - i) * 100), missed: 1, corrections: 2, costUSD: 0.125 };
    row.results.B = { ...outcome(23, 100), costUSD: 0 };
    return row;
  });
  const report = compareMeals(rows);
  assert.equal(report.paired, 20);
  assert.deepEqual(report.stats.A, {
    errors: 0, maeG: 2, missed: 20, corrections: 40, medianMs: 1050, p90Ms: 1800, costUSD: 2.5
  });
  assert.deepEqual(report.best, ["A"]);
});

test("accuracy before speed and cost, ties stay ties, no choice for one lighting condition", () => {
  const rows = [trial(), trial(1, "indoor")];
  assert.deepEqual(compareMeals([rows[0]]).best, []);
  assert.deepEqual(compareMeals(rows).best, ["A", "B"]);
  for (const row of rows) {
    row.results.A.costUSD = 1;
    row.results.B.costUSD = 0;
  }
  assert.deepEqual(compareMeals(rows).best, ["B"]);
  rows[0].results.B.ms++;
  assert.deepEqual(compareMeals(rows).best, ["A"]);
  rows[0].results.A.corrections++;
  assert.deepEqual(compareMeals(rows).best, ["B"]);
  rows[0].results.B.missed++;
  assert.deepEqual(compareMeals(rows).best, ["A"]);
});

test("missing drafts stay visible and never become zero or enter one side of the comparison", () => {
  const a = trial(), b = trial(2, "mixed");
  a.results.A = { error: "timeout" };
  a.results.B.estimateG = 99;
  b.referenceG = 0;
  b.results.B.estimateG = 0;
  const result = compareMeals([a, b]);
  assert.equal(result.paired, 1);
  assert.equal(result.stats.A.errors, 1);
  assert.equal(result.stats.B.errors, 0);
  assert.equal(result.stats.B.maeG, 0);
  assert.equal(result.stats.A.maeG, 20);
  assert.deepEqual(result.best, []);
  b.results.B = { error: "empty" };
  assert.deepEqual(compareMeals([a, b]).stats.A, {
    errors: 1, maeG: null, missed: null, corrections: null, medianMs: null, p90Ms: null, costUSD: null
  });
});

test("decimal rounding noise cannot choose a model", () => {
  const rows = [trial(), trial(1, "indoor")];
  for (const row of rows) {
    row.referenceG = 20.1;
    row.results.B.estimateG = 20.2;
  }
  assert.deepEqual(compareMeals(rows).best, ["A", "B"]);
});

test("reject incomparable plates, duplicate pairs, model changes and nonnumeric or extra fields", () => {
  for (const rows of [null, [], [null], [trial(), trial()], [trial(), { ...trial(1, "dim"), items: 3 }],
    [trial(), { ...trial(1, "dim"), referenceG: 21 }], [{ ...trial(), light: "private" }],
    [{ ...trial(), referenceG: null }], [{ ...trial(), results: { A: outcome() } }],
    [trial(), { ...trial(2), results: { A: outcome(), C: outcome() } }],
    [{ ...trial(), results: { A: outcome(), "private name": outcome() } }]]) {
    assert.throws(() => compareMeals(rows));
  }
  for (const bad of [null, {}, { error: "unknown" }, { error: "network", ms: 500 },
    ...[{ estimateG: -1 }, { estimateG: null }, { estimateG: "0" }, { estimateG: Infinity },
      { ms: 0 }, { ms: NaN }, { missed: 3 }, { corrections: 1.5 }, { costUSD: 1 }, { image: "secret" }]
      .map(change => ({ ...outcome(), ...change }))]) {
    const row = trial();
    row.results.B = bad;
    assert.throws(() => compareMeals([row]));
  }
});

test("stdin CLI emits aggregates only and never echoes private input on parse or validation errors", () => {
  const file = fileURLToPath(new URL("./compare-meals.mjs", import.meta.url));
  const run = input => spawnSync(process.execPath, [file], { input, encoding: "utf8" });
  const good = run(JSON.stringify([trial()]));
  assert.equal(good.status, 0);
  assert.deepEqual(JSON.parse(good.stdout), compareMeals([trial()]));
  for (const input of ["secret", JSON.stringify([{ ...trial(), name: "secret" }])]) {
    const bad = run(input);
    assert.equal(bad.status, 1);
    assert.equal(bad.stdout, "");
    assert.doesNotMatch(bad.stderr, /secret/);
  }
});
