// Local integration check. Run from the repository root with tag 4420 available.
// No credentials, real images, deployment or outgoing model requests.
import { readFileSync } from "node:fs";
import { execFileSync } from "node:child_process";
import assert from "node:assert/strict";
import { runMealFixture } from "./meal-fixture.mjs";

const versions = ["4420", "new"];
function moduleURL(source) {
  return "data:text/javascript;base64," + Buffer.from(source).toString("base64");
}
function read(version, name) {
  const file = "scripts/assistant/" + name + ".mjs";
  return version === "new" ? readFileSync(file, "utf8") :
    execFileSync("git", ["--no-replace-objects", "show", "testflight-7.1.1-4420:" + file],
      { encoding: "utf8", env: { ...process.env, GIT_NO_LAZY_FETCH: "1" } });
}

function pairing(adapter, backend) {
  const adapterSource = read(adapter, "server");
  assert.ok(adapterSource.includes('from "./relay.mjs"'));
  const server = adapterSource.replace('from "./relay.mjs"', 'from "' + moduleURL(read(backend, "relay")) + '"');
  return import(moduleURL(server));
}
const scenarios = ["bottle", "noSize", "vanilla", "wrongFlavor", "mixed", "double", "latte", "zero", "timeout"];
if (process.argv.includes("--compare")) {
  const report = [];
  for (const version of versions) {
    const { listen } = await pairing(version, version);
    for (const scenario of scenarios) {
      const trials = [];
      for (let i = 0; i < 12; i++) {
        trials.push(await runMealFixture({ listen, scenario, modernClient: version === "new",
          withSize: scenario !== "noSize" }));
      }
      const { photo, status, calls } = trials[0];
      const times = trials.slice(1).map(t => t.elapsedMs).sort((a, b) => a - b);
      const items = photo.items ?? [...(photo.foods ?? []).map(food => ({ food })),
        ...(photo.product ? [{ product: photo.product }] : [])];
      const outcome = items.map(i => i.food?.name ?? i.product?.basis?.carbs ?? i.product?.lookupReason ?? "unknown");
      report.push({ version, scenario, status, calls, outcome, medianLoopbackMs: +times[5].toFixed(2) });
    }
  }
  // Keep the matrix on stdout machine-readable for Swift, with timing separate.
  process.stderr.write(JSON.stringify(report, null, 2) + "\n");
}

const rows = [];
for (const client of versions) for (const adapter of versions) for (const backend of versions) {
  const { listen } = await pairing(adapter, backend);
  const result = await runMealFixture({ listen, modernClient: client === "new" });
  const negotiated = [client, adapter, backend].every(v => v === "new");
  assert.equal(result.status, 200);
  assert.equal(result.capabilities["x-meal-products"], "1");
  assert.equal(result.capabilities["x-meal-lookup"], "1");
  assert.equal(result.capabilities["x-meal-version"] === "2", negotiated);
  assert.equal(result.photo.mealVersion === 2, negotiated);
  const product = negotiated ? result.photo.items[0].product : result.photo.product;
  assert.equal(product.carbsPer100, null);
  if (negotiated) assert.deepEqual(product.basis, { amount: 330, carbs: 12, unit: "ml" });
  else assert.equal(product.basis, undefined);
  rows.push({ client, adapter, backend, ...result });
}
process.stdout.write(JSON.stringify(rows, null, 2) + "\n");

// Keep the exact same wire bytes in XCTest, replacing only ephemeral fields.
// --swift checks the fixture without modifying any sources.
if (process.argv.includes("--swift")) {
  const cases = { fallback: rows[0].photo };
  for (const row of rows.slice(0, -1)) assert.deepEqual(row.photo, cases.fallback);
  for (const scenario of scenarios) {
    const { photo, status } = await runMealFixture({ scenario, withSize: scenario !== "noSize" });
    assert.equal(status, 200);
    for (const [i, item] of photo.items.entries()) {
      item.id = "10000000-0000-4000-8000-00000000000" + i;
      if (item.product?.lookupToken) item.product.lookupToken = "0".repeat(64);
    }
    cases[scenario] = photo;
  }
  const tests = readFileSync("xDrip Tests/RootHomeInteractionTests.swift", "utf8");
  const snapshots = Object.fromEntries([...tests.matchAll(/case "(\w+)": return Data\(#"(\{.+\})"#\.utf8\)/g)]
    .map(([, key, payload]) => [key, JSON.parse(payload)]));
  assert.deepEqual(snapshots, cases, "Check server fixtures against the iOS decoder tests");
}
