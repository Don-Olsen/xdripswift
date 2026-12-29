import test from "node:test";
import assert from "node:assert/strict";
import { producerPages } from "./producer-catalog.mjs";

const registry = { MEAL_MANUFACTURERS: "fjord.dk" };
const link = "https://www.fjord.dk/butik/syntetisk";
const parse = (text, url=link) => producerPages(url,text,registry);
const page = '<h1>Fjord® Mælkechokolade 55 g</h1><table><thead><tr><th>Tal</th><th>Pr. 100 g</th>' +
  '<th>Pr. 55 g</th></tr></thead><tr><td>Fedt</td><td>12 g</td><td>7 g</td></tr>' +
  '<tr><th>Kulhydrat</th><td>27&nbsp;g</td><td>15 g</td></tr>' +
  '<tr><th>Heraf sukkerarter</th><td>6 g</td><td>3 g</td></tr></table>';

test("only headers align producer columns, even with multiple integer values and units", () => {
  const [record]=parse(page);
  assert.equal(record.name,"Fjord Mælkechokolade");
  assert.equal(record.amount,55);
  assert.equal(record.unit,"g");
  assert.deepEqual(record.columns, [
    {sourceColumn:"100 g",carbohydrateRow:"Kulhydrat 27 g"},
    {sourceColumn:"55 g",carbohydrateRow:"Kulhydrat 15 g"}
  ]);
  for(const text of [page.replace("15 g",""),page.replace("27&nbsp;","&lt;27 "),
                    page.replace("Kulhydrat","Heraf sukkerarter"),page.replace("Pr. 100 g","Vægt")]) {
    assert.deepEqual(parse(text),[]);
  }
});

test("issuer, path, freshness input and single table are independent from a sale size", () => {
  const html='<h1>Fjord Frugtdrik 500 g</h1><p>Kulhydrat pr. 100 ml 7,3 gram</p>' +
    '<script type="application/json">{"formattedAmount":"500 ml"}</script>';
  const [record]=parse(html);
  assert.equal(record.unit,null);
  assert.equal(record.amount,null);
  assert.deepEqual(record.columns,[{sourceColumn:"100 ml",carbohydrateRow:"Kulhydrat 7,3 g"}]);
  for (const bad of ["http://fjord.dk/a","https://user@fjord.dk/a","https://fjord.dk.example.com/a",
    "https://ukendt.dk/vare/1","https://fjord.dk/a?u=2","https://fjord.dk:8888/a","https://fjord.dk/../b"]) {
    assert.deepEqual(parse(html,bad),[]);
  }
  assert.deepEqual(parse(html+"<p>Kulhydrat pr. 100 ml 6,1 gram</p>"),[]);
  assert.deepEqual(parse(html.replace("Kulhydrat","Protein")),[]);
  assert.deepEqual(parse(html.replace("7,3 gram","&lt;1 gram")),[]);
  assert.deepEqual(producerPages(link,html),[]);
});

test("a variant badge in the header cannot disappear in a short catalogue title", () => {
  const text = '<h1>Tynde flager</h1><div class="details-usp"><span>Glutenfri</span><span>Økologisk</span></div>' +
    '<p>Næringsindhold 100 gram Energi 420 kJ Fedt 1 g Kulhydrater 13,7 g Heraf sukkerarter 4 g</p>';
  const names=parse(text).map(row=>row.name.toLowerCase());
  assert.ok(names.includes("fjord tynde flager glutenfri økologisk"));
  assert.ok(names.every(name=>name.includes("glutenfri")));
});

test("a second value without a second header cannot supply a portion", () => {
  const html = "<h1>Fjord Smørepålæg</h1><p>Næringsindhold 100 g Energi 900 kJ Fedt &lt;0,5 g Kulhydrat 15 g 35 g</p>";
  assert.deepEqual(parse(html),[]);
  assert.equal(parse(html.replace(" 35 g",""))[0].columns[0].carbohydrateRow,"Kulhydrat 15 g");
});

test("explicit pieces per package are distinct from packs per carton or a promotional count", () => {
  const html='<h1>Fjord Kerneboller 480 g</h1><p>Kulhydrat pr. 100 g 43 gram</p>';
  const pieces = text => parse(html+"<p>"+text+"</p>")[0]?.packageCount;
  assert.equal(pieces("Der er 8 kasser med 6 stk. i hver pose."),6);
  assert.equal(pieces("8 stk. pr. pakke"),8);
  assert.equal(pieces("12 stk. pr. kasse"),undefined);
  assert.equal(pieces("4 stk. i hver pose eller 12 stk. pr. pakke"),undefined);
  assert.equal(pieces("Spar 3 stk."),undefined);
});

test("a package in one unit must not be joined to a table in another", () => {
  const [p]=parse('<h1>Fjord Drik 550 g</h1><p>Kulhydrat pr. 100 ml 6 gram</p>');
  assert.equal(p.amount,null);
  assert.equal(p.unit,null);
  assert.equal(p.columns[0].sourceColumn,"100 ml");
});

test("do not lend a different product's table or claims to a nearby heading", () => {
  assert.deepEqual(parse("<h1>Fjord Frugtbrød</h1>"+page),[]);
  assert.deepEqual(parse(page+page.replaceAll("100 g","120 g").replaceAll("55 g","77 g")),[]);
  for (const span of ['colspan="10"', 'rowspan="2"', "colspan='12'"]) {
    assert.deepEqual(parse(page.replace("<th>Pr.", "<th "+span+">Pr.")),[]);
  }
  const exact = '<h1>Fjord Citron Sukkerfri 200 ml</h1><p>Kulhydrat pr. 100 ml 0 gram</p>';
  const changed = exact+'<script>{"productBrand":"Fjord","brandName":"Fjord","productName":"Citron"}</script>';
  assert.ok(!parse(changed).some(p => p.name === "Fjord Citron"));
  assert.deepEqual(parse(page+"<table><tr><th>Tal</th><th>Pr. 75 g</th></tr><tr><td>Kulhydrat</td><td>12 g</td></tr></table>"),[]);
});

test("fat percentage aliases require mass evidence and a matching declared number", () => {
  const title='<h1>Fjord Hytteost 350 g</h1>';
  const table='<p>Fedt pr. 100 g 1,5 gram Kulhydrat pr. 100 g 3,1 gram</p>';
  assert.ok(parse(title+table).some(p=>p.name==="Fjord Hytteost 1,5%"));
  for (const bad of [table.replace("100 g","100 ml"),table.replace("Fedt","Heraf mættet fedt"),table.replace("Fedt","Salt"),
    table+"<p>Fedt pr. 100 g 2 gram</p>"]) {
    assert.ok(!parse(title+bad).some(p=>p.name.endsWith("1,5%")));
  }
  const note="<p>Denne drik er uden tilsatte sødestoffer.</p>";
  const names=parse('<h1>Fjord Banan</h1>'+table+note).map(p=>p.name);
  assert.ok(names.includes("Fjord Banan No Added Sweeteners"));
  assert.ok(names.every(n=>!/sukker|sugar/i.test(n)));
});

test("on multi-product pages each locale, heading, unit and column belongs to its own block", () => {
  const host="https://www.fjord-dal.com/dk/da/drikke";
  const config={MEAL_MANUFACTURERS:"fjord-dal.com"};
  const row=(k,v,col=3)=>'<div><span class="column1">'+k+'</span><span class="column'+col+'">'+v+'</span></div>';
  const block=(claim,n)=>'<section class="product-information"><h3>Fjord‑Dal™ Appelsin '+claim+'</h3>'+
    '<h3>Se Produktinformation</h3><span class="column1">Næringsindhold</span>'+row("Portionsstørrelse","per 100ml")+
    row("Energi","150 kJ")+row("Fedt","0g")+row("Kulhydrat",n+"g")+row("Heraf sukkerarter",n+"g")+'</section>';
  const one=block("Original",9.5),two=block("Sukkerfri",0);
  const items=producerPages(host,one+two,config);
  assert.deepEqual(items.map(p=>[p.name,p.columns[0].carbohydrateRow,p.amount]),[
    ["Fjord-Dal Appelsin Original","Kulhydrat 9,5 g",null],["Fjord-Dal Appelsin Sukkerfri","Kulhydrat 0 g",null]]);
  for(const bad of [one.replace('column3">9.5g','column2">9.5g'),one.replace("Kulhydrat","Sukker"),
    one.replace("per 100ml","en portion"),one.replace("Fjord‑Dal","Fjord-Bakke"),
    one.replace("</section>",""),one+row("Kulhydrat","20g")]) {
    const found=producerPages(host,bad+(bad.endsWith("</div>")?"":two),config);
    assert.ok(!found.some(p=>/Original/.test(p.name) && p.columns[0].carbohydrateRow!=="Kulhydrat 9,5 g"));
    if(!bad.endsWith("</div>")) assert.ok(!found.some(p=>/Original/.test(p.name)));
  }
  assert.deepEqual(producerPages(host.replace("/dk/da/","/us/en/"),one,config),[]);
  assert.deepEqual(producerPages(host,one),[]);
});

test("a sub-row or recommendation cannot stand in for the product fat percentage", () => {
  for (const heading of ["Heraf mættet Fedt", "Anbefalet Fedt", "Heraf umættet Fedt", "Mættet Fedt"]) {
    const data=parse("<h1>Fjord Mælk 500 g</h1><p>"+heading+" pr. 100 g 1,5 gram Kulhydrat pr. 100 g 4,2 gram</p>");
    assert.ok(data.length>0);
    assert.ok(data.every(p=>!p.name.includes("%")),heading);
  }
});

test("a nutrition percentage never invents a second product version if the title already specifies one", () => {
  const alt = '<script>{"productBrand":"Fjord","brandName":"Fjord","productName":"Protein Peach"}</script>';
  const table = '<p>Fedt pr. 100 g 0,5 gram Kulhydrat pr. 100 g 5,7 gram</p>';
  const names = label=>parse('<h1>Fjord Protein med fersken '+label+' 200 g</h1>'+table+alt).map(x=>x.name);
  for (const label of ["0,2%","0.2 %"]) {
    const found=names(label);
    assert.ok(found.includes("Fjord Protein med fersken "+label));
    assert.ok(found.includes("Fjord Protein Peach"));
    assert.ok(!found.some(name=>name.includes("0,5%")));
  }
  assert.ok(names("0,5%").includes("Fjord Protein Peach 0,5%"));
});

test("Danish locale with an explicit brand path and a uniformly empty layout column", () => {
  const host = "https://www.fjord.com/da-dk/produkter/fjord/kiks";
  const config = { MEAL_MANUFACTURERS:"fjord.com" };
  const table = '<h1>Kiks</h1><table><tr><th>Næringsværdi</th><th>pr. 100 g</th><th><!-- --></th></tr>' +
    '<tr><th>Kulhydrat</th><td>54g</td><td></td></tr><tr><th>Sukker</th><td>3g</td><td></td></tr></table>';
  const [record] = producerPages(host,table,config);
  assert.equal(record.name,"fjord Kiks");
  assert.deepEqual(record.columns,[{sourceColumn:"100 g",carbohydrateRow:"Kulhydrat 54 g"}]);
  for (const bad of ["/da-se/","/da-dk-extra/","/no-dk/","/da-dk"]) {
    assert.deepEqual(producerPages(host.replace("/da-dk/",bad),table,config),[]);
  }
  assert.deepEqual(producerPages(host.replace("/fjord/","/other/"),table,config),[]);
  assert.deepEqual(producerPages(host,table),[]);
  assert.deepEqual(parse(table, "https://fjord.dk/da-se/produkter/kiks"),[]);
  for (const value of ["<td>1g</td>",""]) {
    assert.deepEqual(producerPages(host,table.replace("<td></td>",value),config),[]);
  }
});

test("package weight needs an explicit two-cell row or matching product metadata and visible weight", () => {
  const body = "<h1>Kiks</h1><p>Kulhydrat pr. 100 g 41 g</p>";
  const row = "<table><tr><td><strong>Vægt:</strong></td><td>225 g</td></tr></table>";
  const meta = '<script type="application/ld+json">'+JSON.stringify({"@type":"Product",name:"Kiks",brand:{name:"Fjord"},
    weight:{"@type":"QuantitativeValue",unitText:"gram",value:225}})+'</script>';
  const visible = "<p>225 gram</p>";
  const amount = text => parse(body+text)[0].amount;
  assert.equal(amount(row),225);
  assert.equal(amount(visible+meta),225);
  for (const bad of [visible,meta,visible+meta.replace("Kiks","Brød"),visible+meta.replace("Fjord","Dal"),
    visible+"<!--"+meta+"-->",visible+meta.replace("Fjord","Fjord Else"),row.replace("<td>",'<td colspan="3">'),
    row.replace("Vægt:","Drænet vægt:"),row.replace("225 g","225 g pr. portion"),row.replace("225 g","225 ml"),
    row+visible+meta.replace("225","235")+"<p>235 gram</p>"]) assert.equal(amount(bad),null);
});

test("only explicit Danish host spellings and full product descriptions qualify", () => {
  const local = {MEAL_MANUFACTURERS:"fjoerd.dk:fjørd,fjord.dk:forkert,arla.dk:forkert"};
  const from = (url, name) => producerPages(url, page.replace("Fjord®", name), local);
  assert.equal(from("https://fjoerd.dk/test","Fjørd")[0]?.name,"Fjørd Mælkechokolade");
  assert.deepEqual(from(link,"Forkert"),[]);
  assert.deepEqual(from("https://arla.dk/test","Forkert"),[]);
  const yogurt = page.replace("Mælkechokolade","Kyst Yoghurt Pære");
  const names = desc => parse('<meta name="description" content="'+desc+'">'+yogurt).map(p=>p.name);
  assert.deepEqual(names("Prøv Fjord Kyst Pære – en laktosefri yoghurt med frugt."), ["Fjord Kyst Yoghurt Pære laktosefri"]);
  for(const desc of ["Prøv Fjord Kyst Mango – en laktosefri yoghurt", "Prøv Fjord Kyst Pære – en laktosefri mælk",
                     "Prøv Fjord Kyst Pære – en ikke laktosefri yoghurt", "Prøv Fjord Kyst Pære – en laktosefri yoghurtis"]) {
    assert.deepEqual(names(desc),["Fjord Kyst Yoghurt Pære"]);
  }
});
