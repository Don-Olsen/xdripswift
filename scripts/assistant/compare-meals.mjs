import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

// Each row is one shared capture. Only anonymous model letters reach the report.
class InvalidTrial extends Error {}
const object = value => value !== null && typeof value === "object" && !Array.isArray(value);
const keys = value => object(value) ? Object.keys(value).sort().join(",") : "";
const amount = value => Number.isFinite(value) && value >= 0 && value <= Number.MAX_SAFE_INTEGER;
const count = value => Number.isSafeInteger(value) && value >= 0;
const sum = values => values.reduce((a, b) => a + b, 0);
// Avoid breaking a tie because 20.1 - 20 and 20.2 - 20.1 differ in binary.
const decimal = value => Number(value.toFixed(9));

export function compareMeals(rows) {
  if (!Array.isArray(rows) || !rows.length) throw new InvalidTrial("Der mangler forsøg.");
  const plates = new Map(), lights = new Set(), captures = new Set(), paired = [];
  let models, priced, workflow;
  for (const [i, row] of rows.entries()) {
    function check(ok, message) {
      if (!ok) throw new InvalidTrial("Række " + (i + 1) + " · " + message);
    }
    check(keys(row) === "items,light,plate,referenceG,results", "Kontrollér felterne.");
    const { plate, light, referenceG, items, results } = row;
    check(count(plate) && plate > 0 && ["day", "indoor", "dim", "mixed"].includes(light),
      "Ugyldigt nummer eller lys.");
    check(amount(referenceG) && count(items) && items > 0, "Ugyldig reference.");
    const previous = plates.get(plate);
    check(!previous || (previous.referenceG === referenceG && previous.items === items),
      "Reference eller antal varer ændret for samme tallerken.");
    check(!captures.has(plate + light), "Samme tallerken og lys optræder to gange.");
    plates.set(plate, row);
    captures.add(plate + light);
    lights.add(light);

    check(object(results), "Der mangler svar.");
    const names = Object.keys(results).sort();
    models ??= names;
    check(names.length >= 2 && names.every(name => /^[A-Z]$/.test(name)) &&
      names.join() === models.join(), "Angiv de samme modelbogstaver i alle forsøg.");
    for (const model of models) {
      const result = results[model];
      check(object(result), "Angiv målinger eller en fejl for model " + model + ".");
      const { costUSD, wrongVariants, extraPhotos, ...values } = result;
      workflow ??= wrongVariants !== undefined || extraPhotos !== undefined;
      check(workflow ? count(wrongVariants) && wrongVariants <= items && count(extraPhotos)
        : wrongVariants === undefined && extraPhotos === undefined,
      "Angiv forkerte varianter og ekstra fotos for alle forsøg eller ingen.");
      priced ??= costUSD !== undefined;
      check(priced ? amount(costUSD) : costUSD === undefined, "Angiv pris på alle forsøg eller ingen.");
      if (keys(values) === "error") {
        check(["empty", "timeout", "network", "invalid"].includes(values.error), "Ukendt fejltype.");
      } else {
        const { estimateG, missed, corrections, ms } = values;
        check(keys(values) === "corrections,estimateG,missed,ms" && amount(estimateG) &&
          count(missed) && missed <= items && count(corrections) && count(ms) && ms > 0,
          "Ufuldstændig eller ugyldig måling for model " + model + ".");
      }
    }
    // Never score missing estimates as zero, or compare on different sets of plates.
    if (models.every(model => !results[model].error)) paired.push(row);
  }

  const stats = {};
  const n = paired.length;
  for (const model of models) {
    const all = rows.map(row => row.results[model]);
    const results = paired.map(row => row.results[model]);
    const ms = results.map(r => r.ms).sort((a, b) => a - b);
    stats[model] = {
      errors: all.filter(r => r.error).length,
      ...(workflow ? {
        wrongVariants: sum(all.map(r => r.wrongVariants)),
        extraPhotos: sum(all.map(r => r.extraPhotos))
      } : {}),
      maeG: n ? decimal(sum(paired.map(row => Math.abs(row.referenceG - row.results[model].estimateG))) / n) : null,
      missed: n ? sum(results.map(r => r.missed)) : null,
      corrections: n ? sum(results.map(r => r.corrections)) : null,
      medianMs: n ? (ms[Math.floor((n - 1) / 2)] + ms[Math.floor(n / 2)]) / 2 : null,
      p90Ms: n ? ms[Math.ceil(0.9 * n) - 1] : null,
      costUSD: priced ? decimal(sum(all.map(r => r.costUSD))) : null
    };
  }
  // No tie-break by name, and no preference on incomplete or single-light data.
  let best = [];
  if (workflow && n === rows.length && lights.size > 1 && plates.size >= 20) {
    // A faster review must not buy a better ranking by getting more items
    // wrong. Leave trade-offs visible rather than picking a winner.
    const measures = ["wrongVariants", "maeG", "missed", "corrections", "extraPhotos", "medianMs", "p90Ms"];
    best = models.filter(a => models.every(b => measures.every(k => stats[a][k] <= stats[b][k])));
  } else if (!workflow && n === rows.length && lights.size > 1) {
    best = models;
    for (const field of ["maeG", "missed", "corrections", "medianMs", "p90Ms", "costUSD"]) {
      if (field === "costUSD" && !priced) break;
      const min = Math.min(...best.map(model => stats[model][field]));
      best = best.filter(model => stats[model][field] === min);
    }
  }
  return { plates: plates.size, lights: lights.size, trials: rows.length, paired: n, stats, best };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const report = compareMeals(JSON.parse(readFileSync(0, "utf8")));
    console.log(JSON.stringify(report, null, 2));
  } catch (error) {
    // JSON parser diagnostics can contain the original (potentially private) input.
    console.error(error instanceof InvalidTrial ? error.message : "Kunne ikke læse JSON fra standardinput.");
    process.exitCode = 1;
  }
}
