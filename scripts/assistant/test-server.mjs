import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { randomBytes } from "node:crypto";
import { request, Server } from "node:http";
import { listen } from "./server.mjs";

const secret = () => randomBytes(32).toString("hex");
const env = { MEAL_MANUFACTURERS: "fjord.dk", RELAY_TOKEN: secret(), OPENAI_API_KEY: secret() };
const headers = { authorization: "Bearer " + env.RELAY_TOKEN,
  "content-type": "application/json", "x-forwarded-proto": "https" };
const ping = JSON.stringify({ question: "ping" });

async function fixture(t, configuration = {}) {
  const upstream = t.mock.method(globalThis, "fetch", async () => { throw new Error("Unexpected call"); });
  const server = listen({ ...env, ...configuration }, 0);
  t.after(() => server.close());
  await once(server, "listening");
  const { address: host, port } = server.address();
  assert.equal(host, "127.0.0.1");
  async function send(status, options = {}, chunks = [ping], productVersion, estimateVersion, lookupVersion, mealVersion) {
    const req = request({ host, port, path: "/v1/assist", method: "POST", headers, ...options });
    const response = once(req, "response");
    for (const chunk of chunks) req.write(chunk);
    req.end();
    const [result] = await response;
    let data = "";
    for await (const chunk of result) data += chunk;
    assert.equal(result.statusCode, status);
    assert.equal(result.headers["cache-control"], "no-store");
    assert.equal(result.headers["content-type"], "application/json");
    assert.equal(result.headers["x-meal-products"], productVersion);
    assert.equal(result.headers["x-meal-estimates"], estimateVersion);
    assert.equal(result.headers["x-meal-lookup"], lookupVersion);
    assert.equal(result.headers["x-meal-version"], mealVersion);
    if (status !== 200) assert.equal(data, "{}");
    return JSON.parse(data);
  }
  return { send, upstream };
}

test("invalid or reused secrets never start a listener", () => {
  for (const config of [{}, { ...env, RELAY_TOKEN: "invalid" }, { ...env, OPENAI_API_KEY: "" },
    { ...env, OPENAI_API_KEY: env.RELAY_TOKEN }]) {
    assert.throws(() => listen(config, 0), /invalid server configuration/);
  }
});

test("only explicit container mode binds beyond loopback", t => {
  // Intercept listen so the test itself never opens a non-loopback socket.
  const bind = t.mock.method(Server.prototype, "listen", () => {});
  for (const flag of [undefined, "0", "true", 1, "1"]) {
    listen({ ...env, RELAY_CONTAINER: flag });
    assert.deepEqual(bind.mock.calls.at(-1).arguments, [8787, flag === "1" ? "0.0.0.0" : "127.0.0.1"]);
  }
});

test("TLS proxy, fixed endpoint and bearer required, authenticated ping stays local", async t => {
  const { send, upstream } = await fixture(t);
  await send(404, { path: "/v1/assist?unexpected" });
  await send(405, { method: "GET", headers: {} }, []);
  await send(400, { headers: { ...headers, "x-forwarded-proto": "http" } });
  await send(401, { headers: { "x-forwarded-proto": "https" } });
  await send(401, { headers: { ...headers, authorization: "Bearer " + secret() } });
  assert.deepEqual(await send(200), { minutes: 0 });
  assert.equal(upstream.mock.callCount(), 0);
});

test("authenticated ping advertises estimates independently and never sends an image upstream", async t => {
  const { send, upstream } = await fixture(t);
  const estimates = { ...headers, "X-Meal-Estimates": "1" };
  const both = { ...estimates, "X-Meal-Products": "1" };
  await send(401, { headers: { ...both, authorization: "Bearer " + secret() } });
  assert.deepEqual(await send(200, { headers: both }, [ping], "1", "1"), { minutes: 0 });
  assert.deepEqual(await send(200, { headers: estimates }, [ping], undefined, "1"), { minutes: 0 });
  assert.deepEqual(await send(200, { headers: { ...headers, "X-Meal-Estimates": "2" } }), { minutes: 0 });
  assert.deepEqual(await send(200), { minutes: 0 });
  assert.equal(upstream.mock.callCount(), 0);
});

test("v2 ping, mixed photo and text correction require the negotiated version through HTTP", async t => {
  const { send, upstream } = await fixture(t);
  const v2 = { ...headers, "X-Meal-Version": "2", "X-Meal-Products": "1", "X-Meal-Lookup": "1" };
  await send(401, { headers: { ...v2, authorization: "Bearer " + secret() } });
  await send(200, { headers: v2 }, [ping], "1", undefined, "1", "2");
  await send(200, { headers: { ...v2, "X-Meal-Version": "2, 2" } }, [ping], "1", undefined, "1");
  await send(200, { headers: { ...v2, "X-Meal-Lookup": "0" } }, [ping], "1");
  assert.equal(upstream.mock.callCount(), 0);
  const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
  const food = { name: "æble", partial: false, uncertain: false, pieces: 1, visibleGrams: 92, carbsPer100g: 11 };
  const scaled = { action: "scale", value: 0.5, unit: null, name: null };
  upstream.mock.mockImplementation(async (_, options) => {
    const request = JSON.parse(options.body);
    const text = JSON.stringify(request.text.format.name === "mixed_meal"
      ? { items: [{ food }], isolated: true } : { target: 1, ...scaled });
    return Response.json({ status: "completed", output: [{ type: "message", role: "assistant",
      content: [{ type: "output_text", text }] }] });
  });
  const photo = [JSON.stringify({ image })];
  await send(400, { headers: v2 }, photo);
  const options = { headers: { ...v2, "X-Meal-Portions": "1", "X-Meal-Estimates": "1" } };
  const meal = await send(200, options, photo, "1", undefined, "1", "2");
  const id = meal.items[0].id;
  assert.deepEqual(meal, { mealVersion: 2, items: [{ id, food }], isolated: true });
  const correction = [JSON.stringify({ correction: "Kun en halv", items: [{ name: food.name, unit: "g", id }] })];
  assert.deepEqual(await send(200, { headers: v2 }, correction, "1", undefined, "1", "2"),
    { mealVersion: 2, change: { id, ...scaled } });
  assert.equal(upstream.mock.callCount(), 2);
});

test("the HTTP adapter negotiates portions per photo and preserves legacy requests", async t => {
  const { send, upstream } = await fixture(t);
  const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
  const food = { name: "småkage", partial: false, uncertain: false };
  const serving = { ...food, visibleGrams: 9, pieces: 1 };
  upstream.mock.mockImplementation(async (_, options) => {
    const { text } = JSON.parse(options.body);
    const foods = [text.format.name === "visible_portions" ? serving : food];
    return Response.json({ status: "completed", output: [{ type: "message", role: "assistant",
      content: [{ type: "output_text", text: JSON.stringify({ foods, isolated: true }) }] }] });
  });
  const photo = [JSON.stringify({ image })];
  const id = "27BDAEE9-9030-4E91-9B72-13B6327C9452";
  assert.deepEqual(await send(200, { headers: { ...headers, "X-Meal-Portions": "1", "X-Meal-Request-ID": id } }, photo),
    { foods: [serving], isolated: true, portionVersion: 1 });
  assert.deepEqual(await send(200, {}, photo), { foods: [food], isolated: true });
  assert.equal(upstream.mock.callCount(), 2);
  const [first, second] = upstream.mock.calls.map(call => call.arguments[1]);
  assert.equal(first.headers["X-Client-Request-Id"], id);
  assert.equal(first.body.includes(id), false);
  assert.equal(second.headers["X-Client-Request-Id"], undefined);
});

test("authenticated product ping stays local and product photos require both opt-ins", async t => {
  const { send, upstream } = await fixture(t);
  const version = { ...headers, "X-Meal-Products": "1" };
  await send(401, { headers: { ...version, authorization: "Bearer " + secret() } });
  assert.deepEqual(await send(200, { headers: version }, [ping], "1"), { minutes: 0 });
  assert.deepEqual(await send(200), { minutes: 0 });
  assert.equal(upstream.mock.callCount(), 0);
  const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
  const product = { name: "Fjord Milk Chocolate", amount: 330, unit: "ml", carbsPer100: 6.25 };
  const visible = { foods: [], isolated: false, product: { ...product, panel: "readable" } };
  upstream.mock.mockImplementation(async () => Response.json({ status: "completed", output: [
    { type: "message", role: "assistant", content: [{ type: "output_text", text: JSON.stringify(visible) }] }
  ] }));
  const photo = [JSON.stringify({ image })];
  const options = { headers: { ...version, "X-Meal-Portions": "1" } };
  assert.deepEqual(await send(200, options, photo), { foods: [], isolated: false, portionVersion: 1, product: { ...product, sourceURL: null } });
  await send(502, { headers: version }, photo);
  assert.equal(upstream.mock.callCount(), 2);
});

test("HTTP adapter preserves the opt-in for provisional estimates independently of product mode", async t => {
  const { send, upstream } = await fixture(t);
  const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
  const meal = { foods: [{ name: "tærte", partial: false, uncertain: false,
    pieces: null, visibleGrams: 135, carbsPer100g: 26.5 }], isolated: false };
  upstream.mock.mockImplementation(async () => Response.json({ status: "completed", output: [
    { type: "message", role: "assistant", content: [{ type: "output_text", text: JSON.stringify(meal) }] }
  ] }));
  const photo = [JSON.stringify({ image })];
  const serving = { ...headers, "X-Meal-Portions": "1" };
  assert.deepEqual(await send(200, { headers: { ...serving, "X-Meal-Estimates": "1" } }, photo),
    { ...meal, portionVersion: 1 });
  await send(502, { headers: serving }, photo);
  assert.equal(upstream.mock.callCount(), 2);
});

test("HTTP adapter negotiates product lookup on ping, product photos and a manual one-shot retry", async t => {
  const { send, upstream } = await fixture(t);
  const probe = { ...headers, "X-Meal-Products": "1", "X-Meal-Lookup": "1" };
  await send(200, { headers: probe }, [ping], "1", undefined, "1");
  await send(200, { headers: { ...probe, "X-Meal-Lookup": "1, 1" } }, [ping], "1");
  await send(200, { headers: { ...headers, "X-Meal-Lookup": "1" } });
  assert.equal(upstream.mock.callCount(), 0);
  const product = { name: "Fjord Drink", amount: 200, unit: "ml", carbsPer100: null, panel: "absent" };
  upstream.mock.mockImplementation(async (_, options) => {
    const request = JSON.parse(options.body);
    if (request.tools) return new Response(null, { status: 504 });
    const text = JSON.stringify({ foods: [], isolated: false, product });
    return Response.json({ status: "completed", output: [{ type: "message", role: "assistant",
      content: [{ type: "output_text", text }] }] });
  });
  const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
  const options = { headers: { ...probe, "X-Meal-Portions": "1" } };
  const photo = await send(200, options, [JSON.stringify({ image })], undefined, undefined, "1");
  const { lookupToken } = photo.product;
  assert.match(lookupToken, /^[a-f0-9]{64}$/);
  const retry = [JSON.stringify({ lookupToken })];
  const result = await send(200, options, retry, undefined, undefined, "1");
  assert.equal(result.product.lookupReason, "technical");
  assert.equal(result.product.lookupToken, undefined);
  await send(410, options, retry);
  assert.equal(upstream.mock.callCount(), 3);
});

test("chunked and declared oversized bodies are rejected, rate limit spans clients", async t => {
  const { send, upstream } = await fixture(t);
  const large = Buffer.alloc(1_000_101, 32);
  // The server should reject the advertised size before a large upload starts.
  await send(413, { headers: { ...headers, "content-length": String(large.length) } }, []);
  await send(413, {}, [large.subarray(0, 500000), large.subarray(500000)]);
  for (let i = 0; i < 8; i++) await send(200, { headers: { ...headers, "x-forwarded-for": "unused-" + i } });
  await send(429);
  assert.equal(upstream.mock.callCount(), 0);
});

test("the proxy uses the server key, filters structured replies and bounds response streams", async t => {
  const { send, upstream } = await fixture(t);
  const prompt = [JSON.stringify({ question: "Hvad viser kurven om en time?" })];
  const output = JSON.stringify({ status: "completed", output: [{ type: "message", role: "assistant",
    content: [{ type: "output_text", text: JSON.stringify({ minutes: 60 }) }] }] });
  upstream.mock.mockImplementation(async () => new Response(output));
  assert.deepEqual(await send(200, {}, prompt), { minutes: 60 });
  const [url, options] = upstream.mock.calls[0].arguments;
  assert.equal(url, "https://api.openai.com/v1/responses");
  assert.ok(options.headers.authorization === "Bearer " + env.OPENAI_API_KEY);
  upstream.mock.mockImplementation(async () => new Response(" ".repeat(128 * 1024) + output));
  await send(502, {}, prompt);
});

test("the HTTP photo route returns the full reference amount for one or two bottles", async () => {
  const { runMealFixture } = await import("./meal-fixture.mjs");
  for (const [scenario, withSize] of [["bottle", true], ["bottle", false], ["double", true], ["vanilla", true]]) {
    const { photo, calls, status, capabilities, photoHeaders } = await runMealFixture({ scenario, withSize });
    assert.equal(status, 200);
    assert.equal(capabilities["x-meal-version"], "2");
    assert.equal(photoHeaders["x-meal-version"], "2");
    assert.equal(calls, 2);
    assert.equal(photo.items.length, scenario === "double" ? 2 : 1);
    assert.equal(new Set(photo.items.map(item => item.id)).size, photo.items.length);
    for (const { product } of photo.items) {
      assert.equal(product.carbsPer100, null);
      assert.equal(product.lookupReason, withSize ? undefined : "sizeMissing");
      assert.deepEqual(product.basis, { amount: 330, carbs: 12, unit: "ml" });
      assert.equal(product.basis.carbs * 165 / product.basis.amount, 6);
      assert.equal(product.sourceKind, "manufacturer");
      assert.equal(product.sourceMarket, "DK");
    }
  }
});

test("v2 lookup of a corrected product sends the public variant only, with an approved server registry", async t => {
  const { send, upstream } = await fixture(t, { MEAL_MANUFACTURERS: "fjord.dk" });
  const v2 = { ...headers, "X-Meal-Version": "2", "X-Meal-Products": "1", "X-Meal-Lookup": "1" };
  const page = "https://fjord.dk/produkt/synthetic";
  const productLookup = { name: "Fjord Milkshake Vanilje", amount: 330, unit: "ml" };
  const result = { ...productLookup, amount: null, match: "exact", sourceURL: page, sourceKind: "manufacturer",
    sourceMarket: "DK", sourceColumn: "pr. 100 ml", carbohydrateRow: "Kulhydrat 3,6 g", carbsPer100: 3.6,
    barcode: null, basis: null };
  upstream.mock.mockImplementation(async () => Response.json({ status: "completed", output: [
    { type: "web_search_call", status: "completed", action: { type: "search", sources: [{ type: "url", url: page }] } },
    { type: "message", role: "assistant", content: [{ type: "output_text", text: JSON.stringify(result) }] }
  ] }));
  const body = [JSON.stringify({ productLookup })];
  await send(400, { headers: { ...v2, "X-Meal-Products": "label" } }, body);
  const photo = await send(200, { headers: v2 }, body, "1", undefined, "1", "2");
  assert.equal(upstream.mock.callCount(), 1);
  const modelCall = JSON.parse(upstream.mock.calls[0].arguments[1].body);
  assert.deepEqual(JSON.parse(modelCall.input), productLookup);
  assert.equal(photo.items[0].product.sourceKind, "manufacturer");
  assert.equal(photo.items[0].product.amount, 330);
  assert.equal(photo.items[0].product.carbsPer100, 3.6);
});
