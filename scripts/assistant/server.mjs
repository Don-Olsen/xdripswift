import { createServer } from "node:http";
import { pathToFileURL } from "node:url";
import relay from "./relay.mjs";

// One private relay per process. Count only authenticated requests, across all clients.
function limiter() {
  const timestamps = [];
  return {
    limit() {
      const now = performance.now();
      while (timestamps.length && timestamps[0] <= now - 60_000) timestamps.shift();
      if (timestamps.length >= 10) return { success: false };
      timestamps.push(now);
      return { success: true };
    }
  };
}

export function listen({ RELAY_TOKEN, OPENAI_API_KEY, RELAY_CONTAINER }, port = 8787) {
  if (typeof RELAY_TOKEN !== "string" || !/^[a-fA-F0-9]{64}$/.test(RELAY_TOKEN) ||
      typeof OPENAI_API_KEY !== "string" || !/^[!-~]+$/.test(OPENAI_API_KEY) ||
      OPENAI_API_KEY === RELAY_TOKEN) throw new Error("Missing or invalid server configuration");
  const env = { RELAY_TOKEN, OPENAI_API_KEY, ASSIST_LIMITER: limiter() };
  const server = createServer({
    headersTimeout: 5_000, requestTimeout: 15_000, connectionsCheckingInterval: 1000,
    maxHeaderSize: 8192, joinDuplicateHeaders: true
  }, async (req, res) => {
    // Close after every request, including rejected requests with unread bodies.
    res.shouldKeepAlive = false;
    res.setHeader("Content-Type", "application/json");
    res.setHeader("Cache-Control", "no-store");
    const reject = status => { res.statusCode = status; res.end("{}"); };
    if (req.url !== "/v1/assist") return reject(404);
    if (req.method !== "POST") return reject(405);
    if (req.headers["x-forwarded-proto"] !== "https") return reject(400);
    try {
      const headers = new Headers();
      for (const key of ["authorization", "content-type", "content-length", "content-encoding",
                         "x-meal-portions", "x-meal-products", "x-meal-estimates", "x-meal-lookup", "x-meal-request-id"]) {
        if (req.headers[key] !== undefined) headers.set(key, req.headers[key]);
      }
      // The TLS proxy overwrites X-Forwarded-Proto. Never construct a URL from Host.
      // Permit a 413 response even if the body reader cancels a chunked upload.
      const request = new Request("https://localhost/v1/assist", {
        method: "POST", headers, duplex: "half", body: req.iterator({ destroyOnReturn: false })
      });
      const response = await relay.fetch(request, env);
      res.statusCode = response.status;
      if (response.headers.get("x-meal-products") === "1") res.setHeader("X-Meal-Products", "1");
      if (response.headers.get("x-meal-estimates") === "1") res.setHeader("X-Meal-Estimates", "1");
      if (response.headers.get("x-meal-lookup") === "1") res.setHeader("X-Meal-Lookup", "1");
      res.end(await response.text());
    } catch { reject(502); }
  });
  server.maxConnections = 32;
  server.setTimeout(30_000); // The optional product lookup follows a 15 s photo call with a 10 s cap.
  // Only for a private container network with no published port.
  return server.listen(port, RELAY_CONTAINER === "1" ? "0.0.0.0" : "127.0.0.1");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const failed = () => {
    console.error("Could not start the private relay. Check service configuration and local port.");
    process.exitCode = 1;
  };
  try { listen(process.env).on("error", failed); } catch { failed(); }
}
