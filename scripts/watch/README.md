# Valgfri deling fra Apple Watch

På iPhone vælges Enheder → den aktive Libre 2/2+ → Del målinger fra uret.
Kontrollér værten i dialogen. Den private forbindelse skal allerede være sat
op på telefonen. Åbn begge opdaterede apps ved siden af hinanden, og vælg
»Tag uret med«. Afvent en frisk direkte måling og kontrollér alarmstatus.
Ved offline overtagelse kan telefonen mangle besked om skiftet indtil næste
kontakt. Serveren kan aldrig give en enhed ret til at overtage sensoren.

Under urdrift sendes kun nyligt godkendt glukose, tidspunkt og et aftryk af
sessions-id'et. Et forsøg kræver gyldig skriveradgang og højst ét forsøg
pr. 55 sekunder i samme session. Der er ingen timer til genforsøg på uret.
WatchConnectivity leverer fortsat historikken via den eksisterende kø.
Serveren gemmer seneste prøve i hukommelsen i højst 15 minutter. En separat
visning på Hjem henter ved åbning og ca. hvert 45. sekund, mens Hjem er aktiv
og telefonen har kvitteret for, at uret har sensoren. Visningen accepterer
kun den aktuelle session, prøver efter overdragelsen og højst tre minutters
alder. Oplysningen indgår aldrig i behandlinger, alarmer, prognoser, beregning,
Nightscout eller Sundhed. Ingen push, baggrundsgaranti eller fjernstyring.

## Drift

Kør Node 20+ og kontrollér med `node --test scripts/watch/status.test.mjs`.
Kør tjenesten uden root eller udgående net på et internt net bag HTTPS.
Videresend kun den præcise sti `/v1/watch` til port 8788 med overskrevet
`X-Forwarded-Proto: https` efter TLS, maks. 512 byte, ingen log eller cache.
Montér en privat skrivbar mappe på `/state` og en skrivebeskyttet fil på
`/run/invite`. Filen indeholder SHA-256 i hex af invitationskoden. Koden
dannes som hex af HMAC-SHA256 på teksten `xdrip-watch-v1` med den private
forbindelseskode som UTF-8-nøgle. Kun telefonen og den lokale klargøring
kender forbindelseskoden. Tjenesten modtager aldrig kode til mad eller AI.

POST med invitationen erstatter det tidligere nøglepar for denne enkeltbruger.
Kun hash af læse- og skrivenøgler gemmes. Uret får kun skrivenøglen i en direkte
besked fra telefonen. HEAD kontrollerer tilbagekaldelse inden PUT. GET kræver
læsenøglen. DELETE med læsenøgle eller invitation fjerner adgang og seneste
måling. Vent på bekræftelse ved stop. Et allerede påbegyndt forsøg kan stadig
nå serveren, som genkontrollerer adgangen, inden den gemmer noget. En ny måling
erstatter en ældre. Telefonens normale behandlinger fortsætter uafhængigt.
