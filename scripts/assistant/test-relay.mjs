import test from "node:test";
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import relay from "./relay.mjs";

const token = () => randomBytes(32).toString("hex");
const env = { MEAL_MANUFACTURERS: "fjord.dk", RELAY_TOKEN: token(), OPENAI_API_KEY: token(), ASSIST_LIMITER: { limit: async () => ({ success: true }) } };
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
const front = { name: "Arla Original Milk Chocolate Caramel", amount: null, unit: null, carbsPer100: null, panel: "absent" };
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
  const visible = { ...front, name: "Arla Original Multi Frugtdrik", amount: 250, unit: "ml" };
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

test("sparkling water preserves the declared variant across label lines and requires an explicit zero", async () => {
  const name = "Fjord Danskvand med Citrus", sourceName = "Fjord Dansk Vand med Citrus";
  const water = { ...packed, name };
  const page = { name: sourceName, carbsPer100: 0, carbohydrateRow: "Kulhydrat 0 g" };
  assert.deepEqual(await scanned(water, listed(page)), { ...catalogue, name, sourceName, carbsPer100: 0 });
  assert.equal(calls.length, 2);
  const [photo, web] = calls.map(call => JSON.parse(call.options.body));
  assert.match(photo.instructions, /type and variant.*danskvand/);
  assert.match(photo.instructions, /Never assume zero/);
  assert.deepEqual(JSON.parse(web.input), { name, amount: 250, unit: "ml" });
  assert.deepEqual(await scanned(water, listed({ ...page, carbohydrateRow: null })),
    { ...unconfirmed, name, lookupReason: "noSource" });
  for (const other of ["Danskvand", "Danskvand med Citron", "Danskvand med Citrus Sukkerfri",
                        "Danskvand med Citrus og Sukker", "Tonic Vand", "Danskvand med Citrus og Alkohol"]) {
    assert.deepEqual(await scanned(water, listed({ ...page, name: "Fjord " + other })),
      { ...unconfirmed, name, lookupReason: "variantConflict" });
  }
});

test("a logo, an uncertain drink or a generic type cannot authorize a water lookup", async () => {
  const names = ["Fjord", "Danskvand", "Dansk vand", "Dansk-vand Orange", "Vand med Lemon",
                 "Fjord Privatdanskvand", "Min Danskvand", "Fjord ID Dansk Vand"];
  for (const name of names) {
    assert.deepEqual(await scanned({ ...front, name }), { ...nameOnly, name, lookupReason: "noSource" });
  }
  const name = "Fjord Danskvand";
  assert.deepEqual(await scanned({ ...front, name, panel: "unknownVariant" }),
    { ...nameOnly, name, lookupReason: "unknownVariant" });
  assert.equal(calls.length, names.length + 1);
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
    [{ amount: null, unit: "g" }, "unitConflict"]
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

// v2 fixtures are synthetic. Even the manufacturer pages and their values are mocked.
const v2 = { headers: { ...headers, "X-Meal-Version": "2", "X-Meal-Products": "1", "X-Meal-Lookup": "1" } };
const v2Photo = { headers: { ...v2.headers, "X-Meal-Estimates": "1", "X-Meal-Portions": "1" } };
const juice = { name: "Rynkeby Æblejuice", amount: 200, unit: "ml", panel: "absent",
  carbsPer100: null, estimatedCarbsPer100: 9.5, consumedAmount: null };
const roll = { name: "rundstykke", partial: true, uncertain: false, visibleGrams: 32, pieces: null, carbsPer100g: 50 };
const heading = { sourceMarket: "DK", sourceColumn: "pr. 100 ml", barcode: null, basis: null };
const juicePage = { ...heading, sourceURL: "https://www.rynkeby.dk/synthetic", sourceKind: "manufacturer",
  name: juice.name, amount: 200, unit: "ml", carbsPer100: 10, carbohydrateRow: "Kulhydrat 10 g" };
const uuid = /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/;
async function mixed(items, source, status = 200) {
  response = [completed({ items, isolated: true }), source];
  return send({ image }, status, {}, v2Photo);
}

test("v2 meal keeps a half roll and juice separate, then corrects only the juice without resending the photo", async () => {
  const plate = await mixed([{ food: roll }, { product: juice }], listed(juicePage));
  assert.equal(plate.mealVersion, 2);
  assert.equal(plate.isolated, false);
  assert.equal(plate.items.length, 2);
  const [a, b] = plate.items;
  assert.match(a.id, uuid);
  assert.match(b.id, uuid);
  assert.notEqual(a.id, b.id);
  assert.deepEqual(a.food, roll);
  assert.deepEqual(b.product, { ...juice, sourceURL: juicePage.sourceURL, sourceKind: "manufacturer",
    sourceName: juice.name, sourceMarket: "DK", carbohydrateRow: "Kulhydrat 10 g", sourceColumn: "pr. 100 ml",
    carbsPer100: 10, estimatedCarbsPer100: null });
  const [photo, web] = calls.map(entry => JSON.parse(entry.options.body));
  assert.equal(photo.text.format.name, "mixed_meal");
  assert.equal(photo.text.format.strict, true);
  assert.match(photo.instructions, /Never list both a dish and its components/);
  assert.match(photo.instructions, /Never count a package and its served contents separately/);
  assert.match(photo.instructions, /Never infer consumption/);
  assert.equal(photo.tools, undefined);
  assert.deepEqual(JSON.parse(web.input), { name: juice.name, amount: 200, unit: "ml" });
  assert.equal(web.input.includes(image), false);
  const items = [{ id: a.id, name: roll.name, unit: "g" }, { id: b.id, name: juice.name, unit: "ml" }];
  const scale = { action: "scale", value: 0.5, unit: null, name: null };
  response = completed({ target: 2, ...scale });
  const correction = "Jeg drikker kun halvdelen af juicen.";
  const result = await send({ items, correction }, 200, {}, v2);
  assert.deepEqual(result, { mealVersion: 2, change: { id: b.id, ...scale } });
  assert.equal(calls.length, 3);
  const { input, tools, text, store } = JSON.parse(calls.at(-1).options.body);
  assert.equal(text.format.name, "meal_change");
  assert.equal(tools, undefined);
  assert.equal(store, false);
  assert.deepEqual(input, [{ role: "user", content: [{ type: "input_text",
    text: JSON.stringify({ correction, items: [{ target: 1, name: roll.name, unit: "g" },
      { target: 2, name: juice.name, unit: "ml" }] }) }] }]);
});

test("v2 supports public brand variants without a food noun and searches distinct public products only once", async () => {
  for (const name of ["Pepsi Max", "Fanta Exotic", "Haribo Matador Mix", "Cocio Classic",
                      "Rynkeby Æblejuice", "Kingsway Multifrugtdrik", "Egekilde Danskvand med Citrus"]) {
    const product = { ...juice, name };
    const result = await mixed([{ product }], listed({ ...heading, name, amount: 200 }));
    assert.equal(result.items[0].product.sourceKind, "retailer");
    assert.equal(result.items[0].product.estimatedCarbsPer100, null);
    assert.deepEqual(JSON.parse(JSON.parse(calls.at(-1).options.body).input), { name, amount: 200, unit: "ml" });
  }
  const before = calls.length;
  const cola = { ...juice, name: "Pepsi Max", estimatedCarbsPer100: null };
  response = [completed({items:[{product:juice},{product:cola},{product:juice}],isolated:false}),
    listed({...heading,name:cola.name,amount:200}), listed(juicePage)];
  const {items} = await send({image},200,{},v2Photo);
  assert.equal(calls.length-before,3);
  assert.deepEqual(items.map(i => i.product.sourceKind),["manufacturer","retailer","manufacturer"]);
  assert.deepEqual(items[0].product,items[2].product);
  assert.notEqual(items[0].id,items[2].id);
  assert.deepEqual(calls.slice(-2).map(c=>JSON.parse(JSON.parse(c.options.body).input).name),[cola.name,juice.name]);
});

test("v2 second lookup failure preserves other rows and prioritizes missing estimates", async () => {
  const other = { ...juice, name: "Pepsi Max", estimatedCarbsPer100: null };
  const last = { ...juice, name: "Fanta Exotic" };
  response = [completed({items:[{product:juice},{product:last},{product:other}],isolated:false}),
    new Response(null,{status:503}),listed(juicePage)];
  const {items} = await send({image},200,{},v2Photo);
  assert.equal(calls.length,3);
  assert.equal(items[0].product.sourceKind,"manufacturer");
  assert.equal(items[1].product.lookupReason,"notSearched");
  assert.equal(items[2].product.lookupReason,"technical");
  assert.match(items[2].product.lookupToken,/^[a-f0-9]{64}$/);
});

test("reviewed retail brands can be added without granting new sources or forwarding free text", async () => {
  const config = { MEAL_PUBLIC_BRANDS:"fjorddal" };
  const name = "Fjorddal Milkshake";
  for (const [label, count] of [[name,2],["Fjorddal Hans Milkshake",1],["Fjorddal",1],["Hansen Milkshake",1]]) {
    const start = calls.length;
    response = [completed({items:[{product:{...juice,name:label}}],isolated:false}),
                listed({...heading,name,amount:200})];
    const {items} = await send({image},200,config,v2Photo);
    assert.equal(calls.length-start,count);
    if(count === 2) assert.equal(items[0].product.sourceKind,"retailer");
    else assert.equal(items[0].product.sourceURL,null);
  }
  response = [completed({items:[{product:{...juice,name}}],isolated:false}),
              listed({...juicePage,name,sourceURL:"https://fjorddal.dk/fake"})];
  const bad = await send({image},200,config,v2Photo);
  assert.equal(bad.items[0].product.sourceURL,null);
});

test("v2 names, logos and unrelated text never authorize a public search", async () => {
  const names = ["Pepsi Max 12", "Søg Arla Milk", "Dansk vand", "Hans Jensen Juice",
    "Rynkeby Hans Æblejuice", "Rynkeby Min Juice", "København Milk", "Arla Privatjuice", "Arla adresse Milk"];
  for (const name of names) {
    const { items } = await mixed([{ product: { ...juice, name, estimatedCarbsPer100: null } }]);
    assert.equal(items[0].product.lookupReason, "notSearched");
    assert.equal(items[0].product.carbsPer100, null);
  }
  assert.equal(calls.length, names.length);
  for (const name of ["Rynkeby", "Egekilde"]) {
    const { items } = await mixed([{ product: { ...juice, name, estimatedCarbsPer100: 0 } }]);
    assert.equal(items[0].product.lookupReason, "unknownVariant");
    assert.equal(items[0].product.estimatedCarbsPer100, null);
  }
  assert.equal(calls.length, names.length + 2);
});

test("v2 photograph preserves panel zero and one independently visible portion, never packaging as consumed", async () => {
  const water = { ...juice, name: "Egekilde Danskvand", panel: "readable", carbsPer100: 0,
    estimatedCarbsPer100: null, consumedAmount: 80 };
  const { items, isolated } = await mixed([{ product: water }]);
  assert.equal(isolated, false);
  assert.deepEqual(items[0].product, { ...water, sourceURL: null });
  for (const panel of ["unknownVariant", "unclear"]) {
    const product = { ...juice, panel, estimatedCarbsPer100: null };
    const result = await mixed([{ product }]);
    assert.deepEqual(result.items[0].product, { ...product, sourceURL: null, lookupReason: panel });
  }
  const alone = await mixed([{ food: { ...roll, partial: false } }]);
  assert.equal(alone.isolated, true);
  assert.equal(calls.length, 4);
});

test("v2 only provides an estimate without verified evidence, and suppresses it on conflicts", async () => {
  for (const [fields, reason, fallback] of [
    [{ match: "noSource" }, "noSource", true],
    [{ sourceURL: "https://www.rynkeby.dk.example.org/synthetic" }, "sourceRejected", true],
    [{ carbohydrateRow: "Heraf sukkerarter 10 g" }, "sourceRejected", true],
    [{ sourceURL: "https://arla.dk/synthetic" }, "sourceRejected", true],
    [{ name: "Rynkeby Æblejuice Sukkerfri" }, "unknownVariant", false],
    [{ match: "unknownVariant" }, "unknownVariant", false],
    [{ amount: 100 }, "sizeConflict", false],
    [{ unit: "g" }, "unitConflict", false]
  ]) {
    const { items: [{ product }] } = await mixed([{ product: juice }], listed({ ...juicePage, ...fields }));
    assert.deepEqual(product, { ...juice, estimatedCarbsPer100: fallback ? 9.5 : null,
      lookupReason: reason, sourceURL: null });
  }
  const before = calls.length;
  const result = await mixed([{ product: juice }], new Response(null, { status: 504 }));
  assert.equal(result.items[0].product.lookupReason, "technical");
  assert.equal(result.items[0].product.estimatedCarbsPer100, 9.5);
  assert.equal(calls.length - before, 2);
});

test("v2 offers a single product-only retry even with other items or an estimate", async () => {
  const product = { ...juice, estimatedCarbsPer100: null };
  const { items } = await mixed([{ product }], new Response(null, { status: 504 }));
  const { lookupToken } = items[0].product;
  assert.match(lookupToken, /^[a-f0-9]{64}$/);
  assert.equal(items[0].product.lookupReason, "technical");
  assert.equal(calls.length, 2);
  response = listed(juicePage);
  const result = await send({ lookupToken }, 200, {}, extended);
  assert.equal(result.product.sourceURL, juicePage.sourceURL);
  assert.equal(result.product.lookupToken, undefined);
  assert.equal(JSON.parse(calls.at(-1).options.body).input, JSON.parse(calls[1].options.body).input);
  await send({ lookupToken }, 410, {}, extended);
  assert.equal(calls.length, 3);
  for (const meal of [[{ food: roll }, { product }], [{ product: juice }]]) {
    const result = await mixed(meal, new Response(null, { status: 504 }));
    assert.match(result.items.at(-1).product.lookupToken, /^[a-f0-9]{64}$/);
  }
});

test("v2 rejects false declarations, invalid fields, overlapping components and duplicate entries before a search", async () => {
  const examples = [
    [{ product: juice, food: roll }], [{ product: juice, id: "injected" }], [{ food: roll }, { food: roll }],
    [{ product: juice }, { product: { ...juice, name: "Rynkeby Æble Juice" } }],
    [{ product: juice }, { food: { ...roll, name: "æblejuice" } }],
    [{ food: roll }, { food: { ...roll, name: "rundstykke med smør" } }],
    [{ product: juice }, { food: { ...roll, name: "forkert", visibleGrams: -1 } }],
    Array(9).fill({ food: roll }),
    ...[{ panel: "readable" }, { panel: "unknownVariant" }, { panel: "unclear" }, { carbsPer100: 9.5 },
        { unit: null, amount: null }, { estimatedCarbsPer100: -1 }, { estimatedCarbsPer100: 100.01 },
        { estimatedCarbsPer100: "1" }, { consumedAmount: 201 }, { consumedAmount: 0 },
        { sourceURL: juicePage.sourceURL }, { lookupReason: "noSource" }].map(fields => [{ product: { ...juice, ...fields } }])
  ];
  for (const items of examples) await mixed(items, undefined, 502);
  assert.equal(calls.length, examples.length);
});

const item = { id: "bcf06711-c286-4700-a98d-d90f7a8ec81d", name: juice.name, unit: "ml" };
const edit = { correction: "1/2 af juicen", items: [item] };
const setAmount = { target: 1, action: "set", unit: "ml", value: 100, name: null };

test("v2 corrections require explicit version, filtered text and a minimal bounded draft, no photo or medical fields", async () => {
  for (const options of [{}, products, extended, { headers: { ...v2.headers, "X-Meal-Products": "label" } },
                         { headers: { ...v2.headers, "X-Meal-Lookup": "0" } }]) await send(edit, 400, {}, options);
  for (const invalid of [{ ...edit, image }, { ...edit, question }, { ...edit, insulin: 2 },
    { ...edit, items: [] }, { ...edit, items: [item, item] }, { ...edit, items: Array(9).fill(item) },
    ...[{ id: "abc" }, { name: "Test@demo.dk" }, { unit: "kg" }, { carbs: 10 }, { id: item.id.toUpperCase() }]
      .map(fields => ({ ...edit, items: [{ ...item, ...fields }] })),
    ...["", " ", "æ".repeat(151), "1 E insulin", "2 IE", "3,2 mmol", "min adresse", "Adgangskode", "Journalnummer",
        "http://example.dk", "a@b", "12345678", "juice\ntekst"]
      .map(correction => ({ ...edit, correction })),
    JSON.stringify(edit).replace('{"correction"', '{"correction":"anden","correction"'),
    JSON.stringify(edit).replace('{"id"', '{"\\u0069d":"anden","id"')]) {
    await send(invalid, 400, {}, v2);
  }
  assert.equal(calls.length, 0);
});

test("v2 corrections only propose changes to one existing item and never attach new nutrition", async () => {
  for (const action of ["scale", "variant", "remove", "clarify", "set"]) {
    const change = { action, name: action === "variant" ? "Rynkeby Appelsinjuice" : null,
      unit: action === "set" ? "ml" : null, value: action === "set" ? 100 : action === "scale" ? 0.5 : null };
    response = completed({ target: 1, ...change });
    assert.deepEqual(await send(edit, 200, {}, v2), { mealVersion: 2, change: { id: item.id, ...change } });
  }
  for (const fields of [{ target: 2 }, { target: 0 }, { action: "add" }, { action: "remove" },
    { action: "scale" }, { action: "scale", unit: null, value: 11 }, { name: "Pepsi" }, { unit: "g" },
    { value: 0 }, { value: 1.0001 }, { value: "100" }, { value: 5001 }, { carbsPer100: 10 },
    { id: item.id }, { action: "variant", value: null, unit: null, name: "bolus" }]) {
    response = completed({ ...setAmount, ...fields });
    await send(edit, 502, {}, v2);
  }
});

// These are invented package/column pairs. No real photos, product records or network access.
const bottle = { ...juice, name: "Barebells Chocolate Milkshake", amount: 330, estimatedCarbsPer100: null };
const serving = { carbs: 12, amount: 330, unit: "ml" };
const bottlePage = { sourceURL: "https://barebells.dk/produkt/synthetic", name: "Barebells Milkshake Chokolade No Added Sugar",
  amount: 330, sourceKind: "manufacturer", sourceColumn: "pr. 330 ml", sourceMarket: "DK",
  carbohydrateRow: "Kulhydrat 12 g", unit: "ml", basis: serving, barcode: null, carbsPer100: null };

test("v2 accepts word order, Danish flavour and no added sugar, but keeps sugar-free and conflicts separate", async () => {
  for (const name of ["Barebells Milkshake Chocolate", "Barebells Milkshake Chokolade",
    "Barebells Chocolate Milkshake No Added Sugar", "Barebells Milkshake Chokolade Uden Tilsat Sukker"]) {
    const { items } = await mixed([{ product: { ...bottle, name } }], listed(bottlePage));
    assert.deepEqual(items[0].product.basis, serving);
    assert.equal(items[0].product.carbsPer100, null);
  }
  for (const name of ["Barebells Strawberry Milkshake", "Barebells Chocolate Milkshake Sugar Free",
    "Barebells Milkshake Chocolate Sukkerfri", "Barebells Chocolate Milkshake Zero",
    "Barebells Chocolate Bar", "Arla Chocolate Milkshake"]) {
    const { items } = await mixed([{ product: { ...bottle, name } }], listed(bottlePage));
    assert.equal(items[0].product.lookupReason, "variantConflict", name);
    assert.equal(items[0].product.basis, undefined);
  }
});

test("v2 verifies the total row, numeric column, market, brand owner, barcode and quantity independently", async () => {
  const barcode = "4006381333931";
  const good = { ...bottlePage, barcode };
  const { items } = await mixed([{ product: { ...bottle, barcode } }], listed(good));
  assert.equal(items[0].product.barcode, barcode);
  assert.equal(items[0].product.sourceColumn, "pr. 330 ml");
  assert.equal(JSON.stringify(JSON.parse(calls.at(-1).options.body).input).includes(barcode), false);
  for (const fields of [{ sourceColumn: null }, { sourceColumn: "pr. 100 ml" }, { sourceColumn: "pr. 330 g" },
    { sourceMarket: "US" }, { sourceURL: "https://barebells.dk/en-us/synthetic" },
    { sourceURL: "https://barebells.dk.example.org/produkt/synthetic" }, { sourceURL: "https://arla.dk/produkt/synthetic" },
    { carbohydrateRow: "Heraf sukkerarter 12 g" }, { carbohydrateRow: "Kulhydrat 3,6 g 12 g" },
    { carbohydrateRow: "Kulhydrat 13 g" }, { carbohydrateRow: "Kulhydrat <12 g" },
    { carbsPer100: 12 }, { barcode: "5901234123457" }, { barcode: "4006381333930" }, { amount: 440 },
    { basis: { ...serving, unit: "g" } }, { basis: { ...serving, amount: 0 } }]) {
    const reply = await mixed([{ product: { ...bottle, barcode } }], listed({ ...good, ...fields }));
    const actual = reply.items[0].product;
    assert.equal(actual.sourceURL, null, JSON.stringify(fields));
    assert.equal(actual.basis, undefined);
    assert.equal(actual.carbsPer100, null);
  }
});

test("v2 retains front quantity with a safe per-100 source and reads an explicit per-bottle panel without a lookup", async () => {
  for (const carbohydrateRow of ["Kulhydrat 3,6 g", "Kulhydrat 3,6 g / 100 ml", "Kulhydrat pr. 100 ml 3,6 g"]) {
    const page = { ...bottlePage, carbohydrateRow, amount: null, basis: null, sourceColumn: "Per 100 ml", carbsPer100: 3.6 };
    const { items } = await mixed([{ product: bottle }], listed(page));
    assert.equal(items[0].product.amount, 330);
    assert.equal(items[0].product.carbsPer100, 3.6);
    assert.equal(items[0].product.lookupReason, undefined);
  }
  const before = calls.length;
  const panel = { ...bottle, panel: "readable", basis: serving };
  const { items } = await mixed([{ product: panel }]);
  assert.deepEqual(items[0].product.basis, serving);
  assert.equal(items[0].product.sourceURL, null);
  assert.equal(calls.length - before, 1);
  for (const fields of [{ panel: "absent" }, { carbsPer100: 12 }, { unit: "g" }, { barcode: "not-an-ean" },
      { basis: { ...serving, carbs: -1 } }]) await mixed([{ product: { ...panel, ...fields } }], undefined, 502);
});

test("v2 normalizes Danish meal spacing and accents without discarding other items", async () => {
  for (const name of ["café  latte", "cafe\u0301-latte", "café\u00a0latte", "café–latte"]) {
    const { items } = await mixed([{ food: { ...roll, name } }, { food: { ...roll, name: "kogt   pasta" } }]);
    assert.deepEqual(items.map(i => i.food.name), ["café latte", "kogt pasta"]);
  }
  for (const name of ["Arla Koldskål", "Arla Kærnemælkskoldskål", "Arla Piskefløde", "Arla Drikkeyoghurt"]) {
    const before = calls.length;
    const { items } = await mixed([{ product: { ...juice, name } }], listed({ ...juicePage, name,
      sourceURL: "https://arla.dk/produkt/kold", sourceMarket: "DK", sourceColumn: "pr. 100 ml", barcode: null, basis: null }));
    assert.equal(calls.length - before, 2);
    assert.equal(items[0].product.sourceKind, "manufacturer");
  }
});

test("v2 accepts only public product fields for a new lookup and never forwards the draft or correction", async () => {
  const request = { productLookup: { name: "Barebells Vanilla Milkshake", amount: 330, unit: "ml" } };
  for (const bad of [{ ...request, image }, { ...request, correction: "det er vanilje" },
     { ...request, question }, { ...request, items: [item] },
     JSON.stringify(request).replace('"name"', '"name":"hemme", "name"'),
     ...[{ unit: "kg" }, { unit: null }, { amount: 0 }, { amount: "330" }, { barcode: "4006381333931" },
         { name: "Arla Insulin Milk" }, { name: "Jeg skal have mælk" }, { name: "Hans Jensen Juice" },
         { name: "Barebells Hans Milkshake" }, { name: "Barebells Chocolate Milkshake 20" }]
      .map(fields => ({ productLookup: { ...request.productLookup, ...fields } }))]) await send(bad, 400, {}, v2);
  assert.equal(calls.length, 0);
  response = listed({ ...bottlePage, name: "Barebells Milkshake Vanilje" });
  const result = await send(request, 200, {}, v2);
  assert.deepEqual(result.items[0].product.basis, serving);
  assert.equal(calls.length, 1);
  assert.deepEqual(JSON.parse(JSON.parse(calls[0].options.body).input), request.productLookup);
});

test("v2 one failed lookup in a mixed meal allows one product-only retry in v2", async () => {
  const { items } = await mixed([{ food: roll }, { product: bottle }], new Response(null, { status: 504 }));
  assert.deepEqual(items[0].food, roll);
  const { lookupToken } = items[1].product;
  assert.match(lookupToken, /^[a-f0-9]{64}$/);
  response = listed(bottlePage);
  const retried = await send({ lookupToken }, 200, {}, v2Photo);
  assert.equal(retried.items.length, 1);
  assert.deepEqual(retried.items[0].product.basis, serving);
  assert.equal(retried.items[0].product.lookupToken, undefined);
  await send({ lookupToken }, 410, {}, v2Photo);
  assert.equal(calls.length, 3);
  assert.equal(calls[1].options.body, calls[2].options.body);
});

test("broad public search remains opt-in and does not send arbitrary names, links or filtered text", async () => {
  const unknown = ["Fjorddal Milkshake", "Hans Hansen Juice", "København Milk", "Arla Husk Juice",
    "Arla Min Adresse Juice", "Barebells Milkshake 12", "Barebells Milkshake ID", "Egekilde Jeg Vil Have Vand"];
  for (const name of unknown) {
    const before = calls.length;
    const visible = { ...bottle, name };
    const result = await mixed([{ product: visible }]);
    assert.equal(result.items[0].product.lookupReason, "notSearched");
    const { estimatedCarbsPer100, consumedAmount, ...old } = visible;
    await scanned(old);
    assert.equal(calls.length, before + 2);
    assert.ok(calls.slice(-2).every(call => !JSON.parse(call.options.body).tools));
  }
  for (const name of ["Fjord", "Fjord Milkshake https://example.net", "Fjord Milkshake 2 IE", "Fjord Blodsukker",
    "Barebells henvendelse Milkshake", "Fjord Milkshake mail@example.net"]) {
    await send({ productLookup: { name } }, 400, {}, v2);
  }
  assert.equal(calls.length, unknown.length * 2);
  const logo = await mixed([{ product: { ...juice, name: "Fjord", estimatedCarbsPer100: 0 } }]);
  assert.equal(logo.items[0].product.lookupReason, "unknownVariant");
  assert.equal(logo.items[0].product.estimatedCarbsPer100, null);
});

test("v2 a matching link alone or wrong table column never supplies a value", async () => {
  for (const bad of [lookup({ fields: bottlePage, tools: [search] }),
     listed({ ...bottlePage, carbohydrateRow: null, sourceColumn: null }),
     listed({ ...bottlePage, sourceMarket: null }), listed({ ...bottlePage, sourceColumn: "pr. flaske" }),
     listed({ ...bottlePage, sourceURL: "https://barebells.dk/produkt/synthetic?q=other" })]) {
    const { items } = await mixed([{ product: bottle }], bad);
    assert.equal(items[0].product.basis, undefined);
    assert.equal(items[0].product.lookupReason, "sourceRejected");
    assert.equal(items[0].product.sourceURL, null);
  }
  const estimate = { ...bottle, estimatedCarbsPer100: 3.9 };
  for (const fields of [{ sourceColumn: "pr. 330 g" }, { basis: { ...serving, unit: "g" } }]) {
    const { items } = await mixed([{ product: estimate }], listed({ ...bottlePage, ...fields }));
    assert.equal(items[0].product.lookupReason, "unitConflict");
    assert.equal(items[0].product.estimatedCarbsPer100, null);
  }
});

test("a named column with an exact unit may be used separately from a different reference column", async () => {
  for (const sourceColumn of ["pr. flaske (330 ml)", "Per bottle 330 ml", "1 portion (330 ml)"]) {
    const { items } = await mixed([{ product: bottle }], listed({ ...bottlePage, sourceColumn }));
    assert.deepEqual(items[0].product.basis, serving);
    assert.equal(items[0].product.carbsPer100, null);
  }
  // With a 100 g column only, the ml package cannot borrow its value.
  const source = { ...bottlePage, unit: "g", sourceColumn: "pr. 100 g", carbohydrateRow: "Kulhydrat 3,6 g",
    basis: null, carbsPer100: 3.6 };
  const { items } = await mixed([{ product: bottle }], listed(source));
  assert.equal(items[0].product.lookupReason, "unitConflict");
  assert.equal(items[0].product.carbsPer100, null);
});

test("a missing serving size on a legacy result need not erase a verified per-100 value", async () => {
  const visible = { ...front, amount: 330, unit: "ml" };
  const result = await scanned(visible, lookup({ fields: { amount: null } }));
  assert.deepEqual(result, { ...fromPage, sourceKind: "manufacturer" });
});

test("missing and zero remain distinct in v2 with and without a size printed on the package", async () => {
  const fields = { ...bottlePage, basis: null, carbsPer100: 0, sourceColumn: "pr. 100 ml", carbohydrateRow: "Kulhydrat 0 g" };
  const first = { ...bottle, estimatedCarbsPer100: 4, amount: null };
  const answer = await mixed([{ product: first }], listed(fields));
  assert.equal(answer.items[0].product.amount, 330);
  assert.equal(answer.items[0].product.lookupReason, "sizeMissing");
  assert.equal(answer.items[0].product.carbsPer100, 0);
  assert.equal(answer.items[0].product.estimatedCarbsPer100, null);
  const unknown = await mixed([{ product: bottle }], listed({ ...fields, match: "noSource", carbsPer100: null }));
  assert.equal(unknown.items[0].product.carbsPer100, null);
  assert.equal(unknown.items[0].product.estimatedCarbsPer100, null);
  assert.equal(unknown.items[0].product.basis, undefined);
});

function tablePage(columns, changes = {}) {
  const { basis, carbsPer100, carbohydrateRow, sourceColumn, ...meta } = bottlePage;
  const text = JSON.stringify({ ...meta, match: "exact", columns, ...changes });
  return Response.json({ status: "completed", output: [
    { ...search, action: { type: "search", sources: [{ type: "url", url: meta.sourceURL }] } },
    { type: "message", role: "assistant", content: [{ type: "output_text", annotations: [], text }] }
  ] });
}
test("v2 joins each total cell to its header and uses the explicit compatible column", async () => {
  const perPack = { sourceColumn: "Pr. 330 ml", carbohydrateRow: "Kulhydrat  | 12 g" };
  const perWeight = { sourceColumn: "Pr. 100 g", carbohydrateRow: "Kulhydrat 3,6 g" };
  const perVolume = { sourceColumn: "Pr. 100 ml", carbohydrateRow: "Kulhydrat 3,6 g" };
  for (const columns of [[perWeight, perPack], [perPack, perVolume], [perPack, perWeight]]) {
    const { items } = await mixed([{ product: bottle }], tablePage(columns));
    assert.deepEqual(items[0].product.basis, serving);
    assert.equal(items[0].product.carbsPer100, null);
  }
  for (const columns of [[perWeight], [perPack, { ...perVolume, carbohydrateRow: "Kulhydrat 9 g" }],
        [perPack, { ...perPack, carbohydrateRow: "Kulhydrat 17 g" }],
        [{ ...perPack, carbohydrateRow: "Heraf sukkerarter 12 g" }],
        [{ ...perPack, carbohydrateRow: "Kulhydrat | 4 g | 12 g" }]]) {
    const { items } = await mixed([{ product: bottle }], tablePage(columns));
    assert.equal(items[0].product.sourceURL, null);
    assert.equal(items[0].product.basis, undefined);
  }
});
test("v2 the printed measurement must support a net quantity; a count cannot set it", async () => {
  for (const [printedNet, amount, unit, expected] of [["5 stk", 5, "g", null], [null, 250, "ml", null],
    ["0,5 L", 500, "ml", 500], ["50 g", 50, "ml", null], ["1 kg", 1000, "g", 1000]]) {
    const product = { ...juice, name: "Nyvare Snack", printedNet, amount, unit };
    const { items } = await mixed([{ product }]);
    assert.equal(items[0].product.amount, expected);
    assert.equal(items[0].product.estimatedCarbsPer100, 9.5);
    assert.ok(!("printedNet" in items[0].product));
  }
  const { items } = await mixed([{ product: { ...juice, name: "Nyvare Snack", printedNet: null, amount: null, unit: null } }]);
  assert.equal(items[0].product.estimatedCarbsPer100, null);
});
test("v2 a per-100 estimate has its own unit even when net contents are missing", async () => {
  const { estimatedCarbsPer100, ...front } = juice;
  for (const [unit, expected] of [[null, 8], ["g", 8], ["ml", null]]) {
    const product = { ...front, unit, basis: null, barcode: null, name: "Nyvare Snack", amount: null, printedNet: null,
      estimatePer100: { unit: "g", carbs: 8 } };
    const { items } = await mixed([{ product }]);
    assert.equal(items[0].product.amount, null);
    assert.equal(items[0].product.unit, unit ?? "g");
    assert.equal(items[0].product.estimatedCarbsPer100, expected);
    assert.equal(items[0].product.carbsPer100, null);
  }
});
test("v2 repeated reference in the row must agree with the heading", async () => {
  for (const [basis, expected] of [["100 ml", 4], ["100 g", null], ["200 ml", null]]) {
    const { items } = await mixed([{ product: bottle }], tablePage([
      { sourceColumn: "pr. 100 ml", carbohydrateRow: "Kulhydrater pr. " + basis + " 4 gram" }
    ]));
    assert.equal(items[0].product.carbsPer100, expected);
  }
});
test("v2 a duplicated photo estimate cannot become a declaration or erase another meal item", async () => {
  const product = { name: "Nyvare Snack", panel: "absent", printedNet: "600 g", unit: "g", amount: 600,
    basis: null, barcode: null, consumedAmount: null, carbsPer100: 62, estimatePer100: { unit: "g", carbs: 62 } };
  const { items } = await mixed([{ product }, { food: roll }]);
  assert.equal(items.length, 2);
  assert.equal(items[0].product.estimatedCarbsPer100, 62);
  assert.equal(items[0].product.carbsPer100, null);
  assert.equal(items[0].product.sourceURL, null);
  await mixed([{ product: { ...product, carbsPer100: 43 } }], undefined, 502);
});
test("v2 uncertain variant overrides an estimate even if a web result is missing a table", async () => {
  const { items } = await mixed([{ product: { ...bottle, estimatedCarbsPer100: 3 } }], tablePage([], { match: "possible" }));
  assert.equal(items[0].product.estimatedCarbsPer100, null);
  assert.equal(items[0].product.lookupReason, "unknownVariant");
});
test("v2 preserves explicit net quantity in words and checks conflicts before the name", async () => {
  const { items } = await mixed([{ product: { ...bottle, amount: 270, unit: "g", printedNet: "270 GRAM" } }],
    tablePage([{ sourceColumn: "100 g", carbohydrateRow: "Kulhydrat 7 g" }], { amount: 290, unit: "g", name: "Barebells Shake" }));
  assert.equal(items[0].product.lookupReason, "sizeConflict");
});
test("v2 a matching table retains its own unit if the listing omits net contents", async () => {
  for (const [front, title, expected] of [
    [bottle, "Pr. 100 milliliter", 4], [bottle, "100 ml", 4],
    [{ ...bottle, unit: "g" }, "100 gram", 4], [bottle, "100 gram", null]
  ]) {
    const { items } = await mixed([{ product: front }], tablePage([
      { sourceColumn: title, carbohydrateRow: "Kulhydrat 4 gram" }
    ], { unit: null, amount: null }));
    assert.equal(items[0].product.carbsPer100, expected);
    assert.equal(items[0].product.amount, 330);
    assert.equal(items[0].product.unit, front.unit);
    if (expected === null) assert.equal(items[0].product.lookupReason, "unitConflict");
  }
});

test("front classifies retail use separately from the net and an observed serving", async () => {
  const product = { name: "Fjord Tomat Ketchup", panel: "absent", printedNet: "480 g", unit: "g", amount: 480,
    basis: null, barcode: null, consumedAmount: null, carbsPer100: null, estimatePer100: { unit: "g", carbs: 15 },
    serving: { kind: "dispense", amount: 15 } };
  const page = tablePage([], { match: "noSource" });
  const result = await mixed([{ product }], page);
  assert.deepEqual(result.items[0].product.serving, product.serving);
  assert.equal(result.items[0].product.amount, 480);
  assert.equal(result.items[0].product.consumedAmount, null);
  assert.equal(result.items[0].product.estimatedCarbsPer100, 15);
  assert.deepEqual(JSON.parse(JSON.parse(calls.at(-1).options.body).input), { name: product.name, amount: 480, unit: "g" });
  for (const [kind,consumedAmount] of [["dispense",480],["dispense",320],["multiple",480],["single",480]]) {
    const observed = {...product,consumedAmount,serving:{kind,amount:15}};
    const {items} = await mixed([{product:observed}],tablePage([],{match:"noSource"}));
    assert.equal(items[0].product.consumedAmount,null);
    assert.deepEqual(items[0].product.serving,{kind:"unclear",amount:null});
    assert.equal(items[0].product.amount,480);
  }
  const plated = await mixed([{product:{...product,consumedAmount:18}}],tablePage([],{match:"noSource"}));
  assert.equal(plated.items[0].product.consumedAmount,18);
  for (const [kind,amount] of [["dispense",480],["dispense",100],["multiple",481],["unclear",300],["single",999]]) {
    const row = await mixed([{product:{...product,serving:{kind,amount}}}],tablePage([],{match:"noSource"}));
    assert.equal(row.items[0].product.serving.amount,null);
    assert.equal(row.items[0].product.consumedAmount,null);
  }
  await mixed([{product:{...product,serving:{kind:"private",amount:2}}}], undefined, 502);
});

test("stock on a cutting board cannot become the user's portion or erase a plated item", async () => {
  const bread = { ...roll, name:"groft brød", visibleGrams:780, partial:false, pieces:1, stock:true };
  const plate = await mixed([{food:bread},{food:{...roll,name:"appelsin",stock:false}}]);
  assert.equal(plate.items[0].food.visibleGrams,null);
  assert.equal(plate.items[0].food.pieces,null);
  assert.equal(plate.items[0].food.stock,true);
  assert.equal(plate.items[1].food.visibleGrams,32);
  assert.equal((await mixed([{food:bread}])).isolated,false);
});

test("Danish and English equivalent declarations keep the full variant and total", async () => {
  const columns = [{sourceColumn:"Næringsindhold pr. 100 gram",carbohydrateRow:"Kulhydrat 58 g"}];
  const front = { ...juice, name:"Fjord Muesli Fruit & Nuts", amount:400, unit:"g", estimatedCarbsPer100:60 };
  const page = { ...juicePage, name:"Fjord Mysli Frugt og Nødder", unit:"g",amount:400,
    sourceURL:"https://fjord.dk/mysli", sourceColumn:columns[0].sourceColumn,carbohydrateRow:columns[0].carbohydrateRow,carbsPer100:58 };
  const {items} = await mixed([{product:front}],listed(page));
  assert.equal(items[0].product.carbsPer100,58);
  for(const name of ["Fjord Mysli Frugt", "Fjord Mysli Frugt og Nødder Sukkerfri",
                      "Fjord Mysli Frugt og Nødder med Karamel","Fjord Mysli Frugt og Mandler"]) {
    const {items} = await mixed([{product:front}],listed({...page,name}));
    assert.equal(items[0].product.carbsPer100,null);
    assert.equal(items[0].product.estimatedCarbsPer100,null);
  }
});
test("an explicitly configured image model only applies to the mixed photo", async () => {
  response=completed({items:[{food:roll}],isolated:false});
  await send({image},200,{MEAL_PHOTO_MODEL:"gpt-6.1-terra"},v2Photo);
  const a=JSON.parse(calls.at(-1).options.body);
  assert.equal(a.model,"gpt-6.1-terra");
  assert.equal(a.store,false);
  assert.equal(a.input[0].content.length,1);
  assert.equal(a.tools,undefined);
  assert.ok(a.instructions.length<5200);
  response=completed({minutes:30});
  await send({question},200,{MEAL_PHOTO_MODEL:"gpt-6.1-terra"});
  assert.equal(JSON.parse(calls.at(-1).options.body).model,"gpt-5.4-mini");
});

test("uncertain evidence can route the one sanitized lookup to a stronger model without a repeat photo", async () => {
  const config = { MEAL_LOOKUP_MODEL: "gpt-6.2-sol" };
  for (const [front, model] of [
    [juice, "gpt-5.4-mini"],
    [{ ...juice, amount: null }, "gpt-6.2-sol"],
    [{ ...juice, estimatedCarbsPer100: null }, "gpt-6.2-sol"]
  ]) {
    const start = calls.length;
    response = [completed({ items: [{ product: front }], isolated: false }), listed(juicePage)];
    await send({ image }, 200, config, v2Photo);
    assert.equal(calls.length - start, 2);
    const lookup = JSON.parse(calls.at(-1).options.body);
    assert.equal(lookup.model, model);
    assert.equal(lookup.store, false);
    assert.deepEqual(JSON.parse(lookup.input), front.amount === null ? { name: juice.name } :
      { name: juice.name, amount: juice.amount, unit: juice.unit });
    assert.ok(!JSON.stringify(lookup).includes("data:image/"));
  }
});

test("mixed photo keeps partial label and accented dish without inventing a verified identity", async () => {
  const obscure = { ...juice, name: "Fj… ris …", panel: "unknownVariant", estimatedCarbsPer100: null };
  const draft = await mixed([{ food: { ...roll, name: "caffè  latte" } }, { product: obscure }]);
  assert.equal(draft.items[0].food.name, "caffe latte");
  assert.equal(draft.items[1].product.lookupReason, "unknownVariant");
  assert.equal(draft.items[1].product.carbsPer100, null);
  assert.equal(calls.length, 1);
  const { estimatedCarbsPer100, ...base } = juice;
  const unclear = { ...base, panel: "unclear", printedNet: null, basis: null, barcode: null,
    estimatePer100: { unit: "ml", carbs: 4 } };
  const kept = await mixed([{ product: unclear }, { food: roll }]);
  assert.equal(kept.items.length, 2);
  assert.equal(kept.items[0].product.estimatedCarbsPer100, null);
  assert.equal(kept.items[0].product.lookupReason, "unclear");
  assert.equal(calls.length, 2);
});

const localPage = {
  sourceMarket: "DK", name: "Fjord 12 Æbler", amount: 850, unit: "ml", sourceURL: "https://fjord.dk/produkter/juice",
  sourceKind: "manufacturer", barcode: null, match: "exact",
  columns: [{ sourceColumn: "100 ml", carbohydrateRow: "Kulhydrat 9,5 g" }]
};
function indexed(items, pages = [localPage], age = 0, config = {}) {
  response = [completed({items,isolated:false})];
  return send({image},200,{ ...config, MEAL_CATALOG: { fetchedAt:Date.now()-age, pages } },v2Photo);
}

test("fresh producer snapshots support a new public brand, digits and two products without searching the label", async () => {
  const one = { ...juice, name: "Fjord 12 Æbler", amount: null };
  const two = { ...juice, name: "Fjord 12 Pærer", amount: 850 };
  const other = { ...localPage, name: two.name, sourceURL: "https://fjord.dk/produkter/pear",
    columns: [{ sourceColumn: "100 ml", carbohydrateRow: "Kulhydrat 8 g" }] };
  const reply = await indexed([{product:one},{product:two}], [localPage,other]);
  assert.deepEqual(reply.items.map(i => i.product.carbsPer100), [9.5,8]);
  assert.equal(reply.items[0].product.lookupReason, "sizeMissing");
  assert.equal(reply.items[0].product.sourceKind, "manufacturer");
  assert.equal(reply.items[1].product.amount, 850);
  assert.equal(calls.length,1);
});

test("local evidence cannot override conflicts or cross market, brand, expiry, link or column boundaries", async () => {
  const product = { ...juice, name: localPage.name, amount: 850 };
  for (const change of [{sourceMarket:"DE"},{sourceURL:"https://another.dk/produkter/juice"},
    {sourceURL:"https://user@fjord.dk/test"},{sourceURL:"https://fjord.dk:8080/test"},
    {sourceURL:"https://fjord.dk/de/test"},{sourceURL:"http://fjord.dk/test"},{sourceKind:"retailer"},
    {columns:[{sourceColumn:"100 ml",carbohydrateRow:"Heraf sukkerarter 1 g"}]},
    {name:"Fjord 12 Æbler Sukkerfri"},{name:"Fjord 12 Pærer"}]) {
    const { items } = await indexed([{product}],[{...localPage,...change}]);
    assert.equal(items[0].product.carbsPer100,null);
  }
  for(const age of [-1000000,8*86400000]){
    const { items } = await indexed([{product}],[localPage],age);
    assert.equal(items[0].product.carbsPer100,null);
  }
  for (const [change,why] of [[{amount:200},"sizeConflict"],[{unit:"g"},"unitConflict"]]) {
    const {items} = await indexed([{product:{...product,...change}}]);
    assert.equal(items[0].product.lookupReason,why);
    assert.equal(items[0].product.estimatedCarbsPer100,null);
  }
  const bad = {...localPage, columns:[{sourceColumn:"100 ml",carbohydrateRow:"Kulhydrat 19 g"}]};
  const ambiguous = await indexed([{product}],[localPage,bad]);
  assert.equal(ambiguous.items[0].product.estimatedCarbsPer100,null);
  assert.equal(ambiguous.items[0].product.carbsPer100,null);
  const panel = await indexed([{product:{...product,panel:"readable",estimatedCarbsPer100:null,carbsPer100:30}}]);
  assert.equal(panel.items[0].product.lookupReason,"unclear");
  assert.equal(panel.items[0].product.carbsPer100,null);
  const warning = await indexed([{product:{...product,estimatedCarbsPer100:35}}]);
  assert.equal(warning.items[0].product.checkNutrition,true);
  assert.equal(warning.items[0].product.carbsPer100,9.5);
  assert.ok(calls.every(c => !JSON.parse(c.options.body).tools));
});

test("equivalent tables for two pack sizes can prove a density but never supply a size or barcode", async () => {
  const product = { ...juice, name: localPage.name, amount: null };
  const sibling = { ...localPage, sourceURL: "https://fjord.dk/lille", amount:180, barcode:"4006381333931" };
  const result = await indexed([{product}],[localPage,sibling]);
  const p=result.items[0].product;
  assert.equal(p.carbsPer100,9.5);
  assert.equal(p.amount,null);
  assert.equal(p.barcode,undefined);
  assert.equal(p.lookupReason,"sizeMissing");
  const sized=await indexed([{product:{...product,amount:180}}],[localPage,sibling]);
  assert.equal(sized.items[0].product.amount,180);
  assert.equal(sized.items[0].product.sourceURL,sibling.sourceURL);
  assert.equal(calls.length,2);
});

test("the same product name can have different recipes for different pack sizes", async () => {
  const front = { ...juice, name: localPage.name, amount: null };
  const other = { ...localPage, sourceURL: "https://fjord.dk/lille", amount: 250,
    columns: [{ sourceColumn: "100 ml", carbohydrateRow: "Kulhydrat 6,3 g" }] };
  for (const pages of [[other,localPage],[localPage,other]]) {
    const scan = async amount => (await indexed([{product:{...front,amount}}],pages)).items[0].product;
    const missing = await scan(null);
    assert.equal(missing.lookupReason,"unknownVariant");
    assert.equal(missing.estimatedCarbsPer100,null);
    assert.equal(missing.carbsPer100,null);
    assert.equal((await scan(250)).carbsPer100,6.3);
    assert.equal((await scan(850)).carbsPer100,9.5);
    assert.equal((await scan(300)).lookupReason,"sizeConflict");
  }
});

test("a missing front unit uses a unique declared unit, never an arbitrary first column",async()=>{
  const front={...juice,name:localPage.name,amount:null,unit:null,estimatedCarbsPer100:null};
  const source={...localPage,amount:null,unit:null};
  const exact=await indexed([{product:front}],[source]);
  assert.equal(exact.items[0].product.unit,"ml");
  assert.equal(exact.items[0].product.amount,null);
  const two=await indexed([{product:front}],[{...source,columns:[...source.columns,
    {sourceColumn:"100 g",carbohydrateRow:"Kulhydrat 9,5 g"}]}]);
  assert.equal(two.items[0].product.carbsPer100,null);
});

test("a longer description cannot promote a near match but may flag the wrong pack",async()=>{
  const front={...juice,name:"Fjord Rød Saft Uden Tilsat Sukker",amount:430};
  const page={...localPage,name:"Fjord Saft Uden Tilsat Sukker",amount:480};
  const result=await indexed([{product:front}],[page]);
  assert.equal(result.items[0].product.lookupReason,"sizeConflict");
  assert.equal(result.items[0].product.estimatedCarbsPer100,null);
  assert.equal(calls.length,1);
});

test("an unreadable table is not an unknown variant when the public page supplies the column", async () => {
  const product = { ...juice, name: "Fjord Skyr Skovbær 0,2 % fedt Ikke tilsat sukker", amount: 900, unit: "g",
    consumedAmount: null, panel: "unclear", estimatedCarbsPer100: null, serving: { kind: "multiple", amount: 180 } };
  const page = { ...localPage, name: "Fjord Skyr skovbær 0,2%", unit: "g", amount: 900,
    columns: [{ sourceColumn: "100 g", carbohydrateRow: "Kulhydrat 5,4 g" }] };
  const scan = async (item, p = page) => (await indexed([{product:item}],[p])).items[0].product;
  const got = await scan(product);
  assert.equal(got.sourceKind, "manufacturer");
  assert.equal(got.carbsPer100, 5.4);
  assert.deepEqual(got.serving, product.serving);
  assert.equal(got.estimatedCarbsPer100, null);
  for (const change of [{panel:"unknownVariant"}, {name:"Fjord Skyr Skovbær 1,2% fedt"},
                        {name:"Fjord Skyr Skovbær 0,2% sukkerfri"}, {name:"Fjord Skyr 0,2%"},
                        {amount:300}, {unit:"ml"}]) {
    const blocked = await scan({...product,...change});
    assert.equal(blocked.carbsPer100, null);
    assert.equal(blocked.estimatedCarbsPer100, null);
  }
  assert.ok(calls.every(c => !JSON.parse(c.options.body).tools));
});

test("v2 normalizes a separator between flavour words on the photo and in a producer title", async () => {
  for (const [front,name] of [
    ["Fjord Yoghurt fersken/passionsfrugt", "Fjord Yoghurt fersken og passionsfrugt"],
    ["Fjord Frugt med æble hindbær", "Fjord Frugt med æble / hindbær"],
    ["Fjord Smoothie mango/ lime", "Fjord Smoothie mango/lime"]
  ]) {
    const { items } = await indexed([{ product:{...juice,name:front,amount:850} }, {food:roll}], [{...localPage,name}]);
    assert.equal(items.length,2);
    assert.equal(items[0].product.carbsPer100,9.5);
    assert.doesNotMatch(items[0].product.sourceName,/\//);
    assert.doesNotMatch(items[0].product.name,/\//);
  }
  const {items} = await indexed([{product:{...juice,name:"Fjord Smoothie mango/lime",amount:850,panel:"unclear",
    estimatedCarbsPer100:null}}],[{...localPage,name:"Fjord Smoothie mango/citron"}]);
  assert.equal(items[0].product.carbsPer100,null);
  const pair=await mixed([{food:{...roll,name:"mango/lime"}},{food:roll}]);
  assert.deepEqual(pair.items.map(i=>i.food.name),["mango lime",roll.name]);
  for(const name of ["Fjord 1/2", "Fjord mango//lime", "https://example.dk/juice", "Fjord juice/insulin", "Fjord mg/dl"]) {
    await mixed([{product:{...juice,name}}],undefined,502);
  }
  assert.ok(calls.every(c => !JSON.parse(c.options.body).tools));
});

test("numeric claims, exact compounds and flavour separators may match locally without losing variants", async () => {
  for (const [front,title,wrong] of [
    ["Fjord Smoothie Mango Solbær", "Fjord Smoothie Mango & Solbær", "Fjord Smoothie Mango & Hindbær"],
    ["Fjord Fuldkorns Kerneboller", "Fjord Fuldkorns Kerne boller", "Fjord Fuldkorns Kerne brød"],
    ["Fjord Bær 1.5% Fedt","Fjord Bær 1,5 %","Fjord Bær 5%"],
    ["Fjord Grød med nødder", "Fjord Grød med nødder", "Fjord Grød uden nødder"]
  ]) {
    const product={...juice,name:front,amount:850};
    const result = await indexed([{ product }],[{...localPage,name:title}]);
    assert.equal(result.items[0].product.carbsPer100,9.5,front);
    const bad = await indexed([{ product:{...product,panel:"unclear",estimatedCarbsPer100:null} }],[{...localPage,name:wrong}]);
    assert.equal(bad.items[0].product.carbsPer100,null);
  }
});

test("a producer pack count implies only a proposed average piece, never the eaten amount", async () => {
  const prod={...juice,name:localPage.name,amount:600,serving:{kind:"multiple",amount:90}};
  const page={...localPage,amount:600,packageCount:8};
  const item = (await indexed([{product:prod}],[page])).items[0].product;
  assert.equal(item.amount,600);
  assert.equal(item.consumedAmount,null);
  assert.deepEqual(item.serving,{kind:"multiple",amount:75,packageCount:8});
  const visible = (await indexed([{product:{...prod,consumedAmount:142}}],[page])).items[0].product;
  assert.equal(visible.consumedAmount,142);
  for (const n of [0,1,1.5,101,900]) {
    const p = (await indexed([{product:prod}],[{...page,packageCount:n}])).items[0].product;
    assert.equal(p.serving?.packageCount, undefined);
  }
  // An average from a larger size cannot be used with a smaller one.
  const unknown={...prod,amount:null};
  const many = (await indexed([{product:unknown}],[page,{...page,amount:450}])).items[0].product;
  assert.equal(many.amount,null);
  assert.equal(many.serving?.packageCount,undefined);
});

test("conflicting zero and nonzero declarations cannot pass as a rounding difference", async () => {
  const amount=40,product={...juice,name:localPage.name,amount,estimatedCarbsPer100:null};
  const page={...localPage,amount,columns:[{sourceColumn:"100 ml",carbohydrateRow:"Kulhydrat 1 g"},
    {sourceColumn:"40 ml",carbohydrateRow:"Kulhydrat 0 g"}]};
  const row = (await indexed([{product}],[page])).items[0].product;
  assert.equal(row.carbsPer100,null);
  assert.equal(row.basis??null,null);
});

test("unit conflict on a near title suspends an estimate without adopting the other product", async () => {
  const product={...juice,name:"Fjord Dansk Kærnemælk 0,3% fedt",amount:null,
    serving:{kind:"multiple",amount:220},estimatedCarbsPer100:4};
  const page={...localPage,name:"Fjord Kærnemælk 0,3%",unit:null,amount:null,
    columns:[{sourceColumn:"100 g",carbohydrateRow:"Kulhydrat 3,8 g"}]};
  const result=await indexed([{product}],[page]);
  assert.equal(result.items[0].product.lookupReason,"unitConflict");
  assert.equal(result.items[0].product.estimatedCarbsPer100,null);
  assert.equal(result.items[0].product.carbsPer100,null);
  assert.equal(result.items[0].product.sourceURL,null);
  assert.equal(result.items[0].product.serving,undefined);
});

test("redundant copy of a per-100 estimate is never a measured value, even without net evidence",async()=>{
  const front={name:"Fjord Kærnemælk 0,3% fedt",unit:null,amount:null,barcode:null,printedNet:null,consumedAmount:null,
    panel:"absent",carbsPer100:4.7,basis:null,estimatePer100:{unit:"ml",carbs:4.7},serving:{kind:"multiple",amount:null}};
  const meal=await indexed([{food:roll},{product:front}],[]);
  const p=meal.items[1].product;
  assert.equal(p.carbsPer100,null);
  assert.equal(p.estimatedCarbsPer100,4.7);
  assert.equal(p.unit,"ml");
  assert.equal(p.sourceURL,null);
  await mixed([{product:{...front,carbsPer100:5.7}}],undefined,502);
});

test("a registered compound domain requires the complete brand and the reviewed locale",async()=>{
  const name="Fjord Dal Appelsin Original";
  const product={...juice,name};
  const page={...localPage,name:name.replace(" ","-"),amount:200,sourceURL:"https://www.fjord-dal.com/dk/da/drik"};
  const opts={MEAL_MANUFACTURERS:"fjord-dal.com"};
  const lookup=async (p,q,o=opts)=>(await indexed([{product:p}],[q],0,o)).items[0].product;
  assert.equal((await lookup(product,page)).carbsPer100,9.5);
  for(const q of [{...page,sourceURL:page.sourceURL.replace("dk/da","se/sv")},{...page,name:"Fjord Bakke Appelsin Original"}]){
    assert.equal((await lookup({...product,name:q.name},q)).carbsPer100,null);
  }
  assert.equal((await lookup(product,page,{})).carbsPer100,null);
});

test("an operator-reviewed new brand can search complete food variants without forwarding arbitrary words", async()=>{
  const opts={MEAL_MANUFACTURERS:"fjord.dk"};
  for(const name of ["Fjord Tomat Ketchup Hot Chili","Fjord Frugtstænger med Dadler og Figner Uden Tilsat Sukker","Fjord Mild Dip",
    "Fjord Banana Flavoured Shake No Added Sweeteners"]){
    const start=calls.length;
    const product={...juice,name,amount:200};
    response=[completed({items:[{product}],isolated:false}),listed({...juicePage,name,sourceURL:"https://fjord.dk/drik"})];
    await send({image},200,opts,v2Photo);
    assert.equal(calls.length-start,2,name);
    assert.deepEqual(JSON.parse(JSON.parse(calls.at(-1).options.body).input),{name,amount:200,unit:"ml"});
  }
  for(const [name,status] of [["Fjord Ketchup til Hans",200],["Fjord Chili Min Sauce",200],["Fjord Ketchup Lot 28401",502],["Fjord Hot Sauce Noter",200],["Fjord Dip 6 ml insulin",502]]){
    const start=calls.length;
    response=completed({items:[{product:{...juice,name}}],isolated:false});
    const result=await send({image},status,opts,v2Photo);
    assert.equal(calls.length-start,1,name);
    if(status===200) assert.equal(result.items[0].product.sourceURL,null);
  }
});

test("a registry domain alone does not establish a Danish market or override a contradictory locale",async()=>{
  for(const host of ["fjord.com","fjord.eu","fjord.dk"]){
    const name="Fjord Appelsin";
    const product={...juice,name};
    for (const [prefix,accept] of [["/dk/da/",true],["/da-dk/",true],["/da-se/",false],["/fr/fr/",false],["/products/",host==="fjord.dk"]]){
      const page={...localPage,name,amount:200,sourceURL:"https://"+host+prefix+"drik"};
      const out=await indexed([{product}],[page],0,{MEAL_MANUFACTURERS:host});
      assert.equal(out.items[0].product.carbsPer100,accept?9.5:null,page.sourceURL);
    }
  }
});

test("v2 a label separator before a sugar badge preserves the decimal fat percentage and variant", async () => {
  const name = "Fjord Milkshake Banan 0,2% fedt, ikke tilsat sukker";
  const front = { product: { ...juice, name, amount: 850, panel: "unclear", estimatedCarbsPer100: null } };
  const page = { ...localPage, name: "Fjord Milkshake Banan 0.2%" };
  const match = await indexed([front], [page]);
  assert.equal(match.items[0].product.carbsPer100, 9.5);
  for (const other of ["Fjord Milkshake Banan 2%", "Fjord Milkshake Banan 0,2% sukkerfri",
                       "Fjord Milkshake Vanilje 0,2%"]) {
    const mismatch = await indexed([front], [{ ...page, name: other }]);
    assert.equal(mismatch.items[0].product.carbsPer100, null);
  }
  assert.equal(calls.length, 4);
  assert.ok(calls.every(call => !JSON.parse(call.options.body).tools));
});

test("an estimated unit cannot veto a checked table or rescale a serving", async () => {
  const product = { name:localPage.name, amount:null, unit:null, panel:"absent", printedNet:null, basis:null,
    barcode:null, carbsPer100:null, consumedAmount:null, estimatePer100:{unit:"g",carbs:32},
    serving:{kind:"multiple",amount:40} };
  const lookup = async (delta={}, pages=[localPage]) =>
    (await indexed([{product:{...product,...delta}}],pages)).items[0].product;
  const found = await lookup();
  assert.equal(found.carbsPer100,9.5);
  assert.equal(found.estimatedCarbsPer100,null);
  assert.equal(found.unit,"ml");
  assert.equal(found.amount,850);
  assert.equal(found.lookupReason,"sizeMissing");
  assert.equal(found.serving.amount,null);
  assert.equal(found.consumedAmount,null);
  for(const delta of [{unit:"g"}, {unit:"g",amount:200,printedNet:"200 g"}, {consumedAmount:70}, {printedNet:"200 g"}]){
    const rejected=await lookup(delta);
    assert.equal(rejected.lookupReason,"unitConflict");
    assert.equal(rejected.carbsPer100,null);
    assert.equal(rejected.estimatedCarbsPer100,null);
  }
  const fallback=await lookup({},[]);
  assert.equal(fallback.estimatedCarbsPer100,32);
  assert.equal(fallback.unit,"g");
  assert.equal(fallback.serving.amount,40);
  assert.ok(calls.every(call => !JSON.parse(call.options.body).tools));
});

test("a single nonstandard reference survives alongside a different 100-unit column without inventing net size", async () => {
  const product = { name:localPage.name, amount:null, unit:null, panel:"absent", printedNet:null, basis:null,
    barcode:null, carbsPer100:null, consumedAmount:null, estimatePer100:{unit:"g",carbs:4},
    serving:{kind:"single",amount:null} };
  const page = { ...localPage, unit:null, amount:null, columns:[
    {sourceColumn:"100 g",carbohydrateRow:"Kulhydrat 3,6 g"},
    {sourceColumn:"330 ml",carbohydrateRow:"Kulhydrat 12 g"}] };
  const resolve = async (delta={},columns=page.columns) =>
    (await indexed([{product:{...product,...delta}}],[{...page,columns}])).items[0].product;
  for (const estimatePer100 of [product.estimatePer100,{unit:"ml",carbs:4},null]) {
    const found = await resolve({estimatePer100});
    assert.deepEqual(found.basis,{amount:330,carbs:12,unit:"ml"});
    assert.equal(found.amount,null);
    assert.equal(found.carbsPer100,null);
    assert.equal(found.lookupReason,"sizeMissing");
  }
  assert.equal((await resolve({unit:"g"})).carbsPer100,3.6);
  assert.equal((await resolve({},[...page.columns,{sourceColumn:"250 g",carbohydrateRow:"Kulhydrat 9 g"}])).lookupReason,"unitConflict");
});

test("do not relax a unit conflict on a near match just because the unit was estimated", async () => {
  const product = { name:"Fjord Dansk Juice 0,3% fedt", amount:null, unit:null, panel:"absent", printedNet:null,
    basis:null, barcode:null, carbsPer100:null, consumedAmount:null, estimatePer100:{unit:"g",carbs:5},
    serving:{kind:"multiple",amount:150} };
  const page = { ...localPage, name:"Fjord Juice 0,3%", amount:null, unit:null };
  const found = (await indexed([{product}],[page])).items[0].product;
  assert.equal(found.lookupReason,"unitConflict");
  assert.equal(found.estimatedCarbsPer100,null);
  assert.equal(found.carbsPer100,null);
});
