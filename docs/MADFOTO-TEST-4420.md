# Madfoto efter 4420 · kontrol 28. og 29. december 2026

**Status 28. december** · Første prøve foregik lokalt. Se sidste afsnit
for den efterfølgende serveropdatering. Ingen registrering eller insulindosis
indgår i brugerprøven. Første afsnit nedenfor beskriver offentlige billeder.
De efterfølgende funktionstest bruger syntetiske data.

## Offentlige billeder og sammenligning af modeller

Tre modeller fik de samme 83 billedfiler. Der var 33 kendte billeder, 20
nye emballager og 30 nye vejede retter fra
[Nutrition5k](https://github.com/google-research-datasets/Nutrition5k).
Filer, testregler og facit blev fastlagt før kald på de 50 nye fotos.
Model, server og Swift blev vurderet hver for sig. Nye modelkald brugte
ingen private fotos. Hver model fik samme instruktion og skema. To
kontrolserier på de 33 gamle billeder brugte den gamle instruktion.
Der blev kørt 315 svar gennem HTTP-serveren og iOS-simulatoren. Det
omfatter tidligere gemte modelsvar. Der blev afprøvet overførsel til
en redigerbar kladde, afvisning af samme overførsel to gange og
genåbning fra dagbogens datastruktur ved 171 komplette positive svar.

### Hvad der tæller

Et hurtigt svar kræver kun et portionsvalg eller en tydelig godkendelse
efter kamera og udløser. En godkendt emballage kræver også korrekt
vare, variant, kilde, kolonne, enhed, kendt størrelse ved oplyst mål og
en brugbar portion. En foreslået servering er ikke en måling af indtaget.
En ret kræver alle vurderede synlige ingredienser, ingen identificerede
fejltilføjelser og højst 5 g afvigelse i kulhydrat. Grænsen er kun et
testkriterium. Et manglende svar tæller som en mislykket prøve.

| Model på de 50 nye billeder | Uden ekstra spørgsmål | Emballage i mål | Vejede retter i mål | Oversete dele af 59 | Median for billedkald |
|---|---:|---:|---:|---:|---:|
| GPT-5.4 mini | 25 | 7/20 | 8/30 | 15 | 1,76 s |
| GPT-6.1 Terra | 38 | 14/20 | 8/30 | 9 | 2,66 s |
| GPT-6.2 Sol | 42 | 14/20 | 12/30 | 8 | 2,43 s |

Tabellen viser den rettede klient og server. Med den version, vi gemte
før målingen, bestod 14/50 med mini, 16/50 med Terra og 20/50 med Sol.
Rettelserne blev målt på de samme billeder. De 16 opskriftsbilleder blandt de tidligere 33 har
ingen vejet portionsvægt og indgår ikke i præcisionsmålet.

Sol gav i alt 26 tal for de 30 vejede retter. De absolutte fejl havde
median 2,80 g, gennemsnit 6,80 g og maksimum 28,65 g. Syv afveg over
10 g. På de samme 22 retter med svar fra både Terra og Sol var den
gennemsnitlige absolutte fejl 6,60 og 6,67 g. Sol blev valgt til den
lokale kandidat for flere komplette svar og færre oversete dele.
Et tænkt skift fra Terra til Sol ved usikkerhed gav 24/50 med 70
billedkald. Appen gensender ikke automatisk et foto.

Vægtene i Nutrition5k er målte. Kulhydraterne er beregnede og kan
medregne fibre. De er ikke direkte sammenlignelige med alle danske
tabeller. Et billede af en tallerken kan ikke dokumentere præcis vægt.
Ingen af de 30 eksterne dybdebilleder opfyldte kvalitetskravene i
appens volumenfunktion ved de afprøvede brændvidder. Det afgør ikke,
hvordan LiDAR virker på en fysisk iPhone.

### Opslag og portioner

Ved de gamle 13 webopslag blev tre producenttabeller accepteret. Med
de samme lagrede svar og en mere præcis fortolkning blev fem accepteret.
Suppleret med de kontrollerede produktsider blev 11 af de 13 dækket.
Der var i alt 233 brugbare sider fra otte domæner. Det er en måling af
den samlede løsning på kendte producenter. Det er ikke en ny måling af
søgning på det åbne web. Når der manglede et nyt webresultat, blev en
utilgængelig søgning simuleret. Med Sol var dette nødvendigt på tre af
83 billeder. Den resterende præcision ved nye producenter skal prøves.

En ekstra prøve brugte hver af de 395 titelposter fra de 233 sider
som simuleret læsning af en forside. Ti navne med skråstreg mellem
ord gav en teknisk fejl. Efter ensretning blev 390 godkendt, mens fem
med både g og ml i tabellen og ingen oplyst enhed krævede afklaring.
To navne blev udeladt, da fedtprocenten i produktnavnet og fedt pr.
100 g i tabellen afveg. Det må ikke skabe en ny variant.
Ingen af 395 konstruerede modstridende tabeller gav en godkendt værdi.
Dette er en prøve af navne og kildekontrol, ikke flere billedkald.
Hvis et produkts side mangler, kan samme navn i en anden størrelse
stadig give et størrelsesforslag. Det kræver et aktivt valg. Ved flere
forskellige næringsgrundlag og ukendt størrelse skal brugeren afklare.

Salgspakker, portioner, viste mængder og næringsgrundlag er adskilt.
Syv gamle forslag brugte hele flerportionspakken. Den nye prøve havde
ingen af disse syv. Ved store forskelle fra sammenlignelige vejninger
vises begge valg. Brugeren skal fortsat aktivt godkende et skøn.
Ved genåbning skal kilde, skønsmarkering og pakning følge maden.

I en særskilt prøve modsagde modellens felt for synlig mængde dens
angivelse af en delt pakke. Det kunne sætte alle 480 g i en kladde,
selv om portionsforslaget var 15 g. Nu beder appen om mængden og
bevarer de andre ingredienser. Af 960 konstruerede kombinationer på
serveren blev 269 modstridende mængder stoppet, og 691 forenelige
mængder blev bevaret. De 960 er grænseprøver, ikke yderligere fotos.
Swift blev prøvet med et ældre svar samt med en uafklaret kildekonflikt
om nul. En nulvare kan først vises som bekræftet efter den kontrol.
Insulinberegning, dosisregler og sensorer er ikke en del af modeltesten.

Afprøv før frigivelse fysiske kameraer med og uden dybde, delvist fyldte
beholdere, flere portionsstørrelser, lys, VoiceOver og reel tid fra
udløser til svar. De angivne tider er for API-kaldet til billedmodellen.
Ingen fysisk telefon eller almindelig ChatGPT-samtale er målt her.

## Hvad man skal kunne fra Hjem

Med kameraadgang, tilvalgt automatisk genkendelse og vareopslag, en
understøttet server og en tom kladde er den korte vej for en entydig flaske
**Kamera → Tag billede → Hel eller Halv**. Man ser navn, tal, størrelse og kilde
før valget. Sidste tryk åbner en redigerbar kladde med tomt insulinfelt.

På en konstrueret forside uden stregkode læste Vision teksten. Swift modtog
et svar fra den lokale HTTP-test med simuleret model. I prøven gav 12 g pr.
330 ml præcis 6 g for en halv. Kladden kunne genåbnes fra dagbogens
datastruktur, ændres til 330 ml og tilbage til halv, derefter til 200 ml
med 7,27 g. Et skift til vanilje fjernede det gamle grundlag. Det tidligere
chokoladesvar blev afvist, og et nyt vaniljesvar kunne bruges.

Den [danske tabel for chokoladevarianten](https://barebells.dk/products/milkshake-chocolate)
er et eksempel på, hvorfor kolonnen er afgørende. En værdi pr. 100 **g**
må ikke læses som en værdi pr. 100 **ml**. Produktnavne, mængder og øvrige
smagsvarianter i prøvesvarene er testdata.

I 4420 kunne flaskesvaret uden en pr. 100-værdi ikke afsluttes med
portionsvalget. Efter billedet manglede stadig et næringstal fra en
etiket eller manuel indtastning. Nu er der **ingen ekstra spørgsmål**
om den entydige flaske og **ét valg** efter billedet. En rent netbaseret
pakkestørrelse vises som forslag. Ved tvivl om varianten skal den afklares.
De tre tryk er udledt af skærmene, handlingerne og overførselstesten.
Det tidligere forløb havde intet entydigt antal tryk til en gyldig kladde.
En fysisk tidsmåling og en gennemført serie af skærmtryk mangler.

## Før og efter

Udgangspunktet er Git-tag `testflight-7.1.1-4420` på `7acc63aa`, derefter
`068d7fd3` og de allerede igangværende lokale ændringer til Madfoto.
Alle seks resultatfiler i testpakken blev genskabt byte for byte. De
historiske prøver omfatter bl.a. 125 serverscenarier og 65 HTTP-kald.
Der er overlap, og de 51 portionsscenarier er en selvstændig Python-model.
De fire foreslåede Swift-test er tilpasset de rigtige typer. Før rettelserne
gav en første kørsel med de nye XCTest 15 fejludslag, herunder flere
kontroller af samme årsag. Direkte regning med FoodBasis virkede allerede.

| Kontrol | Før | Efter |
|---|---|---|
| To sprog for »uden tilsat sukker« | 2 fejlagtige konflikter | 0 |
| Jordbær og vanilje på to sprog mod chokolade | 2 af 4 modstridende smage overset | Alle 4 afvist |
| 22 produktnavne fra testpakken | 14 nåede opslag | 19 nåede opslag |
| Sikker erklæring pr. 100 ml, kun forsiden har størrelse | Næringstal kunne gå tabt | Mængde og grundlag beholdes ved match |
| To forskellige varer på 125 ml, 7,3 og 11,5 g pr. 100 ml | Læg til afvist ved 23,51 mod 23,50 | Kladde og forhåndsvisning 23,50 g. Fortryd virker |
| Dagbogskopi af halv flaske | Størrelse og kildetype tabt | Begge bevaret uden stregkode eller tidligere dosis |

Ved de 22 navne blev en bevidst forkert producent brugt i den nye
opslagsprøve. Alle 19 søgeresultater blev afvist. Det er en prøve af
filter og match. Dækningen for rigtige mærker er ukendt. De tre
tilbageholdte navne indeholdt ekstra mængde, procent eller plustegn.
Nye producentdomæner kan tilføjes i serverens godkendte register. Det
begrænsede ordforråd beskytter mod at sende vilkårlig tekst til websøgning.

Pakkens 1.014 par med pr. 100 og 676 par med en ekstra reference på 330 ml
blev desuden kørt med de udtrukne Swift-funktioner for mængde, bidrag og
afrunding. Forskellen på 0,01 g fandtes i 87 og 69 par før, 0 og 0 efter.
Det er en talprøve. XCTest afprøver også den faktiske overførsel, herunder
tilføjelse, tilbageførsel, dublet, manuelle ændringer og tomt insulinfelt.

## Lokal serverprøve

Tiderne er medianer i millisekunder fra 11 gentagelser efter én opvarmning
pr. scenarie. De omfatter lokalt ping og HTTP-kald med simulerede modelsvar.
Der er ingen billedanalyse, ekstern søgning eller internetforsinkelse i
tiderne. De siger derfor intet om hvor hurtigt et rigtigt foto besvares.
Kald er antal simulerede modelforespørgsler pr. foto, inklusive opslag.

| Prøve | 4420 | Ny | Kald før → efter | Lokal ms før → efter |
|---|---|---|---:|---:|
| Flaske 330 ml | Intet grundlag | 12 g pr. 330 ml | 2 → 2 | 1,72 → 1,49 |
| Kun kilden har størrelsen | Intet grundlag | 12 g med foreslået størrelse | 2 → 2 | 1,05 → 1,24 |
| Anden variant med match | Intet grundlag | Nyt grundlag | 2 → 2 | 0,93 → 0,85 |
| Modstridende smag | Intet grundlag | Variant skal afklares | 2 → 2 | 0,94 → 1,06 |
| Delvist synligt rundstykke og drik | HTTP 502 | Begge bevaret, tjek synlig vægt | 1 → 2 | 1,14 → 1,38 |
| To ens pakker | Ingen linjer | To linjer, fælles opslag | 1 → 2 | 1,08 → 1,10 |
| Café latte med ekstra mellemrum | HTTP 502 | Én linje | 1 → 1 | 0,97 → 0,74 |
| Kilde med udtrykkeligt nul | Intet grundlag | 0 g kan afsluttes uden Bolus | 2 → 2 | 1,03 → 1,23 |
| Afbrudt opslag | Teknisk fejl | Teknisk fejl, ét valgfrit genforsøg uden foto | 2 → 2 | 0,91 → 1,04 |

Den gamle protokol kan kun beskrive pr. 100 i dette svar. Derfor svarer
prøvemodellen uden en kildeværdi på den gamle kontrakt. De forskellige
antal modelkald ved flere varer skyldes, at det ældre forløb gik i stå.
Der er højst ét automatisk ekstra opslag pr. foto. En efterfølgende
variantrettelse eller et valgt genforsøg kan koste endnu et kald.

## Kontrol på Mac

- 2.626 XCTest bestået, 296 Python-test bestået, 85 Node-test bestået.
  Begge simulatorbuilds bestod. De 15 tidligere udestående Python-test
  gav ingen fejl i den samlede Mac-kørsel.
- Alle otte kombinationer af klient, HTTP-adapter og serverlogik fra
  4420 og den nye arbejdsmappe blev afprøvet. Der blev desuden kørt
  en separat overgangsprøve med serverfilerne fra 4418 og de samme to
  klienter. De reelle Swift-afkodere blev udtrukket og afprøvet på
  Mac med svarene fra den lokale server. Kun tre nye led giver v2.
  I flaskeeksemplet efterlod hvert andet forløb tallet uafklaret.
  XCTest anvender samme JSON efter udskiftning af variable id’er og koder.
- Visning på 320 × 680 punkter med normal og stor tilgængelighedstekst.
  Ved stor tekst rulles der til de nederste knapper. Testen kontrollerer
  knaptekster til VoiceOver, inklusive enheder og godkendelse af skøn.
  Oplæsning, fokus og tryk med VoiceOver kræver stadig en enhed.
- Uafklarede linjer spærrer totalen. Den delvist synlige portion blev
  ved at kræve kontrol efter fjernelse af drikken. En gentaget bekræftelse
  eller et sent svar må ikke ændre en anden kladde. Et AI-skøn er mærket
  og skal godkendes. LiDAR er valgfrit ved en egnet enkelt portion.

Kør fra den aktive projektmappe på Mac med det lokale 4420-tag.

```sh
node --test scripts/assistant/test-*.mjs scripts/watch/status.test.mjs
node scripts/assistant/check-meal-contract.mjs --swift --compare
scripts/local-build.sh release-test
```

## Seks mindre rettelser

| Område | Bekræftet problem og kontrol efter rettelsen |
|---|---|
| Hjem | Gårsdagens enkeltstående måltid vandt over en gentaget vane. Testen prioriterer nu det gentagne måltid. |
| Gendannelse | En ældre sikkerhedskopi overskrev lokale favoritter. Lokale ændringer og ekstra rækker overlever. Ved manglende tidsstempel foretrækkes den lokale udgave. |
| StandBy | Alder og natvisning var uens. 96 kombinationer dækker begge layout, kl. 22 og grænserne ved 7 og 20 minutter. |
| Apple Watch | Genaktivering overskrev sidevalget. Kun et nyt skift til uret udløser overtagelsesvisningen. |
| Nightscout | 401 og ubrugelige 200-svar kunne se vellykkede ud. Fejlen vises og flytter ikke seneste gyldige forbindelse. |
| Alarmtest | En test kunne ligne en reel sensorfejl. Testen mærkes, og status skelner mellem planlægning og levering. |

## Udgangspunkt før serverskiftet den 29. december

Begge aktive serverfilers SHA-256 matchede 4418. Ved godkendt ping i
containeren kom produktunderstøttelse tilbage, men hverken udvidet
opslag eller v2. Den tilsluttede iPhone havde 7.1.1 (4420). Den blev
ikke overskrevet. Der blev ikke sendt brugerfotos eller foretaget
betalte modelkald. Et modelaflæst udsnit af en tabel kan være forkert,
selv om kilde, variant, marked, række, kolonne og enhed passer.

Efter særskilt driftsgodkendelse følges [serverens vejledning](../scripts/assistant/README.md).
Gem den kørende container, konfiguration og begge kontrolsummer privat.
Prøv den samlede nye server isoleret og opdatér derefter begge filer som
én version før appen. Verificér kontrolsummer, 401 uden adgang, godkendt
ping via appens HTTPS-adresse, alle tre svarheadere og gammel klient.
Ved fejl gendannes den tidligere container med begge filer og konfiguration.
Tjek det gamle svarformat og kontrolsummer igen. Gensend ingen billeder.

En fysisk prøve skal omfatte samtykke, kamera med og uden dybde, vejet
mad, emballage, faktisk svartid, åbning af kladde med tre tryk,
VoiceOver og et afbrudt opslag. Stop i kladden før registrering. Kontrollér
også StandBy på låseskærmen, ursiden efter overtagelse og testnotifikation
på fysiske enheder. TestFlight kræver særskilt godkendelse.

## Afgrænset kontrol af to vareopslag, 29. december 2026

Før rettelsen kunne kun én af to forskellige pakker uden et katalogmatch
få et opslag. En ny test kontrollerer begge opslag, prioriteringen af
varer uden skøn og deling ved to ens pakker. Serverens liste over kendte
mærker kan udvides uden ny appversion. Kildekravene gælder stadig.

Otte kendte, offentlige fotos gav otte serversvar. Medianen var 2,88 s
fra testklienten. Beregnet API-forbrug var ca. 0,12 USD i alt. Prøven
omfattede to virkelige webopslag og et simuleret netudfald efter et
virkeligt billedkald. Ved udfaldet bevarede serveren et skøn og markerede
den tekniske fejl. En afvist kilde gav fortsat kun et skøn.
Producentdata gav 12 g pr. 330 ml for milkshaken. Rugbrødet havde ingen
kontrolvejning. Tomater blev vurderet til 105 g mod 64 g vejet.
Ananas og vandmelon blev begge fundet, men svaret gav 210 g i alt mod
284 g vejet. Disse to afvigelser er portionsfejl. Et HTTP-svar må ikke
tælles som et korrekt måltid. Stikprøven dokumenterer hverken højere
præcision generelt, LiDAR-effekt eller gennemført brug på en fysisk telefon.

## Serverskift 29. december 2026

Den tidligere version, konfigurationen og den fastlåste containerafbildning
er bevaret privat. Før skiftet blev begge versioner startet isoleret i
rækkefølgen gammel, ny, gammel. Efter skiftet matchede begge serverfiler
og det skrivebeskyttede producentindeks de kontrollerede filer. HTTPS
gav 401 uden gyldig adgang, 200 med adgang, `no-store` og de aftalte
funktioner for begge klienter. Forsøgsfunktionen til dybde var slået fra.
To offentlige fotos med rigtige modelkald bekræftede både det gamle og det
nye svarformat. Version 2 anvender Sol på fotoet. Et evt. webopslag får
kun kontrollerede produktfelter. Forny producentindekset inden 4. januar
2027 kl. 15.06 dansk tid. Efter syv dage springes indekset over.

Den separate fysiske prøve gav ikke to gyldige dybdemålinger til en
sammenligning. Den endelige app kræver fortsat kontrol på fysisk udstyr.
Der er ingen ændring i dosisberegning eller automatisk registrering.
