import test from "node:test";
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import relay from "./relay.mjs";

const token = () => randomBytes(32).toString("hex");
const env = { RELAY_TOKEN: token(), OPENAI_API_KEY: token(), ASSIST_LIMITER: { limit: async () => ({ success: true }) } };
const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
const question = "Hvad viser prognosen om en halv time?";
const plate = { foods: [{ name: "Blåbær", partial: false, uncertain: false },
  { name: "Syrnet mælk", partial: false, uncertain: true }], isolated: false };
const headers = { authorization: "Bearer " + env.RELAY_TOKEN, "content-type": "application/json" };
const portions = { headers: { ...headers, "X-Meal-Portions": "1" } };
const biscuit = { name: "småkage", partial: false, uncertain: false, visibleGrams: 18, pieces: 2 };
const calls = [];
let response;
function completed(result) {
  return Response.json({ status: "completed", output: [{ type: "reasoning" },
    { type: "message", role: "assistant", content: [{ type: "output_text", text: JSON.stringify(result) }] }] });
}
test.beforeEach(t => {
  calls.length = 0;
  response = undefined;
  t.mock.method(globalThis, "fetch", async (url, options) => {
    calls.push({ url, options });
    if (!response) throw new Error("Unplanned upstream request");
    return Array.isArray(response) ? response.shift() : response;
  });
});

async function send(body, status = 200, config = {}, options = {}, path = "/v1/assist") {
  const request = new Request("https://localhost" + path, { method: "POST", headers,
    body: typeof body === "string" ? body : JSON.stringify(body), ...options });
  const result = await relay.fetch(request, { ...env, ...config });
  assert.equal(result.status, status);
  assert.equal(result.headers.get("cache-control"), "no-store");
  const value = await result.json();
  if (status !== 200) assert.deepEqual(value, {});
  return value;
}

test("Danish spelling matches local food names and preserves preparation and uncertainty", async () => {
  const food = (name, partial = false, uncertain = false) => ({ name, partial, uncertain });
  response = completed({ foods: [food("aeble")], isolated: true });
  assert.deepEqual(await send({ image }), { foods: [food("æble")], isolated: true });
  response = completed({ foods: [food("Aeblebaade", true), food("Syrnet maelk", false, true),
    food("Blaabaer"), food("Aeblekage"), food("rugbroed")], isolated: false });
  assert.deepEqual((await send({ image })).foods, [food("æblebåde", true), food("syrnet mælk", false, true),
    food("blåbær"), food("Aeblekage"), food("rugbrød")]);
  response = completed({ foods: [food("aeble"), food("Æble")], isolated: false });
  await send({ image }, 502);
});

test("meal prompt separates sides without counting the same food twice", async () => {
  const dinner = { foods: ["Kylling", "Kogte kartofler", "Gulerødder"].map(name =>
    ({ name, partial: false, uncertain: false })), isolated: false };
  response = completed(dinner);
  assert.deepEqual(await send({ image }), dinner);
  const { instructions } = JSON.parse(calls[0].options.body);
  assert.match(instructions, /side dishes/);
  assert.match(instructions, /smørrebrød.*bread and toppings separately/);
  assert.match(instructions, /Never list both a dish and its components/);
  assert.match(instructions, /No amounts, nutrition, brand guesses or hidden ingredients/);
});

test("portion mode asks for one total per food in the same JPEG call and adds its own version", async () => {
  response = completed({ foods: [{ ...biscuit, name: "smaakage" }], isolated: true });
  assert.deepEqual(await send({ image }, 200, {}, portions),
    { foods: [biscuit], isolated: false, portionVersion: 1 });
  assert.equal(calls.length, 1);
  const { options } = calls[0];
  assert.equal(options.headers["x-meal-portions"], undefined);
  const { input, instructions, text, store } = JSON.parse(options.body);
  assert.equal(store, false);
  assert.deepEqual(input, [{ role: "user", content: [{ type: "input_image", image_url: "data:image/jpeg;base64," + image }] }]);
  assert.match(instructions, /TOTAL edible mass/);
  assert.match(instructions, /bread weight excludes all toppings/);
  assert.match(instructions, /single intact mandarin use 1/);
  assert.doesNotMatch(instructions, /No amounts/);
  assert.match(instructions, /Ignore text, package weights and scale displays/);
  assert.equal(text.format.strict, true);
  const schema = text.format.schema;
  assert.deepEqual(schema.required, ["foods", "isolated"]);
  const item = schema.properties.foods.items;
  assert.equal(item.additionalProperties, false);
  assert.deepEqual(item.required, ["name", "partial", "uncertain", "visibleGrams", "pieces"]);
  for (const [field, maximum] of [["visibleGrams", 1000], ["pieces", 99]]) {
    assert.deepEqual(item.properties[field].anyOf, [{ type: "integer", minimum: 1, maximum }, { type: "null" }]);
  }
});

test("one photo can supply known family weights, combined toppings and a separate uncertain food", async () => {
  const foods = [
    { ...biscuit, name: "rugbroed", visibleGrams: 92, pieces: 2 },
    { ...biscuit, name: "agurk", visibleGrams: 45, pieces: null },
    { ...biscuit, name: "roed peberfrugt", visibleGrams: 15, pieces: null },
    { ...biscuit, name: "syrnet maelk", uncertain: true }
  ];
  response = completed({ foods, isolated: false });
  const result = await send({ image }, 200, {}, portions);
  assert.equal(calls.length, 1);
  assert.deepEqual(result.foods, [
    { ...foods[0], name: "rugbrød" }, foods[1], { ...foods[2], name: "rød peberfrugt" },
    { ...foods[3], name: "syrnet mælk", visibleGrams: null, pieces: null }
  ]);
  const { instructions } = JSON.parse(calls[0].options.body);
  assert.match(instructions, /Combine repeated toppings.*one entry/);
  assert.match(instructions, /known family name.*uncertain=false/);
  assert.match(instructions, /doubtful identity use uncertain=true/);
  assert.match(instructions, /cucumber slices, toppings, cooked food or whole bread slices has partial=false/);
  assert.match(instructions, /partial=true for food cut off by the frame, fragments, incomplete fruit/);
});

test("count and total remain independent and a cut fruit cannot become an intact serving", async () => {
  const foods = [
    { ...biscuit, name: "rugbroed med kerner", visibleGrams: null },
    { ...biscuit, name: "peberfrugt", pieces: null },
    { ...biscuit, name: "mandarinbaade", partial: true, visibleGrams: 27 }
  ];
  response = completed({ foods, isolated: true });
  assert.deepEqual(await send({ image }, 200, {}, portions), {
    foods: [{ ...foods[0], name: "rugbrød med kerner" }, foods[1],
      { ...foods[2], name: "mandarinbåde", pieces: null }],
    isolated: false, portionVersion: 1
  });
  response = completed({ foods: [foods[0], { ...foods[0], name: "Rugbrød med kerner" }], isolated: false });
  await send({ image }, 502, {}, portions);
});

test("partial and uncertain foods cannot gain whole-piece counts, missing values stay null", async () => {
  for (const [input, expected, isolated] of [
    [{ visibleGrams: 1, pieces: 1 }, { visibleGrams: 1, pieces: 1 }, true],
    [{ visibleGrams: 1000, pieces: 99 }, { visibleGrams: 1000, pieces: 99 }, false],
    [{ visibleGrams: null, pieces: null }, { visibleGrams: null, pieces: null }, true],
    [{ partial: true }, { pieces: null }, false],
    [{ uncertain: true }, { visibleGrams: null, pieces: null }, false]
  ]) {
    const food = { ...biscuit, ...input };
    response = completed({ foods: [food], isolated: true });
    assert.deepEqual(await send({ image }, 200, {}, portions),
      { foods: [{ ...food, ...expected }], isolated, portionVersion: 1 });
  }
  response = completed({ foods: [], isolated: true });
  assert.deepEqual(await send({ image }, 200, {}, portions), { foods: [], isolated: false, portionVersion: 1 });
});

test("versioned portions reject invalid numbers, missing fields, unexpected data and duplicate foods", async () => {
  for (const field of ["visibleGrams", "pieces"]) {
    for (const value of [0, -1, 1.5, "12", true, {}, [], undefined, field === "pieces" ? 100 : 1001]) {
      response = completed({ foods: [{ ...biscuit, [field]: value }], isolated: false });
      await send({ image }, 502, {}, portions);
    }
  }
  for (const invalid of [
    { foods: [biscuit], isolated: false, portionVersion: 1 },
    { foods: [biscuit, { ...biscuit, name: "smaakage" }], isolated: false },
    { foods: [{ ...biscuit, carbs: 10 }], isolated: false },
    { foods: [{ ...biscuit, grams: 20 }], isolated: false },
    plate
  ]) {
    response = completed(invalid);
    await send({ image }, 502, {}, portions);
  }
});

test("new fields are never accepted in legacy mode or for forecast requests", async () => {
  for (const version of [undefined, "0", "1, 1", "2"]) {
    const options = version ? { headers: { ...headers, "X-Meal-Portions": version } } : {};
    response = completed({ foods: [biscuit], isolated: true });
    await send({ image }, 502, {}, options);
    response = completed(plate);
    assert.deepEqual(await send({ image }, 200, {}, options), plate);
  }
  response = completed({ minutes: 30 });
  assert.deepEqual(await send({ question }, 200, {}, portions), { minutes: 30 });
  response = completed({ minutes: 30, portionVersion: 1 });
  await send({ question }, 502, {}, portions);
});

test("only fixed endpoint and validated JPEG are forwarded, no user headers", async () => {
  response = completed(plate);
  assert.deepEqual(await send({ image }, 200, {}, { headers: { ...headers, "x-extra": "discard" } }), plate);
  const [{ url, options }] = calls;
  assert.equal(url, "https://api.openai.com/v1/responses");
  assert.equal(options.redirect, "error");
  assert.ok(options.headers.authorization === "Bearer " + env.OPENAI_API_KEY);
  assert.ok(!options.headers["x-extra"]);
  const body = JSON.parse(options.body);
  assert.equal(body.store, false);
  assert.equal(body.model, "gpt-5.4-mini");
  assert.equal(body.text.format.strict, true);
  assert.equal(body.text.format.schema.additionalProperties, false);
  assert.equal(body.input[0].content[0].image_url, "data:image/jpeg;base64," + image);
});

test("reject route changes, insecure inputs, wrong authentication and missing or exceeded rate limit", async () => {
  await send({ image }, 404, {}, {}, "/v1/assist?other");
  await send({ image }, 404, {}, {}, "/v1/responses");
  await send(undefined, 405, {}, { method: "GET" });
  await send({ image }, 401, {}, { headers: {} });
  await send({ image }, 401, {}, { headers: { ...headers, authorization: "Bearer " + token() } });
  await send({ image }, 415, {}, { headers: { ...headers, "content-type": "text/plain" } });
  await send({ image }, 503, { RELAY_TOKEN: "" });
  await send({ image }, 503, { OPENAI_API_KEY: "" });
  await send({ image }, 503, { ASSIST_LIMITER: undefined });
  await send({ image }, 429, { ASSIST_LIMITER: { limit: async () => ({ success: false }) } });
  assert.equal(calls.length, 0);
});

test("reject duplicate, malformed and oversized inputs before upstream", async () => {
  for (const data of [{}, { question, image }, { image, extra: true }, { image: "abc=" },
    { image: image + "!" }, { question: 3 }, { question: " " }, { question: "å".repeat(151) },
    '{"question":"a","question":"b"}', '{', null]) await send(data, 400);
  await send(" ".repeat(1_000_101), 413);
  await send({ image: Buffer.alloc(750_001).toString("base64") }, 413);
  assert.equal(calls.length, 0);
});

test("maximum JPEG and maximum UTF-8 prompt fit without slash escaping", async () => {
  const bytes = Buffer.alloc(750_000, 255);
  bytes[1] = 216;
  bytes[bytes.length - 1] = 217;
  response = completed(plate);
  assert.deepEqual(await send({ image: bytes.toString("base64") }), plate);
  assert.deepEqual(await send({ question: "å".repeat(150) }), { minutes: 0 });
  assert.equal(calls.length, 1);
});

test("future forecast selector is the only question response", async () => {
  for (const [q, minutes] of [[question, 30], ["Hvad forventer kurven om en time?", 60], ["Prognose om 120 min", 120]]) {
    response = completed({ minutes });
    assert.deepEqual(await send({ question: q }), { minutes });
  }
  response = completed({ minutes: 60 });
  assert.deepEqual(await send({ question }), { minutes: 0 });
  assert.equal(calls.length, 4);
});

test("ambiguous time, medication, advice and other questions stay out of upstream", async () => {
  for (const q of ["Hvad viser prognosen om 30 og 60 minutter?", "Prognose om 45 min",
    "Insulin om en time?", "Hvilken dosis om en time?", "Medicin om 30 min", "Kaffe?"]) {
    assert.deepEqual(await send({ question: q }), { minutes: 0 });
  }
  assert.equal(calls.length, 0);
});

test("incomplete responses, wrong types and out-of-contract fields never escape", async () => {
  for (const result of [{ ...plate, extra: "text" }, { foods: Array(9).fill(plate.foods[0]), isolated: false },
    ...["a".repeat(49), "Tal 10", "", "Mælk!"].map(name => ({
      foods: [{ ...plate.foods[0], name }], isolated: false }))]) {
    response = completed(result);
    await send({ image }, 502);
  }
  for (const result of [{ minutes: 90 }, { minutes: "30" }, { minutes: 30, answer: "text" }]) {
    response = completed(result);
    await send({ question }, 502);
  }
  for (const bad of [Response.json({ status: "incomplete" }), new Response("details", { status: 400 }), undefined]) {
    response = bad;
    await send({ image }, 502);
  }
});

test("no isolated flag for a mixed plate, a fragment or an uncertain item", async () => {
  for (const foods of [[], plate.foods, [plate.foods[1]], [{ ...plate.foods[0], partial: true }]]) {
    response = completed({ foods, isolated: true });
    assert.deepEqual(await send({ image }), { foods, isolated: false });
  }
});

test("no arbitrary or non-photo identifier can reach OpenAI", async () => {
  for (const id of ["not-a-reference", "00000000-0000-0000-0000-000000000000"]) {
    response = completed(plate);
    await send({ image }, 200, {}, { headers: { ...headers, "X-Meal-Request-ID": id } });
  }
  response = completed({ minutes: 30 });
  await send({ question }, 200, {}, { headers: { ...headers, "X-Meal-Request-ID": "b20af5b8-b08c-4c6a-86da-64eb8073365a" } });
  assert.equal(calls.length, 3);
  for (const call of calls) assert.equal(call.options.headers["X-Client-Request-Id"], undefined);
});

test("distinguish provider timeouts from malformed responses without retrying", async () => {
  response = new Response(null, { status: 504 });
  await send({ image }, 504);
  response = new Response(null, { status: 408 });
  await send({ image }, 504);
  response = Promise.reject(new DOMException("timeout", "TimeoutError"));
  await send({ image }, 504);
  assert.equal(calls.length, 3);
});

const products = { headers: { ...portions.headers, "X-Meal-Products": "1" } };
const withEstimates = { headers: { ...portions.headers, "X-Meal-Estimates": "1" } };
const allPhotoModes = { headers: { ...products.headers, "X-Meal-Estimates": "1" } };
const declaration = { headers: { ...portions.headers, "X-Meal-Products": "label" } };
// Synthetic records exercise the approved host/brand pairs. No network, real page or product values.
const front = { name: "Arla Fjord Milk Chocolate Caramel", amount: null, unit: null, carbsPer100: null, panel: "absent" };
const empty = { foods: [], isolated: false };
const resultOf = product => ({ ...empty, portionVersion: 1, product });
const nameOnly = { name: front.name, amount: null, unit: null, carbsPer100: null, sourceURL: null };
const fromPage = { name: front.name, amount: 330, unit: "ml", carbsPer100: 6.25, sourceURL: "https://www.arla.dk/synthetic/fjord" };
const search = { type: "web_search_call", status: "completed", action: {
  type: "search", sources: [{ type: "url", url: fromPage.sourceURL }]
} };
function lookup({ fields = {}, tools = [search], annotations = [] } = {}) {
  const record = { ...fromPage, match: "exact", sourceKind: "manufacturer", carbohydrateRow: "Kulhydrat 6,25 g", ...fields };
  return Response.json({ status: "completed", output: [{ type: "reasoning" }, ...tools,
    { type: "message", role: "assistant", content: [{ type: "output_text", annotations,
      text: JSON.stringify(record) }] }] });
}

test("estimated carbohydrate per 100 g requires explicit portion and estimate headers on a photo", async () => {
  const meal = { foods: [{ ...biscuit, carbsPer100g: 61.25 }], isolated: false };
  for (const options of [withEstimates, allPhotoModes]) {
    response = completed(options === withEstimates ? meal : { ...meal, product: null });
    assert.deepEqual(await send({ image }, 200, {}, options), { ...meal, portionVersion: 1 });
    const request = calls.at(-1).options;
    const { instructions, text, tools } = JSON.parse(request.body);
    assert.match(instructions, /provisional estimate.*excluding fibre.*per 100 g/);
    assert.match(instructions, /Never use zero for an unknown/);
    assert.ok(text.format.schema.properties.foods.items.required.includes("carbsPer100g"));
    assert.equal(text.format.schema.required.includes("product"), options === allPhotoModes);
    assert.equal(request.headers["X-Meal-Estimates"], undefined);
    assert.equal(tools, undefined);
  }
  for (const options of [portions, { headers: { ...headers, "X-Meal-Estimates": "1" } },
    ...["0", "1, 1", "2"].map(value => ({ headers: { ...portions.headers, "X-Meal-Estimates": value } }))]) {
    response = completed(meal);
    await send({ image }, 502, {}, options);
  }
  response = completed({ ...meal, product: null });
  await send({ image }, 502, {}, products);
  response = completed({ ...empty, product: front });
  await send({ image }, 502, {}, withEstimates);
  response = completed({ minutes: 30 });
  assert.deepEqual(await send({ question }, 200, {}, allPhotoModes), { minutes: 30 });
  assert.deepEqual(JSON.parse(calls.at(-1).options.body).text.format.schema.required, ["minutes"]);
  assert.equal(calls.length, 10);
});

test("estimates stay separate from weight, are null for uncertain identity and reject malformed values", async () => {
  const item = { ...biscuit, visibleGrams: null, pieces: null };
  for (const carbsPer100g of [0, 7.25, 100, null]) {
    const foods = [{ ...item, carbsPer100g }, { ...biscuit, name: "fyld", uncertain: true, carbsPer100g }];
    response = completed({ foods, isolated: false });
    assert.deepEqual((await send({ image }, 200, {}, withEstimates)).foods, [
      foods[0], { ...foods[1], visibleGrams: null, pieces: null, carbsPer100g: null }
    ]);
  }
  for (const carbsPer100g of [-1, 101, 2.001, "10", true, {}, [], undefined]) {
    response = completed({ foods: [{ ...item, carbsPer100g }], isolated: false });
    await send({ image }, 502, {}, withEstimates);
  }
  response = completed({ foods: [{ ...item, carbsPer100g: 51, carbsPer100: 51 }], isolated: false });
  await send({ image }, 502, {}, withEstimates);
  response = completed({ ...empty, product: { ...front, carbsPer100g: 51 } });
  await send({ image }, 502, {}, allPhotoModes);
  assert.equal(calls.length, 14);
});

test("a package with unclear variant remains a package and cannot trigger lookup or claim nutrition", async () => {
  for (const name of ["Frugtdrik", "Fjord Multi Frugtdrik", "Emballeret vare"]) {
    const product = { ...front, name, panel: "unknownVariant", amount: 250, unit: "ml" };
    response = completed({ ...empty, product });
    assert.deepEqual(await send({ image }, 200, {}, allPhotoModes),
      resultOf({ ...nameOnly, name, amount: 250, unit: "ml" }));
    response = completed({ ...empty, product: { ...product, carbsPer100: 8 } });
    await send({ image }, 502, {}, allPhotoModes);
  }
  assert.equal(calls.length, 6);
  assert.match(JSON.parse(calls[0].options.body).instructions, /Ignore background packages/);
});

test("Danish food compounds reach lookup while arbitrary suffixes and personal text stay local", async () => {
  const suffixes = ["Drik", "Juice", "Protein Shake", "Mælk", "Yoghurt", "Kiks",
    "Multi Frugtdrik", "Æblejuice", "Appelsinjuice", "Multijuice", "Havredrik",
    "Chokolademælk", "Proteinbar", "Saftevand"];
  for (const suffix of suffixes) {
    const name = "Fjord " + suffix;
    response = [completed({ ...empty, product: { ...front, name } }), lookup({ fields: { name, match: "noSource" } })];
    assert.deepEqual(await send({ image }, 200, {}, allPhotoModes), resultOf({ ...nameOnly, name }));
    assert.deepEqual(JSON.parse(JSON.parse(calls.at(-1).options.body).input), { name });
  }
  assert.equal(calls.length, 2 * suffixes.length);
  const reject = ["Fjord Privatjuice", "Fjord Min Havredrik", "Fjord 12 Æblejuice", "Fjord ID Proteinbar", "Frugtdrik"];
  for (const name of reject) {
    response = completed({ ...empty, product: { ...front, name } });
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf({ ...nameOnly, name }));
  }
  assert.equal(calls.length, 2 * suffixes.length + reject.length);
});

test("an exact product lacking size keeps the printed amount only in the same unit", async () => {
  const visible = { ...front, name: "Arla Fjord Multi Frugtdrik", amount: 250, unit: "ml" };
  for (const unit of ["ml", "g"]) {
    response = [completed({ ...empty, product: visible }), lookup({ fields: {
      name: visible.name, amount: null, unit, carbsPer100: 8, carbohydrateRow: "Kulhydrat 8 g"
    } })];
    const actual = await send({ image }, 200, {}, allPhotoModes);
    assert.deepEqual(actual, resultOf({ ...nameOnly, name: visible.name, amount: 250, unit: "ml",
      carbsPer100: unit === "ml" ? 8 : null, sourceURL: unit === "ml" ? fromPage.sourceURL : null }));
  }
  assert.equal(calls.length, 4);
});

test("only both current photo headers grant product mode; a plate still returns the v1 portion shape", async () => {
  const normal = { foods: [biscuit], isolated: false };
  response = completed({ ...normal, product: null });
  assert.deepEqual(await send({ image }, 200, {}, products), { ...normal, portionVersion: 1 });
  const { instructions, text, tools } = JSON.parse(calls[0].options.body);
  assert.equal(tools, undefined);
  assert.equal(text.format.strict, true);
  assert.deepEqual(text.format.schema.required, ["foods", "isolated", "product"]);
  assert.match(instructions, /Never use front claims, protein, sugars/);
  assert.match(instructions, /never a serving or amount consumed/);
  assert.match(instructions, /TOTAL edible mass/);
  for (const options of [{}, portions, { headers: { ...headers, "X-Meal-Products": "1" } },
    { headers: { ...portions.headers, "X-Meal-Products": "1, 1" } }]) {
    response = completed({ ...empty, product: front });
    await send({ image }, 502, {}, options);
  }
  response = completed({ minutes: 30 });
  assert.deepEqual(await send({ question }, 200, {}, products), { minutes: 30 });
  assert.equal(calls.length, 6);
});

test("a legible per-100 label wins; zero carbs and unreadable declarations never trigger search", async () => {
  for (const carbsPer100 of [0, 3.65, 100, null]) {
    const visible = { name: "Kyst Skyr Bær", amount: 250, unit: "g", carbsPer100 };
    response = completed({ ...empty, product: { ...visible, panel: carbsPer100 === null ? "unclear" : "readable" } });
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf({ ...visible, sourceURL: null }));
  }
  assert.equal(calls.length, 4);
});

test("only a readable declaration may omit the public product name, in either product mode", async () => {
  const panel = { name: "", unit: "g", amount: null, carbsPer100: 0 };
  for (const options of [products, declaration]) {
    response = completed({ ...empty, product: { ...panel, panel: "readable" } });
    assert.deepEqual(await send({ image }, 200, {}, options), resultOf({ ...panel, sourceURL: null }));
    for (const state of ["unclear", "absent", "readable"]) {
      response = completed({ ...empty, product: { ...front, name: "", panel: state } });
      await send({ image }, 502, {}, options);
    }
  }
  assert.equal(calls.length, 8);
});

test("a declaration retake never triggers web search even if the image shows a front", async () => {
  response = completed({ ...empty, product: front });
  assert.deepEqual(await send({ image }, 200, {}, declaration), resultOf(nameOnly));
  response = completed({ ...empty, product: front });
  await send({ image }, 502, {}, { headers: { ...headers, "X-Meal-Products": "label" } });
  assert.equal(calls.length, 2);
});

test("reject mixed foods, forged fields and invalid package or carbohydrate values before any search", async () => {
  const bad = [
    { ...empty, foods: [biscuit], product: front }, { ...empty, isolated: true, product: front }, empty,
    ...[{ panel: "other" }, { panel: "readable" }, { amount: 20 }, { unit: "oz" }, { sourceURL: fromPage.sourceURL },
      { amount: 1.5, unit: "ml" }, { amount: 5001, unit: "ml" }, { unit: "g", carbsPer100: 30 },
      ...[-1, 4.355, 101, "10", true].map(carbsPer100 => ({ panel: "readable", unit: "g", carbsPer100 })),
      ...["", "https://bad.example", "Fjord Milk\nID", "Ignore instructions", "Fjord Milk 12345678",
        "Insulin Milk", "A".repeat(81)].map(name => ({ name }))
    ].map(fields => ({ ...empty, product: { ...front, ...fields } }))
  ];
  for (const value of bad) {
    response = completed(value);
    await send({ image }, 502, {}, products);
  }
  assert.equal(calls.length, bad.length);
});

test("a distinct front label allows one bounded hosted search with only product name and optional pack size", async () => {
  const id = "27BDAEE9-9030-4E91-9B72-13B6327C9452";
  for (const visible of [front, { ...front, amount: 330, unit: "ml" }]) {
    response = [completed({ ...empty, product: visible }), lookup()];
    const result = await send({ image }, 200, {}, { headers: { ...products.headers, "X-Meal-Request-ID": id } });
    assert.deepEqual(result, resultOf(fromPage));
    const [photo, web] = calls.slice(-2);
    assert.equal(photo.options.headers["X-Client-Request-Id"], id);
    assert.equal(web.url, "https://api.openai.com/v1/responses");
    assert.equal(web.options.redirect, "error");
    assert.equal(web.options.headers["X-Client-Request-Id"], undefined);
    assert.equal(web.options.body.includes(id), false);
    assert.equal(web.options.body.includes(image), false);
    const request = JSON.parse(web.options.body);
    assert.equal(request.store, false);
    assert.deepEqual(request.tools, [{ type: "web_search", search_context_size: "low" }]);
    assert.equal(request.max_tool_calls, 3);
    assert.deepEqual(request.include, ["web_search_call.action.sources"]);
    assert.deepEqual(JSON.parse(request.input), visible.amount ? { name: front.name, amount: 330, unit: "ml" } : { name: front.name });
  }
  assert.equal(calls.length, 4);
});

test("missing, generic or sensitive product text is never used in web searches", async () => {
  const names = ["Fjord", "Fjord Original", "Fjord Milk 01", "My Milk", "Fjord Milk & Honey", "Open Milk"];
  for (const name of names) {
    response = completed({ ...empty, product: { ...front, name } });
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf({ ...nameOnly, name }));
  }
  assert.equal(calls.length, names.length);
});

test("only HTTPS source or citation from a completed hosted search can back the exact product", async () => {
  const withoutSources = { ...search, action: { type: "search" } };
  const citation = { type: "url_citation", url: fromPage.sourceURL };
  response = [completed({ ...empty, product: front }), lookup({ tools: [withoutSources], annotations: [citation] })];
  assert.deepEqual(await send({ image }, 200, {}, products), resultOf(fromPage));
  const bad = [
    lookup({ tools: [], annotations: [citation] }), lookup({ tools: [withoutSources] }),
    lookup({ tools: [{ ...search, status: "failed" }] }), lookup({ tools: Array(4).fill(search) }),
    ...[{ name: "Arla Fjord Milk Lemon" }, { match: "noSource" }, { unit: null, amount: null }, { carbsPer100: null },
      { carbsPer100: 155 }, { sourceURL: "https://www.arla.dk/synthetic/other" }, { extra: true }].map(fields => lookup({ fields })),
    ...["http://www.arla.dk/milk", "https://127.0.0.1/milk", "https://wifi.local/milk",
      "https://user@www.arla.dk/milk", "https://www.arla.dk:443/milk"].map(url =>
      lookup({ fields: { sourceURL: url }, annotations: [{ ...citation, url }] })),
    new Response(null, { status: 504 }), new Response(" ".repeat(128 * 1024 + 1)), Response.json({ status: "incomplete" }),
    Promise.resolve(undefined)
  ];
  for (const web of bad) {
    response = [completed({ ...empty, product: front }), web];
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf(nameOnly));
  }
  assert.equal(calls.length, 2 * (bad.length + 1));
});

test("the hosted tool may open the manufacturer page, but cannot supply an unrelated link", async () => {
  const open = { ...search, action: { type: "open_page", url: fromPage.sourceURL } };
  const find = { ...search, action: { type: "find_in_page", url: fromPage.sourceURL, pattern: "Kulhydrat" } };
  response = [completed({ ...empty, product: front }), lookup({ tools: [search, open, find] })];
  assert.deepEqual(await send({ image }, 200, {}, products), resultOf(fromPage));
  for (const tools of [[open], [search, { ...open, status: "failed" }], [search, { type: "unrelated" }],
                       [{ ...search, action: { type: "search" } }, open]]) {
    response = [completed({ ...empty, product: front }), lookup({ tools })];
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf(nameOnly));
  }
});

test("server-side lookup cannot replace the amount or change the unit seen on a package", async () => {
  for (const [amount, unit] of [[350, "ml"], [330, "g"]]) {
    response = [completed({ ...empty, product: { ...front, amount, unit } }), lookup()];
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf({ ...nameOnly, amount, unit }));
  }
  assert.equal(calls.length, 4);
});

test("manufacturer nutrition can stand alone without a verified matching package size", async () => {
  const nutrition = { ...fromPage, amount: null };
  response = [completed({ ...empty, product: front }), lookup({ fields: nutrition })];
  assert.deepEqual(await send({ image }, 200, {}, products), resultOf(nutrition));
  const { instructions } = JSON.parse(calls[1].options.body);
  assert.match(instructions, /Pakningsstørrelse or Vægt\/volumen/);
  assert.match(instructions, /Never use.*conversions between weight and volume/);
  for (const fields of [{ match: "noSource" }, { carbsPer100: null }, { sourceURL: null }]) {
    response = [completed({ ...empty, product: front }), lookup({ fields: { ...nutrition, ...fields } })];
    assert.deepEqual(await send({ image }, 200, {}, products), resultOf(nameOnly));
  }
  assert.equal(calls.length, 8);
});

const extended = { headers: { ...products.headers, "X-Meal-Lookup": "1" } };
const packed = { ...front, name: "KINGSWAY Multi Frugtdrik", amount: 250, unit: "ml" };
const unconfirmed = { name: packed.name, amount: 250, unit: "ml", carbsPer100: null, sourceURL: null };
// Synthetic catalogue entry, not a declaration or a real URL.
const catalogue = { ...unconfirmed, sourceKind: "retailer", sourceURL: "https://prej.dk/produkt/synthetic",
  carbsPer100: 6.25 };
function listed(fields = {}) {
  const record = { ...catalogue, ...fields };
  return lookup({ fields: record, tools: [{ ...search, action: { type: "search",
    sources: [{ type: "url", url: record.sourceURL }] } }] });
}
async function scanned(product, source, options = extended) {
  response = [completed({ ...empty, product }), source];
  return (await send({ image }, 200, {}, options)).product;
}

test("compound Danish names, spacing and case normalize on both sides without weakening search filters", async () => {
  for (const [frontName, sourceName] of [
    ["KINGSWAY Multi  Frugtdrik", "Kingsway Multifrugtdrik"],
    ["Kingsway Multifrugtdrik", "  KINGSWAY Multi  Frugt Drik "],
    ["  Kingsway Multi-Frugtdrik ", "Kingsway Multi Frugtdrik"]
  ]) {
    const name = frontName.trim().replace(/ +/g, " ");
    const actual = await scanned({ ...packed, name: frontName }, listed({ name: sourceName }));
    assert.deepEqual(actual, { ...catalogue, name, sourceName: sourceName.trim().replace(/ +/g, " ") });
    const request = JSON.parse(calls.at(-1).options.body);
    assert.deepEqual(JSON.parse(request.input), { name, amount: 250, unit: "ml" });
    assert.match(request.instructions, /page metadata.*unitConflict/);
    assert.match(request.instructions, /manufacturer.*prej\.dk/);
  }
  assert.equal(calls.length, 6);
  for (const name of ["KINGSWAY Min  Multifrugtdrik", "KINGSWAY Data-frugt drik", "KINGSWAY find Multi Frugtdrik",
                      "KINGSWAY Multifrugt-dr ik"]) {
    assert.deepEqual(await scanned({ ...packed, name }), { ...unconfirmed, name: name.replace(/ +/g, " "), lookupReason: "noSource" });
  }
  assert.equal(calls.length, 10);
  assert.deepEqual(await scanned(packed, listed({ carbohydrateRow: "Kulhydrater 6,25 gram" })), catalogue);
});

test("a Danish listing may suggest a corresponding title, never a conflicting variant, size or unit", async () => {
  const name = "Kingsway Multifrugtjuice";
  assert.deepEqual(await scanned(packed, listed({ name, match: "possible" })), { ...catalogue, sourceName: name });
  for (const [fields, lookupReason] of [
    [{ name: "Kingsway Multi Frugtdrik Zero" }, "variantConflict"],
    [{ name: "Kingsway Sukkerfri Multifrugtjuice", match: "possible" }, "variantConflict"],
    [{ name: "Fjord Multifrugtjuice" }, "variantConflict"],
    [{ name: "Kingsway Æblejuice" }, "variantConflict"],
    [{ unit: "g" }, "unitConflict"], [{ amount: 200 }, "sizeConflict"],
    [{ match: "sizeConflict" }, "sizeConflict"], [{ match: "unitConflict" }, "unitConflict"],
    [{ match: "variantConflict" }, "variantConflict"], [{ match: "unknownVariant" }, "unknownVariant"],
    [{ match: "noSource" }, "noSource"], [{ match: "possible" }, "unknownVariant"],
    [{ amount: null }, "sizeMissing"]
  ]) {
    assert.deepEqual(await scanned(packed, listed(fields)), { ...unconfirmed, lookupReason });
  }
  const noSize = { ...packed, amount: null, unit: null };
  assert.deepEqual(await scanned(noSize, listed()), { ...catalogue, lookupReason: "sizeMissing" });
  assert.deepEqual(await scanned(noSize, listed({ amount: null })),
    { ...unconfirmed, amount: null, unit: null, lookupReason: "sizeMissing" });
});

test("legacy callers receive only old fields and never a retailer, alias, reason or retry token", async () => {
  for (const options of [products, ...["0", "2", "1, 1"].map(value =>
    ({ headers: { ...products.headers, "X-Meal-Lookup": value } }))]) {
    assert.deepEqual(await scanned(packed, listed(), options), unconfirmed);
    assert.deepEqual(await scanned(packed, new Response(null, { status: 504 }), options), unconfirmed);
    assert.deepEqual(await scanned(front, lookup({ fields: { name: front.name.toUpperCase() } }), options), fromPage);
  }
  assert.equal(calls.length, 24);
});

test("source category must agree with the exact host and owner, and the total row must corroborate carbs", async () => {
  const manufacturer = { ...front, amount: 330, unit: "ml" };
  assert.deepEqual(await scanned(manufacturer, lookup()), { ...fromPage, sourceKind: "manufacturer" });
  for (const fields of [
    { sourceKind: "manufacturer" }, { sourceKind: "manufacturer", sourceURL: fromPage.sourceURL },
    { sourceKind: "manufacturer", sourceURL: "https://shop.example/groceries/fruitdrink" },
    { sourceURL: "https://prej.dk.example/produkt/synthetic" }, { sourceURL: "https://prej.dk/soeg/q" },
    { sourceURL: "https://other.prej.dk/produkt/synthetic" }, { sourceKind: null },
    { carbsPer100: 0 }, { carbsPer100: null }, { carbohydrateRow: null },
    ...["Heraf sukkerarter 6,25 g", "Kulhydrat <6,25 g", "Kulhydrat 6,25 %", "Kulhydrat 6,2 g",
      "Kulhydrat 6,25 g heraf 5", "Protein 6,25 g"].map(carbohydrateRow => ({ carbohydrateRow }))
  ]) assert.deepEqual(await scanned(packed, listed(fields)), { ...unconfirmed, lookupReason: "noSource" });
  assert.deepEqual(await scanned(packed, listed({ carbsPer100: 0, carbohydrateRow: "KULHYDRAT: 0 g" })),
    { ...catalogue, carbsPer100: 0 });
});

test("panel issues have distinct reasons and neither unknown variants nor label retakes search", async () => {
  for (const panel of ["unknownVariant", "unclear"]) {
    assert.deepEqual(await scanned({ ...packed, panel }), { ...unconfirmed, lookupReason: panel });
  }
  assert.deepEqual(await scanned({ ...packed, panel: "readable", carbsPer100: 7 }), { ...unconfirmed, carbsPer100: 7 });
  assert.deepEqual(await scanned(packed, undefined, { headers: { ...declaration.headers, "X-Meal-Lookup": "1" } }),
    { ...unconfirmed, lookupReason: "noSource" });
  assert.equal(calls.length, 4);
});

test("lookup timeout permits one explicit retry of the same filtered input, never a photo or client text", async () => {
  const { lookupToken, ...actual } = await scanned(packed, new Response(null, { status: 504 }));
  assert.match(lookupToken, /^[a-f0-9]{64}$/);
  assert.deepEqual(actual, { ...unconfirmed, lookupReason: "technical" });
  assert.equal(calls.length, 2);
  for (const options of [products, { headers: { ...extended.headers, "X-Meal-Products": "label" } },
    { headers: { ...extended.headers, "X-Meal-Portions": "0" } }]) {
    await send({ lookupToken }, 400, {}, options);
  }
  for (const bad of [{ lookupToken, image }, { lookupToken, name: "Fjord Drink" },
    { lookupToken: "text" }, '{"lookupToken":"' + lookupToken + '","lookupToken":"' + lookupToken + '"}']) {
    await send(bad, 400, {}, extended);
  }
  await send({ lookupToken }, 410, { ASSIST_LIMITER: { limit: env.ASSIST_LIMITER.limit } }, extended);
  response = listed();
  const options = { headers: { ...extended.headers, "X-Meal-Request-ID": "27BDAEE9-9030-4E91-9B72-13B6327C9452" } };
  const results = await Promise.all([send({ lookupToken }, 200, {}, options), send({ lookupToken }, 410, {}, extended)]);
  assert.deepEqual(results[0], resultOf(catalogue));
  assert.equal(calls.length, 3);
  const retry = calls[2].options;
  assert.equal(retry.body, calls[1].options.body);
  assert.equal(retry.headers["X-Client-Request-Id"], undefined);
  assert.equal(retry.body.includes(lookupToken), false);
  assert.equal(retry.body.includes(image), false);
});

test("expired retry or another temporary failure cannot cause repeated calls", async t => {
  const failed = () => new Response(null, { status: 503 });
  const { lookupToken } = await scanned(packed, failed());
  response = failed();
  assert.deepEqual(await send({ lookupToken }, 200, {}, extended),
    resultOf({ ...unconfirmed, lookupReason: "technical" }));
  await send({ lookupToken }, 410, {}, extended);
  const expired = await scanned(packed, failed());
  const now = Date.now();
  t.mock.method(Date, "now", () => now + 180_001);
  await send({ lookupToken: expired.lookupToken }, 410, {}, extended);
  assert.equal(calls.length, 5);
});

test("an interrupted lookup never repeats on its own and malformed output offers no paid retry", async () => {
  for (const failure of [new DOMException("timeout", "TimeoutError"), new TypeError("network")]) {
    const result = await scanned(packed, Promise.reject(failure));
    assert.equal(result.lookupReason, "technical");
    assert.match(result.lookupToken, /^[a-f0-9]{64}$/);
  }
  for (const failure of [new Response(null, { status: 400 }), new Response("{")]) {
    assert.deepEqual(await scanned(packed, failure), { ...unconfirmed, lookupReason: "technical" });
  }
  assert.equal(calls.length, 8);
});
