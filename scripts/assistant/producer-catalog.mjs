// Optional OFFLINE indexer. Input is a reviewed list of public Danish
// manufacturer product URLs. Never run this on user input or search output.
// No shared runtime state, credentials, request data, redirects or scripts.
import { readFile, writeFile } from "node:fs/promises";
import { pathToFileURL } from "node:url";
import { setTimeout as pause } from "node:timers/promises";
import { approvedManufacturers } from "./relay.mjs";

const maxPage = 2_500_000;
const unique = array => [...new Set(array)];
const space = text => text.replace(/[\s\u200B]+/gu, " ").trim();
function decode(text) {
  return text.replace(/&(?:#(x[\da-f]+|\d+)|(amp|quot|apos|nbsp|reg|lt|gt));/ig, (_, point, key) => {
    if (!point) return {amp:"&", quot:'"', apos:"'", nbsp:" ", reg:"®", lt:"<", gt:">"}[key.toLowerCase()];
    const value = /^x/i.test(point) ? parseInt(point.slice(1),16) : Number(point);
    return value < 0x110000 ? String.fromCodePoint(value) : " ";
  });
}
const stripped = raw => space(decode(raw.replace(/<[^<>]+>/g, " ")));
const clean = raw => space(raw.replace(/[®™]/g,"").replace(/[‐‑‒–—]/g,"-"));
const quantity = /^(\d{1,4}(?:[.,]\d{1,3})?)\s*(ml|cl|dl|l|g|kg)$/i;
const net = /(?:^|\s)(\d{1,4}(?:[.,]\d{1,3})?\s*(?:ml|cl|dl|l|g|kg))$/i;

function checkedURL(link, sources) {
  if (typeof link !== "string" || !/^https:\/\/(?:www\.)?[a-z0-9-]+\.(?:dk|(?:com|eu)\/(?:dk\/da|da-dk))\/[a-zA-Z0-9_/-]+$/.test(link)) return null;
  const url = new URL(link);
  if (/^\/(?!(?:dk|da|da-dk)(?:\/|$))[a-z]{2}(?:[-_][a-z]{2})?(?:\/|$)/i.test(url.pathname)) return null;
  const domain = url.hostname.replace(/^www\./, "");
  return url.href === link && sources.has(domain) ? domain : null;
}

// Extract only the carbohydrate row in a single table. Ignore thresholds,
// percentages, unrelated columns, injected HTML, and every sugar sub-row.
function columnsOf(html, visible) {
  const rows = [];
  const add = (n,unit,value) => {
    rows.push({sourceColumn:n+" "+unit.toLowerCase().replace(/^gram$/,"g"),
      carbohydrateRow:"Kulhydrat "+value.replace(".",",")+" g"});
  };
  for (const cell of visible.matchAll(/\bkulhydrat(?:er)?\s+pr\.?\s*(\d{1,4})\s*(ml|gram|g)\s+(\d{1,3}(?:[.,]\d{1,2})?)\s*(?:gram|g)\b/gi)) {
    add(cell[1],cell[2],cell[3]);
  }
  for (const row of decode(html).matchAll(/"value":\[0,"Carbohydrates \[g\] quantity per (\d{1,4}) (ml|g)"\],"component":\[0,"_table_col"\]\}\],\[0,\{"_uid":\[0,"[a-f0-9-]{36}"\],"value":\[0,"(\d{1,3}(?:[.,]\d{1,2})?)"\],"component":\[0,"_table_col"\]\}/gi)) {
    add(row[1], row[2], row[3]);
  }
  // With many columns use actual <tr>/<td> positions. Do not zip numbers
  // from nearby free text, infer missing cells or use the package net.
  let nutritionTables = 0;
  for (const table of html.matchAll(/<table\b[^>]*>([\s\S]*?)<\/table>/gi)) {
    if (!/\bkulhydrat(?:er)?\b/i.test(stripped(table[1]))) continue;
    if (++nutritionTables > 1 || /\b(?:colspan|rowspan)\s*=(?!\s*(?:"1?"|'1?'|1(?=\s|>)))/i.test(table[1])) return [];
    const values = [...table[1].matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)].map(r =>
      [...r[1].matchAll(/<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/gi)].map(c=>stripped(c[1])));
    // A decorative trailing column is safe to drop only when every row
    // has exactly the same width and that column is completely empty.
    if (values[0]?.length > 2 && values.every(row => row.length === values[0].length && row.at(-1) === ""))
      for (const row of values) row.pop();
    const headers = values.filter(r => r.length >= 2 && r.slice(1).every(c => /^pr\.?\s*\d+\s*(?:ml|g)$/i.test(c)));
    const carbs = values.filter(r => /^kulhydrat(?:er)?$/i.test(r[0]));
    if (headers.length !== 1 || carbs.length !== 1) continue;
    if (headers[0].length !== carbs[0].length || !carbs[0].slice(1).every(c => /^\d{1,3}(?:[.,]\d{1,2})?\s*g$/i.test(c))) return [];
    for (let i=1;i<headers[0].length;i++) {
      const match = /(\d+)\s*(ml|g)$/i.exec(headers[0][i]);
      add(match[1],match[2],carbs[0][i].replace(/\s*g$/i,""));
    }
  }
  // Single-column text with explicit heading, energy row and total.
  if (!rows.length) {
    for (const row of visible.matchAll(/(?:Næringsindhold|Yderligere information)\s+(?:pr\.?\s*)?(\d{1,4})\s*(ml|gram|g)\s+Energi\b((?:(?!\b(?:pr\.?\s*\d|næringsindhold|kulhydrat)).){0,280}?)\bKulhydrat(?:er)?\s+(\d{1,3}(?:[.,]\d{1,2})?)\s*g\b(?!\s+\d)/gi)) {
      if (!/\bfedt\b/i.test(row[3])) continue;
      add(row[1],row[2],row[4]);
    }
  }
  const distinct = unique(rows.map(c => JSON.stringify(c))).map(c=>JSON.parse(c));
  if (distinct.length > 4 || new Set(distinct.map(c=>c.sourceColumn)).size !== distinct.length) return [];
  return distinct;
}

// Do not flatten a page of several different products into one table.
// Only inspect complete, disjoint HTML product blocks. No net quantities,
// barcodes or aliases are inherited from this kind of page.
function separateProducts(html, sourceURL, branded) {
  const entries = [];
  let open;
  for (const tag of html.matchAll(/<(\/?)(div|section|article)\b([^>]*)>/gi)) {
    const type = tag[2].toLowerCase();
    const classes = /\bclass\s*=\s*["']([^"']*)["']/i.exec(tag[3])?.[1].split(/\s+/);
    if (!tag[1] && classes?.includes("product-information")) {
      if (open) return [];
      open = { type, depth:1, start:tag.index+tag[0].length };
      continue;
    }
    if (open?.type !== type) continue;
    open.depth += tag[1] ? -1 : 1;
    if (open.depth) continue;
    const block = html.slice(open.start,tag.index);
    open = undefined;
    const name = clean(stripped(/<h[1-4]\b[^>]*>([\s\S]*?)<\/h[1-4]>/i.exec(block)?.[1] ?? ""));
    if (!branded(name) || name.length>80 || (block.match(/næringsindhold/gi) ?? []).length !== 1) continue;
    const cells = [...block.matchAll(/<span\s+class=["']column([1-9])["']>([^<>]*)<\/span>/gi)];
    if (cells.at(-1)?.[1]==="1" && !stripped(cells.at(-1)[2])) cells.pop();
    if (cells[0]?.[1] !== "1" || stripped(cells[0][2]).toLowerCase() !== "næringsindhold") continue;
    const values = new Map(), col = cells[2]?.[1];
    if (!col || col==="1" || cells.length%2===0) continue;
    let valid = true;
    for(let i=1;i<cells.length;i+=2) {
      const label = stripped(cells[i][2]).toLowerCase();
      if (cells[i][1]!=="1" || cells[i+1][1]!==col || values.has(label)) { valid=false; break; }
      values.set(label,stripped(cells[i+1][2]));
    }
    if (!valid || !values.has("energi") || !values.has("fedt")) continue;
    const header = /^(?:pr\.?|per)\s*(\d{1,4})\s*(ml|g)$/i.exec(values.get("portionsstørrelse"));
    const carbs = /^(\d{1,3}(?:[.,]\d{1,2})?)\s*g$/i.exec(values.get("kulhydrat"));
    if (!header || !carbs) continue;
    entries.push({name, sourceKind:"manufacturer", sourceURL, sourceMarket:"DK", match:"exact",
      barcode:null,amount:null,unit:null,columns:[{sourceColumn:header[1]+" "+header[2].toLowerCase(),
        carbohydrateRow:"Kulhydrat "+carbs[1].replace(".",",")+" g"}]});
  }
  return open ? [] : entries;
}

function declaredWeights(body, html, heading, allowed) {
  const weights = [];
  for (const row of body.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)) {
    if (/\b(?:colspan|rowspan)\s*=/i.test(row[1])) continue;
    const cells = [...row[1].matchAll(/<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/gi)].map(c=>stripped(c[1]));
    if (cells.length === 2 && /^(?:netto)?vægt:?$/i.test(cells[0]) && /^\d{1,4}\s*g$/i.test(cells[1]))
      weights.push(cells[1]);
  }
  // Structured data is corroboration only. The same amount must appear
  // separately in the visible page, on its own, in the same unit.
  const visible = new Set(Array.from(body.matchAll(/<p\b[^>]*>\s*(\d{1,4})\s*(?:gram|g)\s*<\/p>/gi),m=>Number(m[1])));
  if (!visible.size) return weights;
  for (const script of html.matchAll(/<script\b[^>]*\stype=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi)) {
    let product;
    try { product = JSON.parse(script[1]); } catch { continue; }
    const weight = product?.weight;
    if (product?.["@type"] === "Product" && product.name === heading && typeof product.brand?.name === "string" &&
        allowed.includes(product.brand.name.toLowerCase().replaceAll("-"," ")) &&
        weight?.["@type"] === "QuantitativeValue" && typeof weight.unitText === "string" &&
        /^(?:gram|g)$/i.test(weight.unitText) && visible.has(weight.value)) weights.push(weight.value+" g");
  }
  return weights;
}

function packEvidence(heading, text, decoded, weights) {
  const sizes = [...weights, net.exec(heading)?.[1],
    ...Array.from(decoded.matchAll(/"(?:formattedAmount|size)"\s*:\s*"([^"]{1,18})"/g), m=>m[1]),
    ...Array.from(text.matchAll(/(?:Nettovægt|Størrelse) (\d+(?:[.,]\d+)?\s*(?:g|kg|ml|l))\b|(\d+\s*g) \/stk|(\d+\s*(?:g|ml)) flaske\b/gi),m=>m[1]??m[2]??m[3])];
  const found = sizes.flatMap(value=>{
    const m = value && quantity.exec(value);
    if (!m) return [];
    const u = m[2].toLowerCase();
    const n = Number(m[1].replace(",",".")) * ({ml:1,cl:10,dl:100,l:1000,g:1,kg:1000})[u];
    return Number.isInteger(n) && n>0 && n<=5000 ? [{amount:n,unit:u.endsWith("g")?"g":"ml"}] : [];
  });
  const units = unique(found.map(p=>p.unit));
  const amounts = unique(found.map(p=>p.amount));
  // Disagreement in manufacturer metadata invalidates the package proposal,
  // not a separately verified per-unit column. Never convert mass to volume.
  if (units.length!==1 || amounts.length!==1 || /\d(?:[.,]\d+)?\s*L\s+(?:og\s+)?\d(?:[.,]\d+)?\s*L\b/i.test(text))
    return {amount:null,unit:null};
  return found[0];
}

export function producerPages(sourceURL, html, registry = {}) {
  const sources = approvedManufacturers(registry);
  const domain = checkedURL(sourceURL, sources);
  if (!domain || typeof html !== "string" || Buffer.byteLength(html) > maxPage) return [];
  const uncommented = html.replace(/<!--[\s\S]*?-->/g," ");
  const body = uncommented.replace(/<(script|style|noscript|template)\b[^>]*>[\s\S]*?<\/\1>/gi," ");
  const text = stripped(body);
  const allowed = sources.get(domain);
  const branded = name => allowed.some(b => name.toLowerCase().replace(/-/g," ").startsWith(b+" "));
  if (/\bclass\s*=\s*["'][^"']*\bproduct-information(?=\s|["'])/i.test(body)) {
    return separateProducts(body,sourceURL,branded);
  }
  const headings = unique(Array.from(body.matchAll(/<h1\b[^>]*>([\s\S]*?)<\/h1>/gi),
    m=>clean(stripped(m[1]))).filter(h=>h && !/^mere information$/i.test(h)));
  if (headings.length !== 1) return [];
  const [heading] = headings;
  const decoded = decode(html);
  const columns = columnsOf(body, text);
  if (!columns.length) return [];
  // International domains may host multiple brands. Verify the owner
  // in the title or as a complete path segment before prefixing a name.
  const path = new URL(sourceURL).pathname;
  if (!domain.endsWith(".dk") && !branded(heading) &&
      !allowed.some(brand=>path.includes("/"+brand.replaceAll(" ","-")+"/"))) return [];
  const pack = packEvidence(heading,text,decoded,declaredWeights(body,uncommented,heading,allowed));
  // A package can be sold by weight with a volume-based table or vice versa.
  // There is no density measurement. Keep the table, never convert the net.
  const {amount,unit} = pack.unit && columns.some(c=>c.sourceColumn.endsWith(" "+pack.unit))
    ? pack : {amount:null,unit:null};
  const counts = unique(Array.from(text.matchAll(
    /(?:^|\s)([2-9]|[1-9]\d)\s+stk\.?\s+(?:i hver|pr\.?)\s+(?:pose|pakke|æske|bakke)\b/gi),m=>Number(m[1])));
  const pieces = amount && counts.length===1 && amount>=counts[0] ? {packageCount:counts[0]} : {};
  const prefix = branded(heading) ? "" : allowed.length===1 ? allowed[0]+" " : null;
  if (prefix === null) return [];
  const names = [prefix + heading.replace(net,"")];
  const meta = /"productBrand":"([^"]{2,35})","brandName":"\1","productName":"([^"]{2,68})"/i.exec(decoded);
  const hasBrand = meta && branded(clean(meta[1]+" "+meta[2])) &&
    heading.toLowerCase().startsWith(clean(meta[1]).toLowerCase()+" ");
  if (hasBrand) names.push(clean(meta[1]+" "+meta[2]));
  const desc = clean(decode(/<meta\s+name="description"\s+content="([^"]{1,500})"/i.exec(body)?.[1] ?? ""));
  const base = names[0].slice(prefix.length);
  if (desc.toLowerCase().startsWith(base.toLowerCase()+" ") && /^[\p{L} &-]{3,48}$/u.test(desc)) names.push(prefix+desc);
  const badgeBlock = /<\/h1>\s*<\/div>\s*<div class="details-usp">([\s\S]{1,512}?)<\/div>|<\/h1>\s*<div class="details-usp">([\s\S]{1,512}?)<\/div>/i.exec(body);
  if (badgeBlock) {
    const badges = stripped(badgeBlock[1]??badgeBlock[2]);
    if (/\bglutenfri\b/i.test(badges)) {
      for (let i=0;i<names.length;i++) if (!/\b(?:glutenfri|gluten free)\b/i.test(names[i])) names[i] += " glutenfri";
    }
    if (/(?:^|\s)økologisk(?:\s|$)/i.test(badges)) names.push(...names.filter(n=>!/økologisk/i.test(n)).map(n=>n+" økologisk"));
  }
  // A description can explicitly name the food type in addition to the
  // marketing name in metadata. Keep it only when the full flavour occurs.
  if (hasBrand && desc) {
    const phrase = /([\p{L}]+)\s+med smag af\s+(.+)/iu.exec(desc);
    if (phrase && desc.includes(meta[1]+" "+phrase[1]) &&
        (phrase[2].toLowerCase()+" ").startsWith(meta[2].toLowerCase()+" ")) names.push(clean(meta[1]+" "+phrase[1]+" "+meta[2]));
  }
  // The formal product name and the shorter marketing name may differ.
  // Never project a sugar-free, lactose-free or other distinct version onto
  // the short name if the relevant marker is only in one of them.
  const claims = name => (name.toLowerCase().match(/\b(?:sukkerfri|sugar free|zero sugar|uden sukker|light|zero|laktosefri|glutenfri|gluten free)\b/g) ?? [])
    .map(c=>c.replace("gluten free","glutenfri")).sort().join(" ");
  // A product-specific sentence may supply a missing dietary claim.
  // Require every title word, one exact type and one explicit assertion.
  // Don't offer a second, unqualified variant of the same nutrition table.
  if (!claims(names[0]) && (desc.match(/\blaktosefri\b/gi) ?? []).length === 1) {
    const title = names[0].toLowerCase().split(" ");
    const description = desc.toLowerCase();
    for (let i=1; i<title.length; i++) {
      if (!/^[\p{L}]{4,}$/u.test(title[i])) continue;
      const subject = title.filter((_, n) => n !== i).join(" ");
      if (subject.split(" ").length < 2) continue;
      const phrase = "prøv " + subject + " - en laktosefri " + title[i];
      if (description.split(/[?!\n]\s*/).some(sentence =>
          sentence.startsWith(phrase) && /^(?:$|[ ,.!])/.test(sentence.slice(phrase.length)))) {
        names[0] += " laktosefri";
        break;
      }
    }
  }
  const identity = claims(names[0]);
  const qualified = names.filter(n=>claims(n)===identity);
  // Only a stand-alone row, or the first row after the energy value.
  const details = stripped(body.split(/<\/h1>/i)[1] ?? "");
  const fat = unique(Array.from(details.matchAll(/(?:^|\b\d+(?:[.,]\d+)?\s*kcal )Fedt pr\.? 100 g (\d{1,2}(?:[.,]\d{1,2})?) (?:gram|g)\b/gi),
    m=>m[1].replace(".",",")));
  // A declared variant and the rounded fat row may differ. Never
  // manufacture a second strength from that row for a shorter alias.
  const strengths = qualified.flatMap(name => Array.from(name.matchAll(/(\d+(?:[.,]\d+)?)\s*%/g),
    m => Number(m[1].replace(",","."))));
  if (fat.length===1 && strengths.every(n => n===Number(fat[0].replace(",","."))) &&
      (text.match(/\bFedt pr\.? 100 g\b/gi) ?? []).length === 1 &&
      columns.some(c=>c.sourceColumn==="100 g")) {
    qualified.push(...qualified.filter(n=>!n.includes("%")).map(n=>n+" "+fat[0]+"%"));
  }
  if (/\buden tilsatte? sødestoffer\b/i.test(text)) {
    qualified.push(...qualified.filter(n=>!n.includes("%")).map(n=>n+" No Added Sweeteners"));
  }
  // Only a single-unit identifier, never the outer carton GTIN.
  const codes = unique(Array.from(decoded.matchAll(/"(?:gtin13|ean)"\s*:\s*"(\d{13})"/g),m=>m[1]));
  const barcode = codes.length === 1 && amount !== null ? codes[0] : null;
  return unique(qualified.map(clean)).filter(n=>branded(n) && n.length<=80).map(name=>({
    sourceURL,sourceMarket:"DK",sourceKind:"manufacturer",name,match:"exact",barcode,amount,unit,columns,...pieces
  }));
}

async function refresh(file, target) {
  const sources = approvedManufacturers(process.env);
  const urls = unique((await readFile(file,"utf8")).split(/\r?\n/).filter(Boolean));
  if (!urls.length || urls.length>500 || urls.some(u=>!checkedURL(u,sources))) throw Error("Scope");
  const pages = [];
  const fetchedAt = Date.now();
  for (const url of urls) {
    if (url !== urls[0]) await pause(1200);
    const res = await fetch(url,{redirect:"error",signal:AbortSignal.timeout(12000)});
    if (!res.ok || !res.headers.get("content-type")?.includes("text/html")) throw Error("Unavailable");
    const chunks = [];
    let size = 0;
    for await (const chunk of res.body) {
      size += chunk.length;
      if (size>maxPage) throw Error("Oversize");
      chunks.push(chunk);
    }
    pages.push(...producerPages(url, Buffer.concat(chunks).toString("utf8"), process.env));
  }
  if (!pages.length || pages.length>2000) throw Error("Empty or invalid");
  await writeFile(target,JSON.stringify({fetchedAt,pages}),{flag:"wx",mode:0o600});
  console.info("Producer pages checked:",urls.length,"candidate titles:",pages.length);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)
  refresh(process.argv[2],process.argv[3]).catch(()=>{
    console.error("Could not build a fresh snapshot. Keep the last reviewed version.");
    process.exitCode = 1;
  });
