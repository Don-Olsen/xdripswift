import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { once } from "node:events";
import { randomBytes } from "node:crypto";
import { request } from "node:http";
import { listen } from "./server.mjs";

const trial = "x-meal-depth-trial";
const v2 = { "x-meal-version": "2", "x-meal-products": "1", "x-meal-lookup": "1", "x-meal-estimates": "1" };
const negotiated = { ...v2, [trial]: "1" };
const photo = { image: Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64") };
const rice = { food: { name: "Kogte ris", visibleGrams: 175, pieces: null, partial: false, uncertain: false,
  stock: false, carbsPer100g: 28 } };
const pasta = { food: { ...rice.food, name: "Kogt pasta", visibleGrams: 155, carbsPer100g: 25 } };
const carrot = { food: { ...rice.food, name: "Gulerod", visibleGrams: 125, pieces: 1, carbsPer100g: 7 } };
const plain = { items: [rice], isolated: false };
const evidence = { flatVisibleSupport: true, unobstructed: true, form: "looseCooked" };
const mound = { ...plain, depthScene: "mound", depthEvidence: evidence };
const single = { items: [carrot], isolated: true, depthScene: "single", depthEvidence: { ...evidence, form: "intact" } };

async function setup(t, flag = "1", model = "gpt-6.2-sol") {
  let answer;
  const calls = [];
  t.mock.method(globalThis, "fetch", async (_, options) => {
    const input = JSON.parse(options.body);
    calls.push(input);
    return Response.json({ status: "completed", output: [{ type: "message", role: "assistant",
      content: [{ type: "output_text", text: JSON.stringify(answer) }] }] });
  });
  const token = randomBytes(32).toString("hex");
  const server = listen({ RELAY_TOKEN: token, OPENAI_API_KEY: randomBytes(32).toString("hex"),
    MEAL_DEPTH_TRIAL: flag, MEAL_PHOTO_MODEL: model }, 0);
  t.after(() => server.close());
  await once(server, "listening");
  async function send(model, headers = negotiated, body = model ? photo : { question: "ping" }, status = 200) {
    answer = model;
    const req = request({ host: "127.0.0.1", port: server.address().port, path: "/v1/assist", method: "POST",
      headers: { authorization: "Bearer " + token, "content-type": "application/json", "x-forwarded-proto": "https",
        ...(body.image ? { "x-meal-portions": "1" } : {}), ...headers } });
    const incoming = once(req, "response");
    req.end(JSON.stringify(body));
    const [res] = await incoming;
    let data = "";
    for await (const chunk of res) data += chunk;
    assert.equal(res.statusCode, status);
    assert.equal(res.headers["cache-control"], "no-store");
    return { enabled: res.headers[trial], output: JSON.parse(data) };
  }
  return { send, calls };
}

test("trial ping and image require explicit opt-in on both sides, with no change to default v2", async t => {
  const { send, calls } = await setup(t);
  assert.deepEqual(await send(), { enabled: "1", output: { minutes: 0 } });
  for (const headers of [v2, { ...v2, [trial]: "1, 1" }, { ...negotiated, "x-meal-lookup": "0" }]) {
    assert.equal((await send(null, headers)).enabled, undefined);
  }
  assert.equal(calls.length, 0);
  const old = await send(plain, v2);
  assert.equal(old.enabled, undefined);
  assert.deepEqual(Object.keys(old.output).sort(), ["isolated", "items", "mealVersion"]);
  assert.deepEqual(calls[0].text.format.schema.required, ["items", "isolated"]);
  assert.doesNotMatch(calls[0].instructions, /depthScene/);
  assert.equal((await send(mound, v2, photo, 502)).enabled, undefined);
  const scaled = { action: "scale", value: 0.5, unit: null, name: null };
  assert.equal((await send({ target: 1, ...scaled }, negotiated, { correction: "Kun en halv",
    items: [{ id: old.output.items[0].id, name: rice.food.name, unit: "g" }] })).enabled, undefined);
  assert.equal(calls.at(-1).text.format.name, "meal_change");
});

test("a server with the fallback model cannot confirm trial capability", async t => {
  const { send, calls } = await setup(t, "1", "");
  assert.equal((await send()).enabled, undefined);
  assert.equal(calls.length, 0);
});

test("a package in a trial shot cannot start another model call or web lookup", async t => {
  const { send, calls } = await setup(t);
  const product = { name: "Fjord Vaniljedrik", amount: 200, unit: "ml", carbsPer100: null, panel: "absent",
    estimatedCarbsPer100: null, consumedAmount: null, basis: null, barcode: null };
  const { output } = await send({ ...mound, items: [{ product }] });
  assert.equal(calls.length, 1);
  assert.equal(output.items[0].product.lookupReason, "notSearched");
  assert.equal(output.depthScene, "unknown");
  assert.match(calls[0].instructions, /visible rim/);
});

test("trial header alone cannot change a production relay", async t => {
  const { send, calls } = await setup(t, "0");
  assert.equal((await send()).enabled, undefined);
  const normal = await send({ items: [carrot], isolated: true });
  assert.equal(normal.enabled, undefined);
  assert.equal(normal.output.isolated, true);
  assert.equal(normal.output.depthScene, undefined);
  assert.deepEqual(calls[0].text.format.schema.required, ["items", "isolated"]);
});

test("trial exposes only checked scene and normal v2 entries through HTTP, including mixed dishes", async t => {
  const { send, calls } = await setup(t);
  const negative = { ...mound, depthEvidence: { ...evidence, form: "other" } };
  const swift = readFileSync(new URL("../../xDrip Tests/FoodDepthTests.swift", import.meta.url), "utf8");
  for (const [key, proposal] of Object.entries({
    single, mound, pasta: { ...mound, items: [pasta] },
    mixed: { ...negative, depthScene: "mixed", items: [rice, carrot] },
    vessel: { ...negative, depthScene: "vessel" }, obstructed: { ...negative, depthScene: "obstructed" },
    unknown: { ...negative, depthScene: "unknown" }, conflict: { ...mound, isolated: true }
  })) {
    const { enabled, output } = await send(proposal);
    assert.equal(enabled, "1");
    assert.equal(output.mealVersion, 2);
    assert.equal(output.isolated, key === "single");
    assert.equal(output.depthScene, key === "conflict" ? "unknown" : proposal.depthScene);
    assert.deepEqual(Object.keys(output).sort(), ["depthScene", "isolated", "items", "mealVersion"]);
    assert.deepEqual(output.items.map(({ food }) => food.visibleGrams), proposal.items.map(({ food }) => food.visibleGrams));
    output.items.forEach((item, i) => { item.id = "10000000-0000-4000-8000-00000000000" + i; });
    assert.ok(swift.includes(`"${key}": #"${JSON.stringify(output)}"#`), "Swift trial fixture mismatch: " + key);
  }
  assert.equal(calls.length, 8);
  const { instructions, text, input, store } = calls[0];
  assert.equal(store, false);
  assert.equal(input[0].content.length, 1);
  assert.equal(input[0].content[0].type, "input_image");
  assert.match(instructions, /depthScene/);
  assert.match(instructions, /sauce/);
  assert.equal(text.format.strict, true);
  assert.deepEqual(text.format.schema.properties.depthScene.enum, ["single", "mound", "mixed", "vessel", "obstructed", "unknown"]);
  assert.ok(text.format.schema.required.includes("depthEvidence"));
  assert.ok(calls.every(call => call.model === "gpt-6.2-sol"));
});

test("missing or contradictory geometry never qualifies, even with an otherwise usable meal", async t => {
  const { send } = await setup(t);
  for (const value of [plain, { ...single, depthScene: undefined }, { ...single, depthEvidence: undefined },
    { ...single, depthScene: "invalid" }, { ...single, isolated: false },
    { ...mound, items: [rice, carrot] }, { ...mound, items: [carrot] },
    ...[{ flatVisibleSupport: false }, { unobstructed: false }, { form: "other" }].map(patch =>
      ({ ...mound, depthEvidence: { ...evidence, ...patch } }))]) {
    const { output } = await send(value);
    assert.equal(output.isolated, false);
    assert.equal(output.depthScene, "unknown");
    assert.equal(output.items.length, value.items.length);
  }
});

test("ordinary food checks still veto ambiguous, partial, counted, packaged or shared portions", async t => {
  const { send } = await setup(t);
  for (const patch of [{ uncertain: true }, { partial: true }, { stock: true }, { pieces: 2 }]) {
    for (const proposal of [single, mound]) {
      const { output } = await send({ ...proposal, items: [{ food: { ...proposal.items[0].food, ...patch } }] });
      assert.equal(output.depthScene, "unknown");
      assert.equal(output.isolated, false);
    }
  }
  const product = { name: "Fjord Drik", amount: 200, unit: "ml", carbsPer100: null, panel: "unknownVariant",
    estimatedCarbsPer100: null, consumedAmount: null, basis: null, barcode: null };
  const { output } = await send({ ...mound, items: [{ product }] });
  assert.equal(output.depthScene, "unknown");
  assert.equal(output.isolated, false);
  assert.ok(output.items[0].product);
  assert.deepEqual((await send({ ...mound, extra: true }, negotiated, photo, 502)).output, {});
});

test("visible signs of mixtures, dressings or containers veto even a claimed clear support", async t => {
  const { send } = await setup(t);
  for (const name of ["Kogte ris med sovs", "Pasta i tomatsauce", "Blandet salat", "Grøntsagsblanding",
                      "Pasta i en skål", "Grøntsager og kartofler"]) {
    const { output } = await send({ ...mound, items: [{ food: { ...rice.food, name } }] });
    assert.equal(output.depthScene, "unknown");
    assert.equal(output.isolated, false);
    assert.equal(output.items[0].food.name, name);
  }
  const { output } = await send({ ...mound, items: [{ food: { ...rice.food, stock: undefined } }] });
  assert.equal(output.depthScene, "unknown");
});

test("4420 format never gains a trial field or model instruction, even when sent a trial header", async t => {
  const { send, calls } = await setup(t);
  const legacy = { "x-meal-products": "1", "x-meal-estimates": "1", [trial]: "1" };
  const food = { ...rice.food };
  delete food.stock;
  const { enabled, output } = await send({ foods: [food], isolated: false, product: null }, legacy);
  assert.equal(enabled, undefined);
  assert.deepEqual(output, { foods: [food], isolated: false, portionVersion: 1 });
  assert.doesNotMatch(calls[0].instructions, /depthScene/);
});
