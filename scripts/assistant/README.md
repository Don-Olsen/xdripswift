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
   den valgfrie `X-Meal-Portions` i forespørgslen.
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
- `question` er et kort dansk spørgsmål på højst 300 UTF-8-byte.
  Svaret har kun `minutes` med 0, 30, 60 eller 120. Nul betyder intet
  sikkert opslag. Kun et snævert udvalg af prognosespørgsmål genkendes.
  Skriv ingen målinger, navne eller medicinoplysninger i feltet. Telefonen
  beregner prognosen. Serveren modtager ingen sensorserie fra appen.

Tjenesten sender det valgte indhold via den valgte server til OpenAI med
`store: false`. Den skriver ingen egne logs. [OpenAIs datakontrol](https://developers.openai.com/api/docs/guides/your-data)
beskriver blandt andet, at misbrugslogs normalt kan opbevares i op til
30 dage. Afbryd forbindelsen ved at fjerne adgangen i appen og tilbagekalde
nøglerne i de to tjenester.
