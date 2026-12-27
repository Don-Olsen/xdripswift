# Privat forbindelse til Madfoto og Prognose

Forbindelsen er beregnet til én bruger. Vælg enten din egen server eller
en Cloudflare Worker. Koden opretter ingen konto, nøgler eller abonnementer.

## Kontrollér lokalt

Kør i denne mappe med Node 22 eller nyere. Testene bruger kun lokal
trafik og simulerede OpenAI-svar. De kræver ingen nøgler.

```sh
node --check relay.mjs
node --check server.mjs
node --test test-relay.mjs test-server.mjs
```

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
   `X-Meal-Lookup` og `X-Meal-Request-ID`.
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
Én JSON-egenskab er tilladt i en besked på højst 1.000.100 byte.

- `image` er én standard-base64-kodet JPEG på højst 750.000 byte efter
  afkodning. Fjern metadata og beskær billedet på telefonen. Serveren
  kontrollerer base64 og JPEG-markører uden at afkode billedpunkter.
  Svaret har `foods` med 0–8 elementer samt `isolated` som boolesk værdi.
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

Ved forskellig stavning følger kildens varenavn med som `sourceName`.
Bogstavstørrelse, mellemrum og kendte danske sammensætninger kan variere.
Multifrugtjuice og multifrugtdrik er kun et muligt match. Navnet alene
godkender ingen vare. Portionsvalget sker altid i appen.

Det valgfrie felt `product.lookupReason` forklarer, hvad der mangler.

| Kode | Betydning |
|---|---|
| `noSource` | Der mangler en brugbar kilde. |
| `unknownVariant`, `unclear` | Varianten eller deklarationen kunne ikke fastslås. |
| `variantConflict`, `sizeConflict`, `unitConflict` | Der er modstridende oplysninger. Kilden bidrager ingen næringstal. |
| `sizeMissing` | Hvis forsiden mangler størrelse, kan kildens størrelse foreslås til bekræftelse. Hvis kilden mangler størrelse, udelades dens næringstal. |
| `technical` | Det separate opslag fejlede. Kun ved en midlertidig fejl kan der følge et engangsfelt med. |

Ved en midlertidig fejl kan brugeren gentage selve opslaget én gang med
`{"lookupToken":"…"}` som hele beskeden og ovenstående tre headere.
Det er et nyt betalt opslag. Der sendes intet nyt billede. En tilfældig
kode på 64 små hextegn giver kun adgang til det oprindelige filtrerede
varenavn og eventuelt størrelse og enhed. Koden bruges før kaldet og kan
aldrig genanvendes. Der udstedes ingen ny kode ved endnu en fejl.
Serveren gemmer højst 32 sådanne opslag i proceshukommelsen i op til
tre minutter. En brugt eller udløbet kode giver HTTP 410 uden netopslag.
Det samme gælder ved tab af tilstand efter en genstart, eller hvis en
Worker sender næste anmodning til en anden instans. Ingen automatisk gentagelse.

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
