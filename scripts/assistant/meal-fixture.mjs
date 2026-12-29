// Synthetic model replies. The Danish product URL is a fixture string, never fetched. Run serially in an isolated Node test process.
// Exercise an arbitrary adapter/relay pairing over loopback. Intercept every
// model/tool request locally, including unplanned requests (no external I/O).
import { once } from "node:events";
import { randomBytes } from "node:crypto";
import { request } from "node:http";
import { listen as currentListen } from "./server.mjs";

const image = Buffer.from([255, 216, 255, 224, 0, 2, 255, 217]).toString("base64");
const product = { name: "Barebells Chocolate Milkshake", amount: 330, unit: "ml",
  carbsPer100: null, panel: "absent" };
const roll = { name: "rundstykke", partial: true, uncertain: false, visibleGrams: 32, pieces: null, carbsPer100g: 50 };

function simulatedResponse(query, scenario, withSize) {
  const name = scenario === "vanilla" ? "Barebells Vanilla Milkshake" : product.name;
  const front = { ...product, name, amount: withSize ? 330 : null, unit: withSize ? "ml" : null };
  const milk = { ...front, estimatedCarbsPer100: null, consumedAmount: null, barcode: null, basis: null };
  const latte = { ...roll, name: "café  latte", visibleGrams: 150, carbsPer100g: 4, partial: false };
  const page = ["vanilla", "zero", "wrongFlavor"].includes(scenario)
    ? "https://barebells.dk/produkt/synthetic" : "https://barebells.dk/products/milkshake-chocolate";
  let result, tools = [];
  if (query.tools) {
    if (scenario === "timeout") return new Response(null, { status: 504 });
    const vanilla = ["vanilla", "wrongFlavor"].includes(scenario);
    const carbs = scenario === "zero" ? 0 : 12;
    result = {
      name: "Barebells Milkshake " + (vanilla ? "Vanilje" : "Chokolade") + " No Added Sugar",
      amount: 330, unit: "ml", carbsPer100: null, match: "exact",
      sourceURL: page, sourceKind: "manufacturer", carbohydrateRow: "Kulhydrat " + carbs + " g",
      sourceColumn: "pr. 330 ml", sourceMarket: "DK", barcode: null, basis: { amount: 330, carbs, unit: "ml" }
    };
    // A legacy model may only report a value per 100. Never convert the
    // synthetic per-bottle figure on its behalf.
    if (query.text.format.schema.properties.columns) {
      const { sourceColumn, carbohydrateRow, basis, carbsPer100, ...meta } = result;
      result = { ...meta, columns: [{ sourceColumn, carbohydrateRow }] };
    } else if (!query.text.format.schema.properties.basis) {
      result = { ...product, match: "noSource", sourceKind: null, sourceURL: null, carbohydrateRow: null };
      delete result.panel;
    }
    tools = [{ type: "web_search_call", status: "completed", action: {
      type: "search", sources: [{ type: "url", url: page }]
    } }];
  } else if (query.text.format.name === "mixed_meal") {
    if (query.text.format.schema.properties.items.items.anyOf[1].properties.product.properties.printedNet) {
      milk.printedNet = withSize ? "330 ml" : null;
      if (query.text.format.schema.properties.items.items.anyOf[1].properties.product.properties.estimatePer100) {
        delete milk.estimatedCarbsPer100;
        milk.estimatePer100 = null;
      }
    }
    const items = scenario === "mixed" ? [{ food: roll }, { product: milk }]
      : scenario === "double" ? [{ product: milk }, { product: milk }]
      : scenario === "latte" ? [{ food: latte }] : [{ product: milk }];
    result = { items, isolated: false };
  } else {
    const foods = scenario === "mixed" ? [roll] : scenario === "latte" ? [latte] : [];
    result = { foods, isolated: false, product: ["latte", "double"].includes(scenario) ? null : front };
  }
  return Response.json({ status: "completed", output: [...tools, {
    type: "message", role: "assistant", content: [{ type: "output_text", text: JSON.stringify(result) }]
  }] });
}

export async function runMealFixture({ listen = currentListen, modernClient = true,
                                        withSize = true, scenario = "bottle" } = {}) {
  const secret = randomBytes(32).toString("hex");
  const server = listen({ RELAY_TOKEN: secret, OPENAI_API_KEY: randomBytes(32).toString("hex") }, 0);
  await once(server, "listening");
  const { address: host, port } = server.address();
  const original = globalThis.fetch;
  let calls = 0;
  try {
    globalThis.fetch = async (url, options) => {
      calls++;
      if (url !== "https://api.openai.com/v1/responses") throw new Error("Unexpected upstream");
      return simulatedResponse(JSON.parse(options.body), scenario, withSize);
    };
    const headers = { "content-type": "application/json", "x-forwarded-proto": "https",
      authorization: "Bearer " + secret, "x-meal-products": "1", "x-meal-lookup": "1", "x-meal-estimates": "1" };
    if (modernClient) headers["x-meal-version"] = "2";
    async function send(body) {
      const req = request({ host, port, path: "/v1/assist", method: "POST", headers });
      const result = once(req, "response");
      req.end(JSON.stringify(body));
      const [res] = await result;
      let text = "";
      for await (const chunk of res) text += chunk;
      return { json: JSON.parse(text), status: res.statusCode,
        headers: Object.fromEntries(Object.entries(res.headers).filter(([key]) => key.startsWith("x-meal-"))) };
    }
    const start = performance.now();
    const { headers: capabilities } = await send({ question: "ping" });
    if (capabilities["x-meal-version"] !== "2") delete headers["x-meal-version"];
    headers["x-meal-portions"] = "1";
    const { json: photo, status, headers: photoHeaders } = await send({ image });
    return { photo, capabilities, status, calls, photoHeaders, elapsedMs: performance.now() - start };
  } finally {
    globalThis.fetch = original;
    await new Promise(resolve => server.close(resolve));
  }
}
