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
    return response;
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
