# Privat forbindelse til Madfoto og Prognose

Forbindelsen er beregnet til én bruger. Vælg enten din egen server eller
en Cloudflare Worker. Koden opretter ingen konto, nøgler eller abonnementer.

## Kontrollér lokalt

Kør i denne mappe med Node 22 eller nyere. Testene bruger kun lokal
trafik og simulerede OpenAI-svar. De kræver ingen nøgler.

```sh
node --check relay.mjs
node --check server.mjs
node --test test-*.mjs
```

Kør også fra projektets rod med det lokale Git-tag `testflight-7.1.1-4420`.

```sh
node --test scripts/assistant/test-*.mjs scripts/watch/status.test.mjs
node scripts/assistant/check-meal-contract.mjs --swift --compare
```

Den sidste prøve kombinerer de to klienters headere, HTTP-adaptere og
serverversioner på otte måder. Den starter kun lokale servere og bruger
syntetiske modelsvar. Den nye protokol kræver alle tre nye led.
`--swift` sammenholder JSON med prøvesvarene i RootHomeInteractionTests
efter udskiftning af tilfældige id’er og engangskoder. Selve afkodningen
køres af XCTest i `scripts/local-build.sh release-test` på Mac.
`--compare` skriver desuden ni scenarier før og efter til standardfejl.
Hver tid er medianen af elleve lokale HTTP-forløb med ping og foto efter
én opvarmning. Kald er simulerede modelkald. Tiderne dækker hverken
kamera, internet, Swift eller en rigtig model.

## Opdatering og tilbagerulning ved en godkendt ændring

1. Gem den aktive containerreference, konfigurationen og kontrolsummerne
   af både `server.mjs` og `relay.mjs` uden for Git. Sammenlign hver fil med
   den præcise kildecommit. Kontrollér de understøttede funktioner separat.
2. Prøv begge nye filer fra samme commit på en isoleret kopi med syntetiske
   data. Lad den eksisterende proxy, private netværksadgang og hemmeligheder
   være uændrede. Kontrollér at logning og caching af indhold er slået fra.
3. Opdatér begge filer samlet før den nye app. Kontrollér igen begge
   filers kontrolsummer i den kørende container. Afprøv en POST uden token
   (401) og et godkendt ping (200) gennem samme HTTPS-proxy som appen.
   Kontrollér de aftalte svarheadere nedenfor og kompatibilitet med den gamle
   klient. Et vellykket ping beviser kun funktionerne, som tjenesten annoncerer.
4. Afprøv med særskilt aftale et neutralt prøvebillede og et godkendt
   portionsvalg. Stop i den redigerbare kladde. Kontrollér samtykket på
   telefonen. Ping eller en serverfil kan ikke vise brugerens samtykke.
5. Ved uventet svar, fejl i kildekontrol eller problemer for ældre klienter
   gendannes den tidligere container med begge filer og samme private
   konfiguration. Sammenlign kontrolsummerne igen og gentag ping og kontrol
   af det tidligere svarformat. Engangskoder fra før skiftet går tabt.
   Appen må hverken genudsende fotoet eller overføre en uafklaret kladde.

## Egen server med HTTPS

1. Placér `relay.mjs` og `server.mjs` sammen. Kør `node server.mjs` som
   en tjeneste uden administratorrettigheder med automatisk genstart.
   Ingen npm-pakker er nødvendige. Giv processen `OPENAI_API_KEY` og
   `RELAY_TOKEN` via tjenestens hemmelige miljøvariabler. Brug 32
   tilfældige byte skrevet som 64 hextegn til serverkoden. Gem aldrig
   nøgler i Git, kommandolinjen, chat eller logs.
2. Brug en HTTPS-proxy på samme maskine. Videresend kun den præcise
   sti `/v1/assist` til `http://127.0.0.1:8787/v1/assist`. Overskriv
   `X-Forwarded-Proto` med `https` efter TLS. Bevar `Authorization` og
   de valgfrie felter `X-Meal-Portions`, `X-Meal-Products`, `X-Meal-Estimates`,
   `X-Meal-Lookup`, `X-Meal-Version` og `X-Meal-Request-ID`.
   Slå cache, adgangslog og lagring af indhold fra. Begræns størrelsen
   til 1.000.100 byte og afvis øvrig trafik. Den lokale proces tillader
   ti godkendte kald pr. rullende minut. Tælleren nulstilles ved genstart.
3. Kontrollér en POST uden godkendelse (401) og en godkendt POST med
   `{"question":"ping"}` (200 og `{"minutes":0}`). Ingen af de to
   kald bruger OpenAI. I **OpenAI-forbindelse** kan du indsætte
   `domænenavn#serverkode` eller indtaste de to dele separat.
   Kontrollér domænet, vælg eventuelt **Genkend mad automatisk**, og
   tryk **Gem**. Brug kun OpenAI-nøglen på serveren.

### Docker

Som standard lytter serveren kun på `127.0.0.1`. Brug kun
`RELAY_CONTAINER=1` i en isoleret container, hvor processen skal lytte på
`0.0.0.0:8787`. Brug et privat netværk mellem proxy og server, og giv
serveren adgang til udgående HTTPS til OpenAI. Undlad at udgive port 8787
eller bruge værtens netværk. Lad proxyen videresende til tjenestens
interne navn på port 8787 med de samme HTTPS-krav som ovenfor.

Et lokalt `GET http://127.0.0.1:8787/v1/assist` inde i containeren skal
give 405 uden adgangskode. Det kontrollerer kun, at tjenesten svarer.

## Cloudflare Worker

1. Kopiér `relay.mjs` til en ny, privat mappe uden for Git og synkroniserede
   mapper. Brug en separat Cloudflare Worker og en særskilt OpenAI-projektnøgle
   med mindst mulige rettigheder. Konfigurér et forbrugsvarsel i projektet.
2. Gem følgende komplette `wrangler.jsonc` i den private mappe. Vælg et ledigt
   namespace-id i din konto. Kun et modul med Node-kompatibilitet understøttes.

```jsonc
{
  "name": "private-meal-assist",
  "main": "relay.mjs",
  "compatibility_date": "2025-09-01",
  "compatibility_flags": ["nodejs_compat"],
  "workers_dev": false,
  "preview_urls": false,
  "observability": { "enabled": false },
  "ratelimits": [
    {
      "name": "ASSIST_LIMITER",
      "namespace_id": "1001",
      "simple": { "limit": 10, "period": 60 }
    }
  ]
}
```

3. Gennemgå kontoen og verificér, at ingen andre bruger navnet. Brug
   Wrangler i den private mappe. Første installation har ingen offentlig
   standardadresse. Følgende kommandoer er manuelle og ændrer kontoen.

```sh
npx wrangler login
npx wrangler deploy
npx wrangler secret put OPENAI_API_KEY
npx wrangler secret put RELAY_TOKEN
```

4. Indtast først OpenAI-projektnøglen i den skjulte prompt og derefter en
   selvstændig tilfældig kode på præcis 64 hextegn fra en adgangskodehåndtering.
   Gem kun denne sidste kode som adgangskode til relayet i appen. Brug aldrig
   API-nøglen i appen, Git, chat eller kommandolinjeargumenter.
5. Tilknyt en dedikeret HTTPS-adresse, du kontrollerer, i Workerens
   indstillinger. Tillad alene den aftalte tjeneste. Bevar indstillingerne
   for adresse og routing ved senere udrulninger. Deaktivér cache, logs,
   traces og videresendelse af forespørgsler i hele kæden. Bekræft, at et
   POST-kald til `/v1/assist` uden adgangskode giver 401. Brug aldrig en
   fremmed server eller en offentlig demo til billeder og spørgsmål.
6. Vælg kun tjenesten i appen efter udtrykkeligt samtykke. Prøv først
   »Hvad viser prognosen om en halv time?« og eventuelt et neutralt
   madbillede uden personer eller personoplysninger. Disse prøver kan koste
   API-forbrug. Ved tab af adgangskoden skal den straks skiftes begge steder.

[Cloudflares ratebegrænsning](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)
er tilnærmet pr. lokation. Den er ingen økonomisk garanti.
Se også [hemmeligheder](https://developers.cloudflare.com/workers/configuration/secrets/)
og [Workerens logindstillinger](https://developers.cloudflare.com/workers/observability/logs/workers-logs/).

## Aftale mellem app og server

- Efter Gem kan du i appen bruge **Test med prøvebillede** til at kontrollere
  hele turen til OpenAI og en lokal madkladde med en fast tegning. Det koster
  ét billedkald. Hver billedforespørgsel kan have en ny tilfældig UUIDv4.
  Den sendes videre som [OpenAIs fejlfindingsreference](https://developers.openai.com/api/reference/overview/#debugging-requests).
  Den indgår aldrig i modelteksten. Klienten viser den under forsøget, og
  relayet gemmer ingen liste over kald, billeder eller svar. En timeout
  returnerer 504. Ingen automatisk gentagelse.

Brug HTTPS POST til `/v1/assist` med `Authorization: Bearer` efterfulgt
af et mellemrum og relayets adgangskode samt `Content-Type: application/json`.
En besked må fylde højst 1.000.100 byte. Brug én JSON-egenskab undtagen
ved en særskilt tekstrettelse i version 2.

- `image` er én standard-base64-kodet JPEG på højst 750.000 byte efter
  afkodning. Fjern metadata og beskær billedet på telefonen. Serveren
  kontrollerer base64 og JPEG-markører uden at afkode billedpunkter.
  Det oprindelige svar har `foods` med 0–8 elementer samt `isolated` som boolesk værdi.
  Hvert element har `name` på højst 48 danske bogstaver og mellemrum
  samt de booleske værdier `partial` og `uncertain`. Kontrollér forslagene.
- Med `X-Meal-Portions: 1` på en fotoforespørgsel beder serveren også
  om et portionsskøn i samme kald. Det validerede svar får
  `portionVersion: 1`. Hver vare får `visibleGrams` (1–1.000 g spiselig
  vægt i alt for hele den synlige mængde af varen) og `pieces` (1–99
  ens, hele stykker). Begge felter er heltal eller `null`, når skønnet
  mangler. Antallet er allerede med i vægten. Ved usikker identitet
  sættes begge til `null`, og ved delvise portioner udelades antallet
  med `null`. Der sendes stadig kun ét billede. Klienter uden dette
  versionsvalg får det oprindelige svar uden mængder. Serveren beregner
  hverken kulhydrat eller insulin.
- Sammen med portionsvalg tilføjer `X-Meal-Estimates: 1` et valgfrit
  skøn `carbsPer100g` for almindelig mad i samme kald. Ukendt eller
  usikker identitet giver `null`. Et skøn er ikke en deklaration.
  Appen kræver et aktivt valg, før skønnet kan bruges i kladden.
- Med portionsvalg og `X-Meal-Products: 1` kan én emballeret vare
  give `foods: []`, `isolated: false` og `product` med `name`, `amount`,
  `unit`, `carbsPer100` og `sourceURL`. Ukendte værdier er `null`.
  Et tomt navn kræver en tydelig deklaration. Appen registrerer aldrig
  en pakningsstørrelse som spist uden et portionsvalg.
- En mærkevare med tydelig variant uden synlig deklaration kan udløse
  ét særskilt betalt kald til [OpenAIs websøgning](https://developers.openai.com/api/docs/guides/tools-web-search/).
  Kaldet modtager kun filtreret produktnavn og evt. størrelse med enhed.
  Højst tre værktøjshandlinger tillader søgning og læsning af kilden.
  Kildelinket kræver en HTTPS-adresse fra søgeresultatet eller et citat.
  Tal og variant er stadig modelforslag. Ved manglende belæg, fejl eller
  timeout bortfalder netforslaget. Billedkaldet har 15 sekunder, opslaget
  har yderligere 10 sekunder. `X-Meal-Products: label` aflæser kun fotoet.
  Et godkendt `ping` med `X-Meal-Products: 1` returnerer samme svarheader
  på en opdateret server. Ingen billeddata eller modelkald er nødvendige.
- `question` er et kort dansk spørgsmål på højst 300 UTF-8-byte.
  Svaret har kun `minutes` med 0, 30, 60 eller 120. Nul betyder intet
  sikkert opslag. Kun et snævert udvalg af prognosespørgsmål genkendes.
  Skriv ingen målinger, navne eller medicinoplysninger i feltet. Telefonen
  beregner prognosen. Serveren modtager ingen sensorserie fra appen.

### Samlet måltid og rettelser i version 2

Et godkendt `{"question":"ping"}` med `X-Meal-Products: 1`,
`X-Meal-Lookup: 1` og `X-Meal-Version: 2` skal give alle tre headere
retur. Kun da understøtter serveren samlede måltider og rettelser.
Uden den sidste header kan en ny klient fortsætte med det ældre format.
Et foto i version 2 kræver også `X-Meal-Estimates: 1` og
`X-Meal-Portions: 1`. Et nyt foto må aldrig sendes automatisk efter en fejl.

- Svaret har `mealVersion: 2`, `isolated` og `items` med 0–8 varer. Hver
  vare har et serverdannet `id` (UUID med små bogstaver) og enten `food`
  med portionsfelterne ovenfor eller `product`. Bevar id’et i kladden.
  Kun én hel, fritliggende madvare kan give `isolated: true`. Modellen
  instrueres i at udelade trykte billeder og undgå overlap. To ens fysiske
  pakker kan få hver sit id og dele ét opslag. Løse dubletter og åbenlyst
  overlap mellem en ret og dens ingredienser afvises. Serveren kan ikke
  efterprøve antallet på fotoet uafhængigt af modellen.
- `product.panel` er `readable`, `unclear`, `absent` eller `unknownVariant`.
  `carbsPer100` kræver en tydelig deklaration eller et kontrolleret opslag
  med kildelink. `estimatedCarbsPer100` er et særskilt foreløbigt AI-skøn
  uden synlig deklaration, pr. 100 af samme enhed. Manglende tal er `null`.
  Ved variant-, størrelses- eller enhedskonflikt fjernes skønnet.
  `consumedAmount` må kun foreslås for en synlig serveret portion. `amount`
  beskriver pakkens størrelse. Brugeren godkender selv portionen i appen.
- `food.stock` markerer mad til flere eller et forråd. Det fjerner
  automatisk vægt og antal fra forslaget. På en vare angiver det valgfrie
  `product.serving.kind`, om der er tale om en enkeltportion (`single`),
  en delt pakning (`multiple`), en lille mængde fra en større beholder
  (`dispense`) eller et tvivlstilfælde (`unclear`). En foreslået
  `serving.amount` har samme enhed som pakken. Den er aldrig en vejning.
  `serving.packageCount` kræver et selvstændigt dokumenteret stykantal.
  Model og klient skal holde spist mængde, tabel og pakning adskilt.
  En konflikt markeret med `checkNutrition` kræver kontrol før brug.
- I version 2 kan to forskellige pakker få hvert sit betalte vareopslag
  parallelt. Identiske pakker deler ét opslag og beholder hver sin portion.
  Et match eller en konflikt i producentindekset udløser intet netopslag.
  `MEAL_PUBLIC_BRANDS` kan udvide listen med offentligt kontrollerede
  mærker adskilt af komma. Det giver ingen tillid til nye domæner.
  En vare uden skøn prioriteres. Kun et offentligt mærke og en fuld
  variant fra det filtrerede ordforråd kan søges. Hvis navnet indeholder
  ukendte ord, beholdes det uden søgning. Der fjernes ingen variantord.
  Ved flere forskellige varer kan en anden linje derfor kræve et skøn
  eller en afklaring. Et afbrudt opslag kan give en engangskode til
  genforsøg, også når der allerede er et skøn eller andre linjer.

### Valg af billedmodel og producentdata på Node-serveren

I version 2 kan serverens ejer vælge billedmodel med `MEAL_PHOTO_MODEL`.
Uden et genkendt valg bruges `gpt-5.4-mini`. Den lokale kandidat bruger
`gpt-6.2-sol` direkte på ét foto. Der sker intet automatisk genforsøg.
En separat indstilling, `MEAL_LOOKUP_MODEL`, gælder kun et tilladt opslag
med utilstrækkelig mængde, enhed eller næringsskøn. Den ændrer modellen
før det enkelte tekstopslag. Hverken personlige portioner eller selve fotoet
går til websøgning. Kør en isoleret prøve før valg af en ny model.

Et lokalt indeks kan dække flere varer i samme billede. Det sammenligner
også titler, der er for specifikke til websøgning. Det bruger samme krav
til producent, produktidentitet, marked, række, kolonne og enhed. Ved
modstrid om variant, størrelse eller enhed bruges intet næringsskøn.
En tydelig etiket, der afviger mere end 0,5 g pr. 100 fra en matchet
tabel, skal afklares. Afviger et AI-skøn fra tabellen med mere end både
4 g pr. 100 og 35 % af tabellens værdi, kræves aktiv kontrol af tabellen.
Disse grænser styrer kun præsentationen af maddata.

Forbered indekset på en separat maskine uden adgangsnøgler. Brug én
gennemgået, offentlig dansk produktside pr. linje. Brug aldrig adresser
fra brugerinput eller en model. Brug samme `MEAL_MANUFACTURERS` ved
opbygning og kørsel. Filnavnet til resultatet skal være nyt.

```sh
node scripts/assistant/producer-catalog.mjs public.urls public-next.json
```

Læs de ændrede poster og kontrollér kilde, variant, emballage, antal
og tal mod siden. Ved fejl beholdes sidste kontrollerede fil uændret.
Montér den godkendte JSON-fil skrivebeskyttet. Angiv dens absolutte sti
i `MEAL_CATALOG_FILE`. Filen læses ved start. Den må højst fylde 2 MB
og indeholde 2.000 poster. Starten afvises ved en ugyldig fil. Efter
syv døgn bruges indekset ikke længere. Genopbyg og gennemgå filen før
udløb. Undlad at opdatere tidsstemplet på gamle data. Uden indeks eller
ved udløb gælder den sædvanlige kontrollerede vej med højst to forskellige webopslag i version 2.
Et domæneskift alene kan aldrig aktivere ny adgang til billeder.

### Pakkestørrelse, reference og portion

Et deklareret tal pr. 100 ligger i `carbsPer100`. En anden præcist
angivet reference kan i version 2 bæres af `basis`. Eksemplet viser
udvalgte felter, når en person drikker en halv flaske. Den spiste eller
drukne mængde vælges i appen, medmindre der er en selvstændigt synlig
serveret portion i billedet.

```json
{
  "amount": 330, "unit": "ml", "carbsPer100": null,
  "basis": {"carbs": 12, "amount": 330, "unit": "ml"},
  "consumedAmount": 165
}
```

Her giver `12 × 165 / 330` præcis 6 g. De to næringsfelter udelukker
hinanden. Pakkestørrelsen følger aldrig automatisk af en portionskolonne.
Manglende størrelse i kilden kan kombineres med en sikker størrelse
på pakken, når enhed og identitet stemmer. En størrelse, der kun er
fundet online, giver `sizeMissing`. Uden nogen størrelse kan et
næringsgrundlag stadig være brugbart, når brugeren vælger en mængde.
Et skøn bliver ved med at være et skøn efter godkendelse.

### Rettelser og forespørgsler

Efter særskilt samtykke kan brugeren rette kladden uden nyt foto.
Send samme tre headere som ved ping. Eksemplet viser hele beskeden.

```json
{
  "correction": "Jeg drikker kun halvdelen af juicen.",
  "items": [
    {"id":"bcf06711-c286-4700-a98d-d90f7a8ec81d","name":"Rundstykke","unit":"g"},
    {"id":"6f9c4a0f-3256-4f34-a53a-ee52ba0a2be1","name":"Æblejuice","unit":"ml"}
  ]
}
```

Rettelsen må fylde 300 UTF-8-byte. Send 1–8 varer med navn, id og enhed
(`g`, `ml` eller `portion`). Undlad personoplysninger og helbredsdata.
Modellen ser rettelsen, navne, enheder og rækkenumre. Den får ingen
id’er, fotos, værktøjer eller målinger. Der søges ikke på nettet.
Svaret har `mealVersion: 2` og én `change` med den valgte vares `id`,
`action`, `value`, `unit` og `name`. Ubrugte felter er `null`.
Handlingerne er `set` i varens enhed, `scale` som faktor af aktuel portion,
`remove`, `variant` med et nyt varenavn eller `clarify` ved tvivl.
Appen skal kontrollere den aktuelle kladde og mængden, hente nyt
næringsgrundlag ved variantskift og regne totalen lokalt.

En rettet variant kan få sit eget opslag. Det kræver samtykke og
version 2 med samme tre headere som ved ping. Eksemplet er en hel
forespørgsel. Mængde og enhed kan udelades, hvis de ikke kendes.

```json
{"productLookup":{"name":"Barebells Milkshake Vanilje","amount":330,"unit":"ml"}}
```

Her modtager websøgningen kun det kontrollerede, offentlige varenavn
og eventuelt pakkemængde og enhed. Friteksten, stregkoden, billedet,
kladdens øvrige varer og behandlingsoplysninger indgår aldrig i søgningen.
Svaret gælder en enkelt vare i det nye svarformat. Appen skal kontrollere,
at den oprindelige linje og kladde stadig er aktuelle. Et svar må aldrig
tilføjes som en ekstra vare. Et særskilt kald til tekstfortolkning, et
variantopslag eller et manuelt genforsøg kan hver koste API-forbrug.
En lokal rettelse af mængden behøver ingen af dem. Ping er gratis for
modelkald og tæller med i serverens egen grænse for forespørgsler.

### Udvidet vareopslag

En opdatering af appen installerer ikke serverkoden. Kontrollér serverens
understøttelse med et godkendt `ping` med `X-Meal-Products: 1` og
`X-Meal-Lookup: 1`. Begge skal komme retur som svarheadere. Et foto
kræver også `X-Meal-Portions: 1`. Uden det nye tilvalg bevares den
hidtidige svarform, og der bruges kun producentopslag.

Ved et opslag foretrækker serveren producenten og kontrollerer mærket
mod en kort liste over tilladte domæner. Den udvidede version må
derudover foreslå en dansk vareside hos Prej. `sourceKind` er da
`retailer` og ellers `manufacturer`. `sourceURL` skal kunne genfindes
i søgeresultatet eller et citat. Serveren kræver en aflæst række for
samlet kulhydrat, som passer med tallet. Den henter aldrig en adresse,
modellen selv angiver. Både rækken og enheden er aflæst af modellen.
Kontrollen er derfor ingen uafhængig bekræftelse af indholdet på siden.
Ved modstrid mellem gram og milliliter skal forslaget afvises.

I version 2 kræves også `sourceMarket` med værdien `DK`, kildens
`sourceName`, en talangivelse i `sourceColumn` og den samlede
`carbohydrateRow` fra den valgte kolonne. Serveren kontrollerer værdierne
og returnerer dem i ensartet dansk format. Har tabellen forskellige
kolonner i g og ml, skal én kolonne passe til pakkens enhed. Serveren
omregner aldrig g til ml. Et gyldigt GTIN kan sammenlignes med kildens
kode. Mærke, type, smag og sukkerangivelse kontrolleres hver for sig.
Ordstilling, mellemrum og kendte oversættelser kan variere. Uden tilsat
sukker kan mangle i en titel. Sukkerfri og almindelig holdes adskilt.

En administrator kan udvide producentlisten på serveren med
`MEAL_MANUFACTURERS`. Angiv kun verificerede offentlige producentdomæner
adskilt med komma, uden protokol, sti eller `www.`. For nye producenter
skal domænet svare til mærket på 2–24 ASCII-bogstaver efterfulgt af
`.dk`, `.com` eller `.eu`. Det kontrolleres også i den nye app.
Ved et dansk navn med æ, ø eller å kan en administrator godkende den
trykte stavemåde sammen med et nyt .dk-domæne, fx `fjoerd.dk:fjørd`.
Domænet skal svare præcist til navnet med ae, oe eller aa. For .com og
.eu kræves en dansk sti med `/dk/da/` eller `/da-dk/`.
Godkendelsen gives i driftskonfigurationen. Et navn fra modellen kan
aldrig udvide listen. Nye smagsord kan kræve udvidelse af serverens
offentlige ordforråd. Kontrollér altid en positiv og en forvekslelig
variant med simulerede kilder før ændringen tages i brug.

Det valgfrie felt `product.lookupReason` forklarer, hvad der mangler.

| Kode | Betydning |
|---|---|
| `noSource` | Der mangler en brugbar kilde. |
| `notSearched` | Der blev ikke søgt efter denne vare i version 2. |
| `sourceRejected` | Det foreslåede kildesvar i version 2 bestod ikke kontrollen. |
| `unknownVariant`, `unclear` | Varianten eller deklarationen kunne ikke fastslås. |
| `variantConflict`, `sizeConflict`, `unitConflict` | Der er modstridende oplysninger. Kilden bidrager ingen næringstal. |
| `sizeMissing` | Hvis forsiden mangler størrelse, kan kildens størrelse foreslås til bekræftelse. Uden nogen kendt størrelse må brugeren angive mængden. |
| `technical` | Det separate opslag fejlede. Kun ved en midlertidig fejl kan der følge et engangsfelt med. |

Ved en midlertidig fejl kan brugeren gentage selve opslaget én gang med
`{"lookupToken":"…"}` som hele beskeden og ovenstående tre headere.
Det er et nyt betalt opslag. Der sendes intet nyt billede. En tilfældig
kode på 64 små hextegn giver kun adgang til det oprindelige filtrerede
varenavn og eventuelt størrelse og enhed. Serveren kan opbevare en
valideret produktstregkode til sammenligning ved genforsøget. Koden til
genforsøg forbruges før kaldet og kan aldrig genanvendes. Der udstedes ingen ny kode ved endnu en fejl.
Serveren gemmer højst 32 sådanne opslag i proceshukommelsen i op til
tre minutter. En brugt eller udløbet kode giver HTTP 410 uden netopslag.
Det samme gælder ved tab af tilstand efter en genstart, eller hvis en
Worker sender næste anmodning til en anden instans. Et genforsøg i
version 2 gentager kun opslaget for den tilhørende vare. Der er ingen
automatisk gentagelse. Andre kald kan koste igen ved genafsendelse.
`X-Meal-Request-ID` er kun en fejlfindingsreference.

Tjenesten sender det valgte indhold via den valgte server til OpenAI med
`store: false`. Den skriver ingen egne logs. [OpenAIs datakontrol](https://developers.openai.com/api/docs/guides/your-data)
beskriver blandt andet, at misbrugslogs normalt kan opbevares i op til
30 dage. Afbryd forbindelsen ved at fjerne adgangen i appen og tilbagekalde
nøglerne i de to tjenester.

## Sammenlign madmodeller lokalt

Brug fx 20 forskellige vejede testmåltider i forskelligt lys. Afprøv alle
modeller på samme foto af hver portion med samme indstillinger. Skift den
model, der prøves først, fra gang til gang. Hold forsøgene adskilt fra
rigtige måltider og behandlinger. Gem kun anonyme tal uden for Git og
synkroniserede mapper. Undlad fotos, navne, tider på dagen og helbredsdata.

Kør fra denne mappe. Programmet læser JSON fra standardinput og skriver
kun en samlet rapport. Det foretager ingen netværkskald og skifter ingen model.

```sh
node --test test-compare-meals.mjs
node compare-meals.mjs < /privat/forsoeg.json
```

Her er én opdigtet række til at vise formatet.

```json
[
  {"plate":1,"light":"day","referenceG":20,"items":2,"results":{
    "A":{"estimateG":19,"missed":0,"corrections":1,"ms":2100},
    "B":{"estimateG":16,"missed":1,"corrections":2,"ms":1500}
  }}
]
```

- Brug ét fortløbende tallerkennummer og én række pr. foto og lysforhold
  (`day`, `indoor`, `dim` eller `mixed`). Samme tallerken skal have samme
  reference og antal varer ved nyt lys. Brug samme modelbogstaver A–Z hver gang.
- `referenceG` er gram **kulhydrat** beregnet fra vejede spiselige mængder
  og kendt næringsindhold. `estimateG` er kladdens kulhydrat før rettelser.
  Angiv antal forskellige varer, antal oversete varer, antal nødvendige
  rettelser og millisekunder fra udløser til kladden kan redigeres.
- Ved manglende svar skal målingen erstattes af fx `{"error":"timeout"}`.
  Andre gyldige fejl er `network`, `empty` og `invalid`. Brug aldrig nul
  for et manglende skøn. Medtag kun pris, hvis `costUSD` kendes for
  hvert forsøg, også ved fejl.

`paired` tæller fotos, hvor alle modeller gav en brugbar kladde. Kun disse
indgår i den gennemsnitlige absolutte fejl i gram (`maeG`), samlede antal
oversete varer og rettelser samt median og p90 i millisekunder. P90 er
tiden på pladsen 0,9 gange antallet rundet op i den sorterede liste.
Fejl og samlet pris dækker alle forsøg. Ved fejl eller kun én slags lys
er `best` tom. Ellers prioriteres laveste gramfejl, færrest oversete varer,
færrest rettelser, laveste median, laveste p90 og til sidst laveste pris.
Lige resultater deles om førstepladsen. Resultatet gælder kun de prøvede fotos.

### Sammenlign 4420 med Madfoto v2

Brug A for 4420 og B for den nye version. Kontrollér både klient og server
før begge gennemløb. Brug de samme 20 eller flere vejede måltider på en
fysisk iPhone og prøv dem i forskelligt lys. Medtag genkøb, ukendte varer,
almindelige og sukkerfri varianter, mad sammen med drikke og forskelle på
g og ml. Afprøv også annullering, godkendelse, en åben kladde og et sent svar.
Hold telefonens indstillinger, lys og portion ens for hvert par.

Tilføj `wrongVariants` og `extraPhotos` til alle resultater i denne prøve,
også fejl. Begge er antal. Eksempel på en afbrudt prøve efter ét ekstra foto
er `{"error":"timeout","wrongVariants":0,"extraPhotos":1}`. Begge tal
summeres over alle forsøg. Med de to felter kræver `best` mindst 20 forskellige
måltider, flere lysforhold og svar i alle forsøg. Kun løsninger, der er mindst
lige så gode på alle sammenlignede mål for fejl, trin og tid, kan vælges.
Ellers står `best` tom. Sammenlign også de enkelte målinger.

### Kontrol af modelsvaret i Madfoto v2

Billedanalysen leverer den synlige nettomængde og grundlaget for et skøn
hver for sig. Et antal styk, et proteinindhold eller en typisk størrelse
kan ikke alene bekræfte en vægt. Serveren kontrollerer den aflæste
talenhed og sender hverken etiketudsnit eller teksten i `printedNet`
til websøgning. En gentaget værdi uden synlig næringstabel kan højst
blive til et skøn. En uklar variant kræver afklaring.

Produktopslaget leverer par af kolonneoverskrift og samlet kulhydrat.
Ved flere kolonner prioriteres en udtrykkelig værdi for pakkens størrelse
i den rigtige enhed, derefter pr. 100 i samme enhed. Forskellige enheder
bruges aldrig til at omregne hinanden. Mangler pakningsmængden i opslaget,
kan en kolonne stadig bruges med en tilsvarende enhed fra forsiden.
Ved modstrid mellem værdier i samme enhed afvises tabellen.
Tilføjelserne til version 2 er valgfrie. Både modellens aflæsning og et
indeks kan være forkerte, selv når enheder og kilder består kontrollen.

Afprøv på adskilte, offentlige billeder. Tæl svar med hel eller halv
pakke, forslag med nødvendig manuel mængde og uafklarede varer hver for
sig. Opgør prisen efter API-forbrug inklusive søgekald og skeln mellem
udbyderens svartid og tiden på telefonen. Sammenlign kun med en kilde
i samme enhed. Et opskriftsfoto uden vejet portion kan ikke fastslå
fejlen i den samlede kulhydratmængde.
