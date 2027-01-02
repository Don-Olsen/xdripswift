<!-- testflight-7.1.1-4426:start -->
### TestFlight 7.1.1 (4426)

- Kildecommit og tag: `72282c6b813fb72c4e7f8bee221f64839ebdf8bb` / `testflight-7.1.1-4426`.
- Tests: 2772/2772 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2027-01-02T13:57:34.000687+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/1aca42c6-82a5-4962-b5ff-476f81eef74d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4426:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Libre efter 4425 · 2. januar 2027

- Telefon og ur bruger samme pakkesamler. Kun rækkefølgen 20, 18 og 8 byte får op til otte sekunder fra første del. Almindelige pakker behandles straks. En påbegyndt pakke kan kort udskyde det eksisterende genforbindelsesforsøg uden at forny fristen. Delpakker ryddes ved afbrydelse. Modtagerskift og sensorskift beskytter også mod forsinket levering på hovedtråden.
- Enheder skelner mellem en aktiv Bluetooth-forbindelse og friske målinger fra den aktuelle sensor. Ved almindelig fornyelse beholder telefonen den tidligere tilladte frist for manglende måling, mens systemet behandler erstatningen. Ved afvisning genberegnes fristen én gang. Pause og overdragelse af alarmansvar har fortsat forrang.
- Fremtidige tidsstempler må ikke se aktuelle ud i Enheder, på appikonet eller i urets direkte forbindelsesstatus og må ikke udskyde varslet. Grænser, dosisberegning og validering af måledata er uændrede.
- Isoleret Swift-simulering med kunstige byte og forsinket levering gav 0 af 40 komplette pakker i 4425 og 40 af 40 på begge modtagere efter ændringen. Begge klarede 6.561 tidskombinationer og 12.000 simulerede forløb med 8.000 forventede komplette pakker i korrekt rækkefølge. Ved manglende del kom næste pakke frem i 168 af 168 forsøg. Simuleringen brugte kunstige pakke-id'er til at skelne mellem sammenblandede og komplette testdata.
- Åben fysisk kontrol på iPhone og ved direkte modtagelse på Apple Watch. Kontrollér målingernes alder under samtale med headset og bil parkeret, efter genforbindelse og ved overdragelse. Kontrollér varsler ved naturlige udfald. Simuleringerne siger intet sikkert om årsagen til radioforsinkelsen, faktisk modtagelse i baggrunden eller mærkbar alarm.
- Før versionsskiftet bestod 2.771 XCTest, 296 Python-test og 144 Node-test. Den sidste afgrænsning af en allerede godkendt pakkes levetid ved radioudfald har fået en ekstra test til den fulde kørsel på udgivelsens kildekode. SwiftUI gav sporadiske advarsler om rammestørrelse under test af måltidsark og ampulvisning. Begge test bestod. Kontrollér disse visninger på en fysisk enhed.

<!-- testflight-7.1.1-4425:start -->
### TestFlight 7.1.1 (4425)

- Kildecommit og tag: `747d1b4d4d0a2d195d10054c05ac3df52066a6c9` / `testflight-7.1.1-4425`.
- Tests: 2753/2753 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2027-01-02T11:22:58.399979+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/6372caf0-64bc-4505-9177-41badb793c38).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4425:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Måltidsro efter 4424 · 2. januar 2027

- Med koden fra 4424 og kunstige minutmålinger kunne vi genskabe, at forsinkede prognoser får Måltidsro til at slutte, når prognosegrundlaget er over 330 sekunder gammelt. Målinger kan fortsat ankomme til tiden. Forsinkelserne er observeret i baggrunden. Det er uvist, om iOS satte appen på pause.
- Ved start, genoptagelse og nye målinger under Måltidsro beder appen kortvarigt om baggrundstid til lagring og vurdering. Den frigiver anmodningen ved afslutning, systemudløb eller en lokal frist på otte sekunder. En nyere måling kan overhale en ældre under lagring. Appen springer da den forældede beregning over og prøver den nyeste måling. Ingen løbende timer mellem målingerne.
- Syv nye test dækker bl.a. gyldighedsgrænsen, en simuleret periode på 90 minutter, risiko for lavt blodsukker, afvisning og udløb af baggrundstid, fejl ved lagring og en ny måling under lagring. Alarmgrænser, prognosemodel, dosisberegning og sensorlogik er uændrede. En for gammel prognose afslutter fortsat Måltidsro.
- Lokal kontrol med isolerede data før versionsskiftet bestod med 2.749 XCTest på tidligere kode med de tre første test, derefter 2.753 XCTest på den rettede kode og 144 Node-test. Den nummererede version testes særskilt.
- Åben fysisk kontrol på iPhone ved et normalt måltid, hvor Måltidsro starter. Følg prognosernes aktualitet med låst skærm, det oprindelige sluttidspunkt og batteriforbruget. Simulatoren kan ikke afgøre, hvor meget tid iOS tildeler i praksis.

<!-- testflight-7.1.1-4424:start -->
### TestFlight 7.1.1 (4424)

- Kildecommit og tag: `66302822cacad534dffcc437b862c9fef644278c` / `testflight-7.1.1-4424`.
- Tests: 2746/2746 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2027-01-01T11:09:28.208975+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/44d98b1f-43ea-4adb-81ca-381b37928ca7).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4424:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Gennemgang efter 4423 · 1. januar 2027

- Tre fejl blev genskabt og rettet. En usikker gemning af basal kan ikke gentages med et ekstra tryk. Brugeren får besked om at kontrollere historikken. Ved overdragelse af en individuel pause af Lav er Meget lav fortsat aktiv. Ved en læsefejl viser maddagbogen en fejl og mulighed for at prøve igen, uden et gammelt tal eller en forkert total på 0 g.
- Appen beskytter også mod dobbelte bolus- og måltidsregistreringer og utilsigtet sletning. Ved et mistet svar fra Nightscout kontrolleres serveren før en eventuel gentagelse. Hvis serveren fortsat skjuler en allerede gemt post ved begge kontroller, kan dubletter på serveren ikke udelukkes. Køen til Sundhed kontrolleres igen ved en samtidig ændring under en tom læsning.
- Fælles alarmpause viser omfanget og bevarer individuelle frister. Måltidsro starter med valg af varighed. Ved annullering forbliver den slået fra. Alarmer kan prøves på telefon og ur hver for sig. Planlægning, levering og en mærkbar vibration skal vurderes hver for sig.
- Ampulpåmindelsen har to niveauer. En ekstra ampul i tasken ændrer hverken restmængden eller næste niveau. Insulin viser indtastningen først efter måling og advarsler. Kamera har sin egen knap. Madfoto viser portion og kulhydrat hver for sig og tillader nyt portionsvalg efter annullering. Hjem har en genvej til første sensor og skelner tomme perioder fra en aktuel måling. Siri skelner ukendt tendens fra stabil.
- Ingen ændringer i doseringsformler, insulinprofiler, alarmgrænser, kliniske modeller eller Bluetooth-protokol.

### Kontrol før versionsvalg

- 2.746 XCTest, 296 Python-kontroller og 144 Node-test bestod sammen med simulatorbuilds til iPhone og Watch. Otte kombinationer af klient, adapter og serverlogik blev afprøvet med simulerede svar. Test med isolerede SQLite-lagre omfattede gentagne tryk, fejl i begge gemmetrin og genåbning for basal, bolus og kulhydrat.
- Simulatorforløb omfattede opgradering fra 4423 med tom testdatabase, ny installation, stor tekst, mørk visning og afvist adgang til notifikationer. Urets simulator blev parret og appen startet. Ved portionsvalg efter annullering gav en halv flaske i en eksisterende kladde korrekt resultat ved både Erstat og Læg til. Ingen behandling blev gemt.
- Opdatér begge enheder før fysisk alarmtest. Et ur med 4423 kan gentage en almindelig Lav eller Høj ved en individuel pause på den nyere telefon. Fysisk overdragelse, oplevet vibration, ampulvarsler i daglig brug, batteri, Bluetooth, NFC, kamera, LiDAR og VoiceOver kræver kontrol på udstyret. Afprøv også synkronisering mod isolerede Sundhed- og Nightscout-miljøer.

<!-- testflight-7.1.1-4423:start -->
### TestFlight 7.1.1 (4423)

- Kildecommit og tag: `a2ca4188f01f647a0e3e7121a0ed4f7a2125a1d9` / `testflight-7.1.1-4423`.
- Tests: 2697/2697 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-30T10:56:04.586477+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/df0961d2-e4f1-4d0e-a17e-2a1df942b97b).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4423:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Gennemgang efter 4422 · 30. december 2026

- Alarmvalg samler Akut høj og hurtig stigning i samme besked, når begge er relevante. Meget lav og hurtigt fald følger samme princip. Kun medsendte tendenser deler leveringskvittering og gentagelsesfrist. Der er ingen ændringer i alarmgrænser, doseringsformler eller Bluetooth-modtagelse.
- Et tryk på en ældre uralarm kræver samme aktive forløb og alarmansvar. Ved udskiftning af fristen for manglende måling kontrollerer uret systemets kø, prøver igen op til to gange og viser fejl ved ubekræftet frist. Den tidligere frist kan være forældet, hvis systemet afviser erstatningen.
- Diskret viser alarmvej og kvittering. Der er adskilte prøver i Alarmer på iPhone og Libre på uret. Et systemaccepteret varsel dokumenterer hverken oplevet vibration eller levering. En valgt vibration kan anmodes i forgrunden uden ekstra prik oven i systemlyd i Diskret.
- Måltidsro afventer kun ved den konkrete prognosebesked om en ny måling. Ingen dæmpning i ventetiden. Én ny vurdering kræver fortsat samme par, sensor, gyldige data og regler og fastholder den oprindelige sluttid. Kun eksplicit lokal telefonbekræftelse kan bruge de 300 sekunder. Statuskvitteringer kræver uændret beregningsgrundlag, herunder dubletkontrol.
- Historik henter kalenderdag, åbne planer og mulige overlappende kilde-id'er. Planlagte måltider viser næste afventende påmindelse og eventuelle begrænsninger. Den aktuelle Siri-genvej afviser ældre værdier end 30 minutter. Sidste kendte måling er en særskilt tekst med tidspunkt.
- Nightscout behandler usendte poster i portioner med højst 50, kontrollerer version og indhold før kvittering, bevarer nyere ændringer og skelner hele server-id'er. Historiske målinger samles pr. portion.

### Afprøvning før versionsvalg

- 654 målrettede XCTest og 144 Node-test bestod. De syntetiske scenarier omfatter den gemte måltidsregistrering med virkelig prognosemotor, 29/30/31/45/300/301 sekunder, stop og sensorskift, genstart af urtilstand, skærpet alarm, afvist frist, døgnskift og sommertid samt forsinkede eller tabte svar fra en isoleret Nightscout-testserver.
- Enkeltmålinger i simulator med 10.000 syntetiske poster i SQLite gav samme 13 rækker ved fuld og afgrænset dagshentning. Initialisering og listearbejde på hovedtråden uden påmindelsesafstemning tog ca. 36,0 og 1,5 ms. Tilsvarende in-memory-test viste kun en lille forskel. Skrivning af Måltidsro ved tre hændelser om dagen tog ca. 3,6, 7,1 og 11,4 ms ved et, tre og fem års historik, uden separat UserDefaults-sikring. Det eksisterende atomiske lager og gamle identiteter er bevaret.
- En isoleret sammenligning af historikkøen på Mac med 10.000 poster gav identisk indhold og rækkefølge. Tilføjelser på hovedtråden tog ca. 7,19 s enkeltvis og 4,1 ms samlet. Ændringen i proceshukommelse var ca. +0,38 og +0,84 MB i samme proces. Dette er hverken spidsforbrug eller en måling af en hel genforbindelse.
- Fysisk kontrol udestår. Verificér begge enheders build. Afprøv kun prøvevarsler med låst og oplåst telefon, Fokus, Diskret, forgrund og baggrund. Registrér modtagende enhed, vist varsel, lyd, mærket prik og handling hver for sig. Kontrollér overdragelse i begge retninger i et isoleret forløb. Bekræft forsinkelse, hukommelse og batteri på udstyret. Ingen forsøg med levende behandlinger, sensorafbrydelse eller rigtige alarmhændelser.

<!-- testflight-7.1.1-4422:start -->
### TestFlight 7.1.1 (4422)

- Kildecommit og tag: `964d84f0576e23f71dd9c5da6535b254f6355bbf` / `testflight-7.1.1-4422`.
- Tests: 2669/2669 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-30T10:02:56.309452+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/c843b05d-153b-4362-b51b-3cc58aae1bb6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4422:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4421:start -->
### TestFlight 7.1.1 (4421)

- Kildecommit og tag: `e5601dcf031851d404bdb13e14729f2769e8508d` / `testflight-7.1.1-4421`.
- Tests: 2664/2664 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-29T10:21:58.612609+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4eae5220-b618-42c8-8845-3244bad308d9).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4421:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4420:start -->
### TestFlight 7.1.1 (4420)

- Kildecommit og tag: `7acc63aa93ccc2b3a87c3fd41aa353d4ae557f98` / `testflight-7.1.1-4420`.
- Tests: 2578/2578 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-27T14:41:09.682010+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/18af40ab-a403-40b7-ad1a-2a43d465514e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4420:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### Madfoto fra forsiden efter 4419 · 27. december 2026

- Fra Hjem kan en entydig vare åbne en redigerbar kladde med Kamera → udløser → Hel eller Halv. Portionen viser mængde, enhed og kulhydrat. En åben kladde bevarer Erstat og Læg til, når varerne kan kombineres. Intet logges af portionsvalget. Forslaget kan afvises, mængden kan rettes, og bagsiden kan scannes. En synlig pakkestørrelse følger kun med, hvis enhed og identitet passer.
- En enkelt kompatibel vare i Min mad kan foreslås uden synlig stregkode. Appen kræver altid valg. Ved uafklaret variant eller modstridende mængder, enheder eller koder henvises til etiketten eller manuel indtastning. En tvetydig vare registreres aldrig automatisk.
- To lokale kildereferencer hjælper ved navnesvar uden tal. [Arla](https://www.arla.dk/produkter/arla-protein/food-to-go-chocolate-caramel-flavour-598008/) har en tabel pr. 100 ml. For [Kingsway hos Prej](https://prej.dk/produkt/kingsway-multifrugtjuice-14565) er det viste grundlag 100 ml og de strukturerede data 100 g. Ved dette mulige match kræves derfor særskilt bekræftelse af hele kulhydratrækken på selve pakken, før valg af portion. Der omregnes aldrig mellem g og ml. Referencerne er øjebliksbilleder, som kan ændre sig.
- Driftskontrol før ændringerne viste, at relay og HTTP-adapter matchede tag 4418 byte for byte. Autoriseret ping gav 200 og vareopslag, uden udvidede årsager. Serveren i drift er uændret. Den nye [protokol](../scripts/assistant/README.md) kræver separat idriftsættelse for generelle forbedrede opslag, fejlårsager og brugerinitieret gentagelse. Kun en afbrudt varesøgning med gyldig engangskode kan gentages. Der gensendes hverken foto eller fritekst. Et afbrudt foto uden svar forsøges aldrig automatisk igen.
- PDF'ens 15 simulerede scenarier blev kørt før og efter lokalt. Både dobbelte mellemrum og sammensatte ord udløser nu opslag. Scriptets gamle fiktive kilder uden den nye dokumentation afvises. Alle 58 Node-tests med bl.a. gyldige, forkerte og afbrudte opslag bestod. De 10 lokale Vision-kørsler på Mac omfattede to opløsninger af to Arla-varianter og en [Rynkeby-forside](https://foodservice.rynkeby.dk/products/juice-smoothie-and-shot/rynkeby-aeblejuice-025l/), hver med og uden gemt vare. Ingen forkert genbrug i disse forsøg. 0,25 L blev læst som 250 ml. Ingen indsat stregkode, private billeder eller betalte modelkald.
- Simulator, offentligt Arla-foto i to opløsninger, fra billeddata til redigerbar kladde med halvdelen valgt. Den første test missede navnet ved OCR af TOGO og TO GO. Efter rettelsen lykkedes begge førstegangskøb på 285 og 306 ms og begge genkøb på 272 og 290 ms, med nul ekstra billeder, nul indsatte stregkoder og nul forkerte forslag i disse fire forsøg. Åben kladde blev bevaret. Fotos og lokal målekode er ikke i Git. En syntetisk forside indgår i XCTest.
- Tre tryk er optalt i brugerfladen med en tom kladde og aktiveret kamera. Ved Kingsway kræver kontrollen af enheden et ekstra tryk. Tiderne gælder den lokale del uden kamerastart, menneskelig betjening eller netværk. En fysisk iPhone-test af hele kamera- og serverforløbet samt rigtig Kingsway-emballage udestår. Den offentlige Kingsway-fotoreference havde synlige stregkoder og blev fravalgt.

<!-- testflight-7.1.1-4419:start -->
### TestFlight 7.1.1 (4419)

- Kildecommit og tag: `c4d1c48b95ffb866218d64ed31fdddecb71ee090` / `testflight-7.1.1-4419`.
- Tests: 2566/2566 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-27T13:50:02.065672+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4d7c0f36-4df9-4e68-bf2a-d0e3c8a137cc).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4419:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### Alarmer og Madfoto efter 4418 · 27. december 2026

- De to fejl med skærpet alarm efter automatisk ventetid blev genskabt og rettet. Alle fem test fra bilaget består. Diskret starter kun ved aktivt valg. Haptiske mønstre er begrænset til manuel afprøvning.
- Kendte pakker kan åbne en redigerbar kladde på tre tryk. Rettelserne omfatter også frister på uret, historikgrænsen og ventende overførsel til Nightscout. Serveren i drift er uændret.
- [Ændrede filer, målinger og testplan](ALARMER-OG-MADFOTO-EFTER-4418.md). Fysisk kontrol af notifikationer, haptik, VoiceOver, urversion og kamera udestår. Systemaccept er ikke en bekræftelse på oplevet levering.

<!-- testflight-7.1.1-4418:start -->
### TestFlight 7.1.1 (4418)

- Kildecommit og tag: `15e91247ebcf1977f0bbe31209e7ce8cbc43538b` / `testflight-7.1.1-4418`.
- Tests: 2542/2542 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-27T09:43:30.886873+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/a9c8a67f-fd5e-4bbd-a6e9-2014b30473a9).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4418:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### Madfoto efter 4417

- Ved modstridende oplysninger kan man vælge den gemte deklaration med tilhørende enhed og pakningsstørrelse. Kilden følger med til genåbning. Retter man et nul på en navnløs etiket, kan man fortsat åbne boluskladden.
- Madfoto kan beskære en deklaration, sende et tydeligere billede og genkende flere danske varebetegnelser. Ved manglende match for almindelig mad kan brugeren tage aktivt stilling til et AI-skøn. Ingen ændring i dosisberegning, sensor, ur, alarmer eller prognose.
- 48 lokale Node-tests bestod med simulerede svar. Den indledende XCTest-kørsel fandt én fejl på en navnløs etiket, rettet før udgivelsestesten. Svartid, faktisk genkendelsesgrad og portionsfejl på vejede måltider skal måles på fysisk iPhone. Separat LiDAR-beregning af flere ingredienser afventer validering.

<!-- testflight-7.1.1-4417:start -->
### TestFlight 7.1.1 (4417)

- Kildecommit og tag: `2d9933cf798dfda859bc3f94ec4336abe4474df2` / `testflight-7.1.1-4417`.
- Tests: 2527/2527 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-26T19:03:21.985018+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/32ef3133-a9ec-4721-85e1-37fe27413911).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4417:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### Madfoto og Bolus efter 4416 · 26. december 2026

- Med tilvalget i [OpenAI-forbindelse](OPENAI-OG-PROGNOSE.md) genkendes også emballage og næringsdeklarationer. En tidligere godkendelse af automatisk madgenkendelse udvides først efter et nyt valg. Stregkoder og kontroller for private oplysninger behandles fortsat lokalt før afsendelse.
- Én tydelig mærkevare uden synlig deklaration kan give et separat opslag på producentens side med kildelink. Et foto af bagsiden kan supplere navnet uden endnu et webopslag. Tjek altid variant og enhed. Hel, halv og egen portion er aktive valg. Appen beregner selv kulhydrat og viser, hvad der registreres i Bolus. Ingen ændring af dosisberegning, alarmer eller behandlingshistorik.
- Den private server er opdateret. Gamle og nye autentificerede forbindelsesprøver bestod over HTTPS. Alle 42 Node-tests bestod lokalt, heraf 36 tests af server og protokol også i den isolerede servercontainer. Et kunstigt forsidebillede gav produktnavnet. Første opslag savnede næringsværdier. Et nyt opslag med samme navn kunne åbne producentens side og gav korrekt kilde, volumen og kulhydrat pr. 100 ml. Det er én prøve, ingen måling af træfsikkerhed.
- Lokal test efter rettelse af varenavn ved genåbning uden stregkode bestod med 2.527 af 2.527 XCTest, ingen udeladt, samt Python-kontroller og begge simulatorbuilds. Skærmbilleder af portionsvalg og Bolus er gennemgået. Fysisk test mangler med en telefon efter opgradering, front og bagside af flere produkter samt kontrol af billeddeling, kildelink, portionsvalg og gemt vare. Åbne sager fra tidligere udgivelser står nedenfor.

<!-- testflight-7.1.1-4416:start -->
### TestFlight 7.1.1 (4416)

- Kildecommit og tag: `fb5b85030106511f2508ac5cc518f8de2aec9a7d` / `testflight-7.1.1-4416`.
- Tests: 2522/2522 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-26T15:36:55.464293+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/0e2d2859-f97d-4268-8113-bb621e5330e4).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4416:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4415:start -->
### TestFlight 7.1.1 (4415)

- Kildecommit og tag: `6c6a17bd04b00fe843aca0744683fe0117f22704` / `testflight-7.1.1-4415`.
- Tests: 2527/2527 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-24T17:11:18.810886+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b40015d9-7652-4096-96df-7c0e592965e5).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4415:end -->

### Apple Watch og aktivitetslog efter 4415 · 26. december 2026

- Uret beregner interval, markør og farver på samme tidspunkt. Hvis målingen er for gammel, eller grænserne er ugyldige, bliver måleren neutral. Visningen ændrer ingen glukoseværdier. Testene dækker skiftet ved syv minutter, ugyldige intervaller og yderværdier.
- Aktivitetsloggen gemmer nye linjer med det samme, også når en måling dokumenterer, at forbindelsen er genoprettet. Når en grænse kræver omskrivning, kan op til 1 % af de ældste resterende logposter ryddes samtidig. Ved tidsudløb alene gælder det højst de næste fem minutter af loggen. De øvre grænser på 24 timer, 5.000 poster og 2 MiB gælder fortsat. Denne oprydning berører kun fejlloggen.
- Kontrollér efter installation overgangen til en gammel måling på et fysisk ur og omfanget af diskaktivitet på telefonen ved normal brug. Der foreligger ingen ny batterimåling.

### Madfoto og Bolus efter 4415 · 26. december 2026

- [Madfoto](MIN-MAD.md) bruger kun OpenAI til at foreslå madvarer. Den lokale madmodel og fristen på seks sekunder er fjernet. Med gemt samtykke går en ny billedkopi via den valgte server. Etiketter, kontrol af private oplysninger, portionsberegning og opslag i Frida forbliver lokale. Ved en pause kan brugeren beskære og sende igen. Hvis serveren ikke svarer, kan brugeren rette i samme kladde eller prøve igen.
- Kamera, Min mad og Bolus deler madkladden. Et ekstra foto kan tilføje kun nye varer. Gram gælder hele den synlige portion pr. vare. En tidligere portion er et aktivt valg. LiDAR kræver en enkelt afgrænset vare med kendt massefylde. Man kan rette totalen, diktere en entydig rettelse med tastaturet og fortryde. Ved eksisterende kulhydrat kan man vælge erstat eller læg til. Fortryd genskaber kun madfelter. Dosisformler og separat insulinbekræftelse er bevaret.
- [Forbindelsestest](OPENAI-OG-PROGNOSE.md) med fast tegning går gennem den gemte server og videre til OpenAI. Kaldet danner en prøvekladde uden personligt måltid eller behandling. Ét kunstigt billede fra Mac gav HTTP 200 og gulerod på 2,89 sekunder. Efter opdatering af serverens timeout og midlertidige fejlfindingsreference blev intern forbindelse og ekstern HTTPS-adgang kontrolleret med ping uden billedkald. Serveren meldte klar.
- Lokal kontrol med `scripts/local-build.sh release-test` i `20261226T102940Z-42587` gav 2.518 beståede XCTest, ingen fejl og ingen oversprungne. Python-kontroller og begge simulatorbygninger bestod. Skærmbilleder af én og tre varer samt ekstra foto er kontrolleret. Ingen ændring af versionsnummeret.
- Alle 24 lokale servertest og 6 test af det [lokale sammenligningsværktøj](../scripts/assistant/README.md#sammenlign-madmodeller-lokalt) bestod. Blandede måltider testes nu både med en entydig slags brød og et generelt svar, som kræver ét valg uden tab af gram.
- **Afventer fysisk iPhone** med den nye version til prøvekald, kamerahastighed fra udløser til kladde, LiDAR, diktering og sammenligning af modeller på de samme vejede testmåltider under forskellig belysning. Et svar på en tegning dokumenterer hverken vægtpræcision eller målet om 2–5 sekunder på telefonen. Serverens model er uændret.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### Følingshjælp og registrering efter 4414

- Hjem og beregneren kan vise en aktuel lav måling uden trend, penprofil eller prognose. Ved uenige friske målinger forbliver hjælpen synlig. En manuel kladde kan standse et forslag i beregneren, men kan ikke afslutte en kontrol.
- En bekræftet registrering mod lavt blodsukker følger det gemte indtags id og tidspunkt. Kontrollen ligger 15 minutter efter indtag. En forfalden kontrol kræver en frisk måling fra kontroltidspunktet eller senere. Et fortsat lavt resultat afslutter den ikke. Den eksisterende pause ved aktive følingskulhydrater gælder fortsat.
- Almindelig hurtig mad kan afklares på den eksisterende post. Mad alene, indtastet insulin og et kontrolleret forslag har separate handlinger. Rettelse af en madplan ændrer ikke taget insulin. Beregningsformler og de målte alarmer er uændrede.
- Tidligere følinger sammenligner lokalt op til 12 forløb fra 90 dage ved åbning. Sammenligningen er beskrivende. Den træner ingen dosismodel, ændrer ingen forslag og sender ingen data til AI. Huller, samtidige behandlinger og uafsluttede forløb angives særskilt.
- Uret gemmer formål og oprindelig tid ved offline registrering. Opdatér begge apps. Et ældre modtagersystem kan ikke bekræfte det nye formål. Låseskærm og ur skal afvise et forslag ved lav måling eller uafklaret kontrol.
- Åbne enhedstjek omfatter levering ved låst telefon og ændrede notifikationstilladelser, tabt kvittering, perioder med ur og telefon adskilt, Liveaktivitet, stor tekst og VoiceOver. Simulator og syntetiske test dokumenterer hverken klinisk effekt eller fysisk levering. Hold testdata adskilt fra personlige registreringer.

<!-- testflight-7.1.1-4414:start -->
### TestFlight 7.1.1 (4414)

- Kildecommit og tag: `d4d44b4c3d3f39300af1da7bbda3c6600a218e3a` / `testflight-7.1.1-4414`.
- Tests: 2497/2497 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-24T10:11:37.338724+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4a578f16-da3f-4f2c-962a-be41160ccbd0).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4414:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 24. december 2026 · Skift mellem ur og telefon efter 4413

- Opdatér begge apps og åbn dem sammen før første tur. Ved retur tjekker uret
  telefonen, før det giver slip, og forsøger at planlægge et særskilt varsel
  efter tre minutter. Telefonens kvittering for forbindelsesforsøget er adskilt
  fra en ny direkte måling. Beskedtilladelse er ingen garanti for alarmlevering.
- [Valgfri netvisning](../scripts/watch/README.md) er fra start slået fra.
  En syntetisk test af den separate HTTPS-tjeneste bekræftede parring,
  læsning, skrivning og tilbagekaldelse. Ingen patientmålinger blev brugt.
- Rettet frister ved forsinket levering, gennemgang af basalbeskeder, valg af
  insulinforslag ved genberegning, decimaltrin, madvalg og visning af skøn.
  Historiske gåture starter ingen pause. Manglende adgang til gåtursfilen
  afventer kontrol. Alarmer for målte værdier har uændrede grænser.
- Foreløbig kørsel 20261224T094402Z-48002 bestod med 2.493 af 2.493 XCTest.
  Efterfølgende rettelser kræver egen testkvittering på udgivelsens kildekode.
- Test med fysisk ur udestår. Kontrollér mistet forespørgsel og mistet svar
  separat, beskedtilladelse, manglende net, låst skærm, aktuel måling og
  batteri med og uden deling. Følg WATCH-DIRECT-RUNTIME-TEST.md. Automatisk
  overdragelse ved nærhed og nye sensorhistorikprøver er ikke aktiveret.
  De må ikke forveksles med efterlevering af allerede modtagne målinger.

<!-- testflight-7.1.1-4413:start -->
### TestFlight 7.1.1 (4413)

- Kildecommit og tag: `4c50a88bb07edb8c223593cdfe8904eb602fed78` / `testflight-7.1.1-4413`.
- Tests: 2482/2482 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-24T09:05:55.161214+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b384fd0c-49e0-4ed5-abe5-a687880273f7).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4413:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 24. december 2026 · Apple Watch efter 4412

På begge grafsider følger grafens højde den plads, der er tilbage efter
de øvrige rækker. Sensornavn og sensortid står samlet. Målingens alder
står centreret med plads til de afrundede hjørner. Et bredt glukosetal med
dobbelte pile efterlader plads til ændring og enhed. Målinger, alarmer
og beregninger er uændrede.

- På 49 mm-simulatoren kunne den nederste linje forsvinde i 4412.
  Begge grafsider blev visuelt kontrolleret med syntetiske data på
  40, 42 og 49 mm i watchOS 27.0. Kontrollen omfattede også lange navne,
  dobbelte pile og visninger med og uden rækken for insulin og kulhydrat.
- Efter fjernelse af de midlertidige simulatordata bestod begge
  simulatorbuilds og 801 af 801 udvalgte test uden oversprungne test.
  De lokale kørsler var `20261224T083114Z-14702` og `20261224T083128Z-14918`.
- Første fulde testkørsel til 4413 stoppede før upload. En test forventede
  et ventende Nightscout-signal, som synkroniseringen kan nulstille med det
  samme. Fire test observerer nu anmodningen ved opdatering af Hjem og
  kontrollerer tidsstemplet. Appens synkronisering er uændret. Testresultatet
  er bevaret lokalt under `build/failed-tests/4413-4d21f1f1/`. Derefter
  bestod 801 af 801 udvalgte test i `20261224T084459Z-29499`.
- Fysisk kontrol udestår. Bekræft først urets opdaterede build.
  Tjek begge grafsider med sensortid, målingens alder og skift af tidsrum
  på et fysisk ur, også under watchOS 26.

<!-- testflight-7.1.1-4412:start -->
### TestFlight 7.1.1 (4412)

- Kildecommit og tag: `52ba657a3c775d315035f4f248db6687f748d652` / `testflight-7.1.1-4412`.
- Tests: 2482/2482 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-24T07:58:11.736962+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/2a61a839-3fdb-4b7d-9a59-155ffdbe56da).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4412:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 24. december 2026 · Lokal gennemgang af bolusberegneren efter 4411

Koden er ændret lokalt. Der er ikke tildelt et nyt buildnummer, og der er
ikke foretaget upload eller installation på fysiske enheder.

- En manuel måling beholder sit tidspunkt ved skift til og fra CGM.
  **Ny måling** rydder feltet og starter et nyt tidspunkt. Et kopieret
  forslag udløber ved ændret grundlag. En håndindtastet dosis bevares.
- Ved Log kontrolleres målinger, behandlinger, profilperiode, gåtur,
  prognosegrundlag og den valgte mængde igen. Forsinkede rettelser i
  historikken kan ændre en beregning, selv om sidste måling er uændret.
  Et uafklaret prognosetjek eller modstridende lav-advarsel stopper
  automatisk udfyldning og kopiering. Manuel registrering er særskilt.
- **Gentag** på Hjem åbner ét navngivet måltid som kladde uden tidligere
  insulin. **Log kun mad** kræver bekræftelse, hvis der står en dosis.
  Mængdernes oprindelse følger med, når den er kendt. Se [Min mad](MIN-MAD.md).
- På Watch starter en beregning efter en kort pause i valget af gram.
  Langsom optagelse og deling vælges hver for sig. Begge enheder skal
  understøtte den nye kontrol før kopiering og bekræftelse. Manuelle
  registreringer kan fortsat stå i kø under afbrudt forbindelse.
- Ny opsætning starter med tomme profilfelter. Bekræftelse af samme
  indstillinger bevarer profilens startdato. De tidligere udgivelsestags
  og Git-historikken er uændrede. En historisk oprydning kræver en
  separat beslutning, da gamle kildehenvisninger skal bevares.
- Pennens trin valideres ens fra indtastning til lagring. Faktisk trendtid,
  afkortning ved maksimum og forskelle i profilfaktorer vises særskilt.
  Dosisformlen og de eksisterende tidsgrænser er bevaret.
- [Efterkontrollen](MEAL-OUTCOMES.md) har fælles behandlingstidslinje
  pr. journal og kræver fortsat samme sensor for glukosemålinger. Den
  viser også sammenlignelige fejl ved 30, 60 og 120 minutter.

**Lokal verifikation**

- `local-build.sh release-test` gennemførte med 2.482 beståede XCTest
  uden fejl eller oversprungne test, 292 Python-test, Watch-selvtest og
  begge simulatorbuilds. Lokal kørsel `20261224T072704Z-85104`.
- `local-build.sh test-ci` med `calculator-stack-test.xcconfig` gennemførte
  med 801 beståede test uden fejl eller oversprungne test. Min mad og
  Beregner åbnede fra Hjem med optimering og 1 MiB hovedtrådsstak uden
  genstart. Lokal kørsel `20261224T073133Z-89450`. Denne delmængde
  tælles særskilt. Xcode gav fortsat advarsler om blandt andet
  aktørisolering og den ældre udgave af SwiftUI-metoden `onChange`.
- 22 lokale Node-test af madassistenten bestod. Ingen eksterne
  billedanalyser eller personlige målinger indgik i disse forsøg.
- I samme syntetiske forløb overså efteranalysen i 4411 en senere
  insulinregistrering i minut 119 uden sensor-id eller med et andet id.
  Den ændrede version udelukkede begge fra gruppen uden senere behandling.
  Resultatet var ens i de to versioner ved samme id, uden ekstra registrering
  og med registrering efter vinduets slutning.

**Fysisk kontrol udestår**

Mål tryk og tid fra Hjem og ved indstilling af gram på uret. Afprøv
VoiceOver og stor tekst, tab og genoprettelse af forbindelsen, sene svar,
gåtur under gennemgang og samme langsomme måltid med og uden deling.
Brug testdata til logning. Testene dokumenterer softwareadfærd.
Den kliniske præcision er uafklaret.

<!-- testflight-7.1.1-4411:start -->
### TestFlight 7.1.1 (4411)

- Kildecommit og tag: `46c50a1643bf1b528eb1abf8cde6bc144da24708` / `testflight-7.1.1-4411`.
- Tests: 2457/2457 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-23T19:49:34.141620+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/785db1ae-74cb-49ac-b1ce-92c14436a26f).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4411:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 23. december 2026 · Stabilitet i hele appen, lokalt efter 4410

**Kontrol af den installerede version**

- iPhone kørte 7.1.1 (4410). Den eksisterende server svarede som sund, og
  serverfilerne matchede udgaven ved 4410. Ingen udskiftning af appen, live
  billedanalyse, ændring af brugerens data eller ændring på serveren.
- Rapport fra 4410 viste en systemlukning efter ti sekunder under et sceneskift.
  Hovedtråden var i iOS' tastatur og ordforslag. Dette er et øjebliksbillede,
  ikke bevis for årsagen til hele ventetiden. Søgning efter mad viser valg først
  og åbner først tastaturet ved tryk i feltet. Når en synlig vægt er på vej,
  kan en standardportion fra telefonen ikke afbryde opslaget efter seks sekunder.
- En rapport fra 4409 viste et fatalError ved åbning af databasen før første
  oplåsning. Begge rapporter blev kontrolleret mod de tilhørende arkivers symboler.
  Ved åbningsfejl kan appen nu prøve igen ved oplåsning eller aktivering. Hvis det
  stadig fejler, viser appen, at målinger og alarmer ikke er klar, med en manuel
  mulighed for at prøve igen. Den bruger hverken en tom erstatningsdatabase
  eller en nulstilling. En Siri-forespørgsel erstatter ikke appens gemmefunktioner.

**Øvrige ændringer**

- Libre kræver alle blokke og en vellykket bekræftelse af streaming inden
  skift af sensor. Ingen ændring af den løbende behandling af sensormålinger.
- Ved manglende målinger tages højde for profilskift, midnat, redigering af
  profiler og individuelle pauser. »Udsæt alle« afføder en enkelt kontrol ved
  udløb. Er appen suspenderet, kan kontrollen først køre, når iOS vækker den.
- Hjem opdaterer skærmen med korrekt timerkald og starter ikke en gentagende
  visningstimer ved opstart i baggrunden. Liveaktivitet får en frist baseret på
  målingens alder og en eventuel tidligere udløbstid for penhandlingen.
- Beregneren viser en ny uafklaret lagring og beskytter nye registreringer mod
  kvittering fra en gammel visning. En gåtur ændrer teksten ved forventet høj
  glukose, mens selve varslet bevares. Ingen ændring af dosisformler.
- Dubletter i Sundhedsimporten stopper den berørte import uden sletning eller
  fremrykning af synkroniseringen. Ingen ændringer i adgang eller valgte kilder.
  Nightscout bruger samme enhedsfortolkning ved import og løbende synkronisering.
  Entydige kvitteringer behandles inden oprettelse af nye poster. Lokale noter
  om manuelle urregistreringer og hurtige kulhydrater bevares.
- Ved fejl under åbning af databasen afsluttes iOS' ventende notifikationskald.
  En udsættelse af en høj alarm i den kørende app bevarer det første tryks
  tidspunkt, så en senere genåbning ikke forlænger perioden.
- Ved lagring og gendannelse af tilbehørets batterihistorik slås datatypen
  op i den aktuelle database. Den tidligere tvetydighed ved flere åbne modeller
  fremgik af loggen, selv om begge gendannelsestest bestod.
- Hvis alle serverens varer genfindes entydigt lokalt, og telefonen desuden
  finder en ekstra entydig vare, kan den medtages eller fjernes direkte.
  Dens vægt er tom indtil valg. Flere citrusfrugter uden samlet vægt får
  heller ikke én standardportion, når genkendelsen kun er lokal.
  Andre lokale standardportioner gælder fortsat hele portionen. Ved flere
  stykker opfordrer appen til at tjekke den samlede vægt.

**Lokal kontrol**

- Automatisk syntakskontrol af 656 Swift-filer i app, udvidelser og test samt
  det selvstændige Swift-script. 404 strengefiler, plist-filer og
  rettighedsfiler bestod formatkontrol. De 122 lydfiler kunne åbnes. Udvalgte
  kritiske forløb blev desuden gennemgået i koden.
- Alle 2.457 XCTest bestod, herunder de 41 tilføjede test siden 4410.
  Det omfatter fejl ved databaseåbning, genforsøg, alarmtryk, mistet
  kvittering, pauser, delvise sensordata, historik, behandlinger og måltider.
  Fejlmeddelelser fra Core Data i sidste kørsel kom kun fra testen, der
  bevidst bruger en utilgængelig databasesti. De 22 lokale servertest
  bestod med simulerede svar.
- Xcodes resultatfil viser 0 oversprungne test. I en særskilt optimeret
  kørsel med 1 MiB hovedstak bestod alle 799 udvalgte test. Både iPhone og
  Watch blev bygget til simulator, og alle 285 Python-kontroller bestod.
  Kode og test var uændrede gennem disse kørsler. Projektet har fortsat
  advarsler om blandt andet trådsikkerhed ved overgang til Swift 6.
  Lokale kørsler den 23. december (UTC) startede kl. 18.30.44 for alle test,
  18.37.27 for simulatorbyg og 18.37.53 for Python-kontrollerne.
- Tidligere forsøg afslørede et forkert enhedsvalg i en alarmtest og en
  ufuldstændig kompilering under ændring af test. Fire madtest viste, at
  ændringen for flere stykker ramte for bredt, og at et ekstra madforslag
  skulle kontrolleres særskilt. Reglen er afgrænset, og der er nu kontrol af
  både det uændrede første forslag og den ekstra vares tomme mængde.
- Mangler fysisk kontrol af opstart før oplåsning, tastaturet i den nye
  version, kamera og dybde, ny sensor, reel alarmlevering efter en pause
  under dvale, ur og batteriforbrug over tid. Ingen ny udgivelse.

### 23. december 2026 · Automatisk fotokladde, lokalt efter 4410

- Med **OpenAI · Auto** kan et komplet serversvar med gram for alle varerne åbne kladden efter seks sekunders sammenligningsfrist, selv om iPhonen stadig analyserer. Et hurtigt svar fra begge behandles med det samme. En ufuldstændig lokal portion afslutter ikke længere ventetiden på serveren. Sene svar kan ikke overskrive kladden.
- En tom lokal pladsholder uden modstridende oplysninger blokerer ikke et brugbart forslag. To entydige observationer af samme vare på billedet kan afklare en variant af rugbrød, bolle, citrus eller peberfrugt. Nye fotonavne og samme Frida-id på tværs af navne mindsker gentagne opslag. En hel citrusfrugt kan få en mærket standardportion som beskrevet i [Min mad](MIN-MAD.md).
- Mad, vægt og kulhydrat bliver i kladden. Logning og beregner kræver fortsat brugerens valg. Ingen ændring af insulin, Sundhed eller tilvalg til deling.
- Alle 2.431 XCTest bestod efter rettelse af en test, der kontrollerede vægtkonflikten inden den endelige sammenligning i madkladden. Automatisk udfyldning af en blandet tallerken og hel frugt er testet med simulerede modelsvar. Den færdige mandarinvisning er gennemgået i simulatoren.
- Serverinstruktionerne adskiller almindelige skiver og tilbehør fra afskåret mad og ufuldstændig frugt. Alle 22 lokale servertest med simulerede svar bestod. Ingen driftssætning, ny TestFlight-upload eller live kameratest.

### 23. december 2026 · Færre valg efter Madfoto, lokalt efter 4410

- Varianter vælges i måltidet. Søgning efter en uafklaret vare starter med navnet på billedet. En præcisering af samme vare beholder dens brugbare gramforslag. Modstridende skøn kræver fortsat stillingtagen.
- Smørrebrød har valg af brød og antal skiver. Rettens samlede gram bruges aldrig som brødvægt. Tjek fortsat pålæg og eventuelle manglende ingredienser. Ved manglende fotoskøn kan en portion mandarin, appelsin eller grapefrugt vælges uden skræl.
- Et gemt måltid kan erstatte en urørt fotokladde med ét tryk og fortrydes inden næste rettelse. Ved redigering bevares bekræftelsen. Valg af vare eller portion logger intet.
- Alle 2.424 XCTest og projektets Python-kontroller bestod lokalt. Alle 797 test med 1 MiB hovedtrådsstak bestod også, inklusive åbning af Min mad og beregneren fra Hjem. Skærmbilleder med syntetiske eksempler er gennemgået i simulatoren, også med stor tekst.
- Serverens 20 lokale test bestod med simulerede svar. De ændrede instruktioner om brød, pålæg og hel frugt er endnu ikke på serveren.
- Ingen ny upload. Fysisk test af kamera og genkendelse på iPhone med nye fotos og vejede portioner udestår.

<!-- testflight-7.1.1-4410:start -->
### TestFlight 7.1.1 (4410)

- Kildecommit og tag: `62f335a95765a7d080698882c37c775f994264ee` / `testflight-7.1.1-4410`.
- Tests: 2416/2416 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-23T15:36:38.969420+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/8b72f082-1b1a-4eae-a8a9-fc0cfb489339).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4410:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 23. december 2026 · Portionsskøn, køkkenvægt og forrige måltid

- Madfoto kan nu modtage et skøn for hele den synlige spiselige mængde af hver vare og et eventuelt antal. Telefonen beregner stadig kulhydrat lokalt. En brugbar LiDAR-måling har forrang ved entydig matchning. Ved uenighed om vægten kræves et valg. Antal ganges aldrig på en anslået total.
- Kameraet kan hjælpe med vinklen, afstanden og lyset. Et tydeligt display på en køkkenvægt kan foreslås ved én vare. Brugeren skal bekræfte nettovægten. Bekræftede vejninger kan efter logning bruges til sammenligning og forslag til egen portion. En entydigt genkendt gemt vare kan vælges. »Hvordan gik det sidst?« viser tidligere registrering og tilgængelig kurve og aktivitet for samme gemte ret. Dosisreglerne er uændrede.
- Den private server er opdateret efter sikkerhedskopiering. Ældre appversioner får fortsat svar uden vægt. Alle 20 servertest bestod lokalt og på serveren. En rigtig forespørgsel gennem serveren med en syntetisk tegning af to småkager gav to styk og 30 g i alt på 2,1 sekunder. Det afprøver forbindelsen og svarformatet. Tegningen har ingen kendt vægt.
- Foreløbig bestod alle 2.416 XCTest. Visninger for automatisk portionsskøn, nettovægt og delvis frugt er gennemgået i simulatoren. Der mangler afprøvning med mad af kendt vægt, fysiske vægtdisplays og kamera på iPhone.
- Første udgivelsestest stoppede før upload. Testen af en midlertidig insulinændring sammenlignede to forskellige tidsvinduer. Afrunding til millisekunder kan placere en post uden for det første vindue. Testen bruger nu samme faste interval før og efter redigeringen og stiller fortsat samme krav til både journal og behandlingslager. Kun testen er rettet.

### 23. december 2026 · Første lokale forsøg med portionsvalg efter build 4409

- Madfoto og søgning genkender flere navne på småkager og kiks. Samme Frida-vare kan bevare telefonens fotoskøn ved forskel på ental og flertal. Når navnene kommer fra OpenAI, kræver et sådant skøn stadig en entydig matchning af hele tallerkenen på telefonen. Serveren leverer ingen vægt.
- Ved de omfattede varer vælger brugeren et skøn for hele portionen, en størrelse med antal eller indtaster den samlede vægt. Antallet anvendes kun på en aktivt valgt stykvægt. Kilden til størrelser er [DTU's portionstabel](https://backend.orbit.dtu.dk/ws/portalfiles/portal/54035130/maal_vaegt_portionsstoerrelser_marts_13.pdf#page=47). Fridas 100 g er fortsat deklarationsgrundlaget. Varer i stykker og delvise portioner behandles forskelligt.
- En entydigt gemt ingrediensvægt kan vælges ved manglende fotoskøn. Madfoto registrerer fortsat ikke et måltid automatisk. Ingen ændring af LiDAR, serveraftale eller dosisregler.
- Lokalt bestod 2.404 af 2.404 XCTest, 285 Python-test, 15 servertest med simulerede svar og begge simulatorbuilds. Skærmbilleder af størrelsesvalg og antal er gennemgået i simulatoren, også med stor tekst. Et nyt foto på fysisk iPhone og et rigtigt OpenAI-svar er endnu ikke afprøvet med ændringen.

### 23. december 2026 · Automatisk dagsoversigt i Apple Sundhed efter build 4409

- Hjem → Gåtur → Apple Sundhed → Hent automatisk fra Sundhed. Oversigten findes også i indstillingerne og under Forklar kurven. Brugeren vælger læseadgang i iOS. På iOS 27 omfatter forespørgslen 42 måletyper samt søvn og træningspas. Ældre systemer får de understøttede typer.
- Ved første tilslutning slås gåture til prognosekontrol også til, medmindre brugeren selv har valgt noget andet. Turenes start og slut gemmes lokalt i op til 90 dage. Den separate kontakt slår importen fra og fjerner de hentede ture. Medicinhistorik er fortsat et særskilt valg.
- Dagsoversigten læser ingen insulindoser eller medicin og opretter ingen behandlinger. Insulin, kulhydrater, dosering, alarmer og prognosens beregning er uændrede. Dagsoversigtens målinger bliver i hukommelsen på telefonen. Ingen videresendelse til OpenAI eller Nightscout.
- Mens xDrip er aktiv, samles ændringer fra Sundhed i op til fem minutter. En ny pulsmåling kan opdateres uden at genlæse gåhistorikken. Ved genåbning hentes dagens data automatisk. Ingen ny baggrundslevering eller GPS. Tidligere dage hentes efter valg. Ved dataskift følger oversigten telefonens lokale kalender.
- Lokal kontrol 23. december med `local-build.sh release-test` bestod. 2.395 af 2.395 XCTest bestået inklusive 22 nye test og 64 eksisterende test af behandlingsimport. Ingen test blev sprunget over. Også 285 Python-test og begge simulatorbuilds bestod. iOS-tilladelser, opdatering fra et rigtigt ur, tilbagekaldt adgang og strømforbrug mangler afprøvning på fysisk telefon.

<!-- testflight-7.1.1-4409:start -->
### TestFlight 7.1.1 (4409)

- Kildecommit og tag: `4a738fb896a0cf6f1b94f7a819748d1dfb1be4c2` / `testflight-7.1.1-4409`.
- Tests: 2373/2373 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-23T13:27:28.994622+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/52cb9ff7-9d2d-4538-a554-f203f5f84796).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4409:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 23. december 2026 · Gåtur, hurtige kulhydrater og prognosekontrol

- Du kan planlægge, starte og afslutte gåture fra Hjem, Madfoto og beregneren. Du kan flytte en påmindelse eller aflyse turen. Ingen af delene registrerer eller flytter mad eller insulin. Kun afsluttede ture indgår i efterkontrollen.
- Under Gåture og medicin kan du vælge læseadgang til gåture og separat til valgte medicinregistreringer i Sundhed. Medicin vises fra iOS 26. Overlappende gåture tæller kun én gang. Appen gemmer kun start og slut fra Sundhed, højst 90 dage, lokalt og uden ny baggrundsmåling.
- En aktuel gåplan eller igangværende tur sætter insulinforslag på pause. Du kan stadig registrere en taget dosis med bekræftelse. Ved manglende prognosetjek stopper automatisk udfyldning. Beregningsdetaljerne viser forskelle mellem penprofil og prognose, når sammenligningen er tilgængelig. Ingen automatisk ændring af dosis, medicintid eller alarmer.
- Hurtige kulhydrater kan markeres mod lavt blodsukker. De tæller fortsat med i prognosen og sætter insulinforslag på pause, mens de er aktive. Markeringen gælder nye eller rettede lokale registreringer. Tidligere og eksterne poster er ikke omklassificeret. Juice omregnes fra flaskens deklaration og den indtastede mængde.
- Hjem → Forklar kurven → Hvor præcis var prognosen? sammenligner gemte visninger over syv dage med senere målinger fra samme sensor. Ved tilstrækkelige data kan man se personlig kurve, standardkurve og uændret startværdi på de samme målinger efter 30, 60 og 120 minutter. Oversete fald vedrører viste kurver, ikke leverede alarmer. Gåture bruges til efterkontrol. Ny effekt på den personlige prognose er ikke valideret.
- Nightscout skelner fremover mellem motion og kulhydrat i kombinerede poster og tager højde for tidligere motions-id’er uden at omskrive historikken.
- Foreløbig staktest bestod 797/797 inklusive åbning af Min mad og beregneren. Telefonen havde 4408 ved læsekontrol før udgivelsen. Fysisk test af tilladelser, påmindelser på låst telefon og ur samt en rigtig gåtur med efterfølgende sammenligning udestår. Brug testdata til kontrol af logning og kontrollér Watch-versionen først.

<!-- testflight-7.1.1-4408:start -->
### TestFlight 7.1.1 (4408)

- Kildecommit og tag: `d53fb0611f4c5eac0be444a430fa4dca9e403de7` / `testflight-7.1.1-4408`.
- Tests: 2352/2352 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-23T11:22:36.679660+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/5c2c8ca2-bb77-4b05-899a-d3941912900d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4408:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

### 23. december 2026 · Madfoto, favoritter og logning

- Kameraet bruger løbende fokus og eksponering, hvor det understøttes. Efter lokal privatlivskontrol kan OpenAI vise navne, mens iPhone vurderer portionen. Manuelle mængder kan indtastes med det samme.
- Fra Mad og Kamera kan en kontrolleret portion logges direkte uden insulin. Tilføj insulin åbner den eksisterende beregner. Ekstra fotos kan føje varer til en portion med kontrol af kendte gengangere. Stjernen gemmer favoritter. Historik kan bevare den oprindelige portion som reference efter rettelse af totalen.
- Foreløbig kontrol med begrænset stak bestod 797/797 tests. Serverens 15 tests bestod med simulerede svar. Fysisk fokus, LiDAR, netværkstid og genkendelse på virkelige måltider med OpenAI mangler afprøvning på telefon. Tjek fortsat mængder og ingredienser.

<!-- testflight-7.1.1-4407:start -->
### TestFlight 7.1.1 (4407)

- Kildecommit og tag: `219fad1aa003d483c3faf62b562d8c3d6ba34ef3` / `testflight-7.1.1-4407`.
- Tests: 2338/2338 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-23T08:54:29.371267+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/51e09ab7-4561-4c9b-b6de-c6fb951d76e2).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4407:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Hjem, Mad og Insulin efter 4406

På Hjem åbner Mad biblioteket, Kamera åbner Madfoto, og Insulin viser
insulinfeltet øverst i beregneren. Et eventuelt skøn for hurtige kulhydrater
har sin egen knap. Ved historiske målinger kan man vende tilbage til nu.

I [Min mad](MIN-MAD.md) kan man gemme en vare eller en ret direkte og gemme
en enkelt ingrediens fra en ret. En uændret standardportion kan åbne i en
tom kladde. Et korrigeret kulhydrattal kræver stadig et valg. Genbrug af
måltider kopierer ingen tidligere insulindosis. Gem i biblioteket og Log
er separate handlinger.

Appens fem faner følger systemets udseende. Glukosegrafen og den låste
natvisning beholder deres mørke flader. Historik bruger den gemte forbindelse
mellem mad og bolus. Statistik, enhedsstatus og søgning i Indstillinger har
fået enklere adgang til detaljer.

Den første optimerede simulatortest viste seks farveafvigelser i to tests.
Sensor- og batterisymboler bruger nu de fælles statusfarver med samme grænser.
Efter rettelsen bestod alle 797 tests med 1 MiB hovedtrådsstak, herunder
begge åbninger fra Hjem. Den særlige stakgrænse bruges kun til den lokale
test. De tre genveje er set i smal bredde med lys og mørk visning og stor
tekst. Test på fysisk iPhone af genveje, kamera, LiDAR og daglig brug udestår.

App Store Connect forespørges i sider på 50 builds, så hver side kan indeholde
alle tilhørende TestFlight-statusser. Kontrol af alle sider, manglende detaljer,
uploads og den valgte version er bevaret.

<!-- testflight-7.1.1-4406:start -->
### TestFlight 7.1.1 (4406)

- Kildecommit og tag: `5ef95b35ab0bb153e63f4e36ca73af594af4dcff` / `testflight-7.1.1-4406`.
- Tests: 2331/2331 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-23T07:22:14.512655+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/1bd2ca36-2dc3-41d3-8fdc-fedc73ddae02).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4406:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Rettelse efter 4405 – Min mad og Beregner

Tre nedbrud fra den installerede 4405 ramte samme sted i
`PenDoseCalculatorScreen.calculator`. Hovedtrådens kaldestak løb tør for
plads, mens SwiftUI oprettede beregneren. Begge genveje bruger den skærm.
Den optimerede simulatorudgave af 4405 kunne åbne biblioteket med normal
stakplads. Med 1 MiB kunne fejlen genskabes på både biblioteket og beregneren.

Formularen og de to indtastningskort opbygges nu i mindre dele. En separat
SwiftUI-modifikator håndterer de samme opdateringer som før. Ingen ændring
af beregningsregler eller lagrede måltider. Se [lokal test med begrænset
kaldestak](MAC-BUILD.md#test-af-beregner-og-min-mad-med-begrænset-kaldestak).

Den optimerede simulatortest med 1 MiB bestod 796 af 796 test uden genstart
efter rettelsen. Alle 16 forløb, der afbrød testappen før rettelsen, bestod.
De to nye test åbner henholdsvis indtastningsfelterne og søgefeltet oven på
beregneren og kontrollerer, at der ikke gemmes behandlinger.

Nedbruddene i kontrolkørslen efterlod en syntetisk datakilde i simulatoren.
Ved første fulde kørsel fejlede 17 test. Testindstillingerne blev fjernet
med kontrol af kildens test-id og de øvrige simulatorindstillinger.
Ved genkørsel den 22. december 2026 bestod alle 2.331 XCTest uden
oversprungne test, herunder de 17 som først fejlede. Python-kontrollerne
og simulatorbygningerne til iPhone og Watch bestod også. Appkoden var den
samme i de to fulde testkørsler.

Begge genveje skal stadig afprøves på en fysisk iPhone med en ny version.

<!-- testflight-7.1.1-4405:start -->
### TestFlight 7.1.1 (4405)

- Kildecommit og tag: `19741480a8c66db1f4228b3c26743cd3a6a3c033` / `testflight-7.1.1-4405`.
- Tests: 2329/2329 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-22T20:23:13.074451+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/5b5c69c3-6344-49f5-ac4d-0baa98e523e8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4405:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Mad og insulin efter 4404

På iPhone kan man rette gram ud for hver ingrediens, tilføje en vare fra
beregneren og gemme en ret fra Madfoto under **Flere valg**. **Min mad**
skelner mellem gemte portioner og tidligere registreringer. Ved genbrug
følger tidligere insulin aldrig med. Korrektionsgenveje viser insulin først.
Felterne beholder rækkefølgen under redigering. Beregningsreglerne er uændrede.
Se [Min mad](MIN-MAD.md).

Lokalt den 22. december 2026 bestod 2.329 XCTest med syntetiske eksempler
på blandt andet skyr og blåbær. De to test af rækkefølgen efter åbning fra
appikon og højvarsel fejlede først og bestod efter rettelsen. Test af
kameraforløbet med et rigtigt måltid og LiDAR på en fysisk iPhone udestår.

<!-- testflight-7.1.1-4404:start -->
### TestFlight 7.1.1 (4404)

- Kildecommit og tag: `85eddfd2127361c871c2f722ff8fd3ffe782d18d` / `testflight-7.1.1-4404`.
- Tests: 2321/2321 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-22T16:20:21.610504+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/54fd3517-18b3-4f6c-a32d-c21cd013c36f).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4404:end -->

## Privat madgenkendelse efter 4404

4404 er bekræftet installeret på iPhone. Den private server er sat i drift.
En Swift-klient på Mac fik afvist et kald uden kode og godkendt en testbesked
over HTTPS. Ét kunstigt billede af et æble gav et OpenAI-svar efter 3,1 sekunder.
Svaret brugte stavemåden `aeble`. Serveren retter nu kendte omskrivninger af
danske bogstaver, før appen søger lokalt. Samme svar blev afprøvet offline.
Alle 14 servertest bestod. Ændringen gælder kun serveren. Tagget for 4404
er uændret. Tilvalg på iPhone og et rigtigt madfoto fra appen mangler endnu.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Madfoto efter 7.1.1 (4403)

Automatisk madgenkendelse er et særskilt valg under Madfoto → Genkendelse.
Det gælder nye madfotos ved den valgte private forbindelse. Gamle opsætninger
er fortsat manuelle. Kameraet viser tilstanden og kladden viser kilden.
Ved manglende svar bruges den lokale genkendelse. Portionsskøn, kulhydrater,
prognose og logning forbliver lokale. Se [opsætning](OPENAI-OG-PROGNOSE.md).

13 lokale test af serverkoden bestod med simulerede svar. TestFlight
udruller alene klienten. Fysisk efterprøvning af kamera, fotovælger,
LiDAR og blandede måltider med og uden forbindelse udestår.

<!-- testflight-7.1.1-4403:start -->
### TestFlight 7.1.1 (4403)

- Kildecommit og tag: `ea4ad386c7bbf1e6f53d6cbd68cb81ac9b67df7d` / `testflight-7.1.1-4403`.
- Tests: 2311/2311 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-21T19:54:23.202104+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/130ba81e-493b-41b1-81e8-a3360d14017d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4403:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Mad, bibliotek og prognose efter 7.1.1 (4402)

Hjem på iPhone får genvej til Min mad. Beregneren viser ét måltid
først og folder resten ud ved tryk. Historik forklarer tilknyttede
boluser. Madfoto viser ingredienser og kilde til portionen og vælger
kompatible kamera- og dybdeformater. Se [Min mad](MIN-MAD.md).

Hjem forklarer den viste prognose med lokalt opslag af afvigelser
for syv døgn. Statistik viser også ugen opdelt i dage.
[OpenAI](OPENAI-OG-PROGNOSE.md) er et særskilt tilvalg til billeder
og tekstspørgsmål. Serveren er ikke udrullet. Otte lokale test med
simulerede svar bestod. Fysisk efterprøvning af LiDAR, layout,
genbrug af måltider og en eventuel privat forbindelse udestår.
Ingen ændringer af insulindoser, prognosemotor, sensorer eller alarmer.

Første kørsel af 2.311 test havde én fejl. Prognoseknappen ved
tilgængelighedsstørrelse 3 målte 126,33 pt mod grænsen på 120 pt.
I denne visning står enheden nu sammen med tallene i detaljerne.
Testkravet er uændret. Første resultat er bevaret lokalt.

<!-- testflight-7.1.1-4402:start -->
### TestFlight 7.1.1 (4402)

- Kildecommit og tag: `aa1deca44c293e9256b39b12a51df6e058f118e5` / `testflight-7.1.1-4402`.
- Tests: 2299/2299 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-21T16:07:52.855236+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b205a9c5-0d91-4404-87ad-3fa9b243f5fd).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4402:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Madbibliotek og portionsvalg efter 7.1.1 (4401)

**Min mad** samler Ofte, Retter og Varer med fælles søgning i navne,
ingredienser, gemte stregkoder og Frida. Stjernen fastgør favoritter.
Ny ret kan sammensættes uden kamera, og egne varer kan føjes til et foto.
En ingrediens får ingen automatisk vægt fra sin deklaration. Se
[Min mad](MIN-MAD.md) om kopier, standardportioner og redigering.

Ved genbrug fra biblioteket bevarer Log favorittens standardportion og
gemmer dagens mængder i maddagbogen. Senest spist læser bekræftede
lokale måltider ved åbning og valg. Ingen ny baggrundstimer, ændringer
i sensorkommunikation, Liveaktivitet, cloudadgang eller dosisregler.
Fysisk afprøvning af søgning, portionsvalg og redigering på egen iPhone
udestår. Madfoto kræver fortsat kontrol af madvare og mængde.

<!-- testflight-7.1.1-4401:start -->
### TestFlight 7.1.1 (4401)

- Kildecommit og tag: `d56590470dfb20b0926bf64a7ef7d5e9de746a5c` / `testflight-7.1.1-4401`.
- Tests: 2295/2295 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-19T14:10:29.368161+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b1570eb1-5338-4b1a-8fd8-8744284d3efb).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4401:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Maddagbog og genbrug efter 7.1.1 (4400)

Historik har en maddagbog med dagstotal, kategorier og mulighed for
at genbruge en registrering i en ny kladde. Nye måltider fra beregneren
kan gemme ingredienser med mængder og valgfri fedt- og proteinoplysninger
lokalt. Tidligere måltider uden disse oplysninger vises fortsat.
Se [Min mad](MIN-MAD.md) om redigering, korrigerede totaler og genbrug.

Den tomme beregner kan foreslå op til tre retter fra de sidste 90 hele
dage ud over genvejen fra i går. Listen bruger lokale data og eksisterende
opdateringer. Ingen ny baggrundstimer, ændret dosisregel eller overførsel
af tidligere insulin. Fysisk test udestår for betjening med egne måltider,
forslagenes relevans og batteriforbruget over sammenlignelige dage.

<!-- testflight-7.1.1-4400:start -->
### TestFlight 7.1.1 (4400)

- Kildecommit og tag: `87a67feb2e60b86e2bee9e801c96963b7218417c` / `testflight-7.1.1-4400`.
- Tests: 2287/2287 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-19T13:00:22.872576+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9445696f-cb9c-4714-bb8d-d7fdb60217e1).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4400:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Batteriforbrug efter 7.1.1 (4399)

Prognosen genbruger det første opslag i samme synkrone kald og begrænser
søgningen til de seneste minutter. Aldersgrænsen på 330 sekunder og den
nye kontrol efter asynkron beregning er bevaret. HealthKit kan genbruge
allerede indlæste rækker for ventende rettelser og kontrollere deres
aktuelle værdier. Ved genstart eller manglende række bruges databaseopslaget.

På en aktiv, synlig Hjem-skærm flytter graferne stadig tidsvinduet hvert
15. sekund. Timeren henter kun data, når grafens seneste dataopslag er
mindst et minut gammelt, eller uret er stillet tilbage. Uden et ændringssignal
kan der derfor gå op til cirka 75 sekunder mellem opslag ved normal timerdrift.
Nye målinger, rettelser og genåbning udløser fortsat opdatering direkte.

Sensorens minutinterval, Bluetooth og alarmgrænser er uændrede.
Batterigevinsten skal måles på fysisk iPhone med sammenlignelig brug og
samme indstilling for liveaktivitet. Kontrollér også løbende målinger med
låst skærm, grafen ved genåbning og ventende rettelser efter oplåsning.

<!-- testflight-7.1.1-4399:start -->
### TestFlight 7.1.1 (4399)

- Kildecommit og tag: `a26d8e4b98e2ea418edd774f2a9d6e9b6c7c19e8` / `testflight-7.1.1-4399`.
- Tests: 2282/2282 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-18T16:27:04.091555+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/8a0f1d5b-de06-4c44-a50a-fd363bb6773c).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4399:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Libre 2 Plus, widget og alarmer efter 7.1.1 (4398)

Ved start af en aktiv Libre 2 Plus-forbindelse sender telefonen tilmelding
og startkommando i samme Bluetooth-kald. Hvis første gyldige datapakke
udebliver, kan telefonen prøve én ekstra genforbindelse efter cirka to
minutter, når iOS giver den køretid. Kontrollen gælder samme sensor,
forbindelse og tæller. Den afstår under passiv lytning og Watch-overtagelse.
En gyldig pakke nulstiller forsøget. Det er ingen periodisk genstart.

Widgetten springer ens opdateringer inden for fem sekunder over. Ny tid,
rettet historik, ændret visning og udløbet IOB/COB udløser fortsat opdatering.
Ved fornyelse beholder appen den gamle liveaktivitet, indtil iOS har
accepteret en ny. Når liveaktivitet er slået fra, undgås gentagne nulstillinger.
Grafpunkternes farver følger visningens afrunding. Alarmgrænserne er uændrede.
Aktivitetsloggen henter indhold i baggrunden og laver hele tekstudtrækket
ved kopiering eller deling.

Når seneste måling er for gammel, bevares den planlagte alarm for manglende
målinger, hvis telefonen fortsat skal advare. En individuel udsættelse
genplanlægges fra den seneste måling. En særskilt påmindelse om sensorskift
kan aktiveres under Sensor for en direkte sensor med kendt levetid.
Den er som standard slået fra og kan indstilles fra 1 til 48 timer før udløb.

Fysisk opfølgning mangler for genforbindelse med låst skærm, Watch-skift,
alarmer under længere udfald og profilspring, sensorskift og fornyelse på
låseskærmen. Batteriforbrug skal sammenlignes over ens perioder uden opladning.
Test med syntetiske målinger fastslår hverken årsagen til et tidligere udfald
eller en bestemt strømbesparelse.

<!-- testflight-7.1.1-4398:start -->
### TestFlight 7.1.1 (4398)

- Kildecommit og tag: `405f2db043d2fdc8a56958cd48bbcbba5041ce7d` / `testflight-7.1.1-4398`.
- Tests: 2259/2259 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-17T16:24:13.897209+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/87ac651d-942b-48e6-b89e-dd8bbb3359d4).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4398:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Mindre arbejde pr. måling og ingredienser efter 7.1.1 (4397)

Ved en række rettelser i Apple Sundhed slås den aktuelle måling op via
dens Core Data-id, når det stadig passer til målingen i køen. Ved genstart
eller udskiftning af rækken bruges det oprindelige opslag. Værdierne
aflæses på ny. Under en række historiske rettelser tjekkes eksportkøen
igen ved afslutning og ved mulig konflikt om et nyere tidspunkt. Nye
målinger og genforsøg kommer fortsat direkte til.

Hovedgraf og minigraf henter overlappende tidsrum samlet ved opdatering.
Widget og liveaktivitet genbruger grafopslagets nyeste rækker til at
beregne ændringen. Ved tvivl om rækkefølgen bevares det separate opslag.
Sensorinterval, varsler, beregningsregler, låseskærmens opdateringsrytme
og indstillinger for eksport til Apple Sundhed er uændrede.

Madfoto kan suppleres med flere ingredienser og gemmes som en ret i
Min mad uden logning. Se [Min mad](MIN-MAD.md) om redigering fra
beregneren, kilden til vægten og valgfrit LiDAR-skøn for ét helt æble.

Fysisk opfølgning mangler for strømforbrug med og uden liveaktivitet
i sammenlignelige perioder uden opladning, eksport efter oplåsning,
visning på låseskærmen og registrering fra kameraet. Færre opslag
dokumenterer ingen bestemt batteribesparelse.

<!-- testflight-7.1.1-4397:start -->
### TestFlight 7.1.1 (4397)

- Kildecommit og tag: `4ee0cee18d0653b66ae488ffc2de6738a50fa3b0` / `testflight-7.1.1-4397`.
- Tests: 2240/2240 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-16T18:58:59.433419+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/63ee61c6-3e5e-4c44-8519-6c8b5d99e991).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4397:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Måltidsnavne og navigation efter 7.1.1 (4396)

Hjem fremhæver beregner, madfoto og de lokale tal for aktiv insulin og
kulhydrater. Historik og beregneren viser måltidsnavn og faktisk portion.
Se [Min mad](MIN-MAD.md) om lokale navne, frivillige miniaturebilleder,
genbrug, seneste favoritter og dokumenterede femtimersforløb.
Statistik samler ekstra nøgletal under detaljer. Enheder viser seneste
måling på telefonen og eventuel resterende sensortid. Indstillinger viser
op til to seneste tilgængelige sider og genkender flere søgeord.

En understøttet aktiv liveaktivitet på iPhones låseskærm kan åbne den
eksisterende beregner via **Beregn**. Genvejen indeholder ingen dosis,
bekræftelse eller logning. Aktuelle højhandlinger fra 4396, sensoropvarmning
og beskeden om at åbne appen har forrang. Uændrede doserings- og alarmregler.

Åbne fysiske kontroller omfatter skift mellem genvejen og en reel
højhandling på låst iPhone, optagelse af madfoto, tilvalg af miniature,
genåbning og sletning samt aflæsning under et faktisk sensorskift.

<!-- testflight-7.1.1-4396:start -->
### TestFlight 7.1.1 (4396)

- Kildecommit og tag: `64404f0ae730c5be56d8d876809bec831e43a5e3` / `testflight-7.1.1-4396`.
- Tests: 2229/2229 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-16T15:56:27.539882+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/6873736d-9ff3-4f1f-9780-ad45bc0f847d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4396:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4395:start -->
### TestFlight 7.1.1 (4395)

- Kildecommit og tag: `f947fa2a6c979a373c88db52185eefe430d28ac7` / `testflight-7.1.1-4395`.
- Tests: 2215/2215 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-16T11:57:14.769829+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d74e3394-a0d1-4732-84e2-69d23115c539).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4395:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Insulin fra en aktiv liveaktivitet efter 7.1.1 (4395)

Når iOS accepterer et aktuelt "Højt om lidt" eller en almindelig, straks
afsendt højalarm, kan iPhone vise **Se forslag** ved den tilhørende måling.
Den bruger den eksisterende liveaktivitet på låseskærmen. Ingen ekstra besked,
timer eller løbende beregning. På iOS 16 går genvejen til appen.

På iOS 17 og nyere kræver knapperne lokal godkendelse. Første tryk kalder
penberegneren med nul nye kulhydrater. Et positivt, kontrolleret samlet
forslag kan også indeholde tidligere mad. Det er kun et forslag. **Ret i app**
åbner beregneren uden at overføre dosis. Kun **Registrér … E taget** kan
logge insulin, og kun når brugeren rent faktisk har taget den viste mængde.
Appen kan ikke give insulin. Ved tvivl om lagring kontrolleres Historik.

Tilbuddet gælder højst 90 sekunder. Forslaget gælder højst 30 sekunder
inden for samme periode. Begge udløber ved ny måling eller ændret
behandlingsgrundlag. Et særskilt engangstryk kræver en ny, identisk vurdering
af sensor, måling, behandlingsdata, profil og dosis. En genstart kan ikke
genskabe tilladelsen. Faldende trend, prognose med risiko for lavt blodsukker,
afventende pizzavurdering, behov for ampulskift eller åben kladde
henvises til appen. Alarmregler og penberegnerens doseringsformel er bevaret.

Test med syntetiske data omfatter udløb, afvisning af ændrede data,
gentagne tryk, en enkelt registrering, genveje og gengivelse ved to bredder.
En låst fysisk iPhone skal stadig afprøves ved et reelt højvarsel for
at verificere godkendelse, opdatering og placering på låseskærmen.
Ingen testinjektion eller fiktiv behandling i den personlige historik.

## Liveaktivitet efter 7.1.1 (4394)

Glukose og samtidige lokale IOB/COB-opdateringer deler graf og data inden
for samme måling. Liveaktiviteten kan springe en identisk gentagelse over
i de første fem sekunder. Nye måletidspunkter, rettelser og ændringer i
status skal stadig vises. Opslag på den nyeste værdi og tidspunktet kan
ske direkte i de komprimerede data. Grafens størrelse tilpasses kun ved behov.

Ved genåbning fornyes en kørende aktivitet tidligst efter fire timer.
Manuel genstart og påmindelsen efter syv timer og et kvarter er bevaret.
En kort åbning starter derfor ikke nødvendigvis en ny fuld periode.

En simuleret time med 60 målinger, én gentagelse pr. måling og fem
genåbninger gav 60 opdateringer og ingen genstarter mod 120 og fem i 4394.
Alle 60 målinger kom med. Uden gentagelser eller genåbninger gav begge
versioner 60 opdateringer. Forsøget måler kald. Batteriforbrug med aktiv
låseskærmsvisning, fornyelse over natten og skift til baggrund under
fornyelse skal fortsat afprøves på fysisk iPhone.

<!-- testflight-7.1.1-4394:start -->
### TestFlight 7.1.1 (4394)

- Kildecommit og tag: `6c8ac15a875980adc08103c240dcbc3c02765d6f` / `testflight-7.1.1-4394`.
- Tests: 2208/2208 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-14T11:55:08.434075+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/105c5391-8ecc-4fb4-8100-11d365c34359).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4394:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Visuel opdatering efter 7.1.1 (4393)

På Hjem åbner et tryk på glukoseværdien målelisten. Visning samler
målinger, justering, minigraf og statistik. Hold Visning nede for at se
den oprindelige kurve, når efterbehandling er aktiv. Langt tryk på Sensor
bevarer kalibrering. Låst natvisning beholder de seks genveje.

Prognosen har en selvstændig række under grafen. Ved stor skrift kan
tallene åbnes i den samme detaljevisning. På iPhone kan den kompakte
statistik foldes ud. Visning giver adgang til det fulde overblik og
periodevalget følger stadig den eksisterende statistik. Lydløs og
Måltidsro har hver sin afslutningsknap. Fordeling ved ampulskift viser
begge valg i fuld tekst.

Historik viser, hvor mange af dagens poster filtrene skjuler. Vis alle
gælder den viste dag og ændrer ikke de gemte filtre. I beregneren er det
den aktuelle automatiske udfyldning, der får mærket Udfyldt automatisk.
Et manuelt indtastet tal har stadig sin egen status, selv når det er
identisk med forslaget. Madfoto leder til den første uafklarede madvare
eller mængde. Valget skal stadig godkendes før overførsel.

Statistik samler periodevalget og undgår at vise det forrige resultat
med den nye periodes titel. Enheder har en direkte vej til at tilføje en
enhed. Indstillinger viser buildnummer og kan søge på de samme ord som
alarmvisningen. På Watch og widgets prioriteres seneste måling og alder
ved lange kildenavne.

Ændringerne vedrører visning og navigation. Beregningsregler, alarmer,
sensordata og billedgenkendelse er uændrede. Fysisk afprøvning af tryk,
tastatur, VoiceOver, kamera, Watch og widgets udestår. Simulatorbilleder
med syntetiske data og testresultater opbevares uden for Git.

Under simulering af ampulfordeling meldte SwiftUI om en ugyldig
rammestørrelse. Samme advarsel ses i sammenligningen før ændringerne.
Både den smalle og den brede visning bestod layoutkontrollerne. Kontrollér
også ampulvalget med stor skrift på en fysisk telefon.

<!-- testflight-7.1.1-4393:start -->
### TestFlight 7.1.1 (4393)

- Kildecommit og tag: `7b4b7bf46a845b20d01681cf01e9ac0cde02248c` / `testflight-7.1.1-4393`.
- Tests: 2201/2201 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-13T15:27:13.113748+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4bb9875f-6441-414b-a082-8cb49d429b65).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4393:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4392:start -->
### TestFlight 7.1.1 (4392)

- Kildecommit og tag: `74c05344388177c853e393d09ce774d44fe5523f` / `testflight-7.1.1-4392`.
- Tests: 2193/2193 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-13T09:46:58.555979+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/746a6b22-f4a9-4b8d-915c-c155d9c1fc72).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4392:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Madfoto, bolusberegner og kulhydrathjælp efter 4391

Madfoto bruger den lokale billedmodel på hele fotoet, hvis en enkelt
uafklaret vare ikke fik brugbare alternativer fra billedudsnittene.
Ved modstridende forslag som mandel og mandarin kan man vælge vare og
se kulhydrat pr. 100 g. Skift mellem forskellige varer kasserer det
gamle fotoskøn, inklusive en valgt brøkdel. En særskilt indtastet vægt
bevares. For citrus bruges vægt uden skræl. Klementin og satsuma kan
føre til et synligt valg af mandarin fra den lokale Frida-tabel.

Beregneren samler Madfoto, Min mad og I går ved måltidet. Tryk på den
aktuelle glukose for manuel indtastning. Insulinforslag og dosis til
logning har hver sit felt. Prognose, doseringsregler og alarmgrænser
er uændrede. En åben beregner kan forny et kortvarigt gramforslag via
sit eksisterende ur, uden at overtage en manuel dosis eller udløse
ekstra opdateringer af en automatisk måltidsdosis.

På Hjem kan beregnerknappen vise et kortvarigt skøn for hurtige
kulhydrater fra samme 30-minutters vurdering. Vurderingen sker efter
alarmbeslutningerne på det gemte sensorgrundlag og uden nye varsler.
Den kræver et aktuelt grundlag, en bekræftet profil og klar lokal logning.
Skønnet udløber efter højst 30 sekunder eller tidligere ved for gammel
måling. Tryk åbner beregneren med en frisk vurdering og uden overførsel
til måltidsfeltet. Ingen behandling gemmes ved visning.

To lokale prøver på små billedudsnit med et simuleret første gæt på
mandel gav mandarin som første alternativ. De dokumenterer kun dette
korrektionsforløb. Fuld kameragenkendelse, dybdemåling, vægtpræcision
og visning ved en ny fysisk sensormåling skal afprøves på iPhone.
Softwaretest dokumenterer ingen klinisk effekt.

<!-- testflight-7.1.1-4391:start -->
### TestFlight 7.1.1 (4391)

- Kildecommit og tag: `eaf622bc0c289aa1125b0c2d382bc6f9725f7bc8` / `testflight-7.1.1-4391`.
- Tests: 2180/2180 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-12T12:53:29.061322+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/98ced0e9-1dbf-4ef2-aa54-a304c794056d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4391:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4390:start -->
### TestFlight 7.1.1 (4390)

- Kildecommit og tag: `9161a608cc4e3dd32757f8a17d17635532265102` / `testflight-7.1.1-4390`.
- Tests: 2175/2175 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-12T09:07:24.405152+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/a2e14158-192b-4053-a111-84b2634f177e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4390:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4389:start -->
### TestFlight 7.1.1 (4389)

- Kildecommit og tag: `c05b503a4c310e3d366178b8c8477f6b5955fe90` / `testflight-7.1.1-4389`.
- Tests: 2169/2169 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-12T08:21:59.310333+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9ad2bc16-39ca-4196-8461-3ee57d5e3a90).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4389:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4388:start -->
### TestFlight 7.1.1 (4388)

- Kildecommit og tag: `a23bb5956372efa14a2b827d64915053d5ee4044` / `testflight-7.1.1-4388`.
- Tests: 2158/2158 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-07T16:47:42.664616+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/e6a9b6cb-ce7b-47ca-8afa-6f61d36912ee).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4388:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4387:start -->
### TestFlight 7.1.1 (4387)

- Kildecommit og tag: `ba1022af537eac61ec7a682beddfaa99066aba14` / `testflight-7.1.1-4387`.
- Tests: 2156/2156 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-07T15:31:01.350422+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4f93df2a-2cc5-49ee-9e3c-398a30bfd1a6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4387:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4386:start -->
### TestFlight 7.1.1 (4386)

- Kildecommit og tag: `bcf4b0a438c23b2db0f6c20c1bbd9e04af73e84d` / `testflight-7.1.1-4386`.
- Tests: 2139/2139 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-07T13:14:01.514766+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/ebbe1b13-7194-4d25-9141-ebe060bd4b5e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4386:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4385:start -->
### TestFlight 7.1.1 (4385)

- Kildecommit og tag: `a612deaa7584bc3fe75ebafe4f6fb2f7ab1d2b50` / `testflight-7.1.1-4385`.
- Tests: 2129/2129 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-07T11:36:26.827968+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/5c3fd380-81ac-445e-9795-e261d5e118ce).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4385:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4383:start -->
### TestFlight 7.1.1 (4383)

- Kildecommit og tag: `0e0a30d1db77d733efc5acb80fe188dfe39bd17a` / `testflight-7.1.1-4383`.
- Tests: 2126/2126 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-07T10:06:03.581452+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/96a65742-707e-49e4-b2a0-8b577d389af2).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4383:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4382:start -->
### TestFlight 7.1.1 (4382)

- Kildecommit og tag: `7667ad0dbddc1a65983209a277e178e81986a83c` / `testflight-7.1.1-4382`.
- Tests: 2109/2109 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-06T17:13:40.810157+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/90bf9b79-de0d-448a-8651-96c8e7afd2a6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4382:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4381:start -->
### TestFlight 7.1.1 (4381)

- Kildecommit og tag: `bb5de3a7d0a838aaeaf6da00713d4ebd5bfd19a2` / `testflight-7.1.1-4381`.
- Tests: 2106/2106 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-05T07:54:50.500486+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/0a623d74-f5b3-4e4b-81a4-4b49136b6139).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4381:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4380:start -->
### TestFlight 7.1.1 (4380)

- Kildecommit og tag: `bb7ff2e93347b5f954a9b7e6be505bc3848bdc4f` / `testflight-7.1.1-4380`.
- Tests: 2101/2101 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-04T21:18:52.031982+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/c34e8b87-578b-40bb-8932-5ed6d98ef75a).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4380:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4379:start -->
### TestFlight 7.1.1 (4379)

- Kildecommit og tag: `1f0ab95cfe4dbb7a87d383599398b3af8d3ed60b` / `testflight-7.1.1-4379`.
- Tests: 2097/2097 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-04T17:58:02.860553+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4d197762-c669-49b0-8a91-ac56e126eeb2).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4379:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4378:start -->
### TestFlight 7.1.1 (4378)

- Kildecommit og tag: `6c978769e8a0aa8f1e693e03cea043d5697e4d2c` / `testflight-7.1.1-4378`.
- Tests: 2085/2085 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-04T16:10:29.238385+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f6541f90-af0e-4257-b1c7-66177d208c80).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4378:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4377:start -->
### TestFlight 7.1.1 (4377)

- Kildecommit og tag: `56b83d4141cf8a4be22ae0f5f795a09baddd534b` / `testflight-7.1.1-4377`.
- Tests: 2076/2076 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-04T14:55:40.597078+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/da9a1e7f-4168-4d7c-b15f-6c36b0e077ff).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4377:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4376:start -->
### TestFlight 7.1.1 (4376)

- Kildecommit og tag: `cd8ab0e985c658d621ed2ab6c9e63e0b16a9ba39` / `testflight-7.1.1-4376`.
- Tests: 2069/2069 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-04T12:27:29.956069+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/2bfe804d-b1d9-4bad-9b63-5bd29d4e3f7d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4376:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4375:start -->
### TestFlight 7.1.1 (4375)

- Kildecommit og tag: `24600c019e588c4c75890b30b6b081411dc3820e` / `testflight-7.1.1-4375`.
- Tests: 2068/2068 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-12-03T12:17:46.292642+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/c7ef2c8b-29e7-423e-8dfb-9796e5e4346d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4375:end -->

## Lokalt efter 4375 · Opfølgning på langsomme måltider

På iPhone viser scenariegrafen den modellerede andel af måltidets kulhydrater, som ligger efter grafens slutning. Pizzapåmindelsen åbner den eksisterende beregner med en ny vurdering. Hvis måltidet og sensordata kan verificeres, vises den målte glukoseændring over de seneste 15–20 minutter. Ændringen ligger i de tre eksisterende filer til måltidspåmindelse, beregnervisning og visningsmodel. [Kildesammenligning, replay og prioritering](GLUCOSE-FORECAST.md#slow-meals-and-pizza-reassessment-on-iphone-december-2026).

Hele arbejdstræet bestod 2.077 af 2.077 XCTest med nul oversprungne. Projektets 236 Python-tests, begge Watch-selvkontroller og simulatorbuilds til iPhone og Watch bestod. Det usignerede iPhoneOS Release-build bestod, og appens eksekverbare fil blev verificeret som arm64. Simulatorens scenariegraf blev gennemgået med syntetiske data i mørk visning med mmol/L og lys visning med stor tekst og mg/dL. Fysisk levering af påmindelsen på låst iPhone og prognosens træfsikkerhed i hverdagen kræver særskilt afprøvning. Kandidaten afventer review.


De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4374:start -->
### TestFlight 7.1.1 (4374)

- Kildecommit og tag: `16ff68a84c6123db82550c3e55e136fb4a8f32cd` / `testflight-7.1.1-4374`.
- Tests: 2057/2057 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-29T11:23:54.045931+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/23305188-a450-466c-9e16-b8b781586930).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4374:end -->

## Lokalt efter 4374 · Scenarieprognose i iPhones bolusberegner

Beregneren viser den registrerede prognose og effekten af de synlige, endnu
ugemte felter på samme to-timersakse. En pizzapåmindelse medregner alene
den nye dosis. Et tidligere godkendt personligt Home-estimat kan vises som en
særskilt reference ved samme gyldige data. Ved en ny måling kan grafen være
skjult, indtil beregnerens næste almindelige opdatering er færdig.

- `GlucoseForecastEngine.swift` genbruger den betingede måltidskurve og de eksisterende optagelseskurver.
- `TreatmentEditorViewModel.swift` og `TreatmentEditorView.swift` læser kladden, afviser forældede resultater og tegner grafen.
- `GlucoseForecastDataAdapter.swift`, `GlucoseForecastMLModelStore.swift`, `GlucoseForecastMLPresentation.swift` og `RootHomeView.swift` knytter Homes accepterede ML-resultat til det oprindelige datagrundlag.
- De 11 nye tests ligger i `GlucoseForecastEngineTests.swift`, `TherapyMetricsTests.swift`, `RootHomeInteractionTests.swift` og `CarbohydrateAdviceIntegrationTests.swift`. Hele det lokale arbejdstræ bestod 2.076 af 2.076 XCTest med nul oversprungne. De 236 Python-tests, de to Watch-selvkontroller samt iPhone- og Watch-simulatorbuilds bestod. Det usignerede Release-build til iPhoneOS bestod, og det færdige program blev verificeret som arm64.
- Simulatorbilleder med syntetiske data blev gennemgået i mørk visning med mmol/L og i lys visning med stor tekst og mg/dL. Scenariets træfsikkerhed i praksis samt batteriforbruget på en fysisk iPhone er ikke målt.


De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4373:start -->
### TestFlight 7.1.1 (4373)

- Kildecommit og tag: `9fa29b876f49c1add66c63b698b57d199033aaca` / `testflight-7.1.1-4373`.
- Tests: 2046/2046 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-26T20:06:07.744189+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d6333f7d-4dc1-414d-8ed6-680e6b7a41a6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4373:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4372:start -->
### TestFlight 7.1.1 (4372)

- Kildecommit og tag: `246c82da2cc5da6786130d0d7df2c91977136c05` / `testflight-7.1.1-4372`.
- Tests: 2046/2046 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-24T11:36:55.651163+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/87a419d5-cd03-462c-948d-5252448d55f1).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4372:end -->

## Kortere arbejde ved modtagelse af glukose på iPhone

På iPhone med build 4372 måltes pauser på 0,77 og 1,51 sekunder ved modtagelse
af Libre-data. Begge profiler viste opslag efter tre seneste målinger både før
og efter lagring. De opslag bruges til forsinket Loop-deling. Historikken hentes
nu først ved en måling, der skal deles ad denne vej, og læses på ny efter en
vellykket lagring, hvis Loop igen får brug for den. Tidsgevinsten på en fysisk
iPhone afventer en måling med den nye version.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4371:start -->
### TestFlight 7.1.1 (4371)

- Kildecommit og tag: `29751fc1fe6a46c60a12b7fb54ec11bb4ea74260` / `testflight-7.1.1-4371`.
- Tests: 2043/2043 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-23T06:40:55.317609+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/6090bc4f-0369-4d1b-9bcf-16dcc94eb742).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4371:end -->

## Apple Watch · ændring siden sidste måling

Når iPhone leverer målingerne, viser uret kun en ændring, hvis de to seneste
punkter har forskellige måletidspunkter, ligger højst 21 minutter fra hinanden
og højst 100 mg/dL fra hinanden. Ved en enkelt måling eller et hul i historikken
kan man fortsat se glukosetallet. To ens, sammenlignelige værdier viser et
målt nul. Kontrollen gælder også den udvidede Watch-notifikation og data, som
urskiven har gemt fra en tidligere telefonversion. Fysisk visning på det
opdaterede ur afventer installation fra TestFlight.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4370:start -->
### TestFlight 7.1.1 (4370)

- Kildecommit og tag: `b62af1af87167578c5a05f328cffd8d67de57e0f` / `testflight-7.1.1-4370`.
- Tests: 2035/2035 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-22T18:26:15.504759+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/ff04e1b8-9726-4989-9a97-cc5dc9949ff0).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4370:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4369:start -->
### TestFlight 7.1.1 (4369)

- Kildecommit og tag: `6b54e0f9d5178e2edb0719dd4e0bdb86e2592ded` / `testflight-7.1.1-4369`.
- Tests: 2032/2032 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-22T13:14:31.392131+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/415d0ee8-43a5-4b9c-92e4-307972f14d77).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4369:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4368:start -->
### TestFlight 7.1.1 (4368)

- Kildecommit og tag: `6ebee27dff63714cae16e450fcad070f9bc9a055` / `testflight-7.1.1-4368`.
- Tests: 2027/2027 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-19T09:19:45.018926+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f0153d58-d63e-4251-940f-4c8f9ea0bc46).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4368:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Lettere køstatus til Apple Sundhed — 23. november 2026

Behandlingseksporten genoptalte tidligere insulin-/kulhydratkøen ved enhver
varig databasegemning, også glukose alene. En skrivekvittering kunne desuden
udløse samme optælling både gennem save-observeren og sin egen callback.
Den eksisterende writer genbruger nu den seneste vellykkede optælling, når
behandlingerne er uændrede. Kun optællingen samles; glukosegemningen er fortsat
et genforsøgssignal for selve Sundhedseksporten.

Relevante behandlingsændringer, eksplicit statusopdatering, tilgængelighed,
kildeskift og slettekvitteringer giver frisk optælling. Samtidige forespørgsler
samles på den eksisterende kø; resultater fra en ældre revision, datakontekst
eller cutoff afvises. Læsefejl giver ukendt status og kan genforsøges. De samme
fire tælleforespørgsler og hele køens omfang bevares. Eksportens udvælgelse,
skrive-/sletningsrækkefølge, stabile ID'er, versionsnumre, kvitteringer,
indstillinger og genforsøgsregler er uændrede. Glukoseeksporten er ikke ændret.

Otte nye tests bruger den faktiske writer og syntetiske databaser. De dækker
12 glukosegemninger uden ekstra optælling, relevante oprettelser/rettelser/
sletninger, 20 overlappende forespørgsler, afvist gammelt resultat, delvis
læsefejl og genforsøg, ændret cutoff/kontekst, autorisationsopdatering samt
fælles optælling efter skrivekvittering. En rigtig SQLite-batchsletning med
merge uden save giver også frisk status; glukose-only merge gør ikke. Fire eksportforsøg ved fejlede
Sundhedsskrivninger bevares med kun én optælling af den uændrede kø.

Indledende validering: 2042/2042 XCTest bestået, herunder de syv nye tests,
0 fejl/skipped; 236 Python-tests og 30 + 24 syntetiske Watch-kontroller bestod.
XCTest-kvittering: `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261123T054412Z-63049/`.
Slutgennemgangen tilføjer særskilt dækning af batchsletning, som ikke sender
en almindelig save-hændelse. Første releasekørsel med 4371 stoppede på den nye
tests antagelse om `hasChanges == false` efter merge; de øvrige kontroller
bestod. Testen kontrollerer nu direkte fravær af save-hændelsen, da merge kan
ændre registrerede relationer uden en gemning. Den fejlede kvittering bevares
under `build/testflight-7.1.1-4371/test-failed-context-assumption/`.
Den endelige kode gentestes med Apples valgte buildnummer; faktisk resultat
og Apple-status registreres ved udgivelsen.
Læsende kontrol fandt xDrip4iO5 7.1.1 (4370), bundle
`com.GFZ896KN66.xdripswift`, på den parrede iPhone. Der er ikke udført lokal
installation eller fysisk afprøvning af den ændrede kode; faktisk HealthKit-
levering og hastigheds-/batterigevinst er ikke målt i denne opgave.

## Ampulskift fra Home og fælles snooze — 22. november 2026

Indledende validering før release; faktisk udgivelse fremgår af TestFlight-afsnittet øverst.

Home-knappen “Ny ampul” tilbød kun en ny fuld ampul, selv om fordeling af en
faktisk dosis allerede fandtes i beregneren og behandlingseditoren. Dialogen har
nu også “Skift under dosis”, som åbner den samme beregner med fokus på insulin
og kort vejledning. Gammel rest/baseline bevares indtil den eksisterende
fordelingsbekræftelse. En forældet baseline, manglende lokal kilde/readiness,
skærmlås eller allerede åben beregner må ikke omgås. Almindeligt ampulskift er
bevaret. En allerede logget dosis rettes fortsat gennem Treatments; åbning af
den nye genvej registrerer intet og ændrer ingen tidligere behandling.

Fælles “Lydløs” blev kun startet ved brugerens snooze af Høj/Akut høj. Hurtig
stigning var udtrykkeligt undtaget i både kode og tests. Den starter nu samme
fælles pause gennem varighedsvælgeren og notifikationshandlingen, også før
appafhængighederne er klar. Automatisk alarmgentagelse starter fortsat ikke
fælles pause. Den eksisterende gruppe og beskyttelsen af Lav, Akut lav, Snart
lavt, manglende målinger og sensorfejl er uændrede; ingen Watch-protokol ændres.
Kontakterne viser nu den effektive snooze og seneste relevante sluttid. Slås
en dæmpet række fra, afsluttes fælles pause og rækkens egen snooze; andre
selvstændige snoozes bevares. Annullering af en varighedsvælger sletter ikke en
eksisterende snooze. Et gammelt høj-/stigningsvarsel må ikke stoppe en nyere
beskyttet alarms lyd.

Validering: `scripts/local-build.sh release-test` bestod med 2035/2035 XCTest,
0 fejl/skipped, alle otte krævede Watch/Libre-suiter, 236 Python-tests samt
30 og 24 syntetiske Watch-kontroller. Begge simulatorbuilds bestod. Tests for
Hurtig stigning er tilføjet til de tidligere Høj-scenarier; forventningen om,
at Hurtig stigning aldrig starter fælles pause, er bevidst ændret. Der er 47
alarmnotifikationstests og 45 ampultests, inklusive ny Home-start uden
lagerændring, eksisterende logning/fordeling, begge snooze-retninger, koldstart,
annullering og uafhængige deadlines. Diff-kontrollen bestod.

Kvittering og testbilleder ligger uden for Git:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261122T173208Z-14456/`.
Beregneren er renderet i simulatorens UIHosting-vindue med normal/stor tekst,
og det eksplicitte insulinfokus er kontrolleret. Dette er ikke en fysisk test
af Home-dialogens tryk eller af alarmlevering/lyd på iPhone og Watch. Ved den
indledende validering var der ikke udført installation, signeret arkiv, unsigned
iPhoneOS-build eller upload. Releaseforløbet vælger særskilt buildnummer og
tester det præcise release-checkpoint som normalt.

## iCloud-arkivering af gamle releasebeviser — 22. november 2026

Ejeren har godkendt, at ældre afsluttede releases flyttes til sit private
iCloud Drive-arkiv, og at samme vedligeholdelse forsøges efter fremtidige releases.
Det er en ændring af Mac'ens vedligeholdelsesværktøjer; iPhone-/Watch-appen,
release-tagget og buildnummer 4369 ændres ikke.

Aktiv 4369 og seneste tidligere verificerede 4368, aktive/historiske checkouts,
Git-objektgendannelse og delte byggecaches forbliver lokale. Uafsluttede eller
ukendte releases er ikke omfattet. For de 77 ældre afsluttede releases er der
målt 55,92 GB allokerede filer, heraf 41,82 GB private APFS-blokke. Dette er en
forhåndsopgørelse, ikke et bevis for faktisk frigivet plads.

Vedligeholdelsen har en særskilt lokal opt-in-konfiguration, katalog,
kontrolsummer og genoptagelsesjournal. Fuld upload, faktisk lokal frigivelse,
genhentning og kontrol af gendannet indhold/metadata kræves før originalerne
fjernes. iCloud-filen bevares; kun dens lokale download frigives. Buildlås,
Apple-kontrol, fil-/proceskontroller og beskyttelse af de to nyeste releases
genbruges. Almindelig oprydning genkender en lokal arkivkvittering uden at hente
gamle pakker fra iCloud. Se MAC-BUILD.md for arkivering og gendannelse.

En 256 KiB syntetisk fil har gennemført faktisk iCloud-upload, eviktion og
SHA-256-identisk genhentning. Native tar-prøver har bevaret komprimerede filer,
filrettigheder, tidsstempler, links og ekstra attributter; den uafhængige prøve
omfatter også ACL og resource fork. Projektets faktiske arkiver må først
frigives efter samme kontrol. Alle 236 lokale Python-tests bestod, herunder
25 nye arkiveringstests, 60 oprydningstests og 35 release-guardtests. Swift-
hjælperen kompilerede, og shellsyntaks samt diff-kontrol bestod. Der er ikke
kørt XCTest eller nye iPhone-/Watch-builds: appkoden er uændret.

Den faktiske arkivering er afsluttet: 77 releases, 83 oprindelige mapper og
1.231.130 fil-/mappeposter er pakket i 29,68 GB i privat iCloud Drive under
`xDrip-arkiv`. Alle pakker har gennemført upload, lokal frigivelse, genhentning
og fuld kontrol af gendannet indhold/metadata før originalerne blev fjernet.
Slutkontrollen bekræfter alle 77 som uploadet og uden lokale datablokke. Der er
ingen efterladte lokale pakkefiler eller gendannelsesmapper fra kontrollen.
Det lokale katalog med manifester, kontrolsummer og journaler bevares (ca. 2,50 GB).

En Codex-opdatering afbrød kørslen efter ni afsluttede arkiver; genoptagelsen
sprang disse over og fortsatte uden nulstilling. En midlertidig iCloud-fejl
(NSCocoaErrorDomain/4355) blev afventet med originalerne bevaret, hvorefter
arkiveringen fortsatte. Den dokumenterede `restore-archive`-kommando er også
praktisk afprøvet på 4288: indhold og eksternt signeringsoutput blev gendannet
og verificeret i en ny lokal testmappe. Testkopierne og arkivets lokale download
blev derefter frigivet igen.

Alle 231.032 poster i 4368, 4369 og de uafsluttede 4312, 4353 og 4357 er
uændrede i den afsluttende metadata-/identitetskontrol; 36 kontrolfilers SHA-256
og alle fem mappers indholdslister matcher også. Kildecheckout og Git er bevaret.

Den målte ledige plads steg fra ca. 11,9 GB efter pilotarkiveringen til ca.
33,0 GB efter slutkontrol og gendannelsesprøve. Dette er Mac'ens observerede
nettoændring under forløbet, hvor en Codex-opdatering også fandt sted; det er
ikke en isoleret måling af hver slettet fil. Forhåndsestimatet på 42–56 GB må
ikke omtales som faktisk frigivet plads. Arkivkørslernes egne delmålinger er
gemt i rapporterne.

Lokal automatisk arkivering er aktiveret efter fremtidig fuldført releaseoprydning;
normal iCloud-ventetid er 120 sekunder pr. trin. En udestående overførsel bevarer
originalerne/journalen og kan genoptages ved næste kørsel. 4369 og 4368 bliver
fortsat lokale; ved næste release flyttes beskyttelsen til de to nyeste.

Vedligeholdelseskode: `6220e731`. Samlet kørselsrapport:
`build/release-automation/archive/report-1795363198448395000.json`.
Test-, gendannelses-, sky- og bevaringskontroller ligger uden for Git i
`~/DeveloperBuildData/xDrip/maintenance/icloud-archive-20261122/`.

## Rettelse og opdatering af “I går” — 22. november 2026 (4369)

Måltidsgenvejen valgte også gemte hurtige kulhydrater fra dagen før. Udvælgelsen
udelader nu både typen Hurtig og registreringer med den eksisterende hurtige
30-minutters optagelsestid. Den nærmeste normale/langsomme registrering inden for
det samme tidsvindue kan stadig foreslås; uden en egnet registrering skjules
knappen. Dette gælder kun genvejen. Behandlingshistorik, COB og dosisregler er
uændrede, og madtypen bruges ikke som bevis for hypobehandling.

Fire nye regressionstests kører gennem produktions-viewmodellen og databaseopslag:
almindeligt måltid frem for nærmere hurtige kulhydrater, kun hurtige poster ved
genåbning, gamle poster uden metadata samt ændret type/varighed før trykket.
Den eksisterende test for manuelt indtastet insulin bruger nu Langsom i stedet
for Hurtig; alle dens kontrolpunkter for brugerens dosis og planlagte tid bevares.
Som en afgrænset optimering publiceres et genlæst forslag kun, når dets værdi
ændres. Alle databaseopslag og kontrollen ved tryk bevares. En yderligere test
kontrollerer nul publikationer ved uændrede minut-/tvungne opslag samt én
publikation pr. ændring af mængde, madtype og sletning. Ingen hastigheds- eller
batterigevinst er målt på enheden.

Indledende validering før optimering og nyt buildnummer: hele XCTest-suiten
bestod med 2.031/2.031 tests og nul fejl, herunder
alle 14 tests for “I går”. iPhone-simulatorappen blev bygget af testkørslen.
Kvittering og XCResult ligger uden for Git under
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261122T120659Z-10362/`.

Releasevalidering på det præcise checkpoint for 4369: 2.032/2.032 XCTest-tests
bestod, inklusive alle 15 tests for “I går”; nul fejl og nul oversprungne tests.
Desuden bestod 200 Python-tests, 30 + 24 syntetiske Watch-kontroller, begge
simulatorbuilds samt unsigned iPhoneOS/arm64. Arkiv og eksporteret IPA blev
verificeret mod kildecommit, alle fem bundle-identiteter, signaturer, profiler
og indlejret Watch-app. Beviserne ligger uden for Git i
`build/testflight-7.1.1-4369/`.

Den parrede iPhone og Watch var ikke tilgængelige ved den læsende enhedskontrol.
Der er derfor ikke udført fysisk eftertest, lokal installation eller manuel
visuel kontrol af denne ændring. Layoutet er uændret; hastighed og batteriforbrug
er ikke målt.

Mac’ens pladsgrænse krævede ekstra klargøring før releasebygningen. Genererede
kompilercacher samt 80 symbolfiler fra 40 ældre udgivelser blev komprimeret
tabsfrit. Kildekode, arkiver og testbeviser beholdt deres kontrollerede indhold;
ingen arkiv- eller symbolfil blev fjernet. Planer, hashkontroller og resultater
ligger i `build/testflight-7.1.1-4369/maintenance/`.

Efter bekræftet Internal / Testing stoppede den automatiske oprydningskontrol
ved et HTTP 500-svar fra Apples API. Udgivelsen er afsluttet; uploaden blev ikke
gentaget. Den særskilte blokering er registreret lokalt i
`build/release-automation/cleanup/blocked-1795353437727812000.json`.

## Dosis fordelt ved ampulskift — 19. november 2026

Beregneren kan knytte én faktisk dosis til et ampulskift. “Skift ampul under dosis”
foreslår den gamle ampuls andel ud fra anslået rest minus udluftning, afrundet ned
til pennens trin. Brugeren retter om nødvendigt mængden og bekræfter det fysiske
skift. Den nye ampuls andel beregnes automatisk. Ukendt rest kræver en indtastet
fordeling. Den samlede dosis gemmes fortsat én gang gennem den eksisterende Log;
ampularket registrerer ingen behandling. Fordelingen kan også rettes på den
konkrete gemte iPhone-/Watch-bolus i Behandlinger. Ny ampul på Hjem bevarer sin
almindelige funktion.

Kun lagerestimatet bruger fordelingen og de 2 E udluftning pr. anvendt ampul.
IOB, dosisberegning, eksport og behandlingsmængde ændres ikke. En bekræftet fysisk
udskiftning uden gemt dosis overlever genstart, men viser ukendt rest indtil den
konkrete behandling er gemt/tilknyttet eller brugeren har korrigeret restmængden.
En ændret dosis eller et andet ampulskift må ikke give et tilsyneladende korrekt
lagerestimat ud fra en gammel fordeling. Gemning af faktisk insulin har fortsat
prioritet; uafklaret ampulregnskab vises med forklaring. Efterfølgende beregninger
må ikke automatisk ændre den indtastede insulin efter en bekræftet fordeling.

Regressionerne dækker lagerregning, gamle data, Watch-identitet, efterlevering,
rettelse/sletning, genstart, gentagne forsøg og fejl under lagring samt de faktiske
viewmodellers gemmeforløb. På det præcise releasegrundlag for 4368 bestod 2.027
XCTest, 200 Python-tests, Watch-værktøjernes 30 + 24 syntetiske kontroller,
iPhone-/Watch-simulatorbuilds og unsigned iPhoneOS/arm64. Den signerede IPA blev
verificeret med kildecommit, alle fem bundles og indlejret Watch-app.
UIHosting-kontrollen renderede det faktiske fordelingsark med syntetiske data på
320 og 430 punkter med almindelig og stor tekst; 12 billeder er gemt uden for Git.
Det er ikke en manuel ende-til-ende-test af hele appen. Fysisk betjening og
lagerforbrug på iPhone/pen samt ny Watch-registrering efter opdateringen kræver
fortsat afprøvning; ingen app er installeret lokalt på brugerens enheder.

Efter bekræftet Internal / Testing gennemførte den eksisterende oprydning fjernelse
af 33.299 gendannelige cachefiler fra godkendte ældre builds. Den observerede ledige
plads steg med cirka 3,21 GB; 4368 og beskyttede release-/testartefakter blev bevaret.
Kvitteringen ligger lokalt under
`build/release-automation/cleanup/20261119T092435.842468Z/report.json`.

<!-- testflight-7.1.1-4367:start -->
### TestFlight 7.1.1 (4367)

- Kildecommit og tag: `d4a2c2f129b5f81860904e71fcb356ccdcdc4afe` / `testflight-7.1.1-4367`.
- Tests: 2001/2001 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-16T19:15:43.673150+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/dd5a39ef-53bf-4822-8ad9-df183309f166).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4367:end -->

## Faneskift til Treatments i 4367

Ved genåbning af Treatments på en fysisk iPhone 17 Pro Max med 4366 registrerede Instruments fire pauser på hovedtråden på 0,42–0,50 sekunder. I alle fire gennemgik appen gemte måltidspåmindelser og læste de samme filoplysninger flere gange. I 4367 kontrolleres mappens beskyttelse én gang pr. gennemgang. Et uændret måltid kan genbruge det læste indhold og den kontrollerede filbeskyttelse. Ændringer eller usikker beskyttelse udløser den eksisterende kontrol og eventuelle reparation.

Regressionstesten kontrollerer antal filopslag, en redigeret måltidsregistrering og reparation efter mangelfuld eller ukendt beskyttelse. På releasegrundlaget bestod 2.001 XCTest, 200 Python-tests, Watch-værktøjernes 30 + 24 syntetiske kontroller samt begge simulatorbuilds. Faneskiftet i 4367 afventer eftermåling på den fysiske iPhone.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4366:start -->
### TestFlight 7.1.1 (4366)

- Kildecommit og tag: `159eaae9c4b82697802106dc492abd1cad456018` / `testflight-7.1.1-4366`.
- Tests: 2000/2000 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-16T12:07:32.559014+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/660175f9-815f-40b3-b87d-94f972cb8ae1).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4366:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4365:start -->
### TestFlight 7.1.1 (4365)

- Kildecommit og tag: `23c15ece1e2def3d7da8ece3749e7f3626deeed3` / `testflight-7.1.1-4365`.
- Tests: 1978/1978 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-14T07:24:38.201200+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/1a3a6e4a-7e56-457c-b1e6-fd059ae36c79).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4365:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4364:start -->
### TestFlight 7.1.1 (4364)

- Kildecommit og tag: `9a65d019a792500a8f2eda6515a36ace1f2f899b` / `testflight-7.1.1-4364`.
- Tests: 1971/1971 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-13T21:28:31.963429+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/963fac07-38e9-450a-b237-d622fb6cbff7).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4364:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Ampul til hurtigvirkende insulin

Under penindstillingerne kan brugeren angive enten en aflæst restmængde eller en ny ampul
på 300 E og vælge sin egen varslingsgrænse. Hjem viser restmængden som et estimat.
Grundlaget er én pen og gemte lokale boluser fra iPhone og Watch. Hver injektion bruger
den loggede dosis plus 2 E til udluftning i ampulregnskabet. Udluftning registreres
ikke som behandling. Rettelser og forsinkede Watch-poster følger injektionstidspunktet.

Når estimatet når grænsen, kan iPhone vise “Husk en ekstra ampul” én gang pr. ampul.
“Mind mig senere” udsætter påmindelsen en time. Et nyt ampulskift aflyser tidligere
ampulpåmindelser. En manuel rettelse kræver en ny fysisk aflæsning. Levering af en
notifikation på låst iPhone og spejling på et fysisk ur kræver fysisk afprøvning.

Release 4366 bestod alle 2.000 XCTest, 200 Python-tests, Watch-værktøjernes 30 + 24
syntetiske kontroller, begge simulatorbuilds og unsigned iPhoneOS/arm64. Forsøg ét
afslørede, at status for ukendt rest brugte to linjer ved 320 punkter. Med teksten
“Ampul · ukendt” bestod den uændrede højdekontrol og hele suiten på det endelige
releasegrundlag. På en iPhone 17e-simulator blev Hjem med normal og lav syntetisk
beholdning samt åbning af oversigten efter koldstart kontrolleret. XCTest dækkede
også ukendt rest, tilgængelighedstekst og iPad-bredde. En fuld visuel sammenligning
på Pro Max og iPad samt fysisk levering og lyd indgår ikke i disse resultater.

## Snooze ved koldstart og ændring på Watch Direct — 14. november 2026

Når brugeren vælger Snooze på en Høj- eller Akut høj-notifikation under
koldstart, skal handlingen vente på, at alarmmanageren er klar. Perioden
regnes fra trykket. Snooze-listen viser den fælles Lydløs-periodes udløb
på de berørte rækker, herunder Hurtig stigning. En selvstændig snooze
har sin egen kontakt og udløbstid.

Watch Direct viser en streg for ændringen, når der mangler en sammenlignelig
tidligere måling. Komplikationen udelader ændringen i samme situation.
To sammenlignelige målinger med samme værdi giver fortsat et synligt nul.

Release 4365 bestod 1.978 XCTest uden fejl eller oversprungne tests, 198
Python-tests og Watch-værktøjernes 30 + 24 syntetiske kontroller. Begge
simulatorbuilds og unsigned iPhoneOS/arm64 bestod på releasegrundlaget.
Testene dækkede blandt andet en ændret alarmtidsplan under koldstart, gentagne
callbacks, aktive og udløbne pauser samt første Watch-måling efter et hul.

Den eksporterede IPA og alle fem signerede bundles blev verificeret.
Den tilsluttede iPhone havde 4364 før upload. Snooze fra en rigtig
låseskærmsnotifikation og Watch Direct med sensor på 4365 afventer fysisk test.
Under udgivelsen blev 10.196 regenererbare filer fra en afsluttet lokal
simulatortest ryddet. Den sædvanlige oprydning efter udgivelsen fjernede
30.897 ældre cachefiler. Kontrollerne af bevarede filer bestod.

## Snooze af højalarm bruger eksisterende Lydløs — 13. november 2026

Et eksplicit tryk på Snooze ved Høj eller Akut høj starter nu også den
allerede eksisterende Lydløs-periode med samme absolutte udløb som den valgte
snooze. Det gælder notifikationens handling og bekræftelse i den eksisterende
snoozevælger, inklusive et manuelt valg fra Snooze-skærmen. En allerede længere
Lydløs-periode forkortes ikke, og gentagne tryk kan ikke slå den fra.
Generisk/automatisk snooze og alarmers gentagelsespauser starter ikke Lydløs.
Højt om lidt dæmpes af den fælles periode; dens egen navigation ændres ikke.

De eksisterende undtagelser bevares: Lav, Akut lav, Lavt om lidt, manglende
målinger og terminale sensorfejl. Et gammelt højvarsels tryk eller en gammel
høj-snoozevælger må heller ikke stoppe lyden fra en nyere beskyttet alarm.
Lydløs afsluttes gennem det eksisterende Afslut eller appikonets toggle;
afslutning ændrer fortsat ikke selvstændige individuelle snoozes.

Watch genbruger sin gemte alarmtilstand og eksisterende overførsel. Kun et
faktisk brugertryk gemmer en valgfri markør med ID, oprindeligt handlingstidspunkt
og fast udløb; automatisk gentagelse gemmer ingen sådan markør. Telefonen
kontrollerer session/sensor, gyldighed, alder og genlevering. En gammel besked
må ikke genstarte pausen efter Afslut eller en nyere lokal beslutning. En
ventende Lav/Akut lav-notifikation bevares også, når høj-snooze og Lydløs
synkroniseres sammen; ændrede lav-/manglende-måling-snoozes, regler og
alarmansvar kontrolleres fortsat. Den tidligere test, der afviste ændret
høj-snooze under Lydløs, er afgrænset til ændret beskyttet snooze, fordi
høj-snooze nu bevidst må ændres uden at annullere et lavvarsel. Uret
bevarer sin eksisterende lokale Høj/Akut høj-snooze, også offline. En handling
på den ene enhed kan først påvirke den anden, når de igen har forbindelse;
udløbet flyttes ikke ved senere levering. Gamle beskeder kan stadig læses.

Ingen nye menuer, alarmgrænser, beregnerregler, sensorforløb eller capabilities.
Produktionsændringerne er begrænset til fire eksisterende filer. 18 nye
regressionstests gennem den eksisterende alarmmanager, snoozevælger,
Watch-alarmtilstand og telefonens modtagelse kontrollerer udløb, beskyttede
alarmer/lyd, automatiske gentagelser, genstart, genlevering, ugyldige beskeder
og ventende notifikationssvar. Ingen eksisterende test er fjernet.

Den lokale ændring bestod **1.971/1.971 XCTest**, **0 fejl og 0 skipped**,
**198 Python-tests**, Watch-værktøjernes **30 + 24** syntetiske kontroller,
begge simulatorbuilds og unsigned Release **iPhoneOS/arm64** med Xcode 27.2.
Separat kodegennemgang og `git diff --check` bestod. Kvitteringer og logs ligger
uden for Git i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261113T082351Z-19813/`,
inklusive `results/stability-summary.json` og `results/iphoneos-unsigned.json`.
Testene blev kørt på base `96976ff3544b099b33e3bb82b3cf79ede33751a9` med de
staged ændringer; den separate arm64-kvittering registrerer staged tree og
diff-hash. Det er lokal validering, ikke en kvittering for en ny release.

Releaseprocedurens første `prepare` blev afvist før nummerallokering med
HTTP 403 og `FORBIDDEN.REQUIRED_AGREEMENTS_MISSING_OR_EXPIRED`. Brugeren
accepterede derefter Apple-aftalen. API'et afviste fortsat de første forsøg
efter accepten, men begyndte at returnere HTTP 200 for app og buildstatus
13. november kl. 20.36 UTC. Adgangsnøgle, app, team og uploadopsætning er
uændrede. Apple valgte derefter **4364** gennem den normale procedure.

Det præcise release-checkpoint
`9a65d019a792500a8f2eda6515a36ace1f2f899b` / `testflight-7.1.1-4364`
bestod **1.971/1.971 XCTest**, **0 fejl og 0 skipped**, **198 Python-tests**,
Watch-værktøjernes **30 + 24** syntetiske kontroller, begge simulatorbuilds og
unsigned Release **iPhoneOS/arm64**. Testtræet er
`c9456c4da12750c989d2c3fdaeb8cced721b7359`; kvitteringerne ligger uden for Git
under `build/testflight-7.1.1-4364/test/`. Eksisterende simulatorcaches blev
APFS-klonet for at begrænse ekstra diskforbrug; hele releasevalideringen blev
kørt på ny. Den tidligere lokale kvittering blev ikke genbrugt som releasebevis.
En separat kontrol bekræftede ren Git-status og matchende kilde, tag og kvitteringer.

Arkivet blev bygget fra tagget. Den faktisk eksporterede IPA bestod kontrollen
af kildecommit, version/build, fem bundle-id'er, signaturer, profiler,
entitlements og Watch-indlejring. SHA-256:
`1d52a3f4634282848eadacb0c6965b5cb6a05f508190ba99cfbe91939f436915`.
Apple modtog uploaden og bekræftede **VALID / INTERNAL_ONLY / IN_BETA_TESTING**
13. november kl. **21.28 UTC**, inklusive den eksisterende **Ole Internal**-gruppes
faktiske buildtilknytning. Ingen ekstern testgruppe eller App Store-publicering
blev brugt. Release-tagget forbliver på det testede kildecheckpoint; faktisk
status og denne valideringsrapport committes separat.

Den tilsluttede iPhone blev kontrolleret læsende og havde 7.1.1 (4363).
Der er ikke installeret en lokal build eller fremprovokeret alarmer på brugerens
enheder. Faktisk notifikationshandling, lyd, Watch-levering og offline/online-
synkronisering af den nye ændring er ikke fysisk verificeret. Der er ikke
ændret UI-layout eller taget nye manuelle skærmbilleder.

Efter de præcise release-tests og før arm64-buildet fjernede den kontrollerede
oprydning **27.421** regenererbare filer fra afsluttede delte simulatorcaches
(**3.791.155.200 allokerede bytes**). Den brugte frisk Apple-kontrol, fælles
buildlås, kontrol af åbne filer og filidentitet samt før/efter-kontrol af Git og
bevarede artefakter. Device-caches, kilde, testresultater, logs, private data og
alle releasefiler blev bevaret. Rapport og gennemgået hjælpeprogram ligger i
`build/testflight-7.1.1-4364/maintenance/shared-simulator-cache-cleanup/`,
med slutrapport `20261113T210340.196920Z/report.json`.

Efter bekræftet udgivelse fjernede den normale automatiske oprydning yderligere
**30.906** klassificerede filer fra 4362 (**4.888.829.952 allokerede bytes**).
Rapport: `build/release-automation/cleanup/20261113T213303.150499Z/report.json`.
4364 og seneste tidligere verificerede release 4363 blev bevaret i fuld form;
arkiver, IPA, dSYMs, XCResult og dokumenteret historik er ikke slettet.
Begge oprydninger afsluttedes med bestået bevaringskontrol. De observerede
ændringer i fri plads var henholdsvis **2.235.117.568** og **5.098.180.608 bytes**;
APFS-kloner og andet samtidigt diskforbrug gør dem forskellige fra de slettede
filers allokerede størrelse. Byggeområderne er fortsat over 15 GiB, fordi
beskyttede eller ikke-klassificerede filer bevares efter den gældende procedure.

<!-- testflight-7.1.1-4363:start -->
### TestFlight 7.1.1 (4363)

- Kildecommit og tag: `8b64eef423131254176f60d0fb93434134692cdc` / `testflight-7.1.1-4363`.
- Tests: 1953/1953 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-08T22:22:46.024943+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/7e302bcd-8f68-4c59-9fa2-6044d904d0d5).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4363:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Fælles indlæsning af Statistik — 8. november 2026

Statistik brugte tidligere forskellige sluttidspunkter til periodekontrol og
beregning. Ved en frisk åbning kunne de få ekstra millisekunder forkaste det
netop indlæste årsinterval og udløse en ny glukosehentning. Den afgrænsede
rettelse bruger ét tidspunkt under samme indlæsning og starter de to
statistikforbrugere efter periodekontrollen. Lav-varselsstatistikken genbruger
samme glukosevindue; alarmvurderingen ændres ikke. Eksplicitte tidspunkter
indgår i cacheidentiteten. Senere manuelle periodeskift og eksisterende
PDF-kald beholder deres særskilte tidsgrundlag, og gemte dataændringer
invaliderer fortsat cachen.

Hvis ingen perioder har tilstrækkelig dækning, genindlæses syvdagesfallbacken
nu også, når den allerede er valgt. Tidligere kunne indlæsningsstatus blive
stående, mens eksisterende statistik ikke blev opdateret. Ældre afbrudte
indlæsninger må ikke publicere over en nyere anmodning. Genbrugte udsnit
anvender desuden samme eksklusive tidsgrænser som det eksisterende
SQLite-opslag, så målinger præcis på grænsen behandles ens.

Produktionsændringen er begrænset til StatisticsManager og StatisticsViewModel.
Statistikformler, dækningskrav, ML, dosering, behandlinger og sensorforbindelse
ændres ikke. Syv nye regressionstests bruger syntetiske data og en
isoleret SQLite-database gennem den rigtige manager og viewmodel. De verificerer
én glukosehentning ved den fælles indlæsning, identiske resultater ved direkte
opslag, eksklusive tidsgrænser, skjulte/ugyldige målinger, cacheinvalidering ved
oprettelse/redigering/sletning, begge fallbackforløb, friske senere periodeskift
og PDF-kald samt hurtige periodeskift/genåbning med et forsinket ældre resultat.
Ingen eksisterende test er fjernet eller svækket.

Apple valgte **4363**. Det præcise release-checkpoint
`8b64eef423131254176f60d0fb93434134692cdc` / `testflight-7.1.1-4363`
bestod **1.953/1.953 XCTest**, **0 fejl og 0 skipped**, **198 Python-tests**,
Watch-værktøjernes **30 + 24** syntetiske kontroller, begge simulatorbuilds og
unsigned Release **iPhoneOS/arm64**. Testtræet er
`8e8083ec5db89648028c0e6be8c82e07eb14fe86`; testoversigtens kildecommit er den
forudgående base, mens releasekvitteringen knytter det testede staged tree til
checkpointet. En separat kodegennemgang og `git diff --check` bestod.
Beviserne ligger uden for Git i `build/testflight-7.1.1-4363/test/`.

Arkivet blev bygget fra tagget. Den faktisk eksporterede IPA bestod kontrollen
af kildecommit, version/build, fem bundle-id'er, signaturer, profiler,
entitlements og Watch-indlejring. SHA-256:
`714137cccd2b714bd033fc84b5731a4424d575bd3cedcbd48deb8637f55178b4`.
Apple bekræftede **VALID / INTERNAL_ONLY / IN_BETA_TESTING** og den eksisterende
**Ole Internal**-gruppes faktiske buildtilknytning. Ingen ekstern testgruppe
eller App Store-publicering er brugt.

En læsende enhedskontrol bekræftede 7.1.1 (4362) på den tilsluttede iPhone.
4363 er ikke lokalt installeret eller fysisk afprøvet i dette forløb; ingen
sensorforbindelse er afbrudt. Hurtigere åbning eller lavere batteriforbrug er
ikke målt. Der er ikke taget nye manuelle UI-skærmbilleder for denne ændring.

Arm64-kontrollen blev først stoppet før Xcode af projektets krav om mindst
10 GiB ledig plads. Under brugerens eksisterende tilladelse til sikker
projektoprydning blev **1.656** regenererbare produktfiler fra to ældre delte
simulatorcaches fjernet (**741.339.136 allokerede bytes**), med frisk
Apple-kontrol, fælles buildlås, kontrol af åbne filer og filidentitet samt
uændret Git og bevarede release-/testfiler. Device-produkter, kilde, plist,
logs, resultater og kvitteringer blev bevaret. Rapporten ligger i
`build/testflight-7.1.1-4363/maintenance/shared-simulator-cache-cleanup/`.
Efter bekræftet udgivelse fjernede den normale automatiske oprydning yderligere
**30.903** klassificerede filer (**4.885.291.008 allokerede bytes**).
Rapport: `build/release-automation/cleanup/20261108T222707.549682Z/report.json`.
4363 og seneste tidligere verificerede release 4362 blev bevaret i fuld form;
arkiver, IPA, dSYMs, XCResult og dokumenteret historik er ikke slettet.
Allokerede bytes er ikke en måling af den præcise ændring i APFS' ledige plads.

<!-- testflight-7.1.1-4362:start -->
### TestFlight 7.1.1 (4362)

- Kildecommit og tag: `59f92875de872e71092e51bfe4bbcab5449210ff` / `testflight-7.1.1-4362`.
- Tests: 1946/1946 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-08T20:19:47.357189+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/04121ed9-6c5c-4013-9c8b-1ee590fb3d48).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4362:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Rettelse af dokumenteret ML-størrelsesfejl — 8. november 2026

Brugerens skærmbillede fra **4361**, forsøget kl. **20.18.15**, viser den
præcise årsag: **størrelseskontrol**, **134.507.654 kodede bytes** mod en grænse
på **134.217.728 bytes (128 MiB)**. Det er **289.926 bytes** over grænsen.
Historikforberedelsen nåede dermed gemningen, men appens egen kontrol afviste
grundlaget før filskrivning og træningsstart. Størrelsesgrænsen er nu bekræftet
for dette konkrete forsøg; det er ikke længere kun en syntetisk hypotese.
Skærmbilledet og telefonens data gemmes ikke i Git.

Rettelsen hæver kun grænsen for det forberedte træningsgrundlag til **256 MiB**
i gemning, læsning og ID-kontrolleret fjernelse. JSON-format, numerisk præcision,
200.000-rækkersgrænsen, aktualitet, kontekst-/buildkontrol og alle trænings- og
modelgodkendelseskrav bevares. De små markører for automatiske forsøg beholder
deres tidligere grænse. Gemte fejl fra 4361 kan fortsat vises med deres faktiske
128 MiB-grænse; nye fejl bruger den relevante nye grænse.

JSON blev allerede kodet fuldt ud før den tidligere størrelseskontrol. Den nye
grænse tilføjer derfor ikke en ekstra kodning, men større tilladte filer kræver
mere plads ved genindlæsning. Syntetiske årsdata understøtter den valgte grænse;
den garanterer ikke, at alle mulige 200.000 rækker kan rummes, eller at en ny
model vil bestå selvtjekket. Ingen ny fysisk træning med rettelsen er udført.

Den lokale rettelse bestod **1.946/1.946 XCTest**, **0 fejl og 0 skipped**,
**198 Python-tests**, Watch-værktøjernes **30 + 24** syntetiske kontroller,
begge simulatorbuilds og unsigned Release **iPhoneOS/arm64**. Den nye
regressionstest gemmer og genindlæser 120.000 syntetiske replay-rækker i en
fil over 128 MiB med identisk fingerprint for alle værdier og tidspunkter.
ID-kontrolleret fjernelse, afvisning over 256 MiB med bevaret tidligere fil,
4361-diagnosens oprindelige grænse og forsøgsmarkørens uændrede grænse er
også verificeret. Ingen eksisterende test er fjernet eller svækket.

Testkvitteringen ligger uden for Git i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261108T192730Z-20998/`.
Den separate unsigned-kvittering ligger i
`/private/tmp/xdrip-ml-size-fix-ios/iphoneos-unsigned.json` og registrerer
basecommit samt hash af den lokale diff; det er ikke en releasekvittering.
`git diff --check` og en separat kodegennemgang bestod.

Apple valgte **4362**, og det præcise release-checkpoint
`59f92875de872e71092e51bfe4bbcab5449210ff` / `testflight-7.1.1-4362`
bestod igen **1.946/1.946 XCTest**, **198 Python-tests**, Watch-værktøjernes
**30 + 24** syntetiske kontroller og begge simulatorbuilds. Unsigned Release
**iPhoneOS/arm64** blev bygget og verificeret på samme checkpoint. Beviserne
ligger i `build/testflight-7.1.1-4362/test/`, inklusive
`results/iphoneos-unsigned.json`.

Arkivering og eksport blev bygget fra det uændrede tag. Den faktiske IPA blev
verificeret på ny med alle fem bundles, signaturer, profiler, entitlements,
versioner, kilde-ID og Watch-indlejring. IPA SHA-256:
`96a2353cd7ff7be1321f2652d08d2e01f5873efdd3700e58385e23d3c013c9ae`.
Apple bekræftede **VALID / INTERNAL_ONLY / IN_BETA_TESTING** og den eksisterende
**Ole Internal**-gruppes faktiske tilknytning til build-ID
`04121ed9-6c5c-4013-9c8b-1ee590fb3d48`.

Den parrede iPhone blev før upload kontrolleret læsende som **7.1.1 (4361)**,
bundle `com.GFZ896KN66.xdripswift`. Ingen lokal installation eller afbrydelse af
CGM blev udført. Efter TestFlight-opdatering til 4362 skal **Træn nu** køres:
grundlaget skal passere gemning og nå træningen. En gemt gammel fejltekst
bevares indtil næste vellykkede gemning. En eventuel ny model skal fortsat
bestå selvtjekket; fysisk træning og hukommelsesforbrug med 4362 er endnu ikke
verificeret.

Brugeren godkendte sikker oprydning før upload. Den afgrænsede undtagelse for
delt compiler-cache fjernede **28.603 filer / 3.432.071.168 allokerede bytes**
under eksisterende lås samt Apple-, proces-, åben-fil-, sti-, Git- og
bevaringskontroller. Journal og bredere lageroversigt er bevaret under
`build/testflight-7.1.1-4362/maintenance/`. Ingen kilde-, test-, log-,
release- eller sundhedsdata blev slettet. Den brede gennemgang fandt ikke
andre automatisk sikre mål før upload; uafsluttede 4353/4357-områder og
historiske File Provider-mapper med ufuldstændig læsning blev bevaret.

Efter Internal / Testing afsluttede den normale releaseoprydning med
**30.911 filer / 4.891.275.264 allokerede bytes**. Aktuel 4362 og foregående
4361 bevares fuldt; tidligere releasebeviser bevares efter de gældende regler.
Rapport: `build/release-automation/cleanup/20261108T202408.459605Z/report.json`.
Samlet er **59.514 regenererbare filer / 8.323.346.432 allokerede bytes** fjernet
(cirka 7,75 GiB). Efter oprydning og ny arkivering blev cirka **13,96 GiB fri**
observeret. Git- og releasebevaringskontroller bestod. Denne dokumentation
committes separat, og release-tagget forbliver på det testede kildecheckpoint.

<!-- testflight-7.1.1-4361:start -->
### TestFlight 7.1.1 (4361)

- Kildecommit og tag: `f5edccd1e2d00a247db1ce45a3dc76a1cccacf77` / `testflight-7.1.1-4361`.
- Tests: 1943/1943 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-08T19:14:45.922870+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/7aaeb07c-5b30-48e7-9cf8-961ae7bfbef7).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4361:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Præcis diagnose af ML-grundlagets gemmefejl — 8. november 2026

Efter udgivelsen af 4360 blev den tilsluttede iPhone undersøgt læsende.
Installeret version **7.1.1 (4360)** blev verificeret. Brugeren gentog **Træn nu**
og rapporterede “Træningsgrundlaget kunne ikke gemmes”. Der fandtes derefter
intet færdigt `history.json` og ingen træningssession; den eksisterende aktive
model var bevaret. Appens eksisterende traces, fejlfinding og forsøgsmarkør
indeholdt ikke den præcise gemmefejl. Ingen lokal installation blev foretaget.
Private telefonfiler og syntetiske undersøgelsesfiler ligger uden for Git.

Den hidtidige catch kasserede fejlen. Den afgrænsede ændring registrerer nu
fejltrin, kendt kodet byteantal, den uændrede størrelsesgrænse samt sanitiseret
fejldomæne/-kode. En lille lokal diagnose bevares uafhængigt af historikfilen og
vises med forsøgstid og build på den eksisterende ML-side. En efterfølgende
vellykket gemning fjerner den tidligere diagnose. Der gemmes ingen målinger,
doser, noter, filstier eller rå fejlbeskrivelser i diagnosen.

En syntetisk reproduktion viste, at gyldige årsdata kan overstige den nuværende
128 MiB-grænse. Det er **ikke** bevis for telefonens konkrete fejl, og denne
udgivelse ændrer hverken grænsen, historikformatet, træningen eller den aktive
model. Den skal gøre næste fysiske forsøg diagnostisk entydigt; gemmeproblemet
på telefonen er endnu ikke dokumenteret løst.

Otte nye regressionstests dækker reelle kodnings-, mappe- og skrivefejl, den
uændrede 128 MiB-kontrol, privatlivsfiltrering, genstart, manglende lagring af
diagnosen, adgang uden ventetid på historiklåsen og bevarelse gennem afbrydelse.
De eksisterende tests bruger isolerede indstillinger til den nye metadata.

Apple valgte **4361**. Det præcise kildecheckpoint
`f5edccd1e2d00a247db1ce45a3dc76a1cccacf77` / `testflight-7.1.1-4361`
bestod **1.943/1.943 XCTest**, **0 fejl og 0 skipped**, **198 Python-tests**,
Watch-værktøjernes **30 + 24** syntetiske kontroller samt begge simulatorbuilds.
Unsigned Release **iPhoneOS/arm64** bestod med verificeret kilde-ID, version
og buildnummer. Kvitteringer ligger under `build/testflight-7.1.1-4361/test/`,
inklusive `results/iphoneos-unsigned.json`.

Arkivet blev bygget fra det uændrede release-tag. Den faktiske eksporterede IPA
blev genlæst og kontrolleret for hash, fem bundle-ID'er, versioner, signaturer,
profiler, entitlements og Watch-indlejring. Apple bekræftede **VALID /
INTERNAL_ONLY / IN_BETA_TESTING**, og den eksisterende **Ole Internal**-gruppe
er verificeret tilknyttet build-ID `7aaeb07c-5b30-48e7-9cf8-961ae7bfbef7`.
Release-tagget forbliver på det testede kildecheckpoint; denne dokumentation
committes særskilt efter udgivelsen.

Diagnosens indhold og livscyklus er kontrolleret automatisk. Manuel kontrol af
den nye tekst på en skærm og et nyt gemmeforsøg på fysisk iPhone med **4361**
er endnu ikke udført. Der er ikke installeret en lokal udviklingsbuild, og
CGM-forbindelsen er ikke afbrudt. Efter TestFlight-opdateringen: vælg **Træn nu**,
og aflæs **Seneste gemmefejl**, hvis forsøget stopper. Den tekniske diagnose
skal afgøre næste rettelse; en størrelsesfejl på telefonen er stadig ikke bevist.

Den automatiske selektive oprydning afsluttede med **30.905**
slettede, regenererbare filer og **4.884.787.200 bytes**.
Aktuel og seneste tidligere release samt kilde-, test- og signeringsbeviser
er bevaret. Rapport: `build/release-automation/cleanup/20261108T191859.023930Z/report.json`.

<!-- testflight-7.1.1-4360:start -->
### TestFlight 7.1.1 (4360)

- Kildecommit og tag: `eb3032f05e3a7873c240cd6c19d1506022a24480` / `testflight-7.1.1-4360`.
- Tests: 1935/1935 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-08T17:51:23.972541+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b9eb88bc-ae70-409b-9cd2-81eec8320cce).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4360:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Automatisk ML-genforsøg i 7.1.1 (4360) — 8. november 2026

Koden kunne efterlade en vedvarende 24-timers ventetid efter afbrudt
historikforberedelse. En kontrol under ventetiden kunne desuden starte endnu
24 timers blokering i hukommelsen. Rettelsen fjerner kun det præcise,
uafsluttede forsøgs markør ved almindelig afbrydelse og bruger den eksisterende
ventetids faktiske udløb. Reelle registrerede fejl beholder deres ventetid;
ældre callbacks kan ikke fjerne nyere eller afsluttede forsøg. En allerede
startberettiget iOS-opgave bevares, når dens oprindelige ønskede dato er passeret.

Lokale læsefejl bevares som teknisk fejldomæne/kode på afbrydelsestokenet,
så efterfølgende baggrundsskift ikke ophæver fejlens ventetid. Fejlbeskrivelser
og helbredsværdier logges ikke. Genbrug af færdige træningsdata er fortsat
begrænset i hukommelsen. Aktiv model, træner, kompatibilitet,
historik-/selvtjekkrav og dosisregler er uændrede.

Apple valgte **4360**. Kildecheckpoint
`eb3032f05e3a7873c240cd6c19d1506022a24480` og det annoterede tag
`testflight-7.1.1-4360` er pushet. Det præcise release-træ bestod
**1.935/1.935 XCTest**, **0 fejl og 0 skipped**, **198 Python-tests**,
Watch-værktøjernes **30 + 24** syntetiske selvkontroller samt begge
simulatorbuilds. Unsigned Release **iPhoneOS/arm64** bestod på samme checkpoint
med verificeret kilde-ID, version og buildnummer. Kvitteringer og logs er
bevaret i `build/testflight-7.1.1-4360/test/`, inklusive
`results/iphoneos-unsigned.json`.

De 13 nye regressionstests dækker livscyklus, vedvarende lager med genstart,
fejl efterfulgt af afbrydelse og datoplanlægning. Den første opsætning af
loaderens fejltest gav et tomt svar i stedet for den tilsigtede læsefejl og
fejlede derfor. Kørslen er bevaret i `test/failed-local-read-fixture/` under
releasen. Den rettede test fremkalder en faktisk Core Data-fejl gennem den
rigtige loader med et isoleret testlager; den bestod først særskilt og derefter
i hele suiten. En separat test af koordinatoren bekræfter, at en registreret
læsefejl bevarer den gemte ventetid ved afbrydelse.

Efter brugerens særskilte godkendelse blev **48.448** regenererbare filer i
den delte simulatorcache fjernet: **5.796.945.920 allokerede bytes** (ca. 5,40 GiB).
Den fælles byggelås, proces-/filkontroller og før/efter-inventarer blev brugt.
Releasefiler, test-/diagnosebeviser, kildekode og device-builds blev bevaret;
Git og inventaret over bevarede filer var uændrede. Rapport:
`build/release-automation/cleanup/approved-shared-20261108T172541.174035Z/report.json`.

Telefonens konkrete forsøgshistorik er ikke undersøgt. Statussen
“Automatisk træning afventer næste forsøg” kommer fra kontrollen før
historiklæsning/træning og beviser ikke, hvorfor et tidligere forsøg stoppede.
De påviste kodefejl dokumenterer derfor ikke årsagen til telefonens observerede
forløb. Ingen lokal installation eller fysisk natlig træning er udført.
Opladning er fortsat en forudsætning for planlagt baggrundskørsel, iOS bestemmer
køretiden, og en ny model skal fortsat godkendes, før den overtager.

Arkivet blev bygget fra det uændrede release-tag, og den faktiske signerede IPA
bestod kontrol af kildecommit, alle fem bundle-ID'er, versioner, signaturer,
profiler, entitlements og Watch-indlejring. Apple modtog uploaden uden fejl og
bekræftede **VALID / INTERNAL_ONLY / IN_BETA_TESTING** samt den eksisterende
**Ole Internal**-relation. Apple build-ID: `b9eb88bc-ae70-409b-9cd2-81eec8320cce`.
Release-tagget bevares på kildecheckpointet; denne dokumentation er en separat
commit efter udgivelsen.

Den normale selektive oprydning efter udgivelsen afsluttede desuden med
**35.024** slettede cachefiler og **6.245.482.496 allokerede bytes**.
Aktuel og seneste tidligere release samt alle kilde-, test- og signeringsbeviser
blev bevaret. Rapport:
`build/release-automation/cleanup/20261108T175530.024882Z/report.json`.
Der var cirka **15,7 GiB ledigt** efter begge oprydninger og releasebygningen.

Læsende enhedskontrol fandt iPhone parret/tilgængelig, men forespørgslen efter
installeret app fejlede, da enheden mistede forbindelsen. Installeret build blev
derfor ikke verificeret; Watch var utilgængeligt. En allerede gemt ventetid fra
et tidligere build kan stadig skulle udløbe, og en uændret modeldato er ikke i
sig selv bevis for, at et nyt træningsforsøg ikke har været kørt eller er blevet
afvist af de eksisterende godkendelseskrav.

<!-- testflight-7.1.1-4359:start -->
### TestFlight 7.1.1 (4359)

- Kildecommit og tag: `5a706ba0c992de0157e655f78dbda5d523c1cda0` / `testflight-7.1.1-4359`.
- Tests: 1922/1922 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-08T13:28:18.969831+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/96a957fe-0895-4541-a456-66024e7b3119).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4359:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Genbrug af Watch-penprofilens kontrolværdi — 8. november 2026

Telefonens eksisterende Watch-observer modtager også ændringer i indstillinger,
som ikke vedrører penprofilen. Den afkoder og hasher nu kun profilen igen,
når de faktisk gemte profilbytes eller de effektive 🍕-indstillinger ændres.
Kontrolværdien beregnes fra samme indlæste oplysninger som cachens nøgle.
Den eksisterende sammenligning afgør fortsat, om uret skal have en opdatering;
semantisk identisk profiltekst sender derfor ingen ekstra opdatering.

Den fælles profillæser har alene fået mulighed for at validere allerede
indlæste bytes med de samme regler og samme fallback. Doseringsregler,
beregningsresultater, behandlinger, sensorforbindelse og transport ændres ikke.
Cachen er lokal for den eksisterende Watch-manager og gemmes ikke på disk.

Otte nye regressionstests bruger isolerede defaults og den rigtige
profilvalidering/signaturberegning. De kontrollerer genbrug ved uvedkommende
ændringer, reelle profil-/bekræftelses-/🍕-ændringer, ugyldige og manglende
profiler, forskelligt serialiseret men ens indhold samt ændringer under
beregningen. En test verificerer én signaturberegning ved 60 cacheopslag
med uændrede relevante oplysninger. Det er en kontrol af fjernet dobbeltarbejde,
ikke en måling af appens svartid eller batteriforbrug.

Apples buildoversigt valgte **4359**. Det præcise checkpoint
`5a706ba0c992de0157e655f78dbda5d523c1cda0` bestod **1.922/1.922 XCTest**,
0 fejl og 0 skipped, **198 Python-tests**, Watch-værktøjernes **30 + 24**
syntetiske selvkontroller samt begge simulatorbuilds med Xcode 27.2.
Unsigned Release **iPhoneOS/arm64** bestod på samme checkpoint med verificeret
indlejret kilde-ID og buildnummer. Kvitteringer og logs er bevaret i
`build/testflight-7.1.1-4359/test/`, inklusive `results/iphoneos-unsigned.json`.

Arkivet blev bygget fra release-tagget, og den faktiske signerede IPA bestod
kontrol af kildecommit, alle fem bundle-ID'er, versioner, signaturer, profiler,
entitlements og Watch-indlejring. Apple modtog uploaden uden fejl og bekræftede
**VALID / INTERNAL_ONLY / IN_BETA_TESTING** samt den eksisterende **Ole Internal**-
relation. Release-tagget forbliver på kildecheckpointet; denne afsluttende
validering er en separat dokumentationscommit.

Læsende enhedskontrol fandt iPhone tilgængelig, men Xcode kunne ikke montere
sit developer disk image og kunne derfor ikke læse den installerede appversion.
Watch var utilgængeligt. Intet blev installeret lokalt, og sensoren blev ikke
afbrudt. Faktisk synkronisering og hastighed/batteriforbrug på telefon og ur er
**ikke fysisk verificeret**; ændringen tilføjer ingen brugerflade.

Den automatiske selektive oprydning afsluttede med **30.907** slettede,
regenererbare cachefiler og **4.881.240.064 allokerede bytes** (ca. 4,55 GiB).
Aktuel og seneste tidligere release samt kilde-, test- og signeringsbeviser er
bevaret. Rapport: `build/release-automation/cleanup/20261108T133241.983055Z/`.

<!-- testflight-7.1.1-4358:start -->
### TestFlight 7.1.1 (4358)

- Kildecommit og tag: `26875321f61cb12ae7d3882589cca97c8fdcf00b` / `testflight-7.1.1-4358`.
- Tests: 1914/1914 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-08T07:59:57.838040+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b8c5230d-9428-42d2-8120-3b74a0167468).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4358:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Lydløs fra appikonet — 8. november 2026

Appikonets eksisterende menu får **Lydløs**, uden undertekst. Ét tryk starter
en tidsbegrænset pause; et nyt tryk afslutter den. Standard er 60 minutter,
og varigheden kan vælges i alarmindstillingerne med den eksisterende tidsvælger.
En ændret varighed gælder næste pause. Absolut udløb gemmes lokalt og kræver
hverken en timer eller åben Home. Den eksisterende Snooze-skærm viser udløbet.

Lav, Akut lav, Lavt om lidt, manglende målinger og terminale sensorfejl
påvirkes ikke af genvejen. De øvrige almindelige alarmtyper og Højt om lidt
sættes på pause før lyd, vibration, notifikation og automatisk gentagelsesfrist.
Eksisterende individuelle snoozes og Snooze All ændres ikke. Afslutning af
Lydløs ophæver derfor heller ikke en separat brugerindstillet snooze.
Notifikationer, hvis svar er forsinket, kan ikke genopstå efter en pause.
Beregnergenvejen, oplæsning, behandlinger, dosisregler og sensorforbindelse er urørte.

Watch bruger samme absolutte udløb gennem den eksisterende indstillingssynkronisering.
Det nye valgfrie felt i den eksisterende besked er bagudkompatibelt. Direkte
Watch-modtagelse dæmper kun Høj/Akut høj; lavalarmer, målingsaccept, alarm for
manglende målinger og urets egne snoozes bevares. En allerede modtaget pause
udløber uden telefonkontakt. En telefonhandling kan ikke nå et offline ur,
før forbindelsen vender tilbage; begge apps skal være opdateret for funktionen.

Apple valgte **4358** til den rettede kandidat. Det præcise checkpoint
`26875321f61cb12ae7d3882589cca97c8fdcf00b` bestod **1.914/1.914 XCTest**
uden fejl eller skipped, **198 Python-tests**, Watch-værktøjernes **30 + 24**
syntetiske selvkontroller, begge simulatorbuilds og unsigned Release
**iPhoneOS/arm64**. De 23 nye tests dækker menu/koldstart, gemning og udløb,
individuelle snoozes, beskyttede alarmtyper, forsinkede callbacks og
Watch-bagudkompatibilitet, inklusive lavalarmer under start/afslutning af en
afventende indstillingssynkronisering. Resultater og logs ligger i
`build/testflight-7.1.1-4358/test/`, herunder `results/iphoneos-unsigned.json`.

Tagbygget arkiv og den faktiske IPA bestod kontrol af kildecommit, alle fem
bundle-ID'er, versioner, signaturer, profiler, entitlements og Watch-indlejring.
Apple bekræftede **VALID / INTERNAL_ONLY / IN_BETA_TESTING** og den eksisterende
**Ole Internal**-relation den 8. november 2026. Release-tagget er uændret på
kildecheckpointet; denne afsluttende dokumentation er en separat commit.

Kandidat **4357** blev testet (1.912/1.912 XCTest), tagget, arkiveret og
eksporteret, men stoppet **før upload** ved slutgennemgangen. En afventende
Watch-indstillingsændring kunne gentage identiske snooze-poster og dermed
fejlagtigt afvise svaret på en allerede startet lavalarm. Den afgrænsede
rettelse sammenligner disse uændrede poster uden dubletter alene ved kontrollen
af den igangværende lavalarm; ændrede frister, regler og øvrige gyldighedskrav
bevares. Nye tests bruger den faktiske propose/confirm-overgang. Tag og
artefakter for 4357 bevares. Den rettede 4358 blev bygget og testet på ny;
ingen testkvittering fra 4357 blev genbrugt.

I Simulator blev appikonets Lydløs-handling, synligt udløb og Afslut kontrolleret
på 4357; denne telefon-UI er uændret i 4358.
Lav, Akut lav og Lavt om lidt stod fortsat uden snooze. Dette var en tom
simulatorinstallation uden brugerens helbredsdata, ikke en fysisk alarmtest.

Diskpladskontrollen standsede først arm64-kørslen før Xcode. Kun verificerede,
uåbnede OS-compiler- og simulator-shadercaches blev ryddet med lokale manifester;
projektets kilde, shared buildcache og releasebeviser blev bevaret. Derefter
bestod arm64-kørslen. Den automatiske oprydning efter den bekræftede release
fjernede **30.909** regenererbare filer med **4.863.361.024** allokerede bytes
(ca. 4,53 GiB), med rapport i
`build/release-automation/cleanup/20261108T080430.313628Z/report.json`.

Læsende `devicectl`-kontrol fandt fysisk iPhone og Watch utilgængelige.
Der er ikke installeret noget lokalt eller afbrudt nogen sensorforbindelse.
Faktisk lyd/notifikationslevering, appikontrykket på telefonen og synkronisering
til det fysiske ur kræver fortsat afprøvning via TestFlight.

<!-- testflight-7.1.1-4356:start -->
### TestFlight 7.1.1 (4356)

- Kildecommit og tag: `6a839ad985a49a4f085818f03f3d0e2c7abb79e0` / `testflight-7.1.1-4356`.
- Tests: 1891/1891 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-03T17:17:18.940733+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/e55a7004-b1e6-49d9-a1fa-79e3c2bc6bfa).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4356:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4355:start -->
### TestFlight 7.1.1 (4355)

- Kildecommit og tag: `ad7a3b8772315a160b1fdf2cfe181b567fd14b16` / `testflight-7.1.1-4355`.
- Tests: 1866/1866 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-11-01T10:07:23.286820+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/aec0a5c2-e2b3-4d5f-a135-c6703c26b669).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4355:end -->


## Manuel Watch-overtagelse uden telefonkontakt — 3. november 2026

Den eksisterende Watch Direct-knap kan nu forsøge at overtage den aktuelle
Libre-sensor, efter telefonkontakten er mistet. Telefonen sender automatisk
sin aktuelle forberedelse gennem den eksisterende WatchConnectivity-sti,
også når den faktisk anvendte unlock-tæller ændres. Både telefon og ur skal
have den nye kode, og uret skal tidligere have modtaget en gyldig forberedelse
til netop denne sensor. Den almindelige overdragelse med telefonkontakt
bevares; aflevering tilbage til telefonen er fortsat manuel.

En vedvarende, entydig overtagelse gemmes før første Bluetooth-forsøg. Før
en ny valideret direkte måling tillades kun den normale næste tællerværdi,
ikke søgning eller gæt i tælleren. Et mislykket første forsøg kræver igen
telefonkontakt. Efter bekræftet modtagelse bruges den eksisterende
genopkobling, runtime, lokale lagring og lokale alarmer. Alarmberedskabet
kontrolleres mod den modtagne konfiguration og urets notifikationstilladelse.

Ved gensyn frigiver telefonen sin faktiske Bluetooth-forbindelse, afstemmer
session/tæller og bekræfter samme overtagelse, før urets eksisterende kø må
efterlevere målingerne. Gentagelser, afbrudte svar og genstart genbruger samme
identitet. Nyere eksplicit overdragelse og sensorskift ophæves ikke af gamle
beskeder. Afviste, endnu ikke afstemte målinger bevares i én begrænset lokal
gendannelseskopi med den eksisterende køs grænser; den er ikke en ny
transportkø og bliver ikke automatisk importeret som godkendte målinger.

Regressionskontroller dækker protokollens lagring, konfiguration, tæller,
genstart, dubletter, forsinkede native callbacks og afviste forberedelser.
Den indledende Watch/Libre-kørsel gennemførte 741 tests uden fejl; dens
kvittering blev korrekt afvist, fordi en ny test blev tilføjet under kørslen.
Den bruges ikke som releasekvittering.

Apples friske buildoversigt valgte **4356**. Det præcise release-checkpoint
`6a839ad985a49a4f085818f03f3d0e2c7abb79e0`, tag
`testflight-7.1.1-4356`, bestod **1.891/1.891 XCTest** uden fejl eller skipped,
heraf 25 nye regressionstests, **198 Python-tests**, de otte krævede
Watch/Libre-suiter samt værktøjernes 30 + 24 syntetiske selvkontroller.
Begge simulatorbuilds og unsigned Release iPhoneOS/**arm64** bestod med
Xcode 27.2. Første unsigned kontrolbuild kompilerede, men kilde-ID-kontrollen
afviste standardværdien `untagged`; genkørsel med det eksplicitte checkpoint
i `XDRIP_SOURCE_COMMIT` bestod også metadata- og arkitekturkontrollen.
Kildekoden blev ikke ændret mellem disse to arm64-kørsler. Resultater og
rå logs er bevaret i `build/testflight-7.1.1-4356/test/`, inklusive
`results/iphoneos-unsigned.json`.

Det tagbyggede arkiv og den faktiske IPA bestod kontrol af kilde, version,
alle fem bundle-ID'er, signaturer, profiler, entitlements og Watch-indlejring.
Apple kvitterede for uploaden uden fejl og bekræftede **VALID**,
**INTERNAL_ONLY**, **IN_BETA_TESTING** samt den eksisterende **Ole Internal**-
relation den 3. november 2026. Release-tagget forbliver på det testede
kildecommit; Apple-status og denne afsluttende dokumentation er separate
commits. Den automatiske selektive oprydning afsluttede med **31.085**
slettede cachefiler og **4.961.472.512 allokerede bytes** (ca. 4,62 GiB).
Aktuel og beskyttet tidligere release samt kilde- og testbeviser er bevaret.
Oprydningsrapport: `build/release-automation/cleanup/20261103T172123.219517Z/`.

Læsende enhedskontrol fandt iPhone 17 Pro Max tilgængelig; appoplysninger
kunne ikke læses, fordi telefonen var låst ved DDI-montering. Apple Watch
Ultra var utilgængeligt. Intet blev installeret lokalt, og sensoren blev ikke
afbrudt. Offline-autentificering med en eventuelt forældet tæller, modtagelse
med slukket skærm, faktisk alarmlevering og hjemkomst med Bluetooth før
WatchConnectivity er **ikke fysisk verificeret**. Koden kan ikke garantere,
at en ældre sensorsession accepteres af Libre. Den afgrænsede fysiske
afprøvning står i `docs/WATCH-DIRECT-RUNTIME-TEST.md`.

## Tidsindeks undersøgt — ikke udgivet, 1. november 2026

Den foreslåede indeksændring blev afvist før ændring af produktionsmodellen.
En isoleret Core Data-kontrol brugte det arkiverede v35-modelskema fra 4355
og 1.000 kunstige målinger med forskellige værdier på samme tidsstempel.
Kontrollen blev kompileret og kørt på både macOS og iOS 27-simulatoren med
Xcode 27.2. De genererede SQLite-indeks blev verificeret læsende.
Genåbning af samme v35-database og en kontrolmigration med alene ændret
versionshash bevarede alle opslag. Tilføjelse af et almindeligt tidsindeks
ændrede derimod rækkefølgen i 12 af 24 opslag for hver af de to afprøvede
indeksretninger (24 af 48 samlet), inklusive valget af første måling.
ASC-indekset ændrede bl.a. seneste-måling-valget; DESC flyttede problemet
til ældste-først-opslag. Derfor er indeks alene ikke en dokumenteret
adfærdsbevarende optimering ved identiske tidsstempler.

Dette er en afgrænset test af den faktiske Core Data/SQLite-mekanisme med
produktionsskemaet og relevante forespørgselsformer, ikke hele appen eller
en fysisk iPhone-test. Entity-klasserne blev erstattet med NSManagedObject
i den selvstændige test. Testens eksplicitte ækvivalenskontrol afsluttede
med exit 1. Ingen produktionskode, data, modelversion, releaseversion eller
Apple-status blev ændret. Hele XCTest-suiten og releasebuilds blev derfor
ikke startet; der findes ingen ny bestået releasekvittering eller upload.
Før et tidsindeks kan udgives, skal en særskilt afgrænset løsning for valg
ved ens tidsstempler dokumenteres og testes i de faktiske kaldestier.
Kode, output, hashes og syntetisk modelkopi er bevaret uden for Git i
`~/DeveloperBuildData/xDrip/diagnostics/time-index-20261101/`.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Tomme grafopdateringer — 31. oktober 2026

Grafens fire rå-cache-sammenlægninger afslutter nu straks, når det indlæste
interval ikke indeholder nye poster. Dermed undgås gentagen hashing, kopiering
og sortering af allerede normaliserede glukose-, kalibrerings-, behandlings-
og støjdata. Timer, databasehentning, cachegrænser, refresh/reset og afledte
behandlingspunkter bevares. Ingen beregninger, alarmregler eller målinger ændres.

To nye tests gennem den faktiske chart-manager dækker gentagne tomme
intervaludvidelser, efterfølgende nye målinger, originale/suppressed værdier,
sletning med tom genindlæsning samt tomt force-reset i både hoved- og minigraf.
Eksisterende tests er bevaret. De indledende **198 Python-tests** samt
Watch-værktøjernes 30 + 24 syntetiske selvkontroller bestod. Kvitteringen er
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261031T051102Z-35797/`.
Releaseprocedurens friske Apple-opslag valgte **4355** og gemte allokeringen.
Det præcise release-checkpoint `ad7a3b8772315a160b1fdf2cfe181b567fd14b16`
bestod **1.866/1.866 XCTest** uden fejl eller skipped, **198 Python-tests**,
alle otte krævede Watch/Libre-suiter og værktøjernes 30 + 24 syntetiske
selvkontroller. Begge simulatorbuilds samt unsigned Release iPhoneOS/**arm64**
bestod med Xcode 27.2. De to nye grafregressionstests bestod. Kvitteringer
findes i `build/testflight-7.1.1-4355/test/`, inklusive
`results/iphoneos-unsigned.json`; den faktiske unsigned app blev verificeret
som 7.1.1 (4355), arm64, fra det samme rene Git-checkpoint.
Første forsøg var blokeret, fordi Xcode **27.2 (27B52)** ventede på
macOS-administratorgodkendelse (`AuthorizationCopyRights`) til sine nye
komponenter. Ved genoptagelsen 1. november var `checkFirstLaunchStatus`
bestået og XcodeSystemResources 27.2 installeret. Den læsende enhedskontrol
fandt både fysisk iPhone og Watch tilgængelige; telefonens installerede app
var 7.1.1 (4354), bundle `com.GFZ896KN66.xdripswift`. Der er ikke installeret
noget lokalt eller ændret noget på telefon/Watch. Optimeringen er ikke fysisk
afprøvet på 4355, og hastighed eller batterigevinst er ikke målt.

Det tagbyggede arkiv og den faktiske IPA bestod kilde-, versions-, signatur-,
profil-, entitlement- og Watch-kontrol for alle fem bundles. Uploaden blev
kvitteret uden fejl. Apple bekræftede **VALID**, **INTERNAL_ONLY**,
**IN_BETA_TESTING** og den eksisterende **Ole Internal**-relation den
1. november 2026. Release-tagget forbliver på det testede kildecommit;
status og denne afsluttende dokumentation er separate commits.

Den automatiske selektive oprydning afsluttede med **33.672** slettede
cachefiler og **5.713.670.144 allokerede bytes** (ca. 5,32 GiB). Aktuelt build,
den beskyttede tidligere release, kildekode og test-/releasebeviser er bevaret.
Rapport: `build/release-automation/cleanup/20261101T101112.971492Z/`.

<!-- testflight-7.1.1-4354:start -->
### TestFlight 7.1.1 (4354)

- Kildecommit og tag: `e6d6c930e8f76948555070c955e1de943f8977ba` / `testflight-7.1.1-4354`.
- Tests: 1864/1864 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-29T10:59:17.007856+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/89850675-d76e-4def-8eee-e64880d74e4b).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4354:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Genbrug af diagnostikkens målingskvitteringer — 29. oktober 2026

`TransmitterReadSuccessEvidence` genbruger den senest afkodede kvitteringsliste,
når de faktisk gemte UserDefaults-bytes er uændrede. En enkelt låst cache
omfatter hele den gemte liste; 24-timersfilteret anvendes fortsat ved hvert
opslag. Erstatning, sletning, nulstilling eller beskadigelse af data kan derfor
ikke genbruge forældet indhold. Efter en vellykket kodning og skrivning opdateres
cachen direkte. Lagringsnøgle/JSON-format, 4.000-postersgrænse, dubletidentitet
og den eksisterende skrivning for hver ny kvittering bevares.

Ti nye syntetiske regressionstests dækker afkodningsantal, cacheinvalidering,
isolerede defaults, tidsgrænser, dubletter, kapacitet, ældre JSON, genindlæsning
med tom cache samt fejlet kodning og efterfølgende genforsøg. Eksisterende tests
er bevaret. De indledende 722 XCTest og 198 Python-tests bestod. Det endelige
4354-checkpoint bestod **1.864/1.864 XCTest**, uden fejl eller skipped,
**198 Python-tests**, alle otte krævede Watch/Libre-suiter og værktøjernes
30 + 24 syntetiske selvkontroller. Begge simulatorbuilds og unsigned Release
iPhoneOS/**arm64** bestod. Den faktiske unsigned app blev kontrolleret som
7.1.1 (4354). Kvitteringer findes i `build/testflight-7.1.1-4354/test/`,
inklusive `results/iphoneos-unsigned.json`. Sensorbehandling, målingslagring,
alarmer, dosering og brugerflade er ikke ændret. Optimeringen fjerner gentagen
JSON-afkodning; den reducerer ikke antallet af vedvarende skrivninger. Hastighed og batteriforbrug er ikke
målt på fysisk iPhone/Watch. Den indledende testkvittering er bevaret i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261029T061805Z-18645/`.
Efter de beståede tests blev kun Xcodes ventende `simctl diagnose` afsluttet;
testkommandoen og resultatkontrollen afsluttede derefter begge med exit 0.
Den læsende enhedskontrol, også gentaget før upload, fandt både fysisk iPhone
og Watch utilgængelige; ingen lokal installation er foretaget.

Det første, færdigtestede 4353-arkiv blev bevaret efter en eksportblokering
på Apples nye Program License Agreement. Efter brugerens personlige accept
viste den friske Apple-kontrol en `AWAITING_UPLOAD`-reservation for 4353.
Releaseproceduren valgte derfor automatisk **4354**, ændrede kun versionsfilen
og gentog hele releasekontrollen på det nye træ. 4353 blev ikke uploadet;
dets tag, tests og fejlede eksportartefakter er bevaret.

Apples læsende opslag på eksisterende builds gav under genoptagelsen
HTTP 404 og 500. Konkrete 404-opslag gav efterfølgende gyldige svar ved samme
URL. En midlertidig, testet driftswrapper uden for Git tillod højst tre forsøg
på præcis disse fejl for samme `GET /v1/builds/<UUID>/buildBetaDetail` uden
body eller query. Ti syntetiske kontroller bestod. Andre fejl og alle skrivninger,
herunder upload, beholdt deres oprindelige adfærd. Alle eksisterende identitets-,
paginerings-, allokerings-, låse-, signatur- og uploadkontroller blev bevaret;
ingen manglende Apple-svar blev erstattet med antagelser. Wrapper, hash,
testkvittering og fejlspor er lokale artefakter under 4353/4354-buildmapperne.
Dette var en afgrænset driftsmæssig genoptagelse, ikke en appændring.

Det tagbyggede 4354-arkiv og den faktisk eksporterede IPA bestod kontrol af
kildecommit, alle fem bundles, signaturer, profiler, entitlements, version/build
og Watch-indlejring. Apple bekræftede `VALID`, `INTERNAL_ONLY`,
`IN_BETA_TESTING` og den eksisterende **Ole Internal**-relation. Tagget forbliver
på `e6d6c930e8f76948555070c955e1de943f8977ba`; dokumentationscommits er separate.
Den automatiske selektive oprydning afsluttede med **31.077** fjernede
cachefiler, **4.950.089.728 allokerede bytes** (ca. 4,61 GiB). Aktuelt build,
forrige beskyttede release, kildekode, historiske/fejlede forsøg og testbeviser
blev bevaret. Rapport: `build/release-automation/cleanup/20261029T110507.428060Z/`.

<!-- testflight-7.1.1-4352:start -->
### TestFlight 7.1.1 (4352)

- Kildecommit og tag: `72c30604b7fb4ddf08945d730c3aaa60e6b42af4` / `testflight-7.1.1-4352`.
- Tests: 1854/1854 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-24T13:42:24.816321+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4d8d7eb1-c15a-42bc-9506-893c4cc942ec).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4352:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænset visuel finpudsning — 24. oktober 2026

Fire eksisterende visninger er justeret uden ændringer i dosisberegning,
lagring, alarmer, prognoser, modeldata eller Watch-kommunikation:

- Beregnerens eksisterende beregningsstatus vises samlet med Log. Ved normal
  tekst ligger de i bundområdet; ved store tilgængelighedsstørrelser ruller
  de samlet med indholdet, så et fast område ikke dækker indtastningsfelterne.
  Profil-/genforsøgshandlinger, advarsler og spærring under gemning bevares.
- Begge almindelige Settings-menuvarianter ombryder lange valgte værdier
  under titlen, når de ikke kan være på én linje. Symboler, farver, valg,
  deaktivering og menuhandlinger bevares.
- Home-prognosens overlay viser ved tilgængelighedsstørrelser en kompakt
  indgang. Alle horisontværdier findes fortsat i det eksisterende informationsark;
  prognosetype, enhed, status og betingelsen for planlagt mad bevares på grafen.
- Watch-beregneren bruger den eksisterende glukoseformatter på resultatets
  snapshot og viser enheden. Valgt madtype har en ramme samt VoiceOver-markering.

Den indledende regressionskørsel bestod 712 tests. En ny test, der forsøgte at
læse SwiftUI-status via in-process accessibility, blev erstattet med kontrol
på de faktiske renderinger; ingen eksisterende sikkerhedstest er fjernet.
De nye layoutkontroller omfatter smalle/brede indstillingsrækker og stor tekst.
Der er faktiske syntetiske simulatorrenderinger af Settings ved 320/430/768 pt,
Home-prognosen ved normal og stor tekst samt beregneren med ukendte data.
Fokus i et felt er ikke alene bevis for synligt softwaretastatur, og de billeder
skal ikke fremstilles som en fuld fysisk tastatur-/VoiceOver-test.

Seks nye Watch-renderinger ved 40/49 mm viser valgt madtype og resultatets
mg/dL/mmol/L. De brugte en midlertidig simulatorfixture uden sensor-, kø- eller
registreringshandlinger; fixturekoden er fjernet og de oprindelige redigerede
kilder verificeret med SHA-256 før release. Billeder/manifest findes uden for
Git i `~/DeveloperBuildData/xDrip/diagnostics/watch-calculator-20261024/`.
Indledende XCTest-artefakter findes i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261024T125621Z-80346/`.
Det præcise 4352-checkpoint (`72c30604`) bestod **1.854/1.854 XCTest**
(ingen fejl eller skipped), **198 Python-tests**, alle otte krævede
Watch/Libre-suiter og Watch-værktøjernes 30 + 24 syntetiske selvkontroller.
Begge simulatorbuilds og unsigned Release iPhoneOS/**arm64** bestod.
Den faktiske versionsfil og unsigned app er verificeret som 7.1.1 (4352).
Testkvitteringer findes i `build/testflight-7.1.1-4352/test/`, herunder
`results/iphoneos-unsigned.json`. Første release-testforsøg fandt en manglende
`self` i den nye billedtests rekursive hjælpefunktion; dette blev rettet,
og hele release-kontrollen blev gentaget. Den fejlede kørsel er bevaret i
`test/failed-attempts/20261024-first-compile/`. Første unsigned-kommando
påtvang utilsigtet Watch-targetet iOS SDK; kommandoen blev rettet til det
samme destinationsvalg som den tidligere release. Ingen produktionskode
blev ændret på grund af denne kommandofejl; første log er bevaret.

De endelige renderinger er kontrolleret efter den adaptive ændring af
beregnerens bundområde. Ved stor tekst kan status og Log rulles frem samlet;
ved normal tekst ligger de fast nederst. 14 syntetiske iPhone-/Settings-/Home-
billeder og manifest er bevaret uden for Git i
`~/DeveloperBuildData/xDrip/diagnostics/visual-4352-20261024/`.
Watch-fixturen blev efter kontrol fjernet, og begge delte simulatorprodukter
blev genbygget fra produktionskoden uden fixture-symboler før release.
Ingen skærmbilleder, helbredsdata eller buildprodukter er tilføjet Git.
Fysisk betjening, softwaretastatur/VoiceOver og ændringer på brugerens Watch
står fortsat som ikke verificeret. Ingen hastigheds- eller batterigevinst er målt.

Det tagbyggede arkiv og den faktiske IPA bestod kilde-, versions-, signatur-,
profil-, entitlement- og Watch-kontrol for alle fem bundles. Apple bekræftede
`VALID`, `INTERNAL_ONLY`, `IN_BETA_TESTING` og den eksisterende **Ole Internal**-
relation. Den automatiske oprydning afsluttede med 31.074 gamle cachefiler
(4.944.605.184 allokerede bytes, ca. 4,60 GiB) fjernet. Aktuelt build 4352,
release-/testbeviser og Git-tilstand blev bevaret; rapporten ligger i
`build/release-automation/cleanup/20261024T134603.192188Z/`.

Den læsende fysiske kontrol fandt en tilgængelig iPhone med 7.1.1 (4351),
bundle `com.GFZ896KN66.xdripswift`; det fysiske Watch var utilgængeligt.
Ingen lokal installation eller ændring af enhederne er foretaget.
Mac'en var låst under den indledende kontrol, så manuel simulatorbetjening
kunne ikke gennemføres. Visningsændringerne er ikke fysisk verificeret, og
hastigheds-/batterigevinst er ikke målt.

<!-- testflight-7.1.1-4351:start -->
### TestFlight 7.1.1 (4351)

- Kildecommit og tag: `5ac8471f79d93045ccc34c4a6d598327aeb8ec01` / `testflight-7.1.1-4351`.
- Tests: 1850/1850 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-23T06:14:35.991674+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9494502c-a2b3-48c5-add4-f1734f8ef824).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4351:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Måltidsro direkte på iPhone Home — 23. oktober 2026

Den almindelige iPhone-forside viser nu en diskret “Måltidsro til [tid]”,
kun mens den eksisterende gemte periode er aktiv. Tryk åbner den samme
alarm-/snoozevisning som den eksisterende alarmknap, inklusive “Afslut”.
Der er ingen ny start-/stopregel, alarmdæmpning, dosisberegning eller behandling.
En planlagt eller afvist periode vises ikke som aktiv.

Den lille visning observerer selv den eksisterende manager. Et enkelt
annullerbart venteforløb til det faste udløb skjuler status uden at vente på
nye målinger; der tilføjes ingen periodisk timer eller graf-/databaseopslag.
Status har mindst 44 points trykhøjde og tekst, der kan ombrydes. Den er
begrænset til almindelig iPhone Home; Clock Mode, iPad og Watch bevares.
Sensorens eksisterende advarselsbanner beholder sin plads og handling.

De tidligere gennemgåede lokale oprydningsændringer fra 22. oktober bevares
og indgår i samme release-checkpoint. De to nye monterede SwiftUI-tests bestod:
aktiv/deaktiveret/afventende/afsluttet status, mindst 44 points trykhøjde og
udløb uden ny manager-publicering, persistence eller behandlingsændringer.
Statuskomponenten er kontrolleret på faktiske simulatorrenderinger med
syntetiske data, 320 points bredde samt normal og største systemtekst.
Dette er en komponentkontrol, ikke en fysisk ende-til-ende-test af Home.
Testresultater og billeder: `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261023-mealquiet-home-deadline/`.
Det præcise 4351-checkpoint bestod **1.850/1.850 XCTest** (ingen fejl eller
skipped), **198 Python-tests**, Watch-værktøjernes syntetiske selvkontroller
og alle otte krævede Watch/Libre-regressionssuiter. Begge simulatorbuilds og
unsigned Release iPhoneOS/**arm64** bestod; det faktiske CFBundleVersion er
4351. Kvitteringer og logs findes i `build/testflight-7.1.1-4351/test/`, inklusive
`results/iphoneos-unsigned.json`. Det tagbyggede arkiv og den faktiske IPA
bestod kontrol af source-stempel, alle fem bundles, signaturer, profiler,
entitlements og Watch-indlejring. Apple bekræftede `VALID`, `INTERNAL_ONLY`,
`IN_BETA_TESTING` samt den eksisterende **Ole Internal**-relation.

Den automatiske oprydning efter udgivelsen gennemførte alle beskyttelsestjek
og fjernede 31.081 gendannelige filer fra ældre builds, i alt
4.952.027.136 allokerede bytes (cirka 5 GB). Den aktuelle release og de
beskyttede kilde-, release- og testartefakter blev bevaret. Rapport:
`build/release-automation/cleanup/20261023T061818.045085Z/report.json`.
Den læsende enhedskontrol fandt fysisk iPhone og Watch utilgængelige;
der er ikke installeret eller ændret noget på dem.

<!-- testflight-7.1.1-4350:start -->
### TestFlight 7.1.1 (4350)

- Kildecommit og tag: `1e95539fa8e8728eda5dc16e552ed56a70d1db5c` / `testflight-7.1.1-4350`.
- Tests: 1848/1848 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-21T15:46:17.145321+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/7021a257-e912-4dc1-a112-33dffb61b6c8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4350:end -->

## Selektiv oprydning af gamle debug-biblioteker — 22. oktober 2026

Den automatiske release-oprydning omfatter nu også Xcodes genererede
`*.debug.dylib` under `Build/Intermediates.noindex/.../Objects-normal/<arkitektur>/Binary/`.
Disse filer lå tidligere uden for den tilladte liste og ophobede sig efter
færdige releases. Andre biblioteker, beskyttede bundles, kildekode, logs og
release-/testartefakter er fortsat udeladt. Ingen ændring af appkode,
buildnummer eller TestFlight-version; den aktuelle udgivelse er stadig 4350.

Seks nye syntetiske regressionstests genskabte den manglende oprydning før
rettelsen og kontrollerer afgrænsning, dry-run, sletning, gentagelse, bevaring
af nuværende/foregående/nyere builds, uafsluttede og uregistrerede mapper,
ændret IPA, links, åbne/ændrede filer og godkendt eksternt signeringsoutput.
`scripts/local-build.sh python` bestod alle kontroller: **198 Python-tests**,
heraf **54 oprydningstests**, samt Watch-verifikationsværktøjernes selvkontroller.
Logs: `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261022T045755Z-44292/`.
Der er ikke kørt nye XCTest- eller appbuilds for denne rene oprydningsændring.

Den faktiske `cleanup --apply` gennemførte alle eksisterende Apple-, låse-,
proces-, åben-fil-, tag- og arkivkontroller og slettede **1.062 filer** med
**14.968.188.928 allokerede bytes**. Ledig diskplads steg under kørslen med
**14.962.180.096 bytes** (cirka 15 GB). Sletningsjournalen indeholder kun de
nye, afgrænsede debug-biblioteker. Alle slettede stier er efterkontrolleret
som fraværende. Før/efter-kontrollen bekræfter uændret Git/HEAD/index/refs
og uændret metadatafingerprint for alle bevarede releasefiler, inklusive hele
build 4349 og 4350. Ingen historiske checkouts, signeringsnøgler, helbredsdata,
IPA, XCArchive/dSYM eller XCResult er slettet.
Rapport og journal ligger uden for Git:
`build/release-automation/cleanup/20261022T050237.829635Z/`.
De opmålte buildområder faldt fra 93,81 til 78,85 GB. Resterende beskyttede
arkiver, testmateriale, delte caches og uklassificerede filer er bevaret;
15-GiB-målet er derfor fortsat ikke nået. Ingen upload er foretaget.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænset ID-opslag ved Log — 21. oktober 2026

`PenDoseTreatmentLogger` henter nu kun poster med registreringens bolus- og
måltids-UUID i stedet for at hente og sortere hele behandlingshistorikken.
Opslaget bruger fortsat den levende hovedkontekst, inklusive ugemte poster,
ændringer og slettemarkerede behandlinger. Det har ingen aldersgrænse eller
fetch-limit, der kan skjule dubletter. Læsefejl returnerer lagerfejl før
indsættelse/gemning; de bliver ikke behandlet som et vellykket tomt resultat.
Journal, verificering af varig lagring, ID'er, genforsøg, eksport og påmindelser
bevares. Ingen dosis-, alarm-, prognose-, ML-, kilde- eller modelændring.
Produktionsændringen er begrænset til accessor og eksisterende logger.

Seks nye tests bruger en isoleret SQLite-database og det rigtige Log-forløb:
afgrænsning mod gammel hentning, ugemte indsættelser/ændringer og soft-delete,
genforsøg efter fejl før/efter child-context-save, genåbning af SQLite for
insulin/kulhydrat/begge, afvisning af retry efter redigering/sletning samt
injiceret forespørgselsfejl uden indsættelse eller gemning. Eksisterende tests
er bevaret. Den målrettede kørsel bestod **53/53**, inklusive
`LocalTreatmentPlanningTests` og `WatchPenPhoneServiceTests`.

Syntetisk måling i iPhone 18 Pro-simulator med 5.003 SQLite-poster, seks opslag
pr. metode og skiftende rækkefølge: median **9,80 ms** for det tidligere
fulde opslag og **0,55 ms** for det afgrænsede. Antal materialiserede poster
faldt fra **5.003 til 2**, med samme valgte identiteter og rækkefølge.
Målingen omfatter kun opslaget, ikke samlet Log-svartid eller fysisk iPhone.
Testlog, xcresult og benchmarkbilag ligger uden for Git:
`/Users/donolsen/DeveloperBuildData/xDrip/local-runs/xdripswift/20261021T151350Z-log-lookup/`.

Læsende `devicectl`-kontrol fandt den parrede iPhone 17 Pro Max og Apple Watch
Ultra tilgængelige. Ingen lokal installation eller behandling er foretaget
på enhederne. Fysisk Log-svartid og batteriforbrug er ikke målt.
Endelig validering af Apple-valgt build **4350**, kildecheckpoint
`1e95539fa8e8728eda5dc16e552ed56a70d1db5c`: **1.848/1.848 XCTest**, ingen
fejl eller skipped, alle Python-kontroller, de otte krævede Watch-/Libre-suiter,
begge simulatorbuilds og unsigned Release iPhoneOS/**arm64** bestod.
Kvitteringerne ligger i `build/testflight-7.1.1-4350/test/` uden for Git;
`results/iphoneos-unsigned.json` kontrollerer også det faktiske buildnummer.
Det signerede arkiv og den faktisk eksporterede IPA blev verificeret mod
release-tag, kildecommit og alle fem bundles. Apple har bekræftet `VALID`,
`INTERNAL_ONLY`, `IN_BETA_TESTING` og tilknytning til den eksisterende
**Ole Internal**-gruppe. Tagget er uændret; denne afsluttende dokumentation
committes separat. Ingen eksisterende test er fjernet eller lempet.

GitHub afviste første tag-push. Et læsende fjernopslag bekræftede, at tagget
ikke fandtes; samme uændrede tag blev derefter pushed og verificeret. Dette
skete før upload, og der blev kun foretaget ét uploadforsøg til Apple.

<!-- testflight-7.1.1-4349:start -->
### TestFlight 7.1.1 (4349)

- Kildecommit og tag: `521c8fa3e78a00480a51aba3a80127ed4542826f` / `testflight-7.1.1-4349`.
- Tests: 1842/1842 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-21T14:22:38.705839+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/376c5f69-677c-418d-b7f3-0425e28293ea).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4349:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Gårsdagens måltid og lyd til Højt om lidt — 21. oktober 2026

Beregnerens eksisterende kulhydratoverskrift kan nu vise en lille “I går”-knap
med madtype og gram. Den vælger det nærmeste bekræftede, gyldige måltid fra
foregående lokale kalenderdag inden for ±1 klokketidstime; ved lige afstand
vælges det tidligere måltid. Ingen egnet post giver ingen knap. Eksisterende
kilde-/skifteregler og dubletprioritet genbruges. Planlagte, slettede, ugyldige
og endnu ikke gemte poster kan ikke vælges. Et afgrænset opslag genbruges inden
for samme minut og behandlings-/kildetilstand; ved tryk genkontrolleres den viste
post. Redigering/sletning må ikke lydløst erstatte den med et andet måltid.

Et eksplicit tryk kopierer kun gram og madtype til kladden. Ingen behandling
registreres, og historisk insulin eller spisetid kopieres aldrig. Den eksisterende
beregning bruger aktuelle data; brugerens manuelt indtastede insulin bevares.
Madtypens aktuelle varighed bruges, ikke en særskilt historisk specialvarighed.
Genvejen vises ikke ved 🍕-revurdering. Felterne er fortsat tomme ved almindelig
åbning, og insulin står fortsat øverst uden automatisk tastaturfokus.

Under alarmindstillinger → Højt om lidt findes nu Lyd med standardlyd, ingen
lyd eller en af 114 eksisterende korte lyde. Den eksisterende listevælger og
forhåndsafspilning genbruges. Valget gemmes særskilt og ændrer kun notifikationens
lyd; standarden er uændret, indtil brugeren vælger. Syv eksisterende lydfiler
på mindst 30 sekunder udelades kun her, fordi iOS kræver kortere brugerdefinerede
notifikationslyde. Den almindelige alarmlydliste er uændret. Alarmbetingelser,
Måltidsro, snoozes, gentagelsesfrister, prioritet og åbning af beregner bevares.

Der er tilføjet 15 målrettede tests af de reelle beregner-/database- og
notifikationsforløb. Koden og testene ændrer ingen dosisformel, behandlinger,
prognose/ML, Sundhed, Nightscout, Watch eller Libre-forbindelse. Den fysiske
iPhone er fundet ved en læsende enhedskontrol; der er ikke installeret eller
afspillet nye alarmer på den. Levering af den valgte lyd på fysisk iPhone og
Watch er derfor ikke verificeret. De målrettede simulator-tests bestod 35/35, inklusive tre eksisterende hosted-
åbnings-/genvejstests. Første kørsel fandt én forkert forventning i en ny test:
et fortsat gyldigt, tidligere måltid skal stadig vises, når det nærmeste slettes.
Forventningen er rettet; ingen eksisterende test er fjernet eller lempet.
Log og xcresult ligger uden for Git under
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261021T134032Z-two-shortcuts-rerun/`.
Endelig validering af release-checkpointet `521c8fa3e78a00480a51aba3a80127ed4542826f`
med Apple-valgt build 4349: alle Python-kontroller, 1.842/1.842 XCTest-tests
(0 fejl, 0 skipped), iPhone- og Watch-simulatorbuilds samt unsigned
Release iPhoneOS/arm64-build bestod. De otte krævede regressionssuiter er
kontrolleret af releaseværktøjet. Det unsigned build er kontrolleret for arm64
og det korrekte CFBundleVersion; kvitteringen ligger i
`build/testflight-7.1.1-4349/test/results/iphoneos-unsigned.json`.

På det færdigtestede build i iPhone 18 Pro-simulatoren er Lyd-rækken og den
danske lydvælger kontrolleret visuelt; “Short High 1” blev valgt, gemt og
bekræftet ved genåbning, hvorefter simulatorens Standardlyd blev gendannet.
Simulatorbilleder ligger uden for Git i den ovennævnte lokale run-mappe
(`high-soon-sound-settings-4349.png` og `high-soon-sound-picker-4349.png`).
Gårsdagens måltidsvalg/kopiering er dækket gennem den rigtige viewmodel,
Core Data og kilderegler med syntetiske tests. Den nye måltidsknap er ikke
manuelt visuelt afprøvet med en gårsdagsfixture. Ingen fysisk installation
eller faktisk notifikationslevering på iPhone/Watch er udført.

<!-- testflight-7.1.1-4348:start -->
### TestFlight 7.1.1 (4348)

- Kildecommit og tag: `a44d882eca399fa86b67b44b408f81b3f4161045` / `testflight-7.1.1-4348`.
- Tests: 1827/1827 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-21T11:39:55.363581+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9b6e47a7-068e-4c08-a1ab-2c0071ae1a81).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4348:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Beregner: insulin først og rolig åbning — 21. oktober 2026

Den eksisterende iPhone-beregner viser nu insulinkortet før kulhydraterne,
med overskrifterne “Insulin · enheder (E)” og “Kulhydrater · gram (g)”.
Ved almindelig åbning/genåbning fokuseres intet felt automatisk. Det mindsker
risikoen for at begynde en korrektion i kulhydratfeltet. Begge felter er fortsat
på samme skærm. Eksplicitte fokusvalg og 🍕-revurderingens insulinfokus bevares.
Dosisformel, automatisk måltidsforslag, kladder, validering, Log, behandlinger,
alarmregler, prognose/ML, Sundhed og Watch er uændrede.

Tre eksisterende hosted-skærmtests er udvidet og bestået (3/3, 0 fejl):
notifikationsåbning med bevarede indtastninger, tidlig appikon-genvej samt
lukning/genåbning uden registrering. Testene kontrollerer de faktiske felters
rækkefølge og manglende automatisk tastaturfokus. Der er ikke fjernet eller
svækket eksisterende tests. Testlog og xcresult ligger uden for Git under
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261021T110623Z-calculator-ui/`.

Manuel kontrol af den byggede iPhone 18 Pro-simulator viser insulin først,
tomme felter, lukket tastatur ved åbning og ombrydning ved stor systemtekst.
Kontrollen bruger simulatorens tomme data, ikke brugerens glukose/behandlinger.
Skærmbilleder bevares i samme kørselsmappe. Ingen behandling er registreret.
Fysisk iPhone/Watch er ikke installeret eller funktionstestet i denne opgave.
Der påstås ingen målt hastigheds- eller batteriforbedring. Samme build blev
også visuelt kontrolleret på den mindre iPhone 17e-simulator; skærmbillederne
ligger i den nævnte kørselsmappe. Simulatorens normale tekststørrelse er gendannet.

Apple valgte build **4348**. På det præcise release-checkpoint bestod
**1.827/1.827 XCTest, 0 fejl, 0 skipped**, Python-kontroller, de krævede
syntetiske/automatiske Watch-kontroller og begge simulatorbuilds. En særskilt
usigneret Release-build bestod med faktisk `arm64` og CFBundleVersion 4348;
kvittering og log ligger i `build/testflight-7.1.1-4348/test/` uden for Git.
Arkiv og den faktisk eksporterede IPA er verificeret fra det uændrede release-tag.
Apple-status og Ole Internal-tilknytning er registreret ovenfor.

<!-- testflight-7.1.1-4347:start -->
### TestFlight 7.1.1 (4347)

- Kildecommit og tag: `61cf5705a0405b2e4c530debc411cdbf3b487d4a` / `testflight-7.1.1-4347`.
- Tests: 1827/1827 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-20T17:19:28.814706+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b434161b-7e92-4e7a-9f42-eb230b2fdfa6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4347:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Måltidsro: 90 minutter og forklaring — 20. oktober 2026

Den eksisterende varighedsvælger har nu også 90 minutter. Ingen varighed vælges
automatisk, og allerede aktive perioder beholder deres oprindelige sluttid.
Den fælles periodevalidering på iPhone/Watch og telefonens genindlæsning bruger
samme 90-minutters maksimum. Et ældre Watch fra 4346 afviser denne længere
periode og bruger almindelig alarmadfærd; begge apps skal opdateres.

Alarmindstillingerne viser den seneste gemte afvisnings-/afslutningsårsag,
når måltidsro ikke er aktiv eller under vurdering. Forklaringen læser kun den
eksisterende tilstand. En valgfri beslutningstid bevarer den faktiske rækkefølge
ved tilbagedateret spisetid; gamle poster kan fortsat læses. Lagringsfejl vises
særskilt. Der er ingen ny notifikation eller ny start-/alarmvurdering fra UI.
De øvrige startbetingelser, faste udløb, stopregler, akut høj/lavvarsler,
snoozes, behandlinger, beregner, prognose/ML og sensorforbindelser er uændrede.

Den indledende `local-build.sh release-test` i `20261020T163121Z-7697` bestod:
**1.827/1.827 XCTest, 0 fejl, 0 skipped**, Python-kontroller, syntetiske
Watch-kontroller samt iPhone- og Watch-simulatorbuilds. Ti nye tests dækker
90-minutters genstart/udløb/synkronisering/Stop, uændrede kritiske alarmregler
efter første time, forklaringer, gammel lagring og visning uden sideeffekter.
Kun den tidligere forventning om afvisning over 60 minutter er bevidst ændret
til afvisning over 90; de eksisterende sikkerhedstests er bevaret.
Apples `prepare` valgte build **4347**. Den efterfølgende usignerede Release-build
til iPhoneOS bestod med faktisk `arm64`-binær og CFBundleVersion 4347; loggen
ligger i samme kørsels `logs/iphoneos-unsigned.log`.

På den faktiske iPhone 18 Pro-simulator er 90 minutter valgt og gemt gennem
indstillingssiden. En tydeligt syntetisk afvisning er indlæst i det eksisterende
lokale måltidsrolager og kontrolleret som fuldt ombrudt tekst på skærmen;
ingen behandlinger eller målinger er oprettet. Testlager og tidligere
indstillinger (fra/30 minutter) er gendannet. Billeder ligger kun uden for Git
i kørselsmappens `results/meal-quiet-ui/`. Den manuelle kontrol blev først
blokeret af låst Mac, men kunne derefter gennemføres.

En læsende kontrol fandt parret fysisk iPhone; Watch var utilgængeligt. Der er
ikke installeret på fysiske enheder, og faktisk alarmlevering eller en hel
90-minutters periode på telefon/ur er ikke fysisk verificeret. UI-kontrollen
gælder simulator med normal tekststørrelse. Varigheden er et valgfrit interval,
ikke dokumentation for klinisk bedre eller sikrere personlige alarmindstillinger.
Releaseproceduren gentester det præcise staged checkpoint før commit/upload;
Apple-status registreres separat efter udgivelsen.

<!-- testflight-7.1.1-4346:start -->
### TestFlight 7.1.1 (4346)

- Kildecommit og tag: `a8a65294872e1d1b224bc24ebd032ab407348298` / `testflight-7.1.1-4346`.
- Tests: 1817/1817 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-20T16:07:09.690176+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d75b710d-1459-407e-ab49-bb7a62a03ecf).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4346:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Automatisk måltidsro — lokal kandidat 20. oktober 2026

Funktionen er fra som standard. Under alarmindstillinger vælges en varighed
på 15, 30, 45 eller 60 minutter; ingen varighed vælges automatisk. Der er ingen
20 g-grænse. En ny, verificeret fælles registrering med positiv kulhydratmængde
og eksplicit tilknyttet positiv bolus kan starte én periode. Kulhydrater alene,
hurtigknappen, import, almindelig redigering og genlevering starter ikke ro.
Planlagt mad vurderes først ved den eksisterende bekræftelse af faktisk spisetid.
Madtypen alene bruges ikke som bevis for hypobehandling.

Start kræver frisk, gyldig CGM under den gældende Høj-regel, over den gældende
Lav-regel og ikke under den eksisterende 3,9-grænse samt en gyldig, aktiv Akut
høj-regel over Høj. En ny motorprognose efter den verificerede gemning skal kunne
udelukke den eksisterende Snart lavt-betingelse for hele de kommende 30 minutter.
Dette sker uafhængigt af, om Snart lavt-alarmen er slået til eller snoozet.
Manglende eller ændrede input giver ingen start; beslutningen gemmes pr. måltid.

Kun Høj og Højt om lidt dæmpes; Hurtig stigning dæmpes kun under den aktuelle
Høj-grænse. Lav, Snart lavt, hurtigt fald, Akut høj, manglende målinger og tekniske
alarmer ændres ikke. En stadig frisk og oprindeligt valideret motorprognose kan
bruges mellem nye målinger, mens den eksisterende sikkerhedsberegning arbejder.
Den beholder sin oprindelige reference, højst den eksisterende 330-sekunders
friskhed og et komplet vindue frem til nu +30 minutter. Nyeste målte lav/akut
høj kontrolleres straks. Sensor-, behandlings- eller kildeændringer kan ikke
låne dette tidligere grundlag. En usikker behandlingstransaktion afslutter
perioden konservativt; en senere fuldførelse genstarter ikke samme måltid.

Sluttiden er fast: faktisk spisetid plus valgt varighed. Ekstra mad kan ikke
forlænge perioden eller sætte en ny i kø. Stop, udløb, lavrisiko, Akut høj,
ugyldige regler, slettet/ændret grundlag og lagringsfejl genaktiverer ikke samme
måltid. Beregnerens registrering står ved magt ved fejl i måltidsro. Tilstanden
lagres atomisk med filbeskyttelse og en separat afbrydelsesmarkør; usikker
lagring giver almindelige alarmer. Status/“Afslut” findes i den eksisterende
snoozevisning og urets eksisterende alarmvisning.

iPhone godkender nye perioder. Kun en oprindeligt forbundet og aktuel samlet
Watch-registrering uden uafstemte ældre behandlinger/CGM kan vurderes til start.
En tom Watch-sendekø er ikke alene en kvittering: den fastlåste seneste
Watch-måletid sammenholdes også med telefonens faktisk validerede måling.
Offline registreringer gemmes som før, men starter ikke ro ved senere levering.
Et godkendt interval kan udløbe lokalt på Watch uden telefonkontakt; lokale
lav/akut-høj/manglende data stopper det. Watch får ingen prognosemotor. Stop-ID,
revision og fast udløb hindrer genaktivering ved gamle beskeder. Dæmpningen bruger
ikke den eksisterende fælles højsnooze, der også omfatter Akut høj på Watch.

Dæmpede forsøg opdaterer ikke alarmfrister. Igangværende notifikationssvar og
vedhæftningsgenforsøg kontrolleres igen og må ikke genoplive et gammelt varsel.
Allerede afspillet lyd eller vibration kan ikke tilbagekaldes. Den nye funktion
ændrer ikke dosisformel, prognosematematik/ML, behandlingers betydning,
HealthKit/Nightscout, Libre-forbindelse eller sensorejerskab.

Den afsluttende lokale `local-build.sh release-test` i
`20261020T153105Z-89518` bestod: **1.817/1.817 XCTest, 0 fejl**, alle
Python-kontroller og syntetiske Watch-kontroller samt iPhone- og
Watch-simulatorbuilds. De 45 nye tests dækker den reelle asynkrone manager,
logger/editorens gemmehændelser, Watch-tilstand og højvarslers callback-ejerskab.
Ingen eksisterende sikkerhedstest er fjernet eller lempet. En ny testforventning
blev korrigeret til den eksisterende alarmhelpers afrunding af lagrede mg/dL;
selve alarmberegningen blev ikke ændret.
Den efterfølgende usignerede Release-build til iPhoneOS med Apples valgte
buildnummer **4346** bestod også efter den sidste rettelse; den faktiske appbinær
er `arm64`. Loggen er bevaret som `logs/iphoneos-unsigned.log` i samme lokale kørsel.

Den faktiske iPhone-simulators indstillingsside er gennemgået: fra som standard,
krav om varighed, valg og gemning af 30 minutter, og fra igen. Billedet ligger
uden for Git i `/tmp/xdrip-meal-quiet-settings-simulator.png` og viser kun en
testinstallation uden tilsluttet sensor. Aktiv status og afslutning er testet
som tilstandsovergange; Watch-UI og faktisk alarmlevering er ikke fysisk afprøvet.

Den sidste gennemgang fandt desuden, at et ekstra måltids commit kunne afslutte
den aktive periode og derefter starte en erstatningsperiode. Afslutningstidspunktet
gemmes nu, begrænset af det oprindelige udløb. En registrering, der blev startet
før afslutningen, afvises varigt som ny roperiode, også når en gemmeobserver eller
genstart ligger imellem. En ny hændelse efter udløb/Stop kan stadig vurderes.
Watch bruger den fastlåste registreringstid til denne vurdering; telefonens
modtagelsestid bevares separat som behandlingsproveniens. Regressionerne dækker
begge rækkefølger, genstart og den reelle logger→manager-sti. Den første release-
kørsel blev standset før commit/upload; tidligere testkvitteringer genbruges ikke.

Den første kørsel afslørede en trådlåsning i den nye gemmeobserver: en privat
Core Data-kø ventede på hovedkøen, mens hovedkøen ventede på gemning. Observeren
modtager nu på afsenderkøen og sender kun en asynkron værdifri opdatering til
MainActor. Den afbrudte testkørsel tæller ikke som bestået.
En læsende enhedskontrol fandt parret iPhone; Watch var utilgængeligt. Der er
ikke installeret på eller leveret testalarmer til fysiske enheder. Varighederne
er en afgrænset brugerindstilling, ikke klinisk validerede personlige intervaller.
Fysisk levering, offlineforløb og brugeroplevelse kræver opfølgning via TestFlight.

<!-- testflight-7.1.1-4345:start -->
### TestFlight 7.1.1 (4345)

- Kildecommit og tag: `3e090f4604b0880190be5a9a3eb2449658b99ebd` / `testflight-7.1.1-4345`.
- Tests: 1772/1772 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-20T03:46:24.155436+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/1835077e-e060-4929-a9ec-da07107c986a).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4345:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Lokal rettelse: Home dæmpes af en ventende snoozevælger — 20. oktober 2026

En renderet regression af den faktiske `RootTabView` genskaber, at Home og
fanebjælken bliver mørke, når en snoozevælger er bestilt, men en anden modal
hindrer præsentationen. Det separate sorte overlay fulgte `pickerData != nil`
og dæmpede med 65 %, også uden en synlig vælger. I før-testen faldt den målte
billedlyshed til cirka 35 %; begge lyshedsassertioner fejlede som forventet.
Det dokumenterer kodefejlen, men ikke den præcise udløsende hændelse på brugerens
fysiske telefon. Overlayet fandtes allerede før den visuelle ændring i 4344.

Kun det ekstra overlay er fjernet fra produktionskoden. Den eksisterende
`.sheet` sørger for sin egen baggrund, når den faktisk vises. Ventende
anmodning, binding, almindelig/stor snoozevælger, handlinger, alarmregler og
skærmlås/nattilstand er uændrede; der tilføjes ingen timer eller navigation.
Ingen ændring af glukosedata, beregner, prognose/ML, HealthKit eller Watch/Libre.

To nye regressionstests består efter rettelsen: uændret lyshed ved blokeret
præsentation samt begge faktiske snoozevælgeres hjulvalg og dismiss-callbacks.
Ingen snooze eller behandlingsregistrering udløses af den ventende anmodning.
Før/efter-billeder med syntetisk, tom database og begge snoozevisninger er
inspiceret og ligger kun i Git-ignoreret
`build/visual-checks/snooze-dimming-20261020/`. Testene aktiverer ikke fysisk
notifikationslevering og trykker ikke på Snooze-/Cancel-knapperne.

`local-build.sh release-test` i `20261020T030419Z-22096` bestod: **1772/1772
XCTest, 0 fejl**, alle Python-kontroller, syntetiske Watch-kontroller samt
både iPhone- og Watch-simulatorbuild. Log, XCResult og lokal kvittering ligger
under `~/DeveloperBuildData/xDrip/local-runs/xdripswift/`.
En læsende enhedsliste fandt parret iPhone og Watch; rettelsen er ikke installeret
eller afprøvet på dem. Den indledende lokale kontrol ændrede ikke versionen
og udførte ingen push eller TestFlight-upload; efterfølgende release dokumenteres særskilt.

<!-- testflight-7.1.1-4344:start -->
### TestFlight 7.1.1 (4344)

- Kildecommit og tag: `4ae03a50a1ce4d4b08cc2790ef980d4706c628d5` / `testflight-7.1.1-4344`.
- Tests: 1770/1770 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-19T05:10:52.374825+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/bd12c8f2-f8f4-4f24-88b2-915a18a0af1c).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4344:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Adaptive indstillingsrækker og sensorlinje — 19. oktober 2026

De almindelige indstillingsrækker viser titel og værdi ved siden af hinanden,
når hele teksten kan være der, og ellers over hinanden med ombrydning.
Farver, statusmarkører, tilgængelighedstekster, handlinger og centrerede rækker
er bevaret. Home bruger samme enkle tilpasning i kilde-/sensorlinjen; kort
sensor- og alderstekst beholder højden på 30 point. Ved lange tekster og større
systemtekst må linjen vokse, så forbindelsesoplysninger kan læses. Glukoseværdi,
graf, øvrige Home-elementer, beregning, navigation og dataflow er uændrede.
Der er kun ændringer i to produktionsfiler og eksisterende visningstests.
Særskilte picker-/menurækker uden den fælles tekstkomponent er ikke ombygget.

Indledende fuld XCTest: **1770/1770 bestået, 0 fejl**, i
`20261019T044224Z-58255`. Fire nye tests dækker kompakte rækker, lange danske
tekster, manglende detalje, statusmarkører, store tekststørrelser og Home-linjens
normale højde. Produktionskomponenterne er renderet før/efter med identiske,
tydeligt syntetiske data ved 320, 430 og 768 points bredde, med normal tekst og
stor tilgængelighedstekst. Der blev observeret fulde værdier og advarselstekster
i stedet for afkortning. På den faktiske iPhone-simulator blev Home-indstillingen
med ombrudt kulhydratfaktor åbnet i sin eksisterende editor og forladt uden
lagring. Normal systemtekst er gendannet. Breddetests omfatter iPad-bredde;
der er ikke udført separat manuel navigation på iPad.

Før/efter-billeder, xcresult, log og faktisk simulatorbillede er kun lokale i
`build/visual-checks/adaptive-rows-20261019/` (Git-ignoreret). Diffkontrol bestod;
releaseproceduren gentester det endelige Apple-valgte buildnummer og registrerer
releasekvittering og Apple-status særskilt. Der er ikke målt hastighed eller
batteriforbrug.

Den læsende enhedsliste fandt en parret iPhone, men forespørgslen efter den
installerede app fejlede med CoreDevice 4000 / forbindelsen nulstillet. Uret var
utilgængeligt. Den fysiske iPhone-/Watch-version og den nye visning er derfor
ikke verificeret ved denne kontrol. Ingen lokal installation eller ændring af
telefondata er udført. Prognose/ML, dosisregler, behandlinger, HealthKit,
Libre/Watch og alarmer er ikke ændret.

<!-- testflight-7.1.1-4343:start -->
### TestFlight 7.1.1 (4343)

- Kildecommit og tag: `5f4fa4fd34c7afe81a79ca27104b65148928abfb` / `testflight-7.1.1-4343`.
- Tests: 1766/1766 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T19:45:31.753415+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/ed02bc3a-07f6-4ccb-8f68-133f1c553361).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4343:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Beregneren viser anvendt COB og kort kildeforklaring — 18. oktober 2026

Beregnerens øverste COB-felt viser nu den mængde, der faktisk blev brugt i
beregningen, fra samme uforanderlige input/resultat som dosisforslaget og ⓘ.
Den korte kildeforklaring står samlet med BG/IOB/COB. CGM nævnes som anvendt
estimat, når det sænker kurve-COB; ellers vises måltidskurven, også når et
CGM-estimat er højere eller identisk. Den lange forklaring under insulinfeltet
er fjernet. ⓘ bevarer kurve, CGM-estimat, anvendt COB og den konkrete årsag
til fallback. Teksten om glukoseudsving forklarer nu, at der ikke kunne dannes
et tydeligt optagelsesestimat. Home viser fortsat kurve-COB.

Kun én produktionsfil er ændret. Dosisformel, sikkerhedsadvarsler, automatisk
udfyldning, lagring, CGM-COB-algoritme, prognose/ML, Watch, Libre, HealthKit og
alarmer er uændrede. Den eksisterende aktualitetskontrol styrer fortsat
visningen; et manglende eller forældet beregningsresultat vises med en streg.

Indledende fuld XCTest: **1766/1766 bestået, 0 fejl**, i
`20261018T191746Z-26387`. To nye regressionstests og den eksisterende
præsentationstest kontrollerer anvendt værdi/decimalpræcision, CGM-reduktion,
kurvebegrænset estimat, fallback og ukendt kontra kendt nul. Kun den gamle
præsentationstests forventninger om tekstplacering er ændret; de eksisterende
beregnings-, autofill-, aktualitets-, lager- og sikkerhedstests er bevaret.
Diffkontrol bestod. Releaseproceduren gentester det Apple-valgte buildnummer
og registrerer det endelige checkpoint og Apples status i releaseafsnittet.

Læsende enhedskontrol fandt iPhone med 7.1.1 (4342), Watch utilgængeligt.
Der er ikke installeret lokalt eller ændret telefondata. Mac'en var låst
under forsøg på visuel kontrol; ny skærm, større tekst og tastatur er derfor
ikke visuelt eller fysisk verificeret. Layoutet genbruger eksisterende chips,
ombrydning og informationsark. Ingen målt hastigheds- eller batterigevinst.

## Opfølgende visuel kontrol af 4343 — 19. oktober 2026

Skærmstyringen virker igen efter opdateringen af chatens arbejdsmapper.
I den installerede Xcode 27.1 ligger den grafiske simulator i **Device Hub**
(`Xcode.app/Contents/Applications/DeviceHub.app`); manglende
`Developer/Applications/Simulator.app` var derfor ikke bevis for en defekt
Xcode-installation. Den eksisterende iPhone 18 Pro-simulator blev valgt,
og simulatorens aktuelle xDrip-build blev kontrolleret som 7.1.1 (4343).

Den faktiske `PenDoseCalculatorScreen` er nu kontrolleret med rent syntetiske
målinger og måltid i en hukommelsesdatabase samt en syntetisk profil i midlertidige
testindstillinger. En midlertidig hosted XCTest anvendte de eksisterende
produktionsafhængigheder; ingen produktionskode
blev ændret. Den indledende kontrol bekræftede et gyldigt CGM-estimat, der
sænkede kurve-COB. Skærmen viste det anvendte COB og den korrekte korte kilde;
ⓘ viste samme anvendte værdi sammen med kurve og estimat. Eksplicit manuel
glukose gav kurve-COB og den tilsvarende forklaring i ⓘ. Ombrydning med stor
tilgængelighedstekst og synlig Log-knap med softwaretastaturet åbent blev
observeret. Beregneren blev lukket uden Log.

Den ekstra visningstest bestod: **1/1, 0 fejl**. Den er et supplement til den
oprindelige releasekvittering på 1766 tests. Testtilføjelsen blev efterfølgende
fjernet, og den oprindelige testfil blev verificeret byte for byte. Skærmbilleder,
midlertidig testkilde, log og xcresult er bevaret lokalt under den Git-ignorerede
`build/testflight-7.1.1-4343/visual-check-20261019/`.

Der er ingen ny upload eller lokal installation på iPhone/Watch. Den fysiske
visning, notifikationslevering og klinisk effekt er fortsat ikke verificeret
ved denne kontrol. Der er ikke målt hastighed eller batteriforbrug.

<!-- testflight-7.1.1-4342:start -->
### TestFlight 7.1.1 (4342)

- Kildecommit og tag: `b603b849b8421703725598ee26045967b23ba914` / `testflight-7.1.1-4342`.
- Tests: 1764/1764 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T17:29:32.364921+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/55f5f2c4-5863-4881-ba85-a6e485549249).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4342:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Samlet adgang til penindstillinger og tydelig prognosesektion — 18. oktober 2026

Indstillinger → Generelt → Behandling og pen samler nu adgangen til den
allerede eksisterende doseringsprofil med pizza- og basalpåmindelser samt
indstillingen for hurtige kulhydrater. Hurtige kulhydrater er flyttet fra
Home-indstillinger med uændret række-ID, validering og gemt værdi. De
eksisterende genveje fra Behandlinger og beregneren er bevaret. Insulin- og
kulhydratkurverne har egne overskrifter; ekstern ejerskabskontrol er uændret.
Home-indstillinger har en særskilt prognosesektion med de samme fem rækker,
synlighedsregler og handlinger. Teksten adskiller prognoseparametre fra
penprofilen. Ingen ændring af beregninger, behandlinger, sensorer, alarmer,
Watch, HealthKit eller model/træning. Ingen nye faner eller Home-kort.

Indledende fuld XCTest: **1764/1764 bestået, 0 fejl**, i
`20261018T170259Z-6623`. Tre nye tests kontrollerer de faktiske
indstillingsprovidere og handlinger: prognosens gruppering og skift mellem
fra/60/120 uden profilændring, behandlingsindgang uden præferenceskrivning,
samt flyttet kulhydrateditor med komma, decimalpræcision og uændret validering.
To eksisterende forventninger er tilpasset den tilsigtede flytning af
kulhydratrækken og de nye sektionsoverskrifter; ejerskabs- og sikkerhedskrav
er bevaret. Dansk/engelsk strengkontrol og diffkontrol bestod.
Releaseproceduren gentester det valgte buildnummer og registrerer de faktiske
releasekontroller og Apple-status i releaseafsnittet.

Læsende enhedskontrol fandt iPhone med 7.1.1 (4341); Watch var utilgængeligt.
Der er ikke installeret lokalt eller ændret brugerdata på telefonen.
Simulatorens grafiske app kunne ikke åbnes gennem UI-værktøjet; der er derfor
ikke taget nye skærmbilleder eller udført manuel navigation/stor-tekst-kontrol.
De automatiske tests er ikke dokumentation for fysisk brugerfladeadfærd.
Layoutet genbruger de eksisterende liste-/profilvisninger med ombrydning på
den nye profilrække. Ingen målt hastigheds- eller batterigevinst påstås.

<!-- testflight-7.1.1-4341:start -->
### TestFlight 7.1.1 (4341)

- Kildecommit og tag: `b18bfd7b6ab3a5523e623a55a4a6962b8f02e9ac` / `testflight-7.1.1-4341`.
- Tests: 1761/1761 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T13:34:21.213506+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/741a8cba-9376-439d-bf91-23d06a4866b3).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4341:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4340:start -->
### TestFlight 7.1.1 (4340)

- Kildecommit og tag: `b0c345e322b142cde571e8b7b16a1c22ae34d8e9` / `testflight-7.1.1-4340`.
- Tests: 1750/1750 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T12:23:21.592003+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/bb390bf7-ab6b-4f8d-89ae-981095266a84).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4340:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.


## Samlet prognose- og målingseksport — 18. oktober 2026

4340 gemmer den viste ML-prognose, men eksporten leverede kun prognosefilen;
analyseværktøjet krævede en separat glukosefil med nøjagtigt samme sensor- og
kildeidentitet. Den eksisterende eksportindgang deler nu forecast.csv,
actual-glucose.csv og en kort coverage.txt samlet. Målinger læses sidevis fra
et fast databasesnapshot på en privat kø. Gyldige gemte finalValue-værdier,
oprindelige tidspunkter og sensoridentitet bevares, også for målinger skjult
af femminuttersvisningen. Manglende identitet eller ugyldige værdier optælles,
og et læsesvigt er en eksportfejl, ikke et vellykket tomt resultat.

Prognoseformat, motor, ML, dosis, alarmer, HealthKit, Watch og datalagringens
opbevaringsregler er uændrede. Målinger, som allerede er slettet af almindelig
oprydning, kan ikke genskabes. Dækningens tidsinterval beviser ikke, at alle
prognoser kan matches; det afgør det eksisterende analyseværktøj.

Indledende fuld XCTest: **1761/1761 bestået, ingen fejl**, heraf 11 nye tests,
i `20261018T130408Z-73066`. De nye tests bruger virkelig SQLite-lagring og
kontrollerer sensoridentitet, finalValue, visningsskjulte målinger, ugyldige og
manglende værdier, dubletter, intervalgrænser, 1.103 rækker over flere sider,
samtidig oprettelse/redigering/sletning, tomme data, læsefejl, ulæselige
logposter, uændret ældre CSV og færdige filer før callback på main.
192 Python-tests og 54 syntetiske Watch-kontroller bestod. Den rigtige
Swift-eksports to CSV-filer blev kørt gennem analyseværktøjets CLI: fem
ML-par og to motorreservepar gav de kendte MAE- og signed-bias-facit.
Syntetiske integrationseksporter/rapport ligger kun i de lokale testartefakter.
Ingen eksisterende test er fjernet eller svækket. Uafhængig kodegennemgang fandt
ingen blokerende fejl. Releaseproceduren gentester det endelige checkpoint;
resultater og faktisk Apple-status registreres i releaseafsnittet.

Den læsende enhedskontrol viste iPhone og Watch som utilgængelige. Ingen lokal
installation, fysisk deling, hastigheds-/batterimåling eller dokumenteret
præcisionsforbedring er udført. Testene beviser eksport og sammenligning på
syntetiske data, ikke komplet døgnlogning eller en bestemt fremtidig præcision.

## Fremadrettet måling af den viste ML-prognose — 18. oktober 2026

Gennemgangen bekræftede, at den almindelige prognoselog kun gemte motoren
før ML, og at analyseværktøjet afviste appens aktuelle schema-2-eksport.
Den eksisterende overgangskontrol af en tidligere model ved +60 minutter
løste ikke den generelle måling af det, Home viser.

Motorloggen bevares. Samme JSONL-log og CSV-eksport får en særskilt,
bagudkompatibel visningspost med motor, ML før lav-glukosebegrænsningen,
den endelige kurve, model-ID og beregnings-/visningstid. ML-værdien har
allerede passeret den eksisterende ±27 mg/dL-korrektionsgrænse; den er ikke
modellens ubegrænsede output. Snapshot og indstillinger fryses i adapterens
arbejdskø uden ekstra inference. Home publicerer kun den samme prognose,
som passerer dets aktuelle kilde-, friskheds- og grafkontroller. Skjulte,
afløste eller annullerede resultater tæller ikke som vist. Visningstid betyder
godkendt til Home-tegning, ikke bevis for brugerens blik eller fysisk rendering.

Første post pr. reference/horisont/motor/model bevares over genstart.
Manglende ML har tomme ML-/modelfelter og en separat motorreservegruppe;
en senere gyldig model blokeres ikke. 60-minutters visning opfinder ikke
+120-data. Der tilføjes ingen polling, baggrundsberegning eller transmission.
Motor, aktiv model, træning, lav-glukosebegrænsning, dosis og alarmer er uændrede.

Analyseværktøjet læser schema 1/2/3 og sammenligner motor, ML, vist kurve og
uændret glukose på identiske reference-/facitpar, særskilt pr. model og horisont.
Mål og matchet måling skal være senere end både beregning og visning. MAE,
signeret fejl, fejl mindst 3 mmol/L, antal, perioder og manglende efterfølgende
målinger rapporteres; gammel motorlog blandes ikke ind som ML-resultater.

Indledende fuld XCTest: **1750/1750 bestået, ingen fejl** i
`20261018T115736Z-52690`. Der er 15 nye XCTest-tests for den faktiske adapter,
log/CSV og Homes visningsstate samt 38 beståede evaluator-Python-tests.
En faktisk Swift-genereret CSV med syntetiske data er kørt gennem evaluatorens
CLI: fem parrede ML-horisonttilfælde og to motorreservetilfælde gav præcist det
forventede resultat, inklusive escaped model-ID og millisekunder. Ingen
eksisterende sikkerhedstest er fjernet eller svækket. Den uafhængige gennemgang
fandt ingen blokerende fejl. Releaseproceduren gentester det endelige checkpoint;
faktiske releasekontroller og Apple-status registreres i releaseafsnittet.

Den læsende enhedskontrol fandt fysisk iPhone og Watch som utilgængelige.
Ingen lokal installation, fysisk eksport-/visningsprøve, batteri-/CPU-måling
eller dokumenteret præcisionsforbedring er udført. Nye Home-tests kontrollerer
visningsstate/gates, ikke en fysisk skærmoptagelse eller den komplette SwiftUI
onChange-levering. Eksportér via Indstillinger → Home Screen → Eksportér
prognoselog efter cirka 14 brugbare dage; faktisk glukose med samme
sensor-/kildeidentiteter skal også foreligge til den lokale sammenligning.
Home-brug er ikke døgnkontinuerlig dækning, og 14 dage garanterer ikke nok
sammenlignelige par. Format og begrænsninger er dokumenteret i GLUCOSE-FORECAST.md.

<!-- testflight-7.1.1-4339:start -->
### TestFlight 7.1.1 (4339)

- Kildecommit og tag: `18efbfc337fcb95566792e34e7c717bcde0a609d` / `testflight-7.1.1-4339`.
- Tests: 1735/1735 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T11:12:42.262496+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9b97a7ae-b0c6-4b48-b520-b458561e0c3e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4339:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Genbrug af kodede aktivitetslogposter — 18. oktober 2026

Aktivitetsloggen genkodede tidligere alle bevarede poster til JSON ved hver
størrelseskontrol, også når en ny rutinehændelse blev frasorteret. Nu genbruges
den færdige kodning på loggens eksisterende serielle arbejdskø. Et cachehit
kræver både samme UUID og identisk fuldt indhold; en færdig backfill kan
bevare sit ID, men skal stadig erstatte sin tidligere startpost korrekt.

Cachen følger de faktisk bevarede poster efter alders-, antal- og bytegrænser,
også når en for stor ny post afbryder gennemgangen. Fejlede kodninger caches
ikke. Gyldige bytes kan genbruges efter en diskfejl, mens de eksisterende
lagringsgenforsøg fortsat afgør, om en post er varigt gemt. Filformat,
linjeskift, ISO-datoer, filtrering, rækkefølge, 24 timers opbevaring,
5.000-poster-/2-MiB-grænser og Watch-kvitteringer er bevaret. Cachede bytes
fylder højst den bevarede historiks kodning efter oprydning, med yderligere
hukommelsesforbrug til dictionary og værdikopier.

Produktionsændringen er begrænset til TroubleshootingLog.swift. Otte nye
tests bruger den rigtige logkomponent og tæller faktiske kodninger. De dækker
1.000 poster med efterfølgende rutinehændelser/snapshots, samme ID med ændret
indhold, alders-/antal-/byteoprydning, præcis bytegrænse inklusive linjeskift,
fejlet kodning, diskfejl, genforsøg og genstart med en afbrudt JSON-linje.
Afkodet indhold og den menneskeligt læsbare rapport sammenlignes også.
Eksisterende tests er ikke fjernet eller svækket.

Indledende fuld XCTest bestod med **1735/1735, 0 fejl og 0 skipped** i
`20261018T104900Z-36891`. Den uafhængige kodegennemgang fandt ingen blokering.
Releaseproceduren vælger nummer hos Apple og gentester det præcise checkpoint;
faktisk test-/build- og Apple-status registreres i releaseafsnittet.

Den læsende enhedskontrol fandt både fysisk iPhone og Watch som utilgængelige.
Der er ingen lokal installation eller fysisk ydelsesmåling. Testen beviser
færre JSON-kodninger, ikke en målt CPU-, batteri- eller visningsgevinst på
brugerens enheder. Dosis, målinger, alarmer, prognose/ML, HealthKit og
Libre-/Watch-kommunikation er uændrede.

<!-- testflight-7.1.1-4338:start -->
### TestFlight 7.1.1 (4338)

- Kildecommit og tag: `c155d17920223771cc2305ea16c69a919692ef98` / `testflight-7.1.1-4338`.
- Tests: 1727/1727 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T10:33:01.788128+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d7508cbe-baf7-4465-943e-0d1e2ce2b4e8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4338:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Samlede databaseopslag til måltidspåmindelser — 18. oktober 2026

Genåbning af Treatments afstemmer stadig påmindelser, også når selve listen
kan genbruges. Afstemningen hentede tidligere hvert måltid og dets eventuelle
bolus separat med en ny Core Data-kontekst og synkron ventetid på main.
Den indledende gennemgang af 100 gemte måltidskoblinger kunne derfor kræve
200 behandlingsforespørgsler. Nu samles de nødvendige, unikke UUID'er i én
frisk databaseforespørgsel; værdikopierne genbruges kun under samme synkrone
gennemgang. Journalens tilstand læses én gang i dette forløb.

Den eksisterende refresh-logik genbruges. Friske opslag før/efter asynkron
notifikationsplanlægning og ved åbning af påmindelser bevares. Læsefejl
bevarer metadata/påmindelser, og en uafsluttet journal beskytter fortsat
midlertidigt manglende behandlinger. Tvetydige UUID'er afstemmes ikke ved
vilkårligt valg af en række; en entydigt slettet/manglende/annulleret måltidspost kan
fortsat ryddes op, når journalen er klar, uanset bolussens identitet.

Syv nye regressionstests kører produktionsafstemningen med en testdatabase
og lokale metadatafiler: 0/1/100 måltider og delte bolus-ID'er, identiske
resultater mod enkeltvis refresh inklusive påmindelsestider, ændringer og
sletninger, fejl/manglende lager, uafsluttet journal og genstart, ugemte
ændringer, friske efterfølgende læsninger og tvetydige identiteter. Den
indledende suite med de første seks tests bestod (1726/1726, ingen fejl eller
skipped; lokal kvittering `20261018T100523Z-17067`). En efterfølgende gennemgang
fandt og rettede særtilfældet med slettet/annulleret måltid og dubleret bolus, dækket af
den syvende test. Releaseproceduren gentester den endelige kode med Apples
valgte nummer; faktisk test-/build- og Apple-status registreres i releaseafsnittet.
Ingen eksisterende tests er fjernet eller svækket.

Produktionsændringen er afgrænset til MealPlanReminders.swift. Der er ingen
ændring af dosering, behandlingernes lagring, prognose/ML, alarmer, Sundhed
eller Watch/Libre. En læsende iPhone-kontrol fejlede, fordi CoreDeviceService
ikke kunne initialiseres. Ingen lokal installation, fysisk hastighedsmåling
eller fysisk notifikationsprøve er udført; disse skal fortsat kontrolleres
efter TestFlight-installation. Færre databaseforespørgsler er testet, men
ændret åbningstid og batteriforbrug er ikke målt på brugerens telefon.

<!-- testflight-7.1.1-4337:start -->
### TestFlight 7.1.1 (4337)

- Kildecommit og tag: `bf8bcf17299627b6a8ac0a9555c79eb09b5ba68c` / `testflight-7.1.1-4337`.
- Tests: 1720/1720 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T07:50:23.121856+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f68724cf-6a40-4b7f-b2b6-96dc29b74fb4).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4337:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Fire afgrænsede rettelser efter 4336 — 18. oktober 2026

- iPhone-widgettens rigtige snapshots læser nu gemte data. Eksempeldata bruges
  kun til forhåndsvisning; manglende/ulæselige data giver en tom tilstand.
  Tidslinjen indeholder de eksisterende 7- og 20-minutters friskhedsgrænser
  sammen med IOB/COB-frister. Visningen bruger postens tidspunkt, så en
  forberedt fremtidig post har korrekt alder; udløbet glukose giver ingen
  numerisk målerindikator. WidgetKit bestemmer den faktiske levering.
- ML-historikfilen og den lille fil for automatiske træningsforsøg har hver
  sin lås. Der er fortsat serialisering og atomiske skrivninger pr. fil,
  men forgrundens fristopslag venter ikke på stor historikbehandling.
- En aflyst Home-prognose får et reelt stopsignal på den eksisterende
  arbejdskø. Den fortsætter ikke til næste fase eller fejlregistreres som
  manglende data. Igangværende database-/ML-kald afbrydes ikke midt i kaldet;
  de eksisterende visningskontroller afviser stadig forældede resultater.
- Efter glukoseefterbehandling gennemløbes widget-/Live Activity-publiceringen
  én gang. Den indre publicering springes over netop i dette forløb;
  Watch-opdateringer, almindelige Home-opdateringer og udskudt publicering
  af ændrede behandlingsværdier bevares.

Der er tilføjet 15 målrettede XCTest-tests på de faktiske produktionsstier.
De bruger syntetiske data og kontrollerede kø-/låsegrænser. Første indledende
build fandt en manglende farveressource i widgettens nye testtarget; dette er
rettet i testopsætningen. Den indledende fulde suite i
`20261018T072340Z-94068` bestod med **1720/1720 tests, 0 fejl og 0 skipped**.
Python-kontrollerne samt de syntetiske Watch-kontroller bestod. Releaseproceduren
vælger nummer hos Apple og gentester det præcise checkpoint; dens kvittering og
Apple-status registreres særskilt. Ingen eksisterende test er fjernet eller
svækket. Testkørslen har fortsat SwiftUI-frameadvarsler i eksisterende hostede
visningstests og en QoS-advarsel i TroubleshootingLogTests; disse er ikke
beskrevet som løst af denne ændring.

Dosisregler, prognosemotorens matematik, ML-træningskrav, alarmer, HealthKit,
Libre/Watch-forbindelse og behandlinger er uændrede. Den bredere omlægning af
behandlingslisten er ikke del af rettelsen. Læsende enhedsoversigt fandt
telefonen, men versionsopslaget fejlede med timeout og ved gentagelse
CoreDevice 4016 (enhedstjenester utilgængelige); uret var utilgængeligt.
Ingen lokal installation, fysisk funktionsprøve eller målt hastigheds-/
batterigevinst. Widgettens reelle opdatering på låst telefon og StandBy skal
fortsat kontrolleres efter TestFlight-installation.

<!-- testflight-7.1.1-4336:start -->
### TestFlight 7.1.1 (4336)

- Kildecommit og tag: `dd200d6f2cabeab7b75bc35fdb2a398878430e46` / `testflight-7.1.1-4336`.
- Tests: 1705/1705 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-18T06:39:52.334059+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/50fea64d-8615-40a7-8b63-bbc985b186d5).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4336:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4335:start -->
### TestFlight 7.1.1 (4335)

- Kildecommit og tag: `bb143ac2b653aae031c6a5bb0900712c481bbf19` / `testflight-7.1.1-4335`.
- Tests: 1698/1698 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-17T21:58:17.780056+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f3d1a00b-fb1d-42fd-9d31-36f0af6d6f7f).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4335:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Påmindelse åbner Treatments efter aktivering — 18. oktober 2026

Brugerens symptom på 4335 var, at et tryk på en planlagt måltidspåmindelse
åbnede Home, mens det krævede et manuelt tryk på Treatments at vise måltidet.
Den gamle et-arguments `onChange(of: scenePhase)` sendte ikke den nye fase
videre til rootens åbnefunktion. Funktionen kunne derfor stadig se den gamle
inaktive scene og lade den holdbare anmodning vente uden et nyt åbningssignal.
En negativ kontrol, hvor kun den hidtidige faseoverførsel blev genindsat,
genskabte netop den fastlåste Home-rute i den nye test. Det er en reproduceret
kodefejl; brugerens præcise fysiske ventetid er ikke målt i denne opgave.

Rettelsen sender den nye fase direkte videre i RootTabView og TreatmentsView.
En lille, passiv UIKit-visning i en blokerende præsentations container melder
via den eksisterende dismiss-hændelse, når containeren faktisk er fjernet.
Dermed kan også dialoger og delingsark frigive en ventende påmindelse efter
afsluttet animation. Ingen timer, polling, tvungen lukning af en kladde eller
ændring af præsentationsdelegater. Læsefejl beholder anmodningen, men lukning
af fejlbeskeden starter ikke straks den samme fejlbesked igen.

Basal bruger samme readiness-/modalbeskyttelse. En basal-anmodning kvitteres
først, når editoren faktisk vises; gentagne tryk bevarer en åben kladde og
åbner den ikke igen efter lukning. Dosisberegning, lagring, påmindelsesindhold,
HealthKit, prognose/ML, alarmer, Watch/Libre og app-ikonets genvej er uændrede.
Den bredere behandling af historik og metadata er ikke ombygget.

Syv nye tests hoster de faktiske RootTabView/TreatmentsView og deres sheets
med en syntetisk database. De dækker inaktiv → aktiv fra Home, forsinkede
afhængigheder, allerede valgt Treatments, native modal og root-dialog med
animeret lukning, gentagne basaltryk med indtastet kladde samt en ny måltids-
anmodning under en eksisterende editor. De kontrollerer også, at åbning ikke
registrerer eller bekræfter behandlinger. De eksisterende tests er bevaret.

Indledende fuld XCTest: **1705/1705 bestået, 0 fejl og 0 skipped** i lokal
kvittering `20261018T061344Z-72534`. Python-kontrollerne bestod (172 tests
samt 30 og 24 syntetiske Watch-kontroller) i `20261018T061636Z-72961`. Den negative
kontrol i `20261018T061510Z-72769` fejlede som forventet i to scenarier;
rettelsen blev derefter genindsat. Releaseproceduren vælger Apple-nummer og
kører alle obligatoriske tests og simulatorbuilds på det præcise checkpoint;
den faktiske releasekvittering registreres særskilt ovenfor.

Læsende enhedskontrol bekræftede den tilsluttede iPhone med 7.1.1 (4335) og
`com.GFZ896KN66.xdripswift`. Ingen lokal installation eller afbrydelse af CGM.
Den nye versions åbning fra en fysisk notifikation, låseskærm og koldstart
skal fortsat prøves efter TestFlight-installation. Simulator-tests beviser
hverken notifikationslevering eller en bestemt fysisk åbningstid.

## Lettere klargøring af Watch-grafen efter 4334 — 17. oktober 2026

Telefonens `WatchManager.currentBgReadings` bruger nu en afgrænset accessor,
der kopierer tidspunkt, eksisterende `finalValue` og trendkode uden at læse
sensor-/kalibreringsegenskaber for hvert punkt. Det samme 12-timersvindue,
den eksklusive tidsgrænse, sortering, suppression og downstream-validering
bevares, inklusive native 38 mg/dL og ugemte ændringer på den eksisterende
Core Data-kontekst. Den fælles fulde snapshot-accessor er uændret. Watch-
payload, delta/enheder, cache, opdateringskø og kommunikation er uændrede.
Produktionsændringen er begrænset til to filer; dosis, prognose/ML, alarmer,
Sundhed og Libre-forbindelse ændres ikke.

Fem nye regressionstests sammenligner den rigtige lette accessor med den
hidtidige produktionslæsning på en syntetisk SQLite-database. De dækker
0/1/2/720 målinger, tidsgrænser, ens tider, gyldighed, udglattede/justerede
værdier, trendgrænser, suppression, ugemte ændringer og fravær af indlæste
sensor-/kalibreringsegenskaber. Eksisterende tests bevares. Den uafhængige
kodegennemgang kontrollerede også identisk konvertering af tidsgrænsen.

De indledende Python-kontroller bestod: 172 tests samt 30 og 24 syntetiske
Watch-kontroller. Lokal kvittering: `20261017T213344Z-37950` under det
sædvanlige buildområde uden for Git. Hele XCTest-suiten og begge
simulatorbuilds køres af releaseproceduren på det præcise Apple-nummererede
checkpoint; de faktiske resultater og Apple-status registreres i journalen.

Læsende enhedskontrol bekræftede iPhone 7.1.1 (4334) og det forventede
bundle-ID; uret var utilgængeligt. Ingen lokal installation eller fysisk
måling af denne ændrings hastighed/batteriforbrug er udført. De automatiske
tests kontrollerer resultatlighed og det fjernede relationsarbejde, ikke en
målt gevinst på brugerens telefon eller ur.

<!-- testflight-7.1.1-4334:start -->
### TestFlight 7.1.1 (4334)

- Kildecommit og tag: `c6ebe1285d0bf1838130555e81f16e122425792d` / `testflight-7.1.1-4334`.
- Tests: 1693/1693 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-17T20:55:02.262398+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/83a41e55-29cd-4c02-9bf7-d5b7df804cdf).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4334:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Samlede Home-opdateringer ved tilbagevenden — 17. oktober 2026

Den læsende undersøgelse af 4333 fandt tre direkte fulde Home-opdateringer
under forgrundshændelsen og fem i den eksisterende forsinkede opdatering.
Hver fuld opdatering gentog klargøring og synkrone databaseopslag på main.
Rettelsen samler dem til én fuld opdatering i hvert af de to eksisterende
trin. Follower-/heartbeat-vedligeholdelse sker før den umiddelbare opdatering;
sensormetadata og statistik forberedes før den efterfølgende opdatering.
Grafnulstilling, lette statistikopdateringer, timerintervaller og selvstændige
statushændelser bevares. Notifikationsnavigation, dosisberegning, behandlinger,
alarmer, Sundhed og Watch/Libre er uændrede.

Tre nye regressionstests bruger de faktiske coordinator-metoder og kontrollerer
aktuelle controls, follower-timer, synkroniseringsanmodning, metadata før
publicering, statistik-loading og gentagne forgrundshændelser. Eksisterende
Home-, genvejs- og høj/lav-notifikationstests er bevaret. En uafhængig
diffgennemgang fandt ingen blokerende forhold; `git diff --check` bestod.
Projektets komplette Python-kontroller inklusive syntetiske Watch- og
releasekontroller bestod i `20261017T195814Z-10452`. XCTest-resultater fra
4333 er ikke genbrugt som kvittering for denne ændring.

Den indledende XCTest-start blev afbrudt før testene: Mac'en har Xcode 27.1,
men `xcodebuild -checkFirstLaunchStatus` returnerer 69. Simulator-wrapperen
venter på førstegangsopsætning (forventet CoreSimulator 1174.9.2, installeret
1171.7). Dette var en byggemiljøblokering, ikke en bestået eller fejlet
XCTest-kørsel. Den fastlåste macOS-godkendelsesproces blev genstartet, og
brugeren godkendte komponentinstallationen. Xcode 27.1 (`27A9275`) meldte
`Install Succeeded`; førstegangsstatus er nu 0, og CoreSimulator 1174.9.2
kan liste de tilgængelige simulatorer. Endelig test- og release-status
registreres særskilt efter kontrollen af det præcise release-checkpoint.

Den første fulde release-test kørte 1.693 tests og stoppede med tre
assertionsfejl i den samme nye statistiktest. Testen startede uden tidligere
statistikværdier, hvor den eksisterende UI-regel netop ikke viser spinner.
Fixture er rettet til at vise syntetiske færdige statistikker før hver
opdatering; alle assertions bevares, og produktionskoden er uændret af denne
testrettelse. Den fejlede kørsel bevares særskilt; den ændrede release-kilde
skal bestå hele kontrollen på ny.

Læsende enhedskontrol bekræftede iPhone 7.1.1 (4333). Ingen lokal installation
eller behandlingsregistrering er foretaget. Der var ingen tilgængelig høj/lav-
notifikation til at gentage brugerens 1–3 sekunders forsinkelse, så forbedret
åbningstid er ikke fysisk målt. Den reducerede klargøring er dokumenteret i
koden, ikke bevis for hele den observerede forsinkelses årsag. De særskilte
navigationskanter ved modalovergange og konkurrerende ventende påmindelser er
ikke ændret eller fysisk reproduceret i denne afgrænsede optimering.

<!-- testflight-7.1.1-4333:start -->
### TestFlight 7.1.1 (4333)

- Kildecommit og tag: `9275f12feed8ba43aa896e1bfd5bd2917bc010de` / `testflight-7.1.1-4333`.
- Tests: 1690/1690 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-16T17:03:55.108400+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/6c03427d-edc9-4aa3-a7ef-7acb4110df02).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4333:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænset optimering af Sundhed-eksport — 16. oktober 2026

Efter 4332 hentede det almindelige eksportforløb op til 256 komplette
BgReadingSnapshots for hver enkelt næste eksport, inklusive sensor- og
kalibreringskopier. Det nye accessor-opslag læser først højst 32 kandidater
og kopierer kun ID, tidspunkt, eksisterende finalValue og revision. Ens
tidsstempler, vinduesgrænser eller manglende kandidat bruger det hidtidige
256-rækkers gennemløb, så ventende ændringer og filtrerede sider bevarer
rækkefølgen. Der gemmes ingen kandidat på tværs af asynkrone skriveforsøg.

Produktionsændringen er begrænset til BgReadingsAccessor og HealthKitManager.
Eksportværdier, kadence, suppression, checkpoint, retries og køerne for
historiske rettelser/sletninger er uændrede. Prognose, dosisberegning,
behandlingslagring, alarmer og Watch/Libre er ikke ændret.

Den indledende fulde XCTest-kørsel `20261016T163822Z-47481` bestod
**1.690/1.690 tests**. Fem nye tests bruger den rigtige SQLite-accessor og
sammenligner med den tidligere læsning: 5.000 målinger, fejl/genstart omkring
2015/2016/2017, kadencegrænser, værdifiltrering, ens tidsstempler, ugyldige
sider og ikke-gemte ændringer i både child- og parent-context. En test
kontrollerer højst 32 indlæste målingsobjekter uden indlæste sensor- eller
kalibreringsegenskaber på den normale sti. En uafhængig diffgennemgang fandt
ingen yderligere rettelsesbehov. Releaseproceduren gentester det præcise
Apple-tildelte build; denne indledende kvittering erstatter ikke release-testen.

Læsende `xcrun devicectl list devices` fandt den fysiske iPhone og Watch
utilgængelige. Der er ikke foretaget lokal installation, fysisk Sundhed-test
eller måling af hastighed/batteri. Det reducerede databasearbejde i den
syntetiske test er ikke dokumentation for en bestemt gevinst på telefonen.

<!-- testflight-7.1.1-4332:start -->
### TestFlight 7.1.1 (4332)

- Kildecommit og tag: `a5cf73aac2f0b7d17b18d1fa1b78ffc201b4a525` / `testflight-7.1.1-4332`.
- Tests: 1685/1685 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-15T07:44:12.623671+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/e57acd61-fd0e-41fd-bb0c-53289d71994a).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4332:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4331:start -->
### TestFlight 7.1.1 (4331)

- Kildecommit og tag: `87014a5d25dc250344812fad9f23f3372fce6cc3` / `testflight-7.1.1-4331`.
- Tests: 1643/1643 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-14T18:21:19.831149+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/a5bd59ed-0342-4941-9073-deb5ed907ca4).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4331:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4330:start -->
### TestFlight 7.1.1 (4330)

- Kildecommit og tag: `f386404993bcfc42717879a1a3f29d3986d40aed` / `testflight-7.1.1-4330`.
- Tests: 1629/1629 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-14T09:22:58.389018+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/36281652-fb14-4ce9-98fe-1511507d5b5c).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4330:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Højt om lidt — den manglende høj-varsling efter 4331

Årsagen er dokumenteret i koden og den tidligere status: 4330 indførte kun
lavpunkt-varsling og åbning af beregneren. Den proaktive høj-varsling fra den
oprindelige anbefaling var ikke implementeret; 4331 ændrede ikke dette.

Den afgrænsede rettelse tilføjer “Højt om lidt” under Alarmer, slået til fra
start og muligt at slå fra. Den genbruger Høj-alarmens aktuelle grænse,
tidsplan og snooze samt den gemte CGM-hændelse og komplette behandlingssnapshot.
Der varsles kun før den aktuelle værdi når grænsen, ved stigende trend og en
motorberegnet overskridelse inden for 30 minutter. Den eksisterende beregner
skal samtidig give et positivt forslag fra bekræftet profil, med eksisterende
IOB/COB, ingen nye kulhydrater og bestået prognosetjek. Ingen dosis sendes med
beskeden. Tryk åbner den eksisterende beregner på aktuelle data og gemmer intet.

Den oprindelige lav-varsling bevarer sin separate 60-minutters prognose og
fuldførelse. Den nye to-timers sikkerhedskontrol kan derfor ikke fjerne et
gyldigt lav-varsel, blot fordi et senere prognosepunkt er uden for området.
Uaktuel kilde/revision/profil afviser kun høj-vurderingen. Ingen ændring af
dosisformel, motormatematik, ML, behandlinger, Sundhed eller Watch/Libre.

Første compileforsøg fandt en manglende typeangivelse i den nye callback.
Efter rettelsen bestod hele XCTest-suiten 1.683/1.683 og Python-kontrollerne
(`20261015T071049Z-37392`); den efterfølgende simulatorbygning gik i stå i
Xcodes SwiftDriver-låse og blev afbrudt. Ny validering på den færdige kode
registreres nedenfor. To ekstra grænsetests kontrollerer passerede toppe og
interpolation ved nu+30 minutter; den kommende-lav-test har ens kurver i begge
horisonter, så den ikke består alene på grund af forskellige input.

Den færdige lokale kørsel `20261015T071754Z-42082` bestod **1.685/1.685 XCTest-tests**,
0 fejl, 0 skipped, alle Python-kontroller inklusive de syntetiske Watch-tests
samt både iPhone- og Watch-simulatorbuild. De 42 nye tests dækker beregning,
varsling og den rigtige Home/beregnerskærm; eksisterende tests er bevaret.
Slutgennemgangen bevarede desuden lav-varslingens hidtidige valg af
motorparametre efter den asynkrone snapshot-læsning; høj-vurderingen fryser
samme værdier og kræver matchende kilde-/indstillingssignatur. Det undgår at
bruge ældre parametre, hvis indstillinger skifter lige før læsningen starter.
Releaseproceduren gentester denne færdige kode på det præcise Apple-tildelte
release-checkpoint; den tidligere lokale kvittering erstatter ikke denne test.

Læsende devicectl fandt både fysisk iPhone og Watch utilgængelige. Faktisk
levering på låst iPhone/Watch og klinisk nytte er derfor ikke verificeret.

## Watch-kvittering og måltidspåmindelser efter 4330 — 14. oktober 2026

På Watch blev resultatet af den holdbare kølagring ignoreret i visningen, så
mængderne stod klar til endnu et selvstændigt Log efter succes. Visningen
matcher nu den præcise nye operation, viser mængder og tidspunkt og afslutter
kun den samme indsendte kladde efter verificeret kølagring. Fejl/usikkerhed
bevarer felterne. Telefonens senere kvittering opdaterer kun status for den
matchende operation; den rydder ikke nye indtastninger. Ingen ændring af
beregning, bekræftelse, køformat, operationernes identiteter eller transport.

🍕-indstillingerne tillader 240 minutter, men åbningsforløbet søgte kun blandt
poster nyere end fire timer og ryddede derefter den ventende anmodning.
Det kunne derfor ignorere en gyldig påmindelse. Forløbet slår nu måltidets
UUID op i det vedvarende lager og skelner mellem utilgængeligt lager og
slettet/ændret måltid. Påmindelser venter på åbne ark og genoptages ved
præsentations-/forgrundshændelser. Anmodningen forbruges, når det relevante
ark vises; gentagne tryk erstatter ikke en åben kladde. Ingen ny polling,
dosislogik, automatisk måltidsbekræftelse eller behandlingsregistrering.

Indledende Python-kontroller inklusive de syntetiske Watch-kontroller bestod
(`20261014T174652Z-67664`). Den endelige XCTest-/buildkvittering registreres
nedenfor og i releasejournalen efter validering af det præcise checkpoint.
Første compileforsøg afslørede en typefejl i den nye tidsgrænse-fixture.
Den efterfølgende fulde kørsel (1.643 tests) fandt desuden et midlertidigt
objekt-id i fixture samt et reelt hul: en coordinator uden tilknyttet lager
kunne returnere tomt resultat. UUID-opslaget afviser nu dette som utilgængeligt
lager og bevarer anmodningen. Fejlede resultater bevares lokalt; en ny fuld
kørsel kræves før release. Ingen eksisterende testkrav er svækket.

Læsende devicectl-kontrol fandt den forventede iPhone-app
`com.GFZ896KN66.xdripswift`, 7.1.1 (4330), samt et parret Watch.
Der er ikke installeret en lokal build eller udført en fysisk logning.
De nye Watch-interaktioner og faktisk iOS-notifikationslevering skal derfor
stadig afprøves på enhederne efter TestFlight-opdateringen.
Hvis en native root-alert stadig er ved at lukke, bevares en ventende
måltidsanmodning til næste eksisterende forgrunds-/datahændelse; øjeblikkelig
åbning efter enhver alertanimation er ikke verificeret. De berørte sheets
har eksplicit genoptagelse efter afsluttet lukning.

## Lavt om lidt: kommende lavpunkt og Åbn beregner — 14. oktober 2026

På uændret 4329 kontrollerede advarslen kun reference-målingens +30-værdi.
Et gyldigt motorforløb kunne derfor have et tidligere dyk efterfulgt af en
stigning uden at udløse varsel. Den afgrænsede ændring undersøger i stedet
minimum i de næste 30 minutter fra vurderingstidspunktet, med komplet gyldigt
5-minuttersgrid og interpolation af vinduets grænser. Allerede passerede dyk
tæller ikke. Aktuel målings friskhed, sensor/reference, IOB, tærskler, snooze
og den vedvarende 30-minuttersbegrænsning bevares. Beskeden viser lavpunktets
forventede værdi og tidspunkt. Journalens nye valgfrie versions-/minimumsfelter
bevarer gamle poster og +30-feltets oprindelige betydning.

En særskilt “Åbn beregner”-handling genbruger den eksisterende afventende
anmodning, kildekontrol og beregnerskærm. Standardtryk beholder snooze.
Åbning beregner på friske data og registrerer intet. Ingen gram eller dosis
sendes med notifikationen; kulhydrathjælpens eksisterende afvisninger bevares,
og advarslen afhænger ikke af, om et gramforslag er tilgængeligt. Ingen ny
høj-rådgivning eller ændring af prognosemotor, dosisformel, ML, behandlinger,
Sundhed eller Watch/Libre-forbindelse.

Den dokumenterede releaseprocesfejl fra 4329 er samtidig rettet afgrænset:
mangler Apples inkluderede beta-status for en VALID build, læses det samme
builds offentlige buildBetaDetail-endpoint. Ressourcetype/identitet og faktisk
status kontrolleres; fejl eller ukendt status godkendes ikke som Testing.
Processing-/fejlede builds optager stadig deres nummer uden dette ekstra opslag.

Indledende læsende enhedskontrol fandt den forventede iPhone-app
`com.GFZ896KN66.xdripswift`, 7.1.1 (4329), og et tilgængeligt parret Watch.
Ingen lokal installation eller fysisk notifikationsprøve er udført. Klinisk
gevinst eller faktisk levering på låst telefon/Watch er ikke dokumenteret af
softwaretests.

Faktisk forvalidering: hele XCTest-suiten bestod **1.629/1.629**, 0 fejl,
i `20261014T085114Z-27920`. De 19 nye tests dækker blandt andet et reelt
motorberegnet dyk med genopretning, grænser og afvisninger, journalens gamle
format, beskedens minimum/tid/enheder samt den rigtige Home/beregnerskærm med
koldstart, ventende modal, gentagne åbninger og bevarede manuelle felter.
Den første kørsel havde to assertions i én ny test, fordi fixture ikke havde
aktiveret de eksterne kilder; fixture blev rettet og kontrollerer nu den
faktiske kilde før åbning. Produktionskontrollen blev ikke ændret.
Python-kontroller inklusive syntetiske Watch-tests og 46 Apple API-tests bestod
(`20261014T085017Z-25329`). Diffen er gennemgået uafhængigt; ingen kendt
uløst implementeringsfejl. Eksisterende simulator-/UI-runtime-advarsler er
ikke i sig selv løst. Logfiler, xcresult og tekniske kvitteringer ligger uden
for Git under `~/DeveloperBuildData/xDrip/local-runs/xdripswift/`.

En faktisk notifikationshandling gennem iOS på låst telefon/Watch er stadig
ikke afprøvet: navigationstesten bruger produktionsrouteren og den rigtige
SwiftUI-skærm, mens operativsystemets response-delegate er kildegennemgået.
Begge simulatorbuilds, signeret iPhoneOS-arkiv og fuld gentest på det af Apple
valgte release-checkpoint følger releaseproceduren; den endelige kvittering
registreres særskilt i releasejournalen.

<!-- testflight-7.1.1-4329:start -->
### TestFlight 7.1.1 (4329)

- Kildecommit og tag: `64eaa8217180136336741d4dee23f3b539845e3f` / `testflight-7.1.1-4329`.
- Tests: 1610/1610 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-13T17:50:32.645990+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/2fb697cb-ee5f-45e6-93b0-622eb71c05d1).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4329:end -->

**Releaseproces ved 4329:** Apples buildliste returnerede først `VALID` og
`INTERNAL_ONLY` med manglende inkluderet beta-detalje. Proceduren registrerede
derfor foreløbigt `action-required`. Et læsende opslag på Apples offentlige
`/v1/builds/<id>/buildBetaDetail` bekræftede den samme konkrete buildidentitet
og `IN_BETA_TESTING`; den eksisterende gruppemetode bekræftede den faktiske
relation til Ole Internal. Den endelige status ovenfor blev registreret med
samme statusvalidering, checkpoint og uændret tag. Ingen ny upload eller
compliance-erklæring blev udført. Tekniske API-kvitteringer ligger uden for
Git i `build/testflight-7.1.1-4329/apple-beta-detail-confirmation.json`.
Det manglende felt i listeopslaget var en kendt releaseprocesfejl i 4329;
den afgrænsede efterfølgende rettelse er beskrevet ovenfor.
Automatisk cacheoprydning stoppede på samme listeopslag; den blev ikke
omgået. Dette ændrer ikke Apples bekræftede Internal / Testing-status.


De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Sundhed-eksport: undgå uændret kølagring efter 4328 — 13. oktober 2026

Den korte fysiske profil på 4327 (beskrevet nedenfor) pegede især på
Sundhed-eksportens callbacks og databasearbejde. En efterfølgende kodegennemgang
fandt, at `drainHealthKitReplacements` koder og skriver den samme kø før sine
guards og igen efter genkontrol af den aktuelle post, selv når intet ændres.
Et færdigt callback kan desuden kalde drain både direkte og via
`storeBgReadings`. Det andet drain foretager ikke en ekstra rettelse, men
foretog stadig den uændrede kølagring før sin in-flight-guard.

Den afgrænsede rettelse sammenligner hele køværdien med den senest indlæste
eller kodede og overgivne værdi til UserDefaults før JSON-kodning/skrivning.
Sammenligningen inkluderer posternes værdier, tidspunkter og revisioner samt
`lastRevision`, også når køen er tom. En kodningsfejl flytter ikke den huskede
værdi, så næste forsøg ikke springes over. UserDefaults giver ingen selvstændig
kvittering for fysisk diskpersistens; denne eksisterende lagringsmekanisme er
uændret. Ved genstart bruges den faktisk dekodede kø som sammenligningsgrundlag.

Alle eksisterende kald til kølagring, køændringer, checkpoints, eksport-
rækkefølge, rettelser, sletninger og genforsøg er bevaret. Der tilføjes ingen
ny sletning af gamle Sundhed-prøver. Ingen ændring af øvrige datakilder,
dosering, prognose/ML, alarmer eller Watch/Libre. Køens format er
uændret. Kun overflødig JSON-kodning og UserDefaults-skrivning undgås; en
hastigheds- eller batterigevinst er ikke fysisk eftermålt. Den oprindelige
profil må ikke tolkes som bevis for, at netop kølagringen var den største
flaskehals; snapshotlæsning i eksporten er fortsat et særskilt muligt fokus.

Faktisk lokal validering på ændringen:
- `scripts/local-build.sh test-all`: **1.610/1.610 XCTest**, 0 fejl og 0 skipped.
  Seks nye tests bruger den rigtige persistensfunktion, isolerede UserDefaults
  og rigtig JSON-kodning. De kontrollerer antal skrivninger og identiske bytes
  ved gentagelse, genindlæsning, ændrede værdier/revisioner med samme post-ID,
  gammel kvittering efter ny revision, bekræftet fjernelse, tom kø med ændret
  revisionsnummer, 7-dagesgrænsen og kodningsfejl med senere vellykket forsøg.
  Genstart testes som ny defaults-instans og dekodning, ikke fysisk appdrab.
- Resultatkvitteringen og alle otte krævede Watch-/Libre-/Home-suiter er
  kontrolleret med `record-watch-test-results.py --include-verify-only`.
- `scripts/local-build.sh python` og begge simulatorbuilds via
  `scripts/local-build.sh build` bestod; `git diff --check` bestod.
- Kode og tests er gennemgået uafhængigt. Kørslen har fortsat runtime-advarsler
  om frame-dimensioner, publicering under view-opdatering og QoS-ventetid;
  beståede tests er ikke dokumentation for, at disse er løst.

Kvitteringer ligger uden for Git i `~/DeveloperBuildData/xDrip/local-runs/xdripswift/`:
Python `20261013T172828Z-83429`, simulatorbuilds `20261013T173023Z-86046`,
XCTest og `results/stability-summary.json` `20261013T173133Z-86299`.
Testens sourceCommit er den uændrede baseline `652fe5d0`; de lokale kilde-/
testændringer er med i selve testbygningen, men er endnu ikke et release-checkpoint.
Ingen fysisk HealthKit-skrivning, genstartstest på iPhone, lokal installation
eller før/efter-måling er udført for denne ændring. Den lokale forvalidering
ændrede ikke version og udførte ikke push eller upload. Den nu autoriserede
release gentester det nummererede checkpoint; resultater og Apple-status
registreres særskilt i releasejournalen. Efter udgivelse bør faktisk køafvikling,
genstart og Home under Sundhed-eksport kontrolleres på telefonen.

<!-- testflight-7.1.1-4328:start -->
### TestFlight 7.1.1 (4328)

- Kildecommit og tag: `48c0b1d3e289a3dff7180a77682341b6c25ca536` / `testflight-7.1.1-4328`.
- Tests: 1604/1604 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-13T17:18:37.752375+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/15dd5799-9522-42e4-84c9-a09bf499fed4).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4328:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænset Home-opdatering efter 4327 — 13. oktober 2026

`processNewGlucoseData` bad efter den umiddelbare Home-opdatering både
statistik og datakildestatus om hver sin fulde genopbygning. Statistik
publicerer allerede sin indlæsningsstatus og sine resultater særskilt.
Det nye, som standard aktive `refreshHomeState`-flag slås kun fra ved
statistikkaldet i netop denne målingssekvens. Dermed fjernes én fuld,
synkron Home-genopbygning i forgrunden. Den første glukosevisning og den
sidste opdatering efter kildemetadata bevares i samme rækkefølge.

Selvstændige statistik-/indstillingskald beholder fuld opdatering; skjulte
statistikker, follower-timer og datakildeskift følger de eksisterende regler.
Ingen kø-/snapshotomlægning eller ændring af dosering, alarmer, prognose/ML,
HealthKit, Watch/Libre eller Nightscout. Baggrundsgrænsen for statistik er
uændret. Reduktionen gælder dette ene kald, ikke alle Home-publiceringer i
hele indlæsningsforløbet.

Indledende `scripts/local-build.sh test-ci`: **669/669 bestået**, 0 fejl og
0 skipped, inklusive tre nye Home-regressioner. De kontrollerer den faktiske
statistikmetodes fravalg af fuld refresh ved skjult/synlig statistik, bevaret
indlæsningsstatus og standardkaldets opdatering af synlighed og kontroller.
Eksisterende Home-/genvejs-/Watch-/Libre-tests er bevaret. Den syntetiske
koordinator starter ikke en statistikmanager, så de nye tests tester ikke
asynkron statistikberegning eller hele sensorindlæsningsforløbet. De
uændrede resultater og generationskontroller er kildegennemgået. Kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261013T170015Z-66453/`.
Eksisterende frame-, simulator-haptik- og QoS-advarsler ses i testloggen;
beståede tests gør dem ikke til løste problemer.

Fysisk, læsende kontrol bekræftede iPhone med forventet bundle-ID og
**7.1.1 (4327)**. En passiv Time Profiler-systemoptagelse varede 46,18 sekunder
kl. 18.56.29–18.57.15 lokal tid; brugeren udførte Home/faneskift. Den indeholdt
2.520 rå CPU-samples for xDrip, heraf 1.464 på hovedtråden. Funktionsprofilens
1.463 hovedtrådssamples blev sammenholdt med den matchende arm64-dSYM
(UUID AB5280F4-9D88-38BE-A124-D6F47E86B487). De mest hyppige navngivne
appkald i dette korte forløb vedrørte HealthKit-eksport/erstatningskø og
snapshotlæsning; fuld Home-refresh fremstod ikke som en dokumenteret tung
flaskehals. Inklusive samples overlapper og er ikke antal funktionskald.
Der er ingen målt før/efter-gevinst eller dokumentation for en Bluetooth-årsag.
En direkte PID-tilknytning lykkedes ikke; systemoptagelsen krævede hverken
installation, genstart eller ændret data. Rå optagelse og lokale tekniske
opsummeringer er bevaret uden for Git under
`~/DeveloperBuildData/xDrip/diagnostics/home-refresh-20261013/`.

Den nye kode er ikke installeret eller fysisk eftermålt. Sundhed-forløbets
arbejde er et særskilt undersøgelsespunkt og ændres ikke i denne rettelse.
Releaseproceduren vælger buildnummer via Apple og kører hele XCTest-suiten,
Python-/Watch-kontroller og begge simulatorbuilds på det præcise checkpoint;
disse endelige resultater og Apples status registreres i releasejournalen.

<!-- testflight-7.1.1-4327:start -->
### TestFlight 7.1.1 (4327)

- Kildecommit og tag: `439a43f45617a8fa53815b2c9c42414f966ce7b5` / `testflight-7.1.1-4327`.
- Tests: 1601/1601 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-12T12:36:59.343997+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/90c620e7-1681-4b86-93b4-994ba5ac6dcc).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4327:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Home-opdatering ved nye sensormålinger efter 4326 — 12. oktober 2026

I `RootApplicationCoordinator.processNewGlucoseData` er de to umiddelbart
følgende kald til `updatePumpAndAIDStatusViews` og `updateMiniChart` fjernet.
Det beholdte `updateLabelsAndChart` publicerer allerede hele Home-tilstanden,
både i forgrund og baggrund. De to fjernede helpers havde ingen anden effekt
end at kalde den samme fulde opdatering med nye databaseopslag på hovedtråden.
Netop denne sekvens går derfor fra tre fulde opdateringer til én.

Grafens eksisterende invalidering, statistik- og datakildeopdateringer samt
selvstændige pump-/minigrafkald andre steder bevares. Der er ingen ændring i
målinger, behandlinger, dosering, motor/ML, alarmer, HealthKit, Watch/Libre eller
Nightscout. Ændringen til produktionskoden er to fjernede kald og en kommentar.

Indledende Python- og syntetiske Watch-kontroller bestod; `git diff --check`
bestod. Den færdige diff er gennemgået særskilt. Releaseproceduren vælger
nummer via Apple og registrerer den nye, fulde XCTest-kørsel og begge
simulatorbuilds på det præcise nummererede checkpoint i releasejournalen.
Eksisterende Home-interaktions- og Libre-regressioner bevares; der er ingen
ny testindgang eller ændring af tests alene for de to fjernede alias-kald.

Læseadgang til den tilsluttede iPhone bekræftede 7.1.1 (4326) og forventet
bundle-ID før udgivelsen. Ingen lokal installation, fysisk funktionstest eller
måling af denne rettelses hastighed eller batteriforbrug er udført. Færre
opdateringer er dokumenteret i kaldestien, men en fysisk gevinst er ikke målt.

<!-- testflight-7.1.1-4326:start -->
### TestFlight 7.1.1 (4326)

- Kildecommit og tag: `a173a95a9081df087fdb461dff7a531bbc8fc2b2` / `testflight-7.1.1-4326`.
- Tests: 1601/1601 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-12T10:58:55.932965+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/801afa9c-c5f1-4667-a0d9-39614bc3d22b).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4326:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4325:start -->
### TestFlight 7.1.1 (4325)

- Kildecommit og tag: `7f277760f25e7166b55179dda6d04a624de1b597` / `testflight-7.1.1-4325`.
- Tests: 1591/1591 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-11T17:38:45.255303+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9357ba73-ab93-400b-864b-418338e008d0).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4325:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Tre afgrænsede optimeringer efter 4325 — 12. oktober 2026

- Grafens `loadRange` henter og materialiserer glukose én gang pr. faktisk
  intervalindlæsning og fordeler samme snapshots til de eksisterende synlige
  og originale caches. Accessorens strikte tidsgrænser, suppression, sensor-
  vurdering, cachefletning og den lettere minigrafsti bevares.
- Frasorterede debugbeskeder afsluttes efter typed fejlfindingshistorik og OSLog,
  før tekst-/datoformatering og filarbejde. Den næste filskrivbare besked tjekker
  rotation. Testen afslørede også, at den beholdte URL kunne cache en forældet
  filstørrelse; kun størrelsesnøglen invalideres nu før det eksisterende tjek.
  En isoleret Foundation-probe reproducerede den gamle stale-size-fejl.
- Støjhistorikkens midlertidige estimatliste begrænses til det allerede anvendte
  inklusive 12-timersvindue, også ved punkter uden støjværdi. Hele den lagrede
  historik, alle outputpunkter, medianen og dækningsreglerne bevares.

Foreløbig validering på den færdige kode, før Apples nummerændring:
- **1.601/1.601 XCTest**, 0 fejl, 0 skipped. Ti nye regressioner: fire gennem
  grafmanagerens fulde/mini-stier og Core Data, tre gennem støjmanagerens
  `historySnapshot` og tre gennem den faktiske `trace`-funktion.
- Kvittering uden for Git: `20261012T103334Z-87335/results/AllTests.xcresult`
  under det eksisterende lokale buildområde.
- Grafdækningen omfatter originale/synlige/suppressed punkter, tidsgrænser,
  ens tider/sensorer, deduplikering og frisk genlæsning efter rettelse/sletning.
  Grænsefixturen bruger eksakte heltalssekunder, så accessorens eksisterende
  NSDate-roundtrip ikke flytter en brøksekundsgrænse i selve testen.
- Støjtests sammenligner punkt for punkt med den tidligere ubegrænsede liste
  over 14 dage, inklusive huller, manglende støj og præcis 12-timersgrænse.
- Logtests dækker debug fra/til, almindelige niveauer, typed historik og rotation
  ved næste filskrivbare besked. OSLog-stien er aktiveret og gennemgået, men
  selve OSLog-emissionen er ikke direkte aflæst/asserteret.
- Indledende testkørsler fandt type-/fixturefejl i nye tests og den nu rettede
  stale-size-fejl. Én eksisterende asynkron HealthKit-importtest havde desuden
  en forbigående statusassertion; den bestod gentesten uden ændring af testen
  eller HealthKit-koden. De tidligere kørsler er bevaret uden for Git.
- Apple valgte **7.1.1 (4326)** gennem den officielle inventory-procedure.
  Den supplerende usignerede iPhoneOS-build af den nummererede kode bestod;
  `lipo -archs` bekræftede **arm64**. Log uden for Git:
  `/private/tmp/xdrip-three-optimizations-4326-iphoneos.log`.
- `git diff --check` og projektets plist-syntakskontrol bestod. Koden er også
  uafhængigt gennemgået. Releaseproceduren vælger Apples nummer og gentester
  det præcise staged checkpoint; denne kvittering erstatter ikke release-tests.

En læsende devicectl-kontrol bekræftede forventet bundle-ID og 7.1.1 (4325) på
brugerens iPhone. Ingen lokal installation, fysisk funktionstest eller måling
af hastighed/batteriforbrug er udført. Ændringerne dokumenterer færre hentninger
og mindre unødigt arbejde, ikke en målt tids- eller batterigevinst. Doserings-
regler, behandlinger, motor/ML, HealthKit, alarmer, Watch/Libre og Nightscout er
uændrede. Endelig release-/buildstatus registreres særskilt i releasejournalen.

## Fejlrettelser efter 4324 — 11. oktober 2026

Tre afgrænsede rettelser er implementeret og gennemgået:

- Watch-køens eksisterende genforsøg afstemmer den varige fil efter midlertidige
  skrivefejl. Usikre førsteskrivninger beholder samme bekræftede operation,
  UUID'er, tidspunkt og indhold. Også kvitteringer afstemmer filen før omskrivning,
  så en ældre kvittering ikke fjerner en nyere registrering. Ukendt format,
  ødelagt fil og modstridende UUID-indhold overskrives fortsat ikke. Når et
  usikkert forsøg er afklaret senere, viser næste Log tydeligt, at den tidligere
  registrering er gemt, og at intet nyt er registreret. En ny registrering kræver
  derefter en ny særskilt bekræftelse; ens mængder bruges ikke som identitet.
- Nye forsinkede Watch-behandlinger beholder deres oprindelige hændelsestid,
  mens `createdAt`/`modifiedAt` sættes ved det accepterede iPhone-lagringsforsøg.
  Et kildeafvist forsøg giver ikke kunstigt tidlig tilgængelighed. Kvitterings-
  genforsøg, redigeringer og sletninger omskriver ikke kendt-tiden.
- En faktisk CGM-databasefejl afviser dosissnapshot med en konkret dansk fejl.
  En vellykket læsning uden CGM tillader fortsat eksplicit manuel beregning;
  ukendt IOB/COB bliver ikke nul. Dosisformel og beregningsgrænser er uændrede.

Validering på den færdige lokale kode, stadig med buildnummer 4324:
- **1.591/1.591 XCTest**, 0 fejl, 0 skipped. Heraf 18 nye regressionstests:
  9 for Watch-kø, 2 for Watch-kendt-tid og 7 for CGM-læsefejl. Kvittering:
  `20261011T171045Z-46886/results/AllTests.xcresult`.
- Projektets Python-/syntetiske Watch-kontroller bestod; kvittering
  `20261011T171308Z-47399`.
- Begge simulatorbuilds bestod; kvittering `20261011T171141Z-47064`.
- Usigneret iPhoneOS-build bestod, og programmets arm64-arkitektur blev
  kontrolleret. Log: `/private/tmp/xdrip-audit-fixes-final-device-build.log`.
- Seks supplerende syntetiske fejlsekvenser gennem de faktiske Watch-metoder
  bestod i en isoleret Swift-probe uden for Git. `git diff --check` bestod.
- XCTest registrerede SwiftUI frame/publication- og QoS-advarsler. De samme
  advarselstyper findes i den tidligere 1.573-tests-kørsel for 4324; de er ikke
  rettet her. Grønne tests er ikke dokumentation for fejlfri fysisk adfærd.

Kvitteringerne ligger under det eksisterende lokale buildområde uden for Git.
De dokumenterer ikke et senere ændret eller nummereret release-checkpoint.
Den fysiske iPhone blev kun inspiceret læsende: forventet bundle-ID og 7.1.1
(4324) er installeret. Ingen lokal installation eller fysisk fejlindsprøjtning,
Watch-leveringstest, HealthKit-sletningstest eller ML-præcisionsmåling er udført.
Allerede gemte historiske Watch-posters faktiske modtagelsestid kan ikke sikkert
rekonstrueres og bliver ikke omskrevet. Prognosemotor, ML-matematik, dosisformel,
alarmer, sensorforbindelse og Nightscout er uændrede.

Sundhed-forslaget om genforsøg af kadencesletninger er bevidst udeladt efter
brugerens indsigelse mod ændring af gamle Sundhed-kopier. Den uanvendte patch
ligger kun uden for Git. HealthKitManager, backupfiltrering og eksisterende
HealthKit-sletningsadfærd er uændrede. Kandidaten omfatter kun de tre rettelser
ovenfor. Ingen gamle glukosemålinger omskrives af disse ændringer.

Den normale releaseprocedure vælger buildnummer via Apple og gentester det
præcise nummererede checkpoint. Endelig Apple-status og releasekvittering
registreres særskilt nedenfor/øverst; de lokale resultater ovenfor erstatter dem
ikke. Fysisk afprøvning af de nye fejlforløb er fortsat udestående.

<!-- testflight-7.1.1-4324:start -->
### TestFlight 7.1.1 (4324)

- Kildecommit og tag: `32216c5bd5987076ace713a56d751a1be725fdb7` / `testflight-7.1.1-4324`.
- Tests: 1573/1573 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-11T11:07:24.553478+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f98ddcdc-34fa-4fdb-9e98-9ad9f112951d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4324:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Begrænset kalibreringshistorik efter 4323 — 11. oktober 2026

`BgReadingsAccessor.calibrationHistory` henter normalt højst 32 tidligere
råpositive poster for den samme sensor og vælger de samme tre gyldige målinger.
Før ændringen hentede funktionen hele sensorens tidligere historik ved hver
accepteret live-/historikmåling, selv om kun tre målinger blev brugt.

Er der færre end tre gyldige poster, ens tidsstempler eller en udvalgt post ved
udsnittets slutgrænse, bruges den oprindelige fulde hentning. Dermed bevares
ældre gyldige poster, den eksisterende rækkefølge ved ens tider og endnu ikke
gemte ændringer i hovedkonteksten. Ingen offset-paginering, ny cache eller
ændring af kalibreringsalgoritmen. Hentefejl giver fortsat et tomt resultat.

Foreløbig validering:
- Hele XCTest: **1.573/1.573**, 0 fejl, 0 skipped. Lokal kvittering
  `20261011T104309Z-5927` (uden for Git).
- Syv nye tests sammenligner med den tidligere ubegrænsede produktionsforespørgsel.
  SQLite-testen med 5.000 poster kontrollerer højst 32 registrerede måleobjekter
  på normalstien før referencehentningen og identiske valgte poster.
- Dækningen omfatter ugyldige/ikke-endelige værdier, mere end 32 ugyldige nyere
  poster, korte historikker, sensor-/tidsgrænser, kadenceskjulte poster, ens
  tidsstempler og ugemte indsættelser, rettelser og sletninger. Begge Libre-
  kalibratorer giver identiske værdier, hældninger og kurver gennem en
  flertrins historikindlæsning. De eksisterende tests er bevaret.
- Python-/release-/Watch-syntetiske kontroller bestod. Det præcise nummererede
  checkpoint gentestes af releaseproceduren; den afsluttende kvittering og
  Apple-status registreres særskilt øverst i dette dokument.
- Apple valgte **7.1.1 (4324)**. Usigneret iPhoneOS/arm64-build af den
  nummererede kode bestod med automatisk SDK-valg pr. target. Log uden for Git:
  `/private/tmp/xdrip-calibration-history-4324-device-build.log`.
  Første manuelle kommando tvang iPhone-SDK på Watch-target og fejlede på
  WatchKit-import; den korrigerede kommando bestod uden kildeændringer.

Den fysiske iPhone var tilgængelig; en læsende kontrol bekræftede 7.1.1 (4323)
og forventet bundle-ID før udgivelsen. Ingen lokal installation eller fysisk
måling af denne rettelses hastighed/batteriforbrug er udført. Automatiske tests
beviser færre hentede poster på normalstien og bevarede resultater, ikke en
målt gevinst på telefonen. Doseringsregler, motor/ML, IOB/COB, HealthKit,
alarmer, Watch/Libre og Nightscout er uændrede.

<!-- testflight-7.1.1-4323:start -->
### TestFlight 7.1.1 (4323)

- Kildecommit og tag: `62fad5c8fc0a84d9b3eb845989e68d474286702b` / `testflight-7.1.1-4323`.
- Tests: 1566/1566 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-11T09:41:54.243125+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/989de4e2-55d6-4319-af9b-18bdb9956e5c).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4323:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## To afgrænsede optimeringer efter 4322 — 11. oktober 2026

Behandlingsfanen genbruger sine uforanderlige snapshots ved uændret genåbning.
En ny behandling, rettelse, sletning, kildeændring, kalender-/tidszoneændring eller
nyt døgn kræver fortsat en frisk læsning. Visningsfiltre bruger de allerede indlæste
rækker. Genforsøg af måltidspåmindelser bevares ved genåbning. Et læsefejlresultat
bliver aldrig cachet som en gyldig tom liste; det tidligere snapshot bevares, og
næste forsøg læser igen. Under en uafsluttet lagring publiceres ingen delvis
behandlingstilstand. Dagsfilteret følger dog overskriften, også ved midnat og fejl.

ML-historikloaderen bygger ét intervalindeks pr. glukosesegment og ét for hver
relevant behandlingssamling. Daglige vinduer findes med binære tidsgrænser i
stedet for en fuld gennemgang af historikken pr. døgn. Inklusive grænser,
dubletter og oprindelig rækkefølge bevares. Motor, features, accepterede poster,
kildeskift, dækningskrav, træning og modelkompatibilitet er uændrede.

Foreløbig validering før Apples buildnummer:
- Hele XCTest på den færdige kode: **1.566/1.566**, 0 fejl, 0 skipped; 11 nye
  regressionstests (8 for behandlingslisten og 3 for ML-vinduer/produktionsloader).
  Lokal kørsel og resultater ligger uden for Git; den første samlede kørsel
  havde 1.565 tests, inden den ekstra midnats-/læsefejltest blev tilføjet.
- Python-/release-/Watch-syntetiske kontroller samt begge simulatorbuilds bestod
  i den indledende samlede kørsel. Releaseproceduren gentester det præcise
  nummererede checkpoint; disse foreløbige kvitteringer erstatter det ikke.
- ML-regressionen bruger den rigtige loader med syntetiske data på tværs af
  midnat, kildeskift og segmentbrud og sammenligner eksakte features,
  motorpunkter, facit og provenance med de tidligere fulde historikfiltre.
- Behandlingsregressionerne kontrollerer uændrede genåbninger, gemte ændringer,
  uafsluttet/første lagring, læsefejl, midnat, kilde og tidszone.
- Apples procedure valgte **7.1.1 (4323)**. Den usignerede iPhoneOS/arm64-build
  af den nummererede kode bestod, inklusive Create ML-stien. Log uden for Git:
  `/private/tmp/xdrip-two-optimizations-4323-iphoneos.log`. Den endelige fulde
  testkvittering, kildecommit/tag og Apple-status registreres af releaseproceduren.

Ingen fysisk iPhone-/Watch-afprøvning eller måling af hastighed/batteri er udført
for denne ændring; de fysiske enheder var utilgængelige i devicectl. Ingen lokal
installation er foretaget. Kontrollerne dokumenterer bevaret funktion og færre
historikgennemgange, ikke en målt tids- eller batterigevinst. Doseringsregler,
glukose, IOB/COB, HealthKit, alarmer, Watch/Libre og Nightscout er uændrede.

<!-- testflight-7.1.1-4322:start -->
### TestFlight 7.1.1 (4322)

- Kildecommit og tag: `33bbde74d5617fe3c65c0dbd8f7feca038e5db68` / `testflight-7.1.1-4322`.
- Tests: 1555/1555 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-11T08:53:05.743684+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/0a5f84f4-d013-46e6-8218-fb0f94f1a94b).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4322:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Forebyggende kulhydrathjælp efter 4321 — 11. oktober 2026

Den eksisterende iPhone-beregner får en lille, separat forebyggende kulhydrathjælp.
Den genbruger samme færdige sikkerhedsprognose, input og fastlåste prognoseparametre.
Et punktvist modelestimat for de næste 30 minutter anvender eksisterende hurtigkurve
og 4,4 mmol/L-margin. 1–15 g er funktionens afgrænsning, ikke en personlig grænse
for behandling af lavt blodsukker. Allerede lavt, for kort varsel, større modelleret
behov, nylige hurtige kulhydrater eller utilstrækkelige data giver ingen gramangivelse.
Funktionen holder ikke blodsukkeret på 6,8–6,9 og garanterer ikke mod hypoglykæmi.

Registrering åbner den eksisterende editor med hurtige, spiste kulhydrater;
kun Gem registrerer faktisk indtag. Parentens måltid/insulin bevares, og automatisk
insulinudfyldning pauses for kladden, indtil et nyt forslag vælges eksplicit.
Det forhindrer, at hjælperens efterfølgende COB-opdatering automatisk øger dosisfeltet.
En separat lokal JSONL-journal gemmer uforanderlige vurderinger og verificerede
registreringer på en utility-kø. Ingen automatisk eksport, netværk eller ny timer.
Modelafgrænsning, datagrundlag og kildehenvisninger står i GLUCOSE-FORECAST.md.

Foreløbig validering før Apples buildnummer:
- Hele XCTest: **1.555/1.555**, 0 fejl, 0 skipped; heraf 39 nye tests for model,
  journal og rigtig beregner-/editorintegration. Kvittering: lokal kørsel
  `20261011T083634Z-65921` (uden for Git).
- Python-/release-/Watch-syntetiske kontroller bestod (`20261011T082948Z-62257`).
- Begge simulatorbuilds bestod under integrationen. Det endelige nummererede
  release-checkpoint skal genkøre alle krævede kontroller; gamle kvitteringer
  erstatter ikke den kørsel.
- Apples procedure valgte **7.1.1 (4322)**. En usigneret iPhoneOS/arm64-build
  af den nummererede kode bestod, inklusive Create ML-stien. Log uden for Git:
  `/private/tmp/xdrip-carb-advice-4322-iphoneos.log`. Den afsluttende releasekvittering
  og Apples bekræftede status registreres særskilt af releaseproceduren.
- En ny test fangede en Swift partial-range-fejl i hjælperens øvre grænse;
  eksplicit ClosedRange bevarer hele 20–600 mg/dL-kontrollen. Eksisterende tests
  blev ikke fjernet eller svækket. Simulatoren eksponerer ikke fysisk iOS
  filbeskyttelsesstatus; den kontrol er en fysisk enhedskontrol, ikke et simulatorbevis.

`devicectl` den 11. oktober viste fysisk iPhone og Watch som unavailable. Ingen
lokal installation, fysisk UI-/notifikationsafprøvning eller klinisk validering
blev foretaget. Der er ikke taget nye UI-skærmbilleder. De automatiske tests er
ikke dokumentation for forebyggede lave episoder, personligt korrekt gramestimat
eller stabilt mål hele døgnet. Prospektiv opfølgning kræver faktisk indtag og
målinger efter vurderingen; journalen dækker beregnerbrug, ikke hele døgn.
Bolusformel, motor/ML, alarmer, Watch/Libre, HealthKit og Nightscout er uændrede.

<!-- testflight-7.1.1-4321:start -->
### TestFlight 7.1.1 (4321)

- Kildecommit og tag: `1320a81cf93ede5f108625dbd60e7686b798d189` / `testflight-7.1.1-4321`.
- Tests: 1516/1516 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-11T04:30:58.662952+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9780e3fa-0fff-428b-a543-3960633a738b).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4321:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4320:start -->
### TestFlight 7.1.1 (4320)

- Kildecommit og tag: `dfd8c826513a7626bd3160eeccafa4ad0a0b8005` / `testflight-7.1.1-4320`.
- Tests: 1504/1504 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-10T15:34:53.432425+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/c035867f-8e44-46d3-89c1-367d9d3684b0).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4320:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4319:start -->
### TestFlight 7.1.1 (4319)

- Kildecommit og tag: `5229d34af07e881a166fe14fbcd97f867340e27f` / `testflight-7.1.1-4319`.
- Tests: 1499/1499 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-10T11:49:49.852788+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/74c131ca-853e-4bcd-ba9c-52efb51baf2f).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4319:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4318:start -->
### TestFlight 7.1.1 (4318)

- Kildecommit og tag: `9f0c305d451c1153c7b2584023bd4a1c31c3a525` / `testflight-7.1.1-4318`.
- Tests: 1499/1499 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-10T09:34:46.550257+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/75a20cfa-e161-4eee-ad0c-01a966607ec8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4318:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4317:start -->
### TestFlight 7.1.1 (4317)

- Kildecommit og tag: `f54ffc143447fed4a5406cf3a0822556e0ef2bc3` / `testflight-7.1.1-4317`.
- Tests: 1499/1499 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-10T09:07:26.294310+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/4aeb73a8-f2c5-4e9e-92ec-51f35626c0c9).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4317:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4316:start -->
### TestFlight 7.1.1 (4316)

- Kildecommit og tag: `bb7aed291ae9870b9ed4eaed0ebab38b86f953a3` / `testflight-7.1.1-4316`.
- Tests: 1492/1492 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-10T07:16:57.245318+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/6ee9fa0b-b4e6-4d64-a446-87cb9558075e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4316:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4315:start -->
### TestFlight 7.1.1 (4315)

- Kildecommit og tag: `625b9861346d86583b43606829398829526f1cfc` / `testflight-7.1.1-4315`.
- Tests: 1485/1485 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-10T06:24:30.411922+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f973e52b-10fe-4909-b3c4-902514f325aa).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4315:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4314:start -->
### TestFlight 7.1.1 (4314)

- Kildecommit og tag: `716f1fdb5e3e1d2d8048c949f719a4773c47b34f` / `testflight-7.1.1-4314`.
- Tests: 1480/1480 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-09T06:48:57.806264+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/8f14c164-d7e5-4ac1-be7f-03ebcc604f44).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4314:end -->

## Tre afgrænsede optimeringer efter 4320

11. oktober 2026: Home-indgangens to afsluttende fulde opdateringer er fjernet;
kontrollerne for snooze og efterbehandling indgår allerede i de tre foregående
opdateringer. De selvstændige callbacks og grafens reset bevares.

Watch sammenligner hele komplikationsmodellen og dens friskhedsfase før
kodning, App Group-skrivning og WidgetKit-reload. Første publicering efter
processtart, nye/ændrede målinger, historik, kilde, enheder, grænser og faktisk
udløb giver stadig opdatering. Den eksisterende udløbstidslinje er uændret;
mislykket kodning forbruger ikke næste forsøg.

Sundheds fulde optælling af ventende glukoseskrivninger kører nu på en separat
Core Data-kø med en frisk, coordinator-backed context. Samme eksportpager og
kadenceregler bruges; andre kaldere beholder deres sortering. Samtidige
forespørgsler deler én igangværende scanning. Checkpoint, kadence, datarevision,
ulåste data og afventende commit kontrolleres før publicering på main. En
supplerende kontrol på parent-køen afviser ucommittede rækker, også hvis en
ældre save-notifikation ankommer forsinket. Ukendt/fejl bliver ikke nul.
Seneste antal historiske rettelser tilføjes på main ved publiceringen.
Eksportens rækkefølge, checkpoints, retries og faktiske HealthKit-skrivning
ændres ikke. Der tilføjes ingen timer, netværk, capability eller afhængighed.

Tolv nye XCTest-regressioner dækker Home-hændelser, komplikationspublicering,
hele payloaden/friskhed/fejl samt privat optælling med 5.000 syntetiske rækker,
kadence, suppression, forsinkede commits og forældede scan-resultater. Den
indledende samlede XCTest-kørsel bestod **1.516/1.516**, 0 fejl og 0 skipped
(`20261011T041605Z-36954`). En afsluttende retry-markering efter ukendt scan
indgår i releaseprocedurens nye fulde validering på det nummererede checkpoint;
resultaterne og Apples status registreres særskilt i releaseafsnittet.
Uafhængigt læsende review fandt commit-racen, som er rettet og dækket; Home og
Watch-review havde ingen udestående fund. Diffkontrol bestod.

Læsende devicectl bekræftede den tilsluttede iPhone med korrekt bundle og
7.1.1 (4320), samt et parret fysisk Watch. Ingen lokal installation, ændring
af telefondata eller afbrydelse af CGM blev udført. Disse ændringer er ikke
fysisk verificeret, og der er ikke målt en hastigheds- eller batterigevinst.
Efter TestFlight bør Home/genåbning, Sundheds køstatus og komplikationens nye
måling samt reelle udløb kontrolleres på enhederne. Beregning, dosisregler,
ML/prognose, alarmer og Watch/Libre-forbindelsen er urørte.

## Watch — friskhed ved Always On efter 4319

10. oktober 2026: Big Number og Libre-kontrolvisningen vurderede en ny
måling mod den gemte dato fra visningens 15-sekunders timer. Hvis timeren
var forsinket, kunne en faktisk frisk måling ligge mere end 20 sekunder
foran denne gamle dato og fejlagtigt blive vist som "Ikke aktuel". Den
konkrete kodevej er reproduceret med produktionsreglerne. Den læsende
undersøgelse af det fysiske ur viste modtagelse og varig lagring før
håndledsaktivering; det præcise render-tidspunkt/label blev ikke logget,
så journalen alene beviser ikke den viste fejlvej.

De to views tager nu ét aktuelt `Date()` pr. body-evaluering og bruger det
sammenhængende til friskhed og målingsalder. Den eksisterende timer-state
læses fortsat som trigger for periodiske redraws. Timer, livscykluskald,
180-sekunders friskhedsgrænse og 20-sekunders fremtidstolerance er urørte.
Produktionsændringen er kun i de to visninger; collector, Bluetooth,
ejerskab, workout-runtime, alarmer, komplikationer og beregninger er urørte.

Fem nye XCTest-regressioner bruger den faktiske friskhedspolitik sammen
med forbindelsespræsentationen: ny måling efter forsinket tick, faktisk
udløb, fremtidstolerance, tilbageskift af klokke og frisk måling under
genforbindelse. De verificerer politik og reproduktion, ikke Watch-only
SwiftUI-rendering eller Always On på hardware. Diffkontrol og uafhængigt
læsende review bestod. Releaseproceduren vælger nummer hos Apple og kører
hele XCTest-suiten, Python-kontroller, syntetiske Watch-kontroller og begge
simulatorbuilds på det præcise nummererede checkpoint; faktiske resultater
og Apple-status registreres i releaseafsnittet ovenfor.

Læsende `devicectl` bekræftede iPhone 7.1.1 (4319) med forventet bundle og
et tilgængeligt parret Watch. Ingen lokal installation eller afbrydelse af
CGM. Fysisk opfølgning efter TestFlight: bekræft urets nye build, lad Big
Number stå med håndleddet nede under flere sensormålinger, og kontrollér
at friskhed/målingsalder stemmer uden håndledsaktivering. Gentag i Libre-
visningen; en faktisk målingspause over tre minutter skal stadig vise
advarsel. Den rettede Always On-adfærd er endnu ikke fysisk verificeret.

## Watch — automatisk store tal efter 4318

10. oktober 2026: efter flytningen til et fuldskærmsark valgte RootView
fortsat Big Number ved Watch-overtagelse, men Libre-arket dækkede siden.
RootView reagerer nu på overgangen til både Watch-ejerskab og collectorens
`receiving`-status: vælger Big Number og lukker kun Libre-arket. Det virker
uanset rækkefølgen af de to tilstandsændringer og også ved genforbindelse.
En allerede aktiv forbindelse og gentagne målinger lukker ikke et manuelt
genåbnet L-ark. Bolusarkets binding og indtastningernes identitet er urørte.
Ingen ændring af collector, Bluetooth, ejerskab, runtime, alarmer, kø eller
beregningslogik; produktionsdiffen er otte linjer i `RootView.swift`.

Ny lokal `scripts/local-build.sh release-test` bestod: **1.499/1.499 XCTest**,
0 fejl og 0 skipped, **166 Python-tests**, **30 + 24 syntetiske kontroller**
samt iPhone- og Watch-simulatorbuilds. Kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261010T112659Z-67459/`.
Diffkontrol og separat læsende review bestod. Eksisterende tests dækker
forbindelsesreglerne; den synlige lukning af arket og bevarelse af en åben
bolusberegner er endnu ikke UI- eller fysisk verificeret. Fysisk opfølgning:
overtag sensor via L, kontrollér automatisk store tal ved etableret
forbindelse, genåbn L under aktiv forbindelse, og kontrollér en genforbindelse
mens bolusberegneren er åben. Forberedelsen ændrede intet versionsnummer og
udførte ingen commit, push, upload eller lokal installation. Brugeren har nu
autoriseret byg og TestFlight-upload af rettelsen. Releaseproceduren vælger
nummer hos Apple og gentester det præcise nummererede checkpoint; faktiske
release-resultater og Apple-status registreres særskilt ovenfor. Læsende
`devicectl` viste nu fysisk iPhone og Watch som tilgængelige, men der er ikke
installeret lokalt eller udført en fysisk skærmskifttest.

## Watch — Libre-genvej til venstre efter 4317

10. oktober 2026: Libre-kontrolsiden er fjernet fra RootViews carousel.
Et lille `l.circle.fill` øverst til venstre åbner samme `LibreDirectView`
som en fuldskærmsvisning; bolusberegnerens plus bliver til højre. Begge
genveje findes på Main, AGP og Big Number og har 44 × 44 point trykflade.
watchOS leverer samme standardlukning som for bolusberegneren. Det gamle
gemte Libre-sidevalg (3) falder gennem eksisterende ugyldigt-sidevalg tilbage
til Main. Ved Watch-overtagelse vælges Big Number bag den åbne Libre-visning;
ingen ny overtagelse udføres ved åbning eller lukning.

Kun `RootView.swift` er ændret i produktionskode. LibreDirectView, collector,
Watch/iPhone-kommunikation, runtime, alarmer, komplikationer og beregneren
bevares. `scripts/local-build.sh build` bestod for iPhone og Watch; kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261010T091909Z-49538/`.
Diffkontrol og særskilt læsende review bestod. Forberedelsen kørte kun
simulatorbuilds; releaseproceduren kører hele XCTest-suiten, Python-kontroller,
syntetiske Watch-kontroller og begge simulatorbuilds på det præcise nummererede
checkpoint. Faktiske release-tests og Apple-status registreres særskilt ovenfor.
Native simulatorstyring kunne ikke initialiseres på grund af miljøets
symlinkede writable-root-konfiguration. L/X/+, visningen på små/store ure og
overtagelse mens visningen er åben er derfor ikke visuelt eller fysisk
verificeret. Læsende device-kontrol viste den fysiske iPhone og Watch som
utilgængelige. Ingen lokal installation; brugeren har nu autoriseret TestFlight-
upload af denne konkrete rettelse. Fysisk opfølgning: åbn/luk Libre via L på
Main, AGP og Big Number, kontrollér +, og kontrollér at åbning/lukning alene
ikke overdrager sensoren.

## Treatment-filtre og prognoselog — afgrænset optimering efter 4316

10. oktober 2026: rene visningsændringer i Treatment-fanen genindlæste
hele behandlingshistorikken og afstemte måltidspåmindelser. Listen genbruger
nu sine indlæste værdibaserede snapshots ved filtre, små-bolusgrænse,
glukoseenheder og hurtige kulhydrater. Direkte filtertryk opdaterer samme
indstillingssnapshot, så efterfølgende defaults-notifikation ikke gentager
arbejdet. Første indlæsning, fanegenåbning, dagsskift, kilde/import/cutover-
ændringer og verificerede behandlingsændringer beholder frisk genindlæsning
og påmindelsesafstemning. Historisk datovalg, kilde-/dubletregler og
behandlingslagring er uændrede.

Prognoseloggens JSON-encoder og -decoder ejer hver én ISO-datoformatter i
stedet for at oprette en formatter pr. dato. Ingen global formatter deles
mellem workers. CSV-eksport formaterer og escaper et snapshots faste
metadata én gang i stedet for for hvert prognosepunkt. Skema, UTC-format,
fraktioner, kolonner, escaping, tomme felter, CRLF, referenceidentiteter og
input-fingerprints bevares; retention, dedup og den serielle filworker er
uændrede. Ingen ændring af prognose-/ML-matematik, dosisregler, HealthKit,
alarmer, Nightscout eller Libre/Watch. Komplikationer og HealthKit-status
indgår ikke i denne rettelse.

Syv nye regressionstests og skærpede eksisterende kilde-/commit-tests
kontrollerer de faktiske listehandlere med syntetisk Core Data, antal
historikhentninger/afstemninger, uændrede snapshots under en ikke-afsluttet
commit, dynamiske enheder og frisk kilde-/datoopdatering. Logtests sammenligner
JSONL og fingerprints med tidligere kodning, faste UTC-strenge,
offset-parsing samt CSV-rækker for begge horisonter. Ingen eksisterende
tests er fjernet eller svækket.

Forberedende `scripts/local-build.sh release-test` bestod: **1.499/1.499
XCTest-tests**, 0 fejl og 0 skipped, **166 Python-tests**, **30 + 24 syntetiske
kontroller** samt iPhone- og Watch-simulatorbuilds. Lokal kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261010T085254Z-32323/`.
Diff-, syntaks- og særskilt krydsgennemgang bestod. Releaseproceduren vælger
nummer hos Apple og gentester det præcise nummererede checkpoint; faktisk
Apple-status og release-tests registreres særskilt ovenfor.

Læsende `devicectl`-kontrol viste den parrede fysiske iPhone og Watch som
utilgængelige; den tilsluttede iPhone 18 Pro er en simulator. Ingen lokal
installation eller fysisk ydelses-/batterimåling er foretaget. Fysisk
opfølgning efter TestFlight-opdatering: kontrollér filtre og enheder i
Treatment-fanen samt nye/redigerede behandlinger og CSV-eksport. Der er
fjernet dokumenteret gentaget arbejde, men ingen hastigheds- eller
batterigevinst er målt. Brugeren har autoriseret byg og upload.

## Home og minigraf — afgrænset optimering efter 4315

10. oktober 2026: `handleBgPostProcessingDidUpdate` lavede en fuld
Home-opdatering og derefter endnu en fuld opdatering via
`updatePostProcessingStatus`. Den sidste er fjernet i netop denne hændelse;
selvstændige indstillingsopdateringer bevares. `updateDataSourceInfo`
publicerede også efter `setFollowerConnectionAndHeartbeatStatus`, som allerede
publicerer den færdige tilstand. Den ydre gentagelse er fjernet. Graf-reset,
sensormetadata, follower-timer, Watch- og widgetkald bevares.

Minigrafens eksisterende manager får en fast `miniChart`-indlæsningsmode,
som springer behandlinger, kalibreringer og afledte behandlingspunkter over.
Home vælger denne mode kun for minigrafen. Hovedgraf og landscape beholder
fuld indlæsning, også når behandlingsmarkører midlertidigt er skjult.
Glukose, originale/supprimerede rækker, kilde-/sensorproveniens, friskhed,
cachegrænser og sammenlægning af reset-/refresh-krav er uændrede.

Syv nye regressionstests bruger de faktiske Home-handlere og grafmanageren
med syntetisk Core Data. De kontrollerer publikationer og sideeffekter pr.
hændelse, udeladte databaseopslag, normalgrafens markører, originale rækker,
sensorfriskhed samt historiske og nyere ændringer gennem sammenlagte
reset-/refresh-anmodninger. Fixture-id'er gøres permanente før lagring, så
kontrollen af hentede databaseobjekter bruger de faktiske rækkeidentiteter.

`scripts/local-build.sh release-test` bestod: **1.492/1.492 XCTest-tests**,
0 fejl og 0 skipped, **166 Python-tests**, **30 + 24 syntetiske kontroller**
samt begge simulatorbuilds. Lokal testkvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261010T070217Z-10720/`.
Diff- og syntakskontrol samt særskilt review bestod. Ingen ændring af
dosisregler, behandlingslagring, HealthKit, prognose/ML, alarmer,
Watch-komplikationer eller Libre/Watch-forbindelser.

Læsende device-kontrol viste den forventede iPhone-app `xDrip4iO5`,
`com.GFZ896KN66.xdripswift`, 7.1.1 (4315). Rettelsen er ikke lokalt installeret
eller fysisk ydelsesmålt; ingen hastigheds- eller batterigevinst er dokumenteret.
Fysisk opfølgning efter TestFlight-opdatering: kontrollér Home ved nye målinger
og efterbehandling, minigrafens navigation og friskhed samt hovedgrafens
behandlingsmarkører. Brugeren har autoriseret byg og upload af denne ændring.
Releaseproceduren vælger nummer hos Apple og gentester det nummererede
checkpoint; faktisk Apple-status registreres særskilt ovenfor.

## Treatment-fanen — automatisk dagsskift efter 4314

10. oktober 2026: datoen blev kun sat ved oprettelse af `TreatmentsViewModel`;
fanens senere genindlæsninger brugte fortsat den gamle dato. Dagens visning
følger nu kalenderdagen ved midnat, tilbagevenden til appen/fanen og ændret
tidszone/systemtid. En historisk dag, brugeren selv vælger, bevares; valg af
i dag genoptager automatisk dagsskift. Gentagne tids-/forgrundshændelser samme
dag genindlæser ikke listen. Ingen ny timer eller ændring af behandlinger,
kildevalg, beregninger, alarmer, HealthKit eller Watch/Libre.

Fem nye regressionstests dækker genåbning med korrekte dagsrækker, gentagne
hændelser, historisk valg, begge sommertidsskift og ændret lokal tidszone.
`scripts/local-build.sh release-test` bestod: **1.485/1.485 XCTest-tests**,
0 fejl og 0 skipped, **166 Python-tests**, **30 + 24 syntetiske kontroller**
samt iPhone- og Watch-simulatorbuilds. Lokal testkvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261010T055757Z-88518/`.
Swift-syntakskontrol og `git diff --check` bestod. Ingen fysisk iPhone-test
eller målt ydelses-/batterigevinst. Fysisk opfølgning: lad fanen vise i dag,
genåbn efter midnat og kontrollér dato/rækker; en bevidst valgt historisk dato
skal blive stående. Den lokale kontrol ændrede ikke version eller udgav noget.
Brugeren har derefter autoriseret byg og upload af datorettelsen. Releaseproceduren
gentester det nummererede checkpoint; faktisk Apple-status registreres særskilt.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4313:start -->
### TestFlight 7.1.1 (4313)

- Kildecommit og tag: `e687bd222ca898265d329ef496245a4e6cc94621` / `testflight-7.1.1-4313`.
- Tests: 1471/1471 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-09T05:42:58.047440+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/fdd1477d-10ff-4519-8877-f51e35c8d447).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4313:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## iPhone — automatisk måltidsforslag efter 4313

9. oktober 2026: brugerens ønskede flow er nu kulhydrater → automatisk udfyldt
insulin → Log. Kun et aktuelt, gyldigt forslag fra den eksisterende beregner
udfyldes, inklusive planlagt mad og den afsluttende 🍕-deling. En manuel rettelse,
0 eller rydning bevares ved genberegning. Mens et automatisk forslag genberegnes,
ryddes det gamle automatiske felt, og Log venter; et hurtigt tryk kan derfor
ikke utilsigtet registrere kun mad. Blokeret/manglende forslag udfylder ingen
insulin. Eksisterende advarselsbekræftelse, frosne registreringer og stabile
ID'er bevares. Tom åbning, 🍕-revurdering og Watch har ikke automatisk udfyldning.

Ændringen er afgrænset til PenDoseCalculatorViewModel og iPhone-skærmen med ni
nye regressionstests. Dosisformel, profil, CGM-COB, sikkerhedsregler, pen-
afrunding, lagring/journal, HealthKit, ML/prognose og Watch/Libre er uændrede.
`scripts/local-build.sh release-test` bestod: **1.480/1.480 XCTest-tests**, ingen
fejl eller skipped, **166 Python-tests**, eksisterende syntetiske Watch-
kontroller og både iPhone- og Watch-simulatorbuild. Kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261009T055851Z-20240/`.
`git diff --check` og Swift-syntakskontrol bestod. Ingen målt hastigheds-,
batteri- eller klinisk gevinst. Ikke lokalt installeret eller fysisk afprøvet på
iPhone. Brugeren autoriserede derefter byg og upload af denne rettelse. Den
nummererede release gentester det præcise checkpoint; faktisk Apple-status
registreres særskilt ovenfor. Læsende device-kontrol før release viste iPhone
og Watch som utilgængelige. Gentest efter TestFlight-opdatering: indtast/ret
gram, kontrollér auto-forslag; ret selv
insulin og kontrollér at næste opdatering bevarer rettelsen. Eksisterende
advarsler skal stadig kræve bekræftelse. Ingen behandling skal registreres
alene ved indtastning eller beregning.

## Automatisk baggrundstræning af ML efter 4311

9. oktober 2026: eksisterende integration fra `cba02061`. Almindelig oplåst
brug forbereder et uforanderligt, beskyttet træningsgrundlag gennem den
nuværende loader/replay. iOS får én opladerkrævende `BGProcessingTask` uden
netværkskrav og kan køre den eksisterende sekventielle Create ML-træning uden
åben app. Cirka ugentlig mulighed; tidspunkt og tilstrækkelig køretid afgøres
af iOS. Ingen garanti for en bestemt ugedag eller for færdiggørelse uden
aktuelt grundlag fra almindelig brug. **Træn nu** bevares.

Snapshot og sessions bindes til de faktiske input, kilde/indstillinger,
motor/features, build og træningsopskrift; 48-timersfriskheden og alle
historik-/selvtjekkrav bevares. Afbrydelse gemmer genoptagelig session og
planlægger tidligst nyt forsøg efter én time; fejlet/manglende grundlag har
24 timers cooldown, afsluttet træning/afvist kandidat har syv dages cadence.
En gammel kompatibel model bevares. Deaktivering af prognosen aflyser kun
denne baggrundsopgave. Låst baggrundskørsel læser ikke Sundhed og viser ingen
tilladelsesdialog. Modellen aktiveres kun via eksisterende validerede atomiske
pakke. Ingen ændring af motor/features, dosisregler, HealthKit-import/eksport,
alarmer, Watch/Libre, Nightscout, appidentitet eller entitlements; telefonens
Info.plist tilføjer den nødvendige `processing`-baggrundstilstand og task-id.

Forberedende `scripts/local-build.sh release-test` bestod med **1.471/1.471
XCTest-tests**, 0 fejl og 0 skipped, **166 Python-tests**, de syntetiske
Watch-kontroller og begge simulatorbuilds. Kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261009T051605Z-89563/`.
En efterfølgende review fandt og rettede en kant ved udløb, mens
modelindlæsningen endnu ikke er klar: lease frigives nu straks, og testen
beviser et nyt forsøg før den gamle ventning afsluttes. Endelig unsigned
iPhoneOS/arm64-build bestod, inklusive Create ML-stien; lokalt output
`/private/tmp/xdrip-ml-background-iphoneos-final.log`. Den nummererede release
gentester hele suiten på det præcise checkpoint; det forberedende resultat
ovenfor bruges ikke som kvittering for ændret release-kode.

En syntetisk macOS Create ML-probe genoptog checkpoints med identisk
prognose. Direkte konstruktion fra slutcheckpoint fejlede på Mac'en, hvorfor
produktionskoden beholder den offentlige restore/resume-sti som fallback.
Probe og buildoutput ligger uden for Git. Ingen faktisk iPhone-træning,
klinisk præcision eller batterigevinst er målt. `devicectl` bekræftede læsende
den parrede iPhone som `com.GFZ896KN66.xdripswift`, xDrip4iO5 7.1.1 (4311).
Ingen lokal installation eller CGM-afbrydelse. Fysisk opfølgning: installér via
TestFlight, brug appen normalt så aktuelt grundlag kan forberedes, og lad
iPhone oplade; kontrollér ML-status og afslutning/genoptagelse efter en nat.
Reel iOS-planlægning, låst telefon og afslutning inden systemets køretidsgrænse
er endnu ikke fysisk verificeret. Se GLUCOSE-FORECAST.md for grænserne.

<!-- testflight-7.1.1-4311:start -->
### TestFlight 7.1.1 (4311)

- Kildecommit og tag: `53b22d8aedd0fc282fe840adae69e0bf2fd4b0b4` / `testflight-7.1.1-4311`.
- Tests: 1453/1453 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-08T17:22:43.398883+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/cebd0224-55ca-4c01-b8fa-c3758b25c336).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4311:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4310:start -->
### TestFlight 7.1.1 (4310)

- Kildecommit og tag: `dd93920ecbd0694f048a61a5e99fc3d9f5b25fd8` / `testflight-7.1.1-4310`.
- Tests: 1453/1453 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-08T16:40:59.088120+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/b8f6b0fe-4b46-4595-9a52-e30a0c33742a).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4310:end -->

## Watch — visuel opstramning efter 4310

8. oktober 2026: afgrænset visningsændring fra `d3a483fe` i det eksisterende
checkout. Watch-beregnerens gram og dosis har større, monospacerede tal,
og det aktive Crown-felt markeres med ramme og baggrund. Indtastninger,
beregning/forslag og Log er samlet i tydeligere grupper; + har 44 × 44
points trykflade. watchOS' eksisterende fuldskærms-X bevares, mens den
dobbelte luk-knap inde i indholdet er fjernet, så overskriften ikke klemmes
på små ure. De eksisterende feltbindinger,
pen-trin/maksimum, forslagets gyldighed, bekræftelse og kølagring er uændrede.
Beregneren bruger fortsat den eksisterende fuldskærmsvisning uden for carousel.

Main/AGP og Stort tal bruger roligere sekundærtypografi og stabile talbredder.
Glukosetallets skalapuls og målingsalderens hvide farveblink er fjernet.
Headeren genskabes ikke længere gennem en skiftende `.id`; den eksisterende
synlige timer publicerer fortsat `timerControlDate` og opdaterer friskhed.
Aktuelle status-/advarselsfarver, direkte Libre, genopkobling, grafens data og
interval, IOB/COB, alarmer og komplikationer er bevaret. Gauge-indikationen
beholder sin eksisterende funktion. Ingen dosis-, model-, protokol-,
behandlings-, HealthKit-, runtime- eller telefonændring.

Forberedende `scripts/local-build.sh build` bestod for iPhone og Watch;
kvittering `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261008T165752Z-43289/`.
`git diff --check` og Swift-syntakskontrol af de ændrede visninger bestod.
Den nummererede release gentester hele XCTest-suiten, Python-kontrollerne og
begge simulatorbuilds på det præcise release-tree; dens faktiske resultat
og Apple-status registreres særskilt ovenfor.

Simulatorbilleder ligger uden for Git i
`~/DeveloperBuildData/xDrip/diagnostics/watch-visual-polish-20261008/`.
Den faktiske startskærm uden glukose og beregnerens øverste indtastningsdel
på Ultra 49 mm og SE 40 mm er kontrolleret. Beregnerbillederne bruger tydeligt
syntetiske værdier og en midlertidig simulatorfixture, der er fjernet
byte-for-byte før staging/release. Ingen fixture, screenshot eller
helbredsdata er med i Git. Simulatorens GUI-styring kunne ikke starte med
opgavens gamle symlinkede sandbox-rødder; simctl kunne bygge, starte og
fotografere visningen. Crown-input, scrolling, resultat-/Log-delen og det
fulde online/offline-flow er ikke nyverificeret interaktivt eller på fysisk
ur. Eksisterende automatiske behandlings-/Watch-tests bevares.

Den parrede iPhone blev læst som 7.1.1 (4310); fysisk Watch var tilgængeligt,
men dets installerede build blev ikke aflæst i denne opgave. Ingen lokal
installation eller CGM-afbrydelse. Opdatér via TestFlight, bekræft urets
faktiske build og kontrollér skift mellem Crown-felter, forslag, annullering
og manuel/offline bekræftelse. Ingen hastigheds- eller batterigevinst er målt.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4309:start -->
### TestFlight 7.1.1 (4309)

- Kildecommit og tag: `f08ed758533285784038bc0673a61a4b19fa654b` / `testflight-7.1.1-4309`.
- Tests: 1448/1448 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-08T15:47:52.370603+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f6893277-8795-4452-a841-41718b302367).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4309:end -->

## Home — visuel opstramning efter 4309

8. oktober 2026, lokalt arbejde fra `89503294` på den eksisterende integrationsbranch.
Prognoseboksen er kortere: +30/+60 og +120 ved valgt totimershorisont.
ⓘ åbner måletidspunkt, beregningskilde og forklaring af ML-båndets punktvise
måldækning. Oplysningerne fastholdes som ét visningssnapshot ved åbning;
nye målinger blandes ikke ind i et åbent ark. Under opdatering vises status
uden numeriske prognoseværdier, også i arket. Stor tekst ombrydes, og boksen
har mindst 44 points trykhøjde.

Home bruger telefonens talformat, danske alder-/statistiktekster og E/E/t
ved dansk sprog. Delte behandlinger/payloads beholder eksisterende enheder.
ML-båndets opacitet er reduceret alene på Home; behandlingsetiketter får
mere baggrundskontrast. Prognosepunkter, rå båndværdier, motor/ML,
friskheds-/inputkontroller, grafens opdatering og gestus, dosisregler,
lagring/journal, HealthKit, alarmer og Watch/Libre er bevaret.

Endelig `scripts/local-build.sh release-test` bestod med **1.453/1.453
XCTest-tests**, 0 fejl og 0 skipped; **166 Python-tests**, begge syntetiske
Watch-kontroller og iPhone-/Watch-simulatorbuilds bestod. Kvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261008T162127Z-23872/`.
Fem nye tests dækker locale/enhedsformat, ukendt kontra nul, danske ressourcer,
ombrydning/trykhøjde og syntetiske visninger. Eksisterende Home-tests blev
opdateret alene for lokaliseret E frem for U; delte metric-/Watch-forventninger
og alle eksisterende sikkerhedstests er bevaret. `git diff --check` og
`plutil -lint` af de fem ændrede sprogfiler bestod.

Syntetiske simulatorbilleder og testoutput ligger uden for Git i
`~/DeveloperBuildData/xDrip/diagnostics/home-visual-polish-20261008/`.
Normal tekst, accessibility3 og mg/dL er visuelt kontrolleret. Infoarkets
NavigationStack gengives i en aktiv simulator-scene, fordi ImageRenderer
ikke kan gengive den indlejrede UIKit-navigation. Den nye brugerflade er
ikke installeret eller verificeret på fysisk iPhone. Ingen hastigheds-,
batteri- eller præcisionsgevinst er målt. Denne lokale validering skete før
versionsændring, commit, push og upload. Den nummererede release og Apples
faktiske status registreres særskilt af releaseproceduren.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4308:start -->
### TestFlight 7.1.1 (4308)

- Kildecommit og tag: `cc7d011867734726e1ece35251b9e57ff726571b` / `testflight-7.1.1-4308`.
- Tests: 1439/1439 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-08T04:40:46.258099+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/174cab62-c83e-49ce-9e71-e3eb75317cf6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4308:end -->


## Målt hovedtrådsarbejde efter 4308 — afgrænset rettelse

8. oktober 2026: Time Profiler på fysisk iPhone 17 Pro Max med installeret
7.1.1 (4308), verificeret bundle og matchende dSYM, registrerede 111
hovedtrådspauser på mindst 250 ms under 181 sekunders måling; medianen var
368 ms og længste interval 2,58 sekunder ved forgrundsaktivering.
`reloadTreatments()` forekom i 82,8 % af hovedtrådssamples. En separat
21-sekunders kontrol uden skærmbilleder viste samme sti. Sporene dokumenterer
arbejde fra generelle UserDefaults-notifikationer gennem behandlingslisten
og påmindelsesafstemning til synkrone metadata-skrivninger, også mens Home
vises. Det er ikke en måling af batteriforbrug eller præcis tryk-til-ark-tid.
Rå spor og skærmbilleder er private og ligger uden for Git.

Rettelsen ændrer kun tre appfiler i behandlingsvisningen: relevante
liste-/kildeindstillinger sammenlignes før genindlæsning; gemte behandlinger
opdaterer listen gennem den eksisterende behandlingsrevision efter afsluttet
commit. Glukose-/statushændelser med uændret revision genindlæser ikke listen.
Eksisterende genindlæsning ved åbning, gemning og sletning bevares.
Påmindelsesmetadata genskrives ikke, hvis den faktiske gemte fil er identisk
og både mappe og fil har korrekt beskyttelse. Ændrede, manglende, beskadigede
eller forkert beskyttede filer bruger fortsat samme atomiske skrivning og
filsynkronisering. Journal og påmindelsestider er uændrede.

Indledende validering: **1.448/1.448 XCTest-tests**, 0 fejl; alle Python-kontroller
(166 unittest-tests) og begge syntetiske Watch-kontroller bestod. Ni nye tests
dækker uændrede defaults, relevante filtre/enheder/kilder/skift, reelle
indsættelser/redigeringer/sletninger med ventende parent-commit samt uændrede
metadata, ny lagerinstans, redigering/sletning og reparation. Første forsøg
fandt en manglende dato i testfixtures; næste fandt inverterede testfiltre og
simulatorens manglende filbeskyttelsesattribut. Disse fixtures blev rettet;
ingen eksisterende test blev fjernet eller svækket. Filernes indhold,
ændringstid og inode testes på rigtig disk, mens simulatorens beskyttelses-
attributter leveres af en isoleret FileManager-testdouble. Fysisk iOS-
filbeskyttelse er ikke nyverificeret af simulatoren.

Endelig lokal testkvittering:
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261008T153321Z-96347/`.
Python: `20261008T153149Z-93762`. Nummereret release kræver som altid egne
friske test-/buildkvitteringer; status registreres af releaseproceduren.

Dosisregler, behandlingslagring/journal, prognose/ML, HealthKit, alarmer,
Watch/Libre og genvejsrettelsen er bevaret. Den tilsluttede telefon blev
kontrolleret læsende som 4308; ingen lokal installation eller CGM-afbrydelse.
Før/efter-responstid og batterigevinst kræver måling efter TestFlight-opdatering.
Reelle filterændringer og gemte importsider kan fortsat udløse en fuld
listegenindlæsning; dette er ikke en generel historik-/databaseomlægning.

## Lokal oprydning efter 4308 — 8. oktober 2026

Arbejdet er udført i `~/Developer/xdripswift` fra `9c7b7ca5` på
`integration/upstream-7.1.1`. Seks afsluttede releases (4288, 4292, 4293,
4296, 4298 og 4299) beholdt ellers gendannelige caches, fordi oprydningen
afviste deres direkte `verify`-link som `Unknown verify root`. Disse links
peger på `verification` under det allerede registrerede eksterne
signeringsoutput. Den snævre rettelse accepterer kun dette direkte mål;
andre mål, ekstra linkled, manglende mål og overlap med beskyttede mapper
afvises. Build-/verify-links kontrolleres igen før og under sletningen.
IPA-indhold, releasekvitteringer, proceskontroller og fælles lås er bevaret.

Den samlede `scripts/local-build.sh python` bestod: 166 unittest-tests,
heraf **48 oprydningstests**, samt begge eksisterende Watch-selvkontroller.
Ni nye regressionstests dækker den tilladte alias, forkerte/brudte mål,
beskyttet overlap, ændrede links før/under sletning, afvigende IPA-indhold
og gentagen oprydning. En første kørsel fandt en forkert forventning i den
nye test af brudte links: den eksisterende kontrol stopper hele oprydningen.
Testen er rettet til at kræve dette stop og bevaret cache; ingen kontrol er
svækket. Testenes hjemmesti er isoleret til deres midlertidige fixture, så de
ikke optæller Mac'ens rigtige centrale buildområde ved hver test.
Endelige logs: `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261008T141411Z-81360/`.
XCTest og simulator-/device-builds er ikke genkørt for denne Python-/docsændring.

Den virkelige tørkørsel `20261008T141609.100851Z` godkendte 26.435.133.440 byte.
`cleanup --apply` afsluttede med **183.645 slettede filer / 26,44 GB**.
Rapporten `build/release-automation/cleanup/20261008T141830.638010Z/report.json`
registrerer alle planlagte filer som slettet, uændret Git før/efter og identiske
fingerprints for alle bevarede releasefiler. Målt fri plads steg 26,46 GB;
umiddelbart efter var cirka 45,05 GB fri. 4308 og seneste tidligere release
4307, IPA, XCArchive/dSYM, XCResult, logs, historiske checkouts og den delte
udviklingscache er bevaret. Buildområderne fylder stadig cirka 55,22 GB;
15-GiB-målet kan ikke nås med de nuværende bevaringsregler. Ingen yderligere
manuel sletning, upload, installation, versionsændring eller ændring af appkode.

Kildekoden ligger uden for Documents/File Provider i den aktive Developer-mappe.
Efter brugerens ændring den 8. oktober er Codex-projektets primære mappe
kontrolleret via appens projektliste som `/Users/donolsen/Developer/xdripswift`.
Git-roden og branchen `integration/upstream-7.1.1` er bekræftet dér; HEAD er
fortsat `9c7b7ca5`, og de lokale oprydningsændringer er bevaret. Historiske
mapper og Git-object-recovery er fortsat bevaret.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4307:start -->
### TestFlight 7.1.1 (4307)

- Kildecommit og tag: `6564788ef90bbcc343aa6dedbe655dff61e2bf1a` / `testflight-7.1.1-4307`.
- Tests: 1431/1431 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-07T16:36:43.026080+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/a77c5e70-44d5-47d6-8a60-be7fbdaaf810).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4307:end -->

## Optimeringer efter 4307 — lokal validering

8. oktober 2026: arbejdet fortsætter fra `8152d265` med `6564788` / 4307 som
reference; de tre relevante kildefiler var uændrede mellem disse commits.
Klokken sammenligner sin formaterede tekst på hovedtråden og publicerer kun
ved ændring. Skjulte minigrafer starter ingen nye indlæsninger; genvisning
bruger den nye synlighedsværdi og eksisterende `forceReset` til at genlæse
hele den relevante historik. Beregnerens `start()` bruger samme annullerbare
task og generation uden inputforsinkelsen; øvrige kald beholder 400 ms.

Den fulde lokale XCTest-kørsel bestod med **1.439/1.439**, 0 fejl og 0 skipped.
Otte nye tests dækker klokke/minutskift og hovedtråd, skjult minigraf og friske
historiske rettelser/sletninger efter genvisning, samt åbning/genåbning,
hurtige input og afvisning af sene svar efter annullering. Alle Python-kontroller,
resultatkontrollen af de otte krævede suiter og begge simulatorbuilds bestod.
De eksisterende genvejs- og prognoseudløbstests er bevaret og bestod.
Glukosealderens separate 15-sekunders opdatering og prognosens tidskontrol er
kodegennemgået og uændrede; ingen ny fysisk timer-/UI-test er udført.

Dosisregler, lagring, HealthKit, alarmer, Watch/Libre og genvejsrettelsen fra
4307 er uændrede. Der er ingen måling af fysisk svartid eller batteriforbrug.
Ved den lokale validering var version/build, commits og tags uændrede;
intet var pushet eller uploadet. En release kræver ny validering efter nummerallokering.
Test- og buildartefakter ligger i de lokale `DeveloperBuildData`-kørselsmapper.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4306:start -->
### TestFlight 7.1.1 (4306)

- Kildecommit og tag: `d5f55dcda7b6be8a63fed293219362075d9b5d88` / `testflight-7.1.1-4306`.
- Tests: 1425/1425 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-07T16:00:14.772909+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/cdf6794c-54e6-4767-9f9b-6f2c742e6aab).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4306:end -->

## Efter 4306: reproduceret gammel skærmtilstand i bolusgenvejen

4306 løste ikke den fysiske forsinkelse. Den tilsluttede iPhones installerede
app blev kontrolleret som `com.GFZ896KN66.xdripswift`, 7.1.1 (4306). Den
7. oktober modtog scenen genvejen kl. 17.13.48,381. Root havde Home og sine
afhængigheder klar; Home loggede alligevel `ready=0`. Arket blev først
anmodet kl. 17.14.15,804 og vist kl. 17.14.15,871. Tiden fra tryk til ark
var dermed cirka 27,5 sekunder. De tidligere angivne korte tider mellem
ark-anmodning og `onAppear` var **ikke** genvejens samlede svartid.

Den konkrete fejl er reproduceret i den rigtige `RootHomeView`:
de gamle enkeltarguments-`onChange`-callbacks ignorerede den nye anmodning
eller genberegnede readiness fra den tidligere views værdier.
[Apple beskriver eksplicit denne capture-adfærd](https://developer.apple.com/documentation/swiftui/view/onchange(of:perform:)).
Det forklarer også, at den gamle log først skrev »reached Home« efter arkets
visning: forbruget af anmodningen kaldte en closure, der stadig så den gamle
UUID. Eksisterende helper-tests med manuelt angivet `isReady` fangede ikke
fejlen.

Rettelsen observerer ét samlet value-snapshot af anmodning, leveringsrevision,
readiness og arkets tilstand og bruger callbackens **nye** snapshot direkte.
Appens aktive tilstand publiceres fra de eksisterende UIKit-notifikationer,
så UIKit/SwiftUI-aktiveringernes rækkefølge ikke kræver en senere Home-refresh.
Der er ingen ny timer eller ventetid. Kilde-, modal-, scene-, natvisnings- og
grafkontroller er bevaret. Beregner, dosisregler, behandlinger, HealthKit,
prognose, Watch/Libre og alarmer er uændrede.

Fire nye hosted SwiftUI-tests bruger den rigtige Home-visning, quick-action-
handler og `PenDoseCalculatorScreen` i et simulatorvindue med in-memory-data.
Alle fire fejlede mod 4306 (14 assertions); efter rettelsen bestod hele suiten
med 1.429/1.429 tests. De dækker varm anmodning, sceneaktivering, frigivelse af
præsentationsblokering samt gentagne tryk og genbrug af et åbent ark, uden at
vente på grafens 15-sekunders timer. To supplerende hosted tests dækker en
anmodning før Home monteres samt lukning uden genåbning eller gemte
behandlinger, efterfulgt af en ny genvejsanmodning. Den endelige `test-all`
bestod med **1.431/1.431 tests, 0 fejl**. Begge simulatorbuilds (iPhone og
Watch) bestod også. Testsuitens tomme chart-fixtures gav SwiftUI-advarslen
`Invalid frame dimension`; det er ikke undersøgt som en fysisk layoutfejl
i denne afgrænsede rettelse. Ingen tests er fjernet eller svækket.

Kontrollen er en lokal kodeverifikation, ikke en releasekvittering.
Python-releasekontroller, nyt Apple-buildnummer, signering og IPA-kontrol
er ikke kørt for denne unummererede rettelse. Ved en ny udgivelse skal den
fulde releaseprocedure køre på det præcise release-checkpoint.

Ved den lokale kontrol var den rettede kode ikke uploadet eller fysisk verificeret. Ingen
lokal installation eller afbrydelse af CGM er udført. Telefonens konkrete
svartid skal måles igen fra ikontryk til synligt ark; simulatorresultatet er
ikke en garanti for en bestemt fysisk svartid. 4306's statuscommit er nu
også pushet efter en midlertidig GitHub-serverfejl; Apple-uploaden var allerede
bekræftet som Internal / Testing.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4305:start -->
### TestFlight 7.1.1 (4305)

- Kildecommit og tag: `295097f551ba8f187907a48cd98e29cfb364d273` / `testflight-7.1.1-4305`.
- Tests: 1423/1423 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-07T13:53:17.626770+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/253edae0-fe07-4683-bdfa-07e94f19bee8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4305:end -->

## Kandidat efter 4305: forsinket bolusgenvej fra app-ikonet

Den fysisk installerede 4305 modtog og kølagde genvejen kl. 16.07.53 den
7. oktober, men Home bad først om beregnerarket kl. 16.08.22: 29,5 sekunder
efter trykket. Arket blev vist 0,05 sekunder efter Homes anmodning. Flere
tidligere tryk havde samme mønster: scene-callback og kølægning, men ingen
øjeblikkelig Home-håndtering. Loggen dokumenterer dermed forsinkelsen mellem
kølagt anmodning og Home, ikke en langsom dosisberegning. 4305-loggen viser
ikke, hvilken af Homes tavse ventetilstande der udløste det første tabte skift.

Kandidaten beholder én ventende anmodningsidentitet, men publicerer en ny
leveringshændelse ved hvert app-ikontryk og ved sceneaktivering. Root og Home
reagerer på hændelsen, også når den ventende identitet er uændret. Kun dataløse
markører for leverings- og præsentationstilstand er tilføjet.
Kildekontrol, Home-knap, beregner, dosisregler og behandlingslagring er uændrede.

Regressionstests dækker gentagne tryk og genaktivering. Eksisterende tests
dækker, at anmodningen først forbruges, når arket faktisk vises.
Lokal `release-test` den 7. oktober bestod med 1.425/1.425 XCTest-tests,
alle Python-kontroller og iPhone-/Watch-simulatorbuilds. Dette er kontrol af
den unummererede kandidat; releaseforløbet skal teste igen efter Apples
buildnummer er valgt.
Den fysiske svartid for denne kandidat er endnu ikke verificeret; der er ikke
lavet direkte installation på telefonen eller en ny TestFlight-udgivelse.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4304:start -->
### TestFlight 7.1.1 (4304)

- Kildecommit og tag: `55cf7b24b7d94d079a5ab64d2e4af1db138366f2` / `testflight-7.1.1-4304`.
- Tests: 1421/1421 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-07T10:44:59.573995+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/5ef91ad3-22d1-455d-8e60-0c094dcf2f9b).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4304:end -->

## Kandidat efter 4304: app-ikonets bolusgenvej

På den tilsluttede iPhone 17 Pro Max med den faktisk installerede 4304 viste en
skærmbilledserie genvejsmenuen kl. 14.37.11 og Home kl. 14.37.12. Beregnerarket
var stadig ikke vist kl. 14.37.58. Home-sidens blå + åbnede derefter samme
beregner straks. Den installerede app var responsiv; dette var ikke en målt
16-sekunders beregningstid. Den eksisterende app-journal viste forgrundsskiftet,
men 4304 loggede ikke genvejsforløbets enkelte trin. Den præcise afvisnings-
eller præsentationshændelse på telefonen er derfor endnu ikke dokumenteret.

Kodegennemgangen fandt en konkret tabt-anmodningsvej: Home kvitterede
genvejsanmodningen, når det bad SwiftUI om at vise arket, før arket faktisk
var fremme. En præsentation under scene- eller modalovergang kunne dermed
mislykkes uden mulighed for genforsøg. Home kunne også modtage anmodningen,
mens en anden fane var valgt. Kandidaten holder anmodningen indtil arkets
`onAppear`, begrænser præsentationen til den valgte Home-fane og venter på,
at både app og scene er aktive. En anmodning, som ikke gav et synligt ark
under forgrundsskiftet, kan forsøges igen, når aktiveringen er fuldført.
Dataløse logmarkører
skelner næste gang mellem scene-callback, kildeafvisning, ark-anmodning og
faktisk visning. Beregnerens dosis- og registreringsregler er uændrede.

De målrettede simulator-suiter bestod med 634/634 tests. Efter den sidste
kodegennemgang bestod den fulde lokale kontrol med 1.423/1.423 XCTest-tests,
projektets Python-kontroller og både iPhone- og Watch-simulatorbuilds. To
SwiftUI-runtimeadvarsler opstod i Nightscout-tests og fandtes også i den
tidligere målrettede kørsel; de er ikke knyttet til genvejsændringen.
Dette er endnu ikke en Apple-nummereret release-kvittering. Den fysiske effekt
af den nye rettelse er **ikke** verificeret. Ingen udviklingsapp blev
installeret direkte på telefonen under undersøgelsen. Release-status
registreres særskilt øverst i dette dokument.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4303:start -->
### TestFlight 7.1.1 (4303)

- Kildecommit og tag: `57a39313f14ddcbe555ff5d7b4e3cee947824954` / `testflight-7.1.1-4303`.
- Tests: 1418/1418 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-07T07:26:36.709363+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/a43124c8-4867-4bc3-adcc-ca62ebb966e8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4303:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4302:start -->
### TestFlight 7.1.1 (4302)

- Kildecommit og tag: `f0a3bd34653dc5c5f0e7d1e21c8064cfecc9f31a` / `testflight-7.1.1-4302`.
- Tests: 1416/1416 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-06T04:30:18.082174+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d3a85d5b-8c65-42a0-be7b-05e5f485e700).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4302:end -->

## Kandidat efter 4302: grafens sammenlagte genindlæsning

Grafkøen springer fortsat mellemliggende visningspositioner over ved hurtig
scrolling, men viderefører nu deres krav om cache-reset og opdatering af
eksisterende data til den nyeste forespørgsel. Ved lukning af grafen ryddes
disse krav sammen med cachen. Det ændrer kun grafens indlæsning; Libre,
Watch, alarmer og behandlingernes lagring er uændrede.

To regressionstests ændrer en behandling i databasen mellem cacheindlæsning
og to køsatte grafopdateringer. De bekræfter, at den sidste visning afspejler
ændringen ved både reset og refresh. Den målrettede graf-suite bestod med
22/22 tests på iPhone-simulator. Den fulde releasekontrol og fysisk
afprøvning på iPhone er endnu ikke gennemført for denne kandidat.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4301:start -->
### TestFlight 7.1.1 (4301)

- Kildecommit og tag: `25c8064aef452a3e724d87c4a881de5a7e34488f` / `testflight-7.1.1-4301`.
- Tests: 1416/1416 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-05T14:56:55.368036+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/fb7c0e80-6fa3-4231-806e-004fee2af915).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4301:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Kandidat efter 4301: Watch-bolus uden for sidekarrusellen

Watch-beregneren er fjernet fra `RootView`'s carousel. Main, AGP og Big Number
viser den samme lille + i urets øverste navigationslinje og åbner den eksisterende
`WatchManualTreatmentsView` som fuldskærmsvisning. X lukker uden at registrere
noget. Et gemt sidevalg fra 4301's tidligere treatments-side (værdi 4) falder
tilbage til Main. Direkte Libre-overtagelse kan fortsat vælge Big Number som
underliggende side; beregnerens fuldskærmsvisning og indtastninger bliver
stående. Beregning, sikkerhed, Watch-kø og telefonens behandlingssti er uændrede.

Projektets lokale Python-kontroller, iPhone- og Watch-simulatorbygning samt en
usigneret iPhoneOS/arm64-build bestod. På Watch-simulatoren blev plusikonet vist på
Main, AGP og Big Number, og en gemt sideværdi 4 blev ved
genstart ændret til Main (0). Skærmbillederne ligger uden for Git under
`/private/tmp/xdrip-watch-nav-20261006-screens/`. Denne Mac har ingen styrbar
Simulator-brugerflade, så et skærmbillede af den åbne beregner og direkte
afprøvning af Crown, lukning samt Libre-overtagelse under indtastning mangler.
Intet er installeret lokalt på brugerens iPhone eller ur. Det præcise
Apple-nummererede release-checkpoint får egne XCTest-, Python- og buildresultater.

<!-- testflight-7.1.1-4300:start -->
### TestFlight 7.1.1 (4300)

- Kildecommit og tag: `5f5a1164fbca2af9c3ec771b34cef8e4be1d4782` / `testflight-7.1.1-4300`.
- Tests: 1396/1396 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-05T12:10:33.644617+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/bf44c7bd-acde-4789-b3fe-067cefd7d547).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4300:end -->

## Kandidat efter 4300: Watch-bolus og basalpåmindelse

App-ikonets eksisterende genvej til bolusberegneren er gennemgået. Den bevarer
en tidlig anmodning til scenen og Home er klar, reagerer på den publicerede
klar-tilstand og bruger ikke Homes 15-sekunders timer. Den åbner samme ark som
Home-knappen og forbruger anmodningen én gang. Der er ikke ændret i genvejens
produktionskode; den fysiske svartid på en iPhone med denne kandidat er endnu
ikke målt.

På uret samler “Bolusberegner” kulhydrat, madtype, bolus, beregning og
bekræftet registrering på én skærm. Beregningen sker kun på telefonen gennem
den eksisterende penberegner og dens profil, behandlingssnapshot,
CGM-baserede COB, sikkerhedskontrol og afrunding. Uret afstemmer ventende
behandlinger og nyere Watch-CGM før et forslag, viser fejlårsagen ved
ufuldstændigt grundlag og lader aldrig et gammelt forslag ændre den indtastede
dosis. Uden telefon kan uret stadig lægge en bekræftet manuel registrering i
sin holdbare Watch-kø; en manglende penprofil tillader kun kulhydratregistrering.
Køen fryser identiteter, tidspunkt og madtype før første levering. Telefonen
bruger den eksisterende PenDoseTreatmentLogger og journal; en gentagelse må
ikke genskabe redigerede eller slettede poster. Gamle Watch-køposter, inklusive
basal, kan fortsat læses. Ny basal registreres på telefonen.

Pen-indstillingerne har en daglig, fra start deaktiveret basalpåmindelse med
lokalt klokkeslæt. Den læser varigt gemte, ikke-slettede basaldoser og springer
en dag over, når en dosis er registreret i de forudgående 12 timer. Den
planlægger 14 dage frem som enkeltstående lokale kalendernotifikationer,
genplanlægger ved relevante ændringer og forgrundsskift, og har én mulig
udsættelse på 30 minutter. Et tryk åbner den eksisterende basalregistrering
med seneste dosis og insulinnavn som kladde; det gemmer intet uden brugerens
Gem. De planlagte notifikationer kræver ikke, at appen kører ved levering,
men horisonten fornyes først, når appen igen åbnes. Planlægning er ikke bevis
for faktisk levering eller lyd/vibration på den fysiske telefon.

Lokal kandidatkontrol efter de målrettede rettelser: 1.416/1.416 XCTest-tests
bestod, herunder de eksisterende Watch-/Libre-suiter. Projektets Python-kontroller
bestod, og både iPhone- og Watch-simulatorbuilds samt en usigneret
iPhoneOS/arm64-build bestod. De præcise release-kontroller køres igen på det
Apple-nummererede checkpoint. Simulatorappen kunne starte på iPhone og Watch,
og deres første skærme blev gemt uden for Git. Denne Mac har ingen Simulator-GUI
eller UI-teststyring, så billeder af beregner, resultat, offline-tilstand,
basalsektion og leveret notifikation kunne ikke tages. Der er ikke installeret
en ny kandidat lokalt på brugerens telefon eller ur; GO UPLOAD omfatter kun den
interne TestFlight-gruppe. Dosisforslag, Watch-levering og basalpåmindelse er
derfor endnu ikke verificeret på de fysiske enheder.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Kandidat efter 4299: hurtigere bolusgenvej fra app-ikonet

En fysisk iPhone viste cirka 16,5 sekunders ventetid fra tryk på app-ikonets
“Bolusberegner” til arket blev vist. Når genvejen kom før Home var klar, blev
anmodningen bevaret, men den kunne ende med først at blive forsøgt igen ved
Homes 15-sekunders opdateringstimer. Home reagerer nu på sin publicerede
klar-tilstand og forgrundsskift og præsenterer samme beregner, straks det er
muligt. Den ventende anmodning forbruges kun én gang; gentagne tryk og et
allerede åbent ark opretter ikke flere ark. Ingen dosis- eller logningsregler
er ændret.

Lokal målrettet validering før release: 630/630 XCTest-tests bestod, inklusive
regressionstest for varm/kold start, ændret klar-tilstand, gentagne tryk og
allerede åbent ark. Xcodes ekstra simulatordiagnostik timeoutede efter testene,
mens selve kørslen sluttede med `TEST SUCCEEDED` og resultatkontrollen bestod.
Det er endnu ikke målt på fysisk iPhone, hvor hurtigt den nye kode åbner arket.
Den præcise release-test og Apple-status registreres særskilt af releaseforløbet.

<!-- testflight-7.1.1-4299:start -->
### TestFlight 7.1.1 (4299)

- Kildecommit og tag: `ba81d7ca63d73d643fef8ad10abe9c7ab4e20c65` / `testflight-7.1.1-4299`.
- Tests: 1391/1391 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-05T10:39:14.516754+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/adaaadfe-5cfa-43f6-b444-b29adf7214bb).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4299:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4298:start -->
### TestFlight 7.1.1 (4298)

- Kildecommit og tag: `a7ce718f36d537d6234ff76d7009b334198c10d3` / `testflight-7.1.1-4298`.
- Tests: 1379/1379 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-05T05:38:24.320687+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d9d0ba64-d8ca-4e1f-b9e0-55ab2498c25d).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4298:end -->

## Kandidat efter 4298: Sundhed-eksport, sletning og bolusgenvej

Den almindelige blodsukkereksport havde to dokumenterede begrænsninger:
`HealthKitManager` kunne blive stående med en tidligere falsk
`healthKitInitialized`, og efterslæbet blev hentet fra de **nyeste** 2016
målinger. Den nye sti genlæser skriveadgang, gennemgår gyldige målinger fra
den ældste ubehandlede i begrænsede batches og flytter først checkpointet
efter HealthKits bekræftede skrivning. Den eksisterende kadence, suppression,
`finalValue`, sync-id og køen for historiske rettelser er bevaret. En fælles
iPhone-forespørgsel beder om læse- og skriveadgang til blodsukker, insulin og
kulhydrater; faktisk skriveadgang kontrolleres særskilt pr. type. Den ændrer
ikke Watch-workout-tilladelsen eller den valgte behandlingskilde.

Sundhed-siden viser nu dialogforventning adskilt fra faktisk skriveadgang,
senest bekræftet skrivning, hele kendte efterslæb, ventende sletninger og
tekniske fejl uden helbredsværdier. En verificeret lokal sletning efterlader
en holdbar tombstone, indtil en eksakt app-ejet Sundhed-kopi med samme type og
sync-id er fjernet. Også tidligere dokumenterede sletninger før kildeskiftet
gennemgås; en ufuldstændig behandlingsliste bruges ikke som sletningsbevis.
App-ikonets første genvej kan åbne den eksisterende Home-bolusberegner, når
den samme lokale kildebetingelse som Home-knappen er opfyldt. En koldstart
bevarer åbningsanmodningen, indtil Home er klar; genvejen logger intet selv.

`HealthKitManager` er uændret mellem 4292 og 4298. Tidsmæssig sammenhæng med
4293 beviser derfor ikke, at 4293 fratog Sundhed-adgang. Den faktiske udløser
på brugerens telefon, HealthKit-dialogen, den installerede bundleidentitet og
Sundheds kilde skal kontrolleres fysisk. Hverken simulator eller en grøn
HealthKit-mocktest beviser en virkelig skrivning, sletning eller levering af
ikon-genvejen på telefonen. Den ældre tekst om efterladte Sundhed-kopier
beskriver den tidligere adfærd; denne kandidat gør fjernelsen automatisk,
men fysisk endnu uverificeret. Endelig test- og udgivelsesstatus tilføjes
først fra det præcise release-checkpoint.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4297:start -->
### TestFlight 7.1.1 (4297)

- Kildecommit og tag: `eee1bb5148053189cddc979b32165007560f323b` / `testflight-7.1.1-4297`.
- Tests: 1348/1348 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-04T19:40:21.978758+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/fa3c9881-9c66-4499-bdf7-1548a772ba00).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4297:end -->

## Combined candidate after 4297: ML history, model transition and pen calculator

The installed 4297 app was checked read-only on the paired iPhone. Its saved
treatment cutover is valid, records mySugr for both former sources, and disables
ongoing Health import as intended. The training path nevertheless requested
Health read access only for glucose; it omitted insulin delivery and dietary
carbohydrates. The candidate requests all three read-only when training starts,
independent of ongoing import. It traces raw HealthKit therapy rows before any
app filter, source IDs and exact match, cutover/validation/dedup exclusions,
and query failures separately from empty responses. The loader keeps selected
Health treatments before the saved cutoff and confirmed local treatments from
it, with separate source evidence across the cutoff. A test database and mocked
real query adapter exercise that path. The actual cause of zero therapy rows on
this iPhone is not yet proven; the next physical training attempt must show the
new raw counts and source match, and 60 usable days are not promised.

A prior self-checked six-model package may stay active across a clean local
logging transition only when its real files, full non-source context and former
source IDs pass the same compatibility decision used by inference and Settings.
Its original metadata remain intact. The transition model is checked
prospectively on paired +60-minute results over seven usable days after the
cutoff and disabled durably for that model/cutoff if worse than the engine.
Insufficient paired evidence remains pending; it is not a successful check.
Normal retraining and self-check thresholds are unchanged.

After a valid cutover, Apple Health settings hide the retired import switches,
pickers, status rows and English footer, while retaining Health write settings
and showing the stored date and prior source(s) in Danish. Home adds a 44-point
accessibility target opening the existing pen calculator only when local source
ownership is valid. The calculator alone can use a conservative CGM-estimated
COB bounded above by curve COB; it falls back to the original curve input when
historical glucose, treatments or profile information is insufficient. Home
COB, the forecast/ML inputs, alarms, Libre/Watch and Nightscout are unchanged.
This is a model-based estimate, not a measurement of actual carbohydrate
absorption or evidence of clinical dosing accuracy.

Local candidate validation: 1,379/1,379 XCTest tests passed after two
asynchronous HealthKit **test-fixture** races were stabilized; all project
Python controls and both iPhone/Watch simulator builds passed. An unsigned
iPhoneOS build produced an arm64 executable and compiled the Create ML path.
One current-build Home screenshot with a synthetic local-source cutoff shows
the blue calculator shortcut; the synthetic preference was removed afterward.
The other requested simulator screenshots could not be reached on this Mac:
this Xcode installation has no Simulator GUI or UI-test target, and the empty
simulator cannot produce a completed ML or pen calculation. No screenshots or
health data were added to Git. The release checkpoint must re-run validation
on the exact Apple-numbered source tree; its results and Apple status belong in
the block created by the release procedure. Simulator tests cannot prove that
historical HealthKit rows are readable on this iPhone, that an actual model
remains clinically suitable, or that a calculated bolus is safe. A fresh
on-device history run and observation of the calculator are still required
after the candidate becomes available.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4296:start -->
### TestFlight 7.1.1 (4296)

- Kildecommit og tag: `323c50d74832e6159d8f896ea790498d6fe2b2b7` / `testflight-7.1.1-4296`.
- Tests: 1346/1346 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-04T17:32:17.418781+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/c164fc2d-75c4-4c2e-850e-ee998edd7d8e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4296:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4295:start -->
### TestFlight 7.1.1 (4295)

- Kildecommit og tag: `419ed1ba89259dd8edc725667582d2b6145a76d0` / `testflight-7.1.1-4295`.
- Tests: 1327/1327 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-04T14:17:58.015428+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f413893b-3052-4645-88b8-7e97ea402728).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4295:end -->

## Build 4296 — penberegner og måltidsplaner

Beregnerens skærm samler kulhydrat, madtype, spisetid og en eksplicit kopierbar
insulinanbefaling. Regnestykket vises fra ét fast beregningssnapshot i ⓘ.
Log registrerer de faktisk indtastede mængder uafhængigt af nye CGM-målinger
og ændret IOB/COB; insulin uden et aktuelt kontrolleret forslag kræver særskilt
bekræftelse. Den eksisterende journal og idempotens beskytter mod dobbelt
registrering, og lagringen kontrollerer pen-trin og maksimum igen. Den
eksisterende dosisformel og dens sikkerhedsgrænser er uændrede, bortset fra
de udtrykkeligt ønskede planlagte nye kulhydrater, 🍕-deling på planer og
eksplicit valg af konkret CGM-værdi uden trend.

Planlagte måltider har nu stabile lokale koblinger og engangsnotifikationer
for spisetid, eventuel opfølgning og senere 🍕-revurdering. Bekræftelse kræver
faktisk spisetid; annullering bevarer en allerede registreret bolus. En
fejlet påmindelse ændrer ikke en verificeret behandlingsregistrering.
Automatiske beregninger ændrer aldrig de indtastede mængder. Manuel
glukose eller eksplicit valgt CGM uden trend ændrer ikke sensorhistorik,
prognosemotor, alarmer eller ML.

Det præcise 4296-checkpoint bestod 1.346/1.346 XCTest-tests, 157 Python-tests,
54 syntetiske Watch-kontroller og begge simulatorbuilds. Et separat usigneret
iPhoneOS-build bestod og frembragte et arm64-program. Den signerede IPA og alle
fem bundles blev verificeret før upload. Simulatorbilleder af tom beregner,
🍕-måltid, planlagt måltid, manuel værdi uden trend og åbent tastatur ligger
uden for Git. Simulatoren havde ikke komplette CGM- og behandlingsdata, så en
gyldig sikkerhedsadvarsel, tilstanden med manglende trend fra CGM og det aktive
ⓘ-ark kunne ikke fotograferes der. Koden er ikke verificeret på en fysisk
iPhone eller et ur; faktisk notifikationslevering og brug i hverdagen kan ikke
udledes af simulatortests. Ingen klinisk præcision eller sikker dosis er
dokumenteret.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4294:start -->
### TestFlight 7.1.1 (4294)

- Kildecommit og tag: `7d2ea25deae51c8d64b61393ca8121e36f67ff62` / `testflight-7.1.1-4294`.
- Tests: 1255/1255 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-04T06:44:07.996612+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/275ac1b4-b07d-449a-a0df-638dae6632d3).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4294:end -->

## Trin A efter 4294 — fair prognosemåling (lokalt, ikke udgivet)

Selvtjekket måler nu motor, ML og uændret glukose på præcis samme C-ankre
for hver af +30/+60/+120 minutter. Det viser antal, referenceperiode,
MAE, signeret fejl (prognose minus faktisk) og ML's forskel mod uændret
glukose. Den eksisterende regel for, om en ML-model må aktiveres, er
uændret. En afsluttet selvtjekkørsel kan deles som lokal CSV med én række
pr. anker, også når modellen afvises. Rækkerne indeholder kilde- og
indstillingskontekst, motor-/ML-/faktiske værdier, IOB/COB og summer af
behandlingerne i motorens vindue. Filen sendes kun ved brugerens egen
handling og gemmes ikke i Git.

Replay og live bruger samme event-time-filter før motoren. Syntetiske
tests dækker desuden kildevalg og dubletter med fælles oprindelses-id.
Den historiske loader vælger bevidst direkte Sundhed-behandlinger fra de
valgte kilder, mens live-målingen bruger importerede Core Data-poster med
lokal/ekstern oprindelsesprioritet. Paritet i den syntetiske motortest
beviser derfor ikke kildeparitet på brugerens faktiske telefon. Historiske
Sundhedsværdier og den aktuelle Core Data-visning kan også være forskellige,
og historisk tidspunkt for import af behandlinger er ofte ukendt.
Den oplyste forskel mellem brugerens eksterne replay og
selvtjekkets MAE er derfor **ikke forklaret** uden de enkelte replayrækker.
Der er ikke ændret dosering, alarmer, Bluetooth eller glukoselagring.

Første lokale A-validering: `scripts/local-build.sh test-all` bestod
**1.259/1.259 XCTest-tests**, nul fejl, med resultater i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T110830Z-1974/`.
Efter denne test bestod `scripts/local-build.sh release-test` med
**1.259/1.259 XCTest-tests**, projektets Python-kontroller og begge
simulatorbuilds i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T111118Z-2389/`.
En efterfølgende fail-safe-rettelse beskytter CSV ved fejlet filskrivning.
Den endelige A-kode bestod derefter **1.260/1.260 XCTest-tests**, Python-
kontroller og begge simulatorbuilds i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T112226Z-5773/`.
Fysisk iPhone/Watch er ikke kontrolleret for denne kandidat. Intet blev
uploadet i trin A.

## Trin B efter 4294 — lokal behandling som primær kilde (lokalt, ikke udgivet)

Den eksisterende Treatment-fane kan gemme bekræftede lokale insulin- og
kulhydratposter med madtype, varighed og kendt oprettelses-/ændringstid.
Planlagte måltider forbliver ubekræftede, indtil brugeren markerer dem spist;
de indgår ikke i faktisk COB, ML eller advarsler. Det eksplicitte kildeskift
afslutter først den valgte Sundhed-import, bevarer ældre mySugr-poster efter
deres hændelsestid og bruger lokal logning fra skiftet. Lokale poster skrives
til Sundhed via stabilt sync-id/version uden at miste posten ved skrivefejl.
Sundhed-kopien af en senere slettet post fjernes ikke automatisk; se
`docs/HEALTHKIT-THERAPY-IMPORT.md`.

Trin B bestod **1.287/1.287 XCTest-tests**, Python-kontroller og iPhone-/
Watch-simulatorbuilds i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T122918Z-21209/`.
Denne kvittering gælder B før tilføjelsen af doserings- og alarmkoden i C.
Ingen fysisk enhed eller klinisk effekt er verificeret. Intet blev uploadet
i trin B.

## Trin C efter 4294 — bolusforslag og “Lavt om lidt” (release-kandidat)

Den lokale penberegner viser formelens led særskilt og kræver, at brugeren
bekræfter sin forudfyldte doseringsprofil. Den læser et nyt, sammenhængende
glukose- og behandlingssnapshot ved beregning og igen før registrering. Ukendt
eller ufuldstændigt IOB/COB-grundlag giver “Kan ikke beregne”. Den separate
motorprognose kan blokere et insulin-forslag ved beregnet glukose under
3,0 mmol/L; når prognosen ikke kan beregnes, vises en tydelig advarsel om det.
Appen giver kun forslag og registrerer brugerens faktisk tagne insulin.
En ubekræftet måltidsplan tæller ikke som spist. Den nye, valgfri
“Lavt om lidt”-advarsel beregnes ved nye iPhone-målinger, uafhængigt af
Home-visningen; dens journal skelner mellem anmodet notifikation og ukendt
faktisk levering. De eksisterende Libre-/Bluetooth- og Watch-forløb er ikke
ændret i denne kandidat.

Lagring af lokale insulin-/kulhydratposter er beskyttet af en holdbar
operationsmarkør. Hvis en gemning, redigering eller sletning ikke kan
bekræftes i det permanente lager, blokeres ny doseringsregistrering, indtil
brugeren efter genstart har kontrolleret historikken. En senere Core Data-
gemning må dermed ikke lydløst gøre en tidligere fejlet ændring gældende.
Sundhed-kopier slettes ikke automatisk ved lokal sletning; se
`docs/HEALTHKIT-THERAPY-IMPORT.md`.

Den endelige lokale C-kode bestod **1.327/1.327 XCTest-tests**, projektets
Python-kontroller og både iPhone- og Watch-simulatorbuilds i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T134340Z-33896/`.
En særskilt usigneret iPhoneOS-build bestod og producerede en arm64-app;
Create ML-træningsstien, bolusberegneren og alarmkoden blev kompileret.
Den oprindelige hardwarekommando tvang iPhone-SDK på Watch-undermålet og
fejlede; gentagelsen med korrekt platformvalg bestod. Ingen fysisk iPhone
eller Watch er testet for denne kandidat. Den oplyste forskel mellem
eksternt replay og appens selvtjek er fortsat uafklaret uden replayrækker;
hverken prognosepræcision, dosisforslagenes kliniske egnethed eller faktisk
modtagelse af advarsler er verificeret på brugerens enheder.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4293:start -->
### TestFlight 7.1.1 (4293)

- Kildecommit og tag: `7d9e07351379fb42e86761d286e72fd3612831cb` / `testflight-7.1.1-4293`.
- Tests: 1246/1246 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-04T05:25:56.832657+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/1d692d7e-8edc-4fdc-9d49-0c06f8624b0e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4293:end -->

## Build 4294 — træningsperioder og årsagsdiagnostik

På brugerens iPhone viste 4293 **330 brugbare dage** og **31.699 eksempler
ved hver af +30/+60/+120 minutter**, men afviste træningen med den generiske
`forecast.mlNotEnoughHistory`-tekst. Den konkrete gate kan ikke fastslås fra
denne tekst alene. De faste kalenderperioder i 4293 kunne efter den oplyste
Sundhed-eksport efterlade kalibreringen med for få brugbare dage; det er en
hypotese, indtil den nye status er set på iPhone.

Rettelsen i 4294 vælger C som de seneste 14 **brugbare** dage med komplette
ankre for alle tre horisonter, B som de foregående 14 brugbare dage og A som
ældre ankre. Kronologien og målbufferen på horisont plus to minutter bevares
ved periode- og walk-forward-grænser. Det seneste C-anker skal være højst
48 timer gammelt, og B+C må spænde højst 60 kalenderdage. Kravene på
60 brugbare dage samlet, A: 30 dage/300 rækker pr. horisont, B og C:
ti dage/100 rækker pr. horisont, samt walk-forward- og kalibreringsminimum
er ikke sænket. En afvisning skal nu vise fase, horisont, eventuelt fold,
datointerval og faktiske/krævede tal i stedet for én fælles fejltekst.

Alle gyldige xDrip-Sundhedsværdier på præcis samme tidspunkt sammenlignes
på tværs af de fastlåste kilder. Er spændet over 3,6 mg/dL, kasseres
tidspunktet for alle; ellers samles kopier til medianen **inden for hver
kilde**, hvorefter det eksisterende kildevalg og segmentbrud gælder.
Indstillinger skelner brugbare dage fra Sundhed og apphistorik og
viser antal sammenlagte og konfliktkasserede tidspunkter. De rensede
Sundhedsværdier sammenlignes med overlappende Core Data-`finalValue`;
antal samt median og 95-percentil af absolut forskel er diagnostik, ikke
ændringer af målinger. Årsagen til eventuelle forskelle kan ikke fastslås
uden de faktiske data. Den ændrede datadannelse har fået ny kompatibilitetsversion,
så ældre modeller og checkpoints ikke bruges. Modellerne, som består
kalibrering og selvtjek, aktiveres uden efterfølgende gen-træning.

**Lokal validering bestod 4. oktober 2026.** Hele XCTest-suiten: 1.255/1.255
bestået; projektets Python-kontroller: bestået; iPhone- og Watch-simulatorbuilds:
bestået. En særskilt usigneret iPhoneOS-build bestod og producerede en arm64-app;
Create ML-træningsfilerne blev kompileret i den. Første fulde gennemløb havde
én fejl i en ny testopstilling; den blev rettet, og hele suiten bestod ved
ny kørsel. Der er endnu ingen dokumenteret træningskørsel på den fysiske
iPhone og ingen påvist forbedring af prognosepræcision. Release-processen
gentog 1.255/1.255 tests og begge simulatorbuilds på det præcise 4294-checkpoint;
Apple har bekræftet buildet som Internal / Testing i Ole Internal.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4292:start -->
### TestFlight 7.1.1 (4292)

- Kildecommit og tag: `aa3a9ffaa2c13bfb6eb365585980bcf04673497e` / `testflight-7.1.1-4292`.
- Tests: 1230/1230 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T23:33:35.954262+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/f74c6b02-7c8d-4055-aba9-adb95cd6a93e).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4292:end -->

## Rettelser i 4293 — 4. oktober 2026

Home bevarer nu et tidligere komplet, valideret behandlingssnapshot under en
rutinemæssig Sundhed-genlæsning af de samme, friske kilder i højst 30 sekunder.
IOB/COB fortsætter med at ældes normalt. Delvise importsider offentliggøres
ikke som et nyt komplet datasæt; insulin og kulhydrat skal begge være afsluttet
og gemt, før de nye behandlingsværdier og kurver kan skifte samlet. Uændrede
behandlinger udløser ikke et kunstigt tomt mellemtrin. Første import,
kildeskift, fejl, tvetydighed, for gammel synkronisering, mislykket gemning og
udløbet fastholdelse bruger fortsat utilgængelig-tilstand. Den tidligere
to-sekunders undtagelse for prognosevisning er fjernet. En prognose tegnes
kun, når dens inputgeneration og reference passer til den aktuelle grafhale;
nye glukosemålinger og alarmer venter ikke på Sundhed-importen.

Personlig ML-træning kan læse op til 365 dages xDrip-glukose direkte fra
Sundhed og bolus/kulhydrater fra de allerede valgte importkilder, udelukkende
i hukommelsen. Første træning kan bede om **læseadgang til blodsukker**;
HealthKit oplyser ikke, om denne læseadgang blev givet. Tomme svar behandles
som ukendt dækning og kan kun erstattes af appens egen historik, hvor hele
behandlingsvinduet er dokumenteret. Glukose opdeles i deterministiske
replaysegmenter ved kildeskift og huller. Basal og uklassificeret insulin
bliver ikke bolusinput. Gamle modelpakker og træningscheckpoints er gjort
inkompatible med den rettede datadannelse. Indstillinger viser dansk fase,
reelt afsluttede træningstrin, brugbare dage/eksempler og selvtjekresultat.
Motorens beregning, Bluetooth, Watch, alarmer, Nightscout og gemte
glukose-/behandlingsdata er uændrede.

Lokal validering på den endelige produktkode: **1.246/1.246 XCTest-tests
bestået**, nul fejl, i `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T045600Z-56919/`.
Projektets Python-kontroller bestod i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T045639Z-57032/`.
Både iPhone- og Watch-simulatorbuilds bestod efter sidste produktrettelse i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261004T045731Z-59297/`.
De to forudgående fejlede XCTest-kørsler er bevaret: først en fejl i et nyt
testkalds argumentrækkefølge, derefter en reel kanttilstand for et forældet
Sundhed-synkroniseringstidspunkt, som nu er rettet. Den uafhængige
kodegennemgang fandt ingen resterende blokerende kildefejl.

Den parrede iPhone kunne ikke læses via CoreDevice på netværket under denne
kontrol, så hverken den visuelle effekt, den første Sundhed-tilladelsesdialog,
træning eller prognosens faktiske præcision er verificeret fysisk. De beståede
softwaretests dokumenterer ikke en personlig præcisionsforbedring. Den præcise
taggede 4293-kilde bestod igen 1.246/1.246 XCTest-tests, Python-kontroller og
begge simulatorbuilds i releaseprocessen. Den verificerede IPA blev uploadet,
og Apple bekræftede Internal / Testing for den eksisterende Ole Internal-gruppe.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Lokal personlig ML-prognose efter 4291 — før udgivelse

Den eksisterende prognosemotor forbliver uændret og er altid fallback.
Den lokale kandidat træner på iPhone seks Create ML-modeller: korrektion og
forventet fejl ved +30, +60 og +120 minutter. Retrospektiv genberegning bruger
samme motor og featurefunktion som visningen, ti minutters afstand mellem
træningsankre samt kronologisk adskilt træning, kalibrering og selvtjek.
De sidste 28 kalenderdage frem til seneste brugbare dag deles i 14 dage til
kalibrering og 14 dage til selvtjek; de behøver ikke alle være brugbare.
Der kræves samlet mindst 60 kalenderdage med brugbare eksempler på alle tre
horisonter. For hver horisont kræver træningsperioden mindst 30 brugbare dage
og 300 eksempler; kalibrering og selvtjek kræver hver mindst 10 brugbare dage
og 100 eksempler.
En kandidat må kun aktiveres, hvis den samlede viste kurve forbedrer MAE mod
motoren ved alle tre horisonter og ikke forværrer en gyldigt sammenlignelig
aktiv model. Den aktiveres først efter fuld modelpakke er genindlæst og
kontrolleret. Træning afbrydes, når appen forlades. Modellen bindes til
behandlingskilde og indstillinger; ugyldige eller ukomplette prognoser
falder tilbage til motoren.
Midlertidige Create ML-checkpoints beskyttes og udelades fra backup, og
afbrudte sessioner fjernes ved næste start. Kun den aktive model og én
verificeret tidligere model beholdes; ukendte mapper bevares.

Historiske behandlingers import-/registreringstid og tidligere indstillinger
kan ikke altid bevises. Selvtjekket markeres derfor retrospektivt og kan ikke
dokumentere fremtidig personlig præcision. Usikkerhedsbåndets 80 %-mål gælder
kun de kalibrerede +30/+60/+120-punkter, ikke hele kurven. Der er ikke indført
nye HealthKit-tilladelser eller ændret Bluetooth, Watch, alarmer, målinger,
Nightscout eller kildeprioritet. Ingen trænede modeller eller helbredsdata
skal i Git.

Validering på den endelige lokale kilde 3. oktober 2026:
`scripts/local-build.sh release-test` bestod med **1.227/1.227 XCTest-tests**,
nul fejl og nul skipped, alle Python-kontroller samt iPhone- og Watch-
simulatorbuilds. En separat usigneret iPhoneOS-arm64-build kompilerede
Create ML-stien og bestod. Testkvittering og xcresult findes i
`~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261003T214314Z-23236/`.
Den sidste iPhoneOS-kontrol er logget i
`/tmp/xdrip-ml-final-device-build.log`. `git diff --check` og
Xcode-projektets plist-kontrol bestod. Der er ikke trænet en model på
brugerens faktiske iPhone eller målt dens fremtidige præcision; denne
softwarevalidering dokumenterer hverken forbedret patientpræcision eller
bånddækning i drift. Ingen version er ændret, og intet er uploadet eller
installeret på tidspunktet for denne kontrol. Brugeren godkendte intern TestFlight-upload 4. oktober 2026; release-validering skal fortsat bestås.

---

<!-- testflight-7.1.1-4291:start -->
### TestFlight 7.1.1 (4291)

- Kildecommit og tag: `f8e8023a26c2d047e963d486703806c7eb73e633` / `testflight-7.1.1-4291`.
- Tests: 1210/1210 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T19:54:54.639567+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/48d122a0-ffa3-417a-86d6-3813d15c4162).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4291:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Lokal rettelse efter 4290 — prognose og kurver ved genåbning

3. oktober 2026: den installerede iPhone-version blev kontrolleret trådløst og
bekræftet som 7.1.1 (4290). Den bevarede prognoselog viste et utilgængeligt
resultat og et gyldigt resultat på samme målereference 504 ms senere.
App-startposter placerer dette ved opstart; det er ikke en optagelse af alle
visningsframes ved almindeligt skift mellem apps. Rådata opbevares privat,
uden for Git.

Kodegennemgangen fandt to mekanismer: en genindlæsning fra Sundhed kunne
ugyldiggøre prognosens visning uden ændrede behandlinger, og midlertidigt
manglende kurver kunne ændre fælles akse-/IOB-/COB-skalering. Den lokale rettelse:

- Skelner mellem en genindlæsningsanmodning og faktiske ændringer af input.
  Kun en identificeret genindlæsning af tidligere komplette Sundhedsdata kan
  bevare en allerede beregnet, dateret prognose i højst to sekunder, mærket
  »Opdaterer…« uden numeriske +30/+60/+120-oversigter. Gentagne anmodninger
  forlænger ikke fristen, og tilstanden logges ikke som en gyldig beregning.
- Afviser fortsat gamle resultater ved ændrede behandlinger, indstillinger,
  kilde, sensor eller referenceværdi, fejlede/ukendte input og ventende gemning.
  Et importbarns gemning er også beskyttet frem til den endelige databasecommit.
  En ældre databasecommit kan ikke kvittere for nyere, stadig ventende ændringer.
- Bevarer kun aksegrænser og fælles kurveskalering under genindlæsning af
  livegrafen. Usikre behandlingspunkter bliver ikke beholdt som aktuelle data.
  Skift af visning, periode, indstillinger eller eksplicit nulstilling samt
  udløb af referencepunktet fra det synlige interval nulstiller geometrien.

Validering på den lokale ændring oven på `cc5e9f4f`:

- `scripts/local-build.sh release-test`: exit 0.
- **1.210/1.210 XCTest-tests bestået**, nul fejl og nul skipped, herunder 18 nye
  regressionstests for genindlæsning, inputidentitet, importgemning og geometri.
- Alle Python-kontroller bestod; iPhone- og Watch-simulatorbuilds bestod.
- Hashkontrol af 196 beskyttede kilde-/testfiler bestod uden ændringer.
  Prognosemotorens matematik, alarmer, Bluetooth, sensorejerskab og
  workout-runtime er uændrede. Importvalg og importadfærd er uændrede;
  den nye importmetadata bruges kun til prognosens præsentationskontrol.
- Uafhængig slutgennemgang fandt ingen resterende blokerende fejl.
  `git diff --check` bestod. Testmateriale og manifest for den lokale ændrede
  kode ligger i
  `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261003T193818Z-90863/`,
  inklusive `results/AllTests.xcresult`, `results/stability-summary.json` og
  `results/foreground-reentry-source-manifest.json`.

Fysisk kontrol af den rettede visning på iPhone mangler stadig. Der er ikke
udført upload, direkte enhedsinstallation eller ændring af versionsnummer,
release-status eller releaseartefakter. Dette er en lokal, uudgivet kandidat.
Det tidligere rapporterede tomme Watch-komplikationsfelt er fortsat særskilt
og indgår ikke i denne rettelse.

---

<!-- testflight-7.1.1-4290:start -->
### TestFlight 7.1.1 (4290)

- Kildecommit og tag: `76aa814116ff19464767ae8b0768b8782b9da567` / `testflight-7.1.1-4290`.
- Tests: 1192/1192 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T18:32:59.282963+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/a50d4538-18e6-4a56-9ba4-2eb3c7fc806a).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4290:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4289:start -->
### TestFlight 7.1.1 (4289)

- Kildecommit og tag: `e03747b6a7dd569bf5d6a035fb4cc761d714e379` / `testflight-7.1.1-4289`.
- Tests: 1182/1182 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T17:33:00.825514+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/acffa794-d07b-459a-928d-3aac2eaa35d6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4289:end -->

## Godkendt udgivelse af de to lokale visningsrettelser

3. oktober 2026: brugerens “indtil videre så upload” godkender intern
TestFlight-udgivelse af rettelserne til grafens prognosebredde og Watch-appens
modtagelsesprik beskrevet nedenfor. Releaseprocessen vælger næste ledige
buildnummer hos Apple og gentager hele valideringen på det præcise release-træ.
De lokale testtal nedenfor er forudgående testmateriale; endelig Apple-status
og tests registreres i releaseafsnittet efter gennemført udgivelse.

Det tomme xDrip-felt på urskiven er fortsat et åbent, særskilt problem.
Watch-systemdiagnosen fra 20.04 blev læst via iPhone og viste både en ældre
xDrip-komplikation og vores aktuelle på samme urskive. Den dokumenterer ikke
årsagen til det tomme felt eller et nedbrud i vores komplikation. Brugeren
ønsker at udskyde denne undersøgelse. Der indgår ingen komplikationsrettelse,
ændring af Bluetooth, alarmer, sensorejerskab, workout-runtime eller
behandlings-/prognoseberegning i denne udgivelse. Ingen direkte installation
på brugerens enheder; TestFlight er installationsvejen.

## Lokal Watch-visningsrettelse efter 4289 — modtagelsesprik

3. oktober 2026: prikken ved målingens alder er en aktivitetsindikator, som
historisk lyser grønt i 0,5 sekunder ved datamodtagelse; den er ikke et
vedvarende signal om Bluetooth-rækkevidde eller friske sensorværdier.
Kodegennemgangen fandt, at kun den gamle `didReceiveMessage`-variant uden
replyHandler tændte grønt. Den fælles refresh-modtagelse satte indikatoren grå,
så moderne kvitterede pushes og svar på urets anmodninger ikke viste blinket.
Fejlvejen fandtes før 4289 og skyldes ikke de nye basal-/prognosefunktioner.

iPhonens aktivitetslog blev læst trådløst; den havde nye Watch 4289-hændelser
med højst ét sekund mellem Watch-tid og telefonens modtagelse i det seneste
udsnit. Det dokumenterer Watch→iPhone-trafik, ikke hvert iPhone→Watch-svar eller
prikkens rendering. Den lokale eksport af hele Watch-journalen var ældre og
bruges ikke som bevis for urets aktuelle modtagelser.

Rettelsen knytter det grønne 0,5-sekunders blink til den fælles, validerede
`received`-hændelse. Afviste payloads og behandlings-/målekvitteringer tænder
ikke alene grønt. Ældre forsinkede nulstillinger kan ikke slukke et nyere blink
eller en nyere ventende anmodning. Orange under afventning og grå i hvile
bevares. Dette er kun præsentation; leveringsprotokol, genopkobling,
sensorejerskab, runtime, alarmer og behandlinger ændres ikke. Der tilføjes
ingen polling eller keepalive. iPhone-grafrettelsen nedenfor bevares.

Validering af begge lokale visningsrettelser, 3. oktober 2026:

- `scripts/local-build.sh release-test` afsluttede med exit 0.
- **1.192/1.192 XCTest-tests bestod**, nul fejl/skipped, inklusive otte nye
  tests for validerede/afviste modtagelser, ældre og kvitterede leveringsveje,
  uændrede korrelerede svar, udløb og overlappende indikatoropdateringer.
- Alle Python-kontroller og både iPhone- og Watch-simulatorbuilds bestod.
- Uafhængig diff-gennemgang fandt ingen ændring af transport-/kvitteringslogik.
  `git diff --check` bestod. Den tidligere grafrettelses kodehash er bevaret.
- Testmateriale:
  `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261003T175751Z-69579/`,
  inklusive `results/AllTests.xcresult`, `results/stability-summary.json` og
  `results/combined-visual-fixes-source-manifest.json` for den lokale ændrede
  kode oven på `fa3aaf23`.

Fysisk bekræftelse af blinket afventer en særskilt autoriseret udgivelse.
Ingen upload, enhedsinstallation, versions- eller release-statusændring.

---

## Lokal visningsrettelse efter 4289 — stabil prognosebredde

3. oktober 2026: iPhone blev læst trådløst med Apples devicectl og bekræftet
på 7.1.1 (4289). Den lokale prognoselog viste fem `dataUnavailable`-poster;
fire blev efterfulgt af en gyldig prognose på samme målereference efter
219–511 ms. Den femte reference havde allerede en gyldig bevaret post, så
loggens første-gyldige-deduplikering kan ikke afgøre dens senere restitution.
Aktivitetsloggen viste ti fortløbende sensormålinger i det undersøgte interval,
med højst 61 sekunder mellem målingerne. Rådata ligger privat uden for Git.
Dette dokumenterer korte inputpauser; der er ikke optaget skærmbilleder af
hver render-frame på telefonen.

Kodefund: Home koblede hele grafens fremtidige tidsområde til tilstedeværelsen
af prognosepunkter. En midlertidigt skjult prognose trak derfor tidsaksen ind
og ud for både glukose, behandlinger og IOB/COB. Rettelsen reserverer det valgte
60/120-minutters område under genindlæsning, også når resultatet er utilgængeligt.
Fra, historik, natvisning og kompakte grafer bevarer deres eksisterende område.
Gyldighedskontrollerne er uændrede; der vises ingen gammel prognose hen over
ukendte eller ændrede behandlingsdata.

Ændringerne er begrænset til grafvisning, regressionstests og dokumentation.
Prognosemotor, logformat, HealthKit-import, alarmer, Bluetooth, Watch-runtime,
ejerskab og levering er uændrede. Buildnummer og release-status ændres ikke.
Ingen upload eller direkte installation er foretaget for denne rettelse.

Validering af denne lokale rettelse, 3. oktober 2026:

- `scripts/local-build.sh release-test` afsluttede med exit 0.
- **1.184/1.184 XCTest-tests bestod**, nul fejl/skipped, herunder to nye
  regressionstests for stabilt tidsområde ved 60/120 minutter og ved
  indlæsning → gyldig → utilgængelig → gyldig prognose.
- Alle Python-kontroller samt iPhone- og Watch-simulatorbuilds bestod.
- `git diff --check` bestod. Kodeændringen omfatter kun `GlucoseChartView.swift`,
  `RootHomeChartViews.swift` og den eksisterende `RootHomeInteractionTests.swift`.
- Kvittering og logs:
  `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261003T174636Z-66258/`.
  `results/forecast-reentry-source-manifest.json` knytter testen til den lokale
  kode oven på `fa3aaf23`; HEAD alene indeholder endnu ikke rettelsen.

Fysisk kontrol af grafen ved gentagne appskift afventer en særskilt godkendt
udgivelse. Den korte skjulning af estimatet under reel inputkontrol kan fortsat
forekomme; hele grafen skal ikke længere ændre vandret skala af den grund.

---

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Lokal kandidat efter 4288: prognose, basalregistrering og måling af præcision

Denne kandidat fortsætter `integration/upstream-7.1.1` fra
`bbfc66803033dd2e063954d3dd277ba0d7a6b1c7`. Rettelserne fra 4287 og 4288
bevares; 4286 er kun sammenligningsgrundlag. Appversion/buildnummer og
release-state var uændrede under implementeringen. Brugerens efterfølgende
“Upload” den 3. oktober 2026 godkender nu intern TestFlight-udgivelse af denne
kandidat. Den eksisterende releaseproces vælger nummeret fra Apple og tester
det præcise release-træ igen. Faktisk Apple-status fremgår af releaseafsnittet,
når processen er gennemført; der foretages ingen direkte enhedsinstallation.

Ændringer:

- `GlucoseForecastEngine.swift`: eksplicit nul korrektionsbidrag, fortsat
  beregning af correctionRate, uændret 15-minutters regression og særskilt
  10-minutters momentumaftrapning. Akkumuleret residual bevares derefter;
  behandlingseffekter og 60/120-minutters horisont fortsætter. Delt, versionssat
  konfiguration bruges af motor og log. Personlige indstillinger er uændrede.
- `LibreWatchDirectSession.swift`, `WatchManager.swift`, Watch
  `WatchStateModel.swift` og `RootView.swift`: særskilt basalregistrering som
  `BasalInjection`, hele positive enheder op til den eksisterende 200 U-grænse,
  tydelig bolus/basal-bekræftelse og holdbar kø/kvittering. Ukendte typer afvises
  synligt uden falsk gemt-kvittering eller overskrivning af køen. Basal påvirker
  ikke bolus, IOB, COB eller prognoseinput. Kun behandlingssektionerne ændres.
- Ny `GlucoseForecastLog.swift` og adaptertilkobling: første gyldige snapshot
  pr. reference/horisont/motorversion bevares uændret, separate fejlposter,
  seriel lokal JSONL-lagring, højst 400 UTC-dage og almindelig enhedsbackup.
- Ny `GlucoseForecastLogExportView.swift`, Home-indstillingsmodel/routing,
  engelske/danske tekster og projektfil: eksplicit streaming CSV-eksport via
  Indstillinger → Hjemskærm → Eksportér prognoselog.
- `scripts/evaluate-glucose-forecast.py` og syntetiske Python-tests: lokal
  +30/+60/+120-evaluering mod samme faktiske målinger som uændret-værdi-baseline,
  faste matchregler, reelle resterende prognosetider og særskilte manglende data.
  `local-build.sh` kører de nye Python-tests sammen med eksisterende kontroller.
- Nye/udvidede forecast-, adapter-, log- og basal-XCTest-tests. Model og
  CSV-/evalueringsformat er dokumenteret i `docs/GLUCOSE-FORECAST.md`.

Validering af den endelige kode, 3. oktober 2026:

- `scripts/local-build.sh release-test` afsluttede med exit 0.
- **1.182/1.182 XCTest-tests bestod; 0 fejl og 0 skipped.** Heri indgår
  17 logtests, 8 basaltests samt nye motor- og adaptertests.
- **157 Python-tests og 54 syntetiske selvkontroller bestod**, inklusive
  evaluatorens 18 tests. Swift-genereret CSV er også læst af det faktiske
  Python-værktøj med kendt syntetisk facit for begge prognosehorisonter.
- iPhone- og Watch-simulatorbuilds bestod med Xcode 27.0 (27A266a), uden
  enhedssignering. Den eksisterende `local-build.sh`-kommando kan ikke uploade.
- Testresultater og logs:
  `~/DeveloperBuildData/xDrip/local-runs/xdripswift/20261003T171157Z-47158/`.
  Se `results/AllTests.xcresult`, `results/stability-summary.json` og
  `results/forecast-candidate-source-manifest.json`. Resultaterne vedrører den
  lokale ændrede kode oven på den angivne HEAD; HEAD alene er ikke kandidaten.
- `git diff --check` og projektfilens plist-kontrol bestod. Historiske tags,
  `Version.xcconfig` og `release-automation/active.json` er uændrede.
  Denne lokale validering oprettede ingen release/tag; den efterfølgende
  autoriserede udgivelse får sin egen testkvittering og sit eget checkpoint.

Første fulde kørsel fandt en reel JSONL-fejl: projektets generiske
`Data.append(integer)` skrev et linjeskift plus nulbytes. Den nye log bruger nu
en eksplicit enkelt byte og har en regressionstest. Basaltestens antagelse om
nul ved tomme IOB/COB-data blev rettet til den eksisterende `.noTreatments`/
ukendt-værdi-adfærd. Simulatoren kan ikke dokumentere fysisk iOS-filbeskyttelse;
testen kontrollerer konfigurationen, og hardwarekontrollen afventer enhed.

Præcision: De eksternt oplyste replay-tal er ikke reproduceret. Der foreligger
endnu ingen fremadrettet præcisionsmåling med denne motor. Beståede softwaretests
vil alene dokumentere beregnings- og logmekanik. Loggen er Home-drevet, ikke
kontinuerlig døgnlogning; deduplikering og fejlbegrænsning betyder, at værktøjets
tilgængelighed er for bevarede records, ikke alle mulige beregningsforsøg.
Evaluatoren kan ikke identificere efterfølgende måltider/insulin ud fra de to
CSV-filer alene.

Fysisk opfølgning efter en særskilt godkendt udgivelse: basalbekræftelse og
kvittering på Watch/iPhone, kø ved midlertidig manglende kontakt, CSV-deling,
log efter genstart og normal enhedsbackup/gendannelse samt den eksisterende
prognosevisning ved appskift. Frisk prospektiv log og faktiske glukosemålinger
kræves for at vurdere præcision.

Beskyttede funktioner er bevaret: alarmregler/-levering, sensor/Bluetooth,
ejerskab/handoff/workout, Nightscout-upload/kildeprioritet, glukosemålinger,
kalibrering/statistik og HealthKit-tilladelser/import. Ingen nye timere,
baggrundsprognose, dosisberegning, databaseændring eller eksterne frameworks.

---

<!-- testflight-7.1.1-4288:start -->
### TestFlight 7.1.1 (4288)

- Kildecommit og tag: `697ffcb0f25b855fbb0ccc9fbb7a2a64f8643f65` / `testflight-7.1.1-4288`.
- Tests: 1148/1148 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T15:57:19.192290+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/e2f2c3db-584b-4e34-9320-9b9a551da124).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4288:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4287:start -->
### TestFlight 7.1.1 (4287)

- Kildecommit og tag: `90c29c14402511b67da872e607ea4d901cf361d1` / `testflight-7.1.1-4287`.
- Tests: 1148/1148 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T13:52:13.335693+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/3a93c3d3-8c2d-4839-91f3-35db2ce2e415).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4287:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Prognose ved appskift efter 4287

En fysisk iPhone-observation viste, at 4287 viste “Beregner estimat…” i
appvælgeren, når xDrip blev inaktiv, selv om Home havde en frisk måling.
Home-nulstillingen ved scene-skift fjernes: en færdig prognose bevares under
et kort appskift, mens ny beregning stadig kun sker i forgrunden. Den
eksisterende visningskontrol skjuler estimatet ved for gamle målinger,
sensorskift, ændret behandlingsgrundlag eller uoverensstemmelse med grafen.
Sensorforbindelse, målelagring, alarmer og Watch-kode er uændrede.
Appvælgeren viser fortsat et iOS-snapshot, ikke live data. Fysisk kontrol af
visningen efter installation af næste build mangler.

<!-- testflight-7.1.1-4286:start -->
### TestFlight 7.1.1 (4286)

- Kildecommit og tag: `143ca805e65c88fc953e84f74fd3abd75b62babf` / `testflight-7.1.1-4286`.
- Tests: 1141/1141 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T12:20:33.062353+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/8b3d67c3-2c71-4410-ad21-4f96bc90b2b5).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4286:end -->

## Prognosevisning efter 4286

En fysisk observation 3. oktober viste, at prognosen kortvarigt kunne forsvinde,
selv om Home viste en frisk sensormåling. iPhone-fejlfindingsloggen viste
fortsatte minutmålinger under observationen. Den næste kandidat retter Home-
visningens nulstilling ved hver grafopdatering og lader prognosen vælge den
nyeste gyldige måling efter samme filtrering som Home. En tidligere prognose
bevares kun kortvarigt ved uændrede behandlingskilder, indstillinger og
sensoridentitet; den skjules ved usikker kilde, sensorskift eller for gamle data.
Beregning, målelagring, alarmer, Bluetooth og Watch-runtime er uændrede.

Hele den lokale testsuite og begge simulatorbuilds er bestået på kandidaten.
Rettelsen er endnu ikke bekræftet på en fysisk iPhone; prognosen er stadig et
estimat og må ikke forveksles med en målt blodsukkerværdi.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4285:start -->
### TestFlight 7.1.1 (4285)

- Kildecommit og tag: `61bf73bfcccabc61b1fbfce7ea6c3f7177eead05` / `testflight-7.1.1-4285`.
- Tests: 1120/1120 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T10:44:17.363520+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/d0348e82-71be-4e29-95b8-380b05b69214).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4285:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4284:start -->
### TestFlight 7.1.1 (4284)

- Kildecommit og tag: `26d7876fa63f33aa91ebda283ae76cc6644f7110` / `testflight-7.1.1-4284`.
- Tests: 1115/1115 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-10-03T06:02:22.067099+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/1888b6f3-9968-4310-a7ee-8a9195b0c6b8).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4284:end -->

## Ændringer efter 4284

Watch kan nu registrere insulin (U) og kulhydrat (g) manuelt uden dosisberegning.
En registrering gemmes først lokalt på uret og leveres derefter til iPhone;
iPhone kvitterer først efter databasegemning og genlevering genkendes på et
stabilt UUID. Registreringerne er lokale på iPhone og indgår i backup, men
sendes ikke til Nightscout. Den nye Watch-side viser den registrerede mængde
og om den afventer iPhone eller er gemt der. Manglende lagring vises som fejl.

Watch markerer en for gammel direkte glukosemåling tydeligt ved tallet og
viser dens alder adskilt fra forbindelsesstatus. iPhone Home skjuler
ændringsværdien for en for gammel måling og reserverer fast plads til
IOB/COB-status, så rækken ikke rykker ved genindlæsning. Sensorens Bluetooth-
og overdragelseslogik samt alarmernes regler er uændrede. En særskilt
Watch-alarmtone er ikke tilføjet, da det anvendte watchOS-SDK ikke understøtter
den ønskede tilpassede notifikationslyd.

Den lokale kontrol af disse ændringer 3. oktober 2026 bestod 1.120/1.120
XCTest-tests, Python-kontroller og både iPhone- og Watch-simulatorbuilds.
Fysisk registrering og levering samt effekten på Home-visningen er endnu
ikke testet på brugerens enheder. I den seneste fysiske 4284-test modtog uret
89/91 sensorminutter under 91 minutters ejerskab, men én pause varede
181,175 sekunder og overskred dermed treminutterskravet. Der er ingen
Bluetooth-rettelse i de nye ændringer. Ved en lokal filfejl i Watch-køen
vises en fejl, og nye registreringer blokeres i den aktuelle app-session.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4283:start -->
### TestFlight 7.1.1 (4283)

- Kildecommit og tag: `b80db1207e35c201fd0dc70faabe494ac0028489` / `testflight-7.1.1-4283`.
- Tests: 1113/1113 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-28T13:12:44.760574+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/dd1daa27-f5f4-49a4-9eb0-f82279a94599).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4283:end -->

## Afgrænset Watch-alarmrettelse efter 4283

Et ældre, forsinket svar fra watchOS om notifikationstilladelse kunne ændre
Watch-alarmens autorisation og annullere eller genplanlægge en alarm, selv efter
et nyere svar var modtaget. Kun svaret fra den senest startede kontrol må nu
ændre alarmtilstand og planlagte notifikationer. Det gælder også, når den
almindelige tilladelseskontrol overlapper kontrollen ved sensor-overtagelse.
To regressionstests dækker svar i omvendt rækkefølge. De 1.115/1.115 XCTest-tests,
Python-kontrollerne og begge simulatorbuilds bestod 3. oktober 2026.
Bluetooth-genopkobling, timeouts, alarmregler og snooze er uændrede. Virkningen
på det fysiske ur er endnu ikke bekræftet; en kort kontrol af alarmberedskabet
erstatter ikke en 90-minutters stabilitetstest.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Rettelser efter 4282 og fysisk opfølgning

Watch-alarmens beredskab sammenligner nu den oprindeligt planlagte timerperiode
med den kølagte notifikation. Den bevægelige næste affyringsdato gav tidligere
en falsk advarsel om, at alarmen ikke var planlagt. Knappen til at anmode om
Watch-notifikationer vises kun, før tilladelsen er afgjort. Alarmregler,
Bluetooth-genopkobling og timeouts ændres ikke.

Home skjuler straks en gammel lokal IOB/COB-værdi, når en behandling gemmes, og
viser først et nyt tal efter databasegemning og beregning. Et normalt
15-sekunders-tick udløser én samlet Home-opdatering i forgrunden i stedet for
tre; et skift i statistikperioden kan stadig give en ekstra opdatering.

En særskilt udviklingssigneret 7.1.1 (4282.1) blev installeret direkte på
brugerens iPhone 28. september efter en verificeret privat kopi af appdata.
Den findes ikke i TestFlight, og den seneste modtagne Watch-log viser stadig
4282. Den næste normale TestFlight-build skal installeres på begge enheder,
og Watch-buildnummeret skal kontrolleres fra en frisk Watch-log før testen.
Målet er 90 minutters Watch-ejerskab uden tryk: mindst 95 % direkte modtagne
sensorminutter, ingen pause over tre minutter og ubrudt workout. Første måling
og den første opstartstid rapporteres separat.

<!-- testflight-7.1.1-4282:start -->
### TestFlight 7.1.1 (4282)

- Kildecommit og tag: `1b50457a5f728ee89f144a33a0da935e31c8ce25` / `testflight-7.1.1-4282`.
- Tests: 1109/1109 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-28T07:12:25.392089+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/551aa9f6-0524-4ceb-82d7-4e2a16353b58).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4282:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænsning og fysisk opfølgning for 4282

4282 ændrer kun Home-visningen af lokale IOB/COB under en kort genindlæsning.
En sidst bekræftet værdi kan blive stående i højst 60 sekunder, mærket med
beregningstidspunktet; den underliggende behandlingstilstand er fortsat
utilgængelig indtil nye data er klar. Ældre værdier og ændret datakilde giver
fortsat streger. Watch-Bluetooth, workout, alarm, målebehandling og overdragelse
er uændrede. Effekten på den faktiske åbningsanimation er endnu ikke fysisk
bekræftet. Før upload viste Xcodes enhedsliste den parrede iPhone som
`unavailable`, så ingen fysisk iPhone-smoke-test blev udført.

Næste direkte Watch-test skal derfor måle stabilitet, ikke tilskrive 4282 en
Bluetooth-forbedring. Den sidste fysiske 4279-test gav 88/90 sensorminutter,
men femminuttersalarmen var ikke klar, og alle testbetingelser var ikke
verificeret. Med 4282 installeret på både iPhone og Watch: sæt alarmen for
manglende målinger til fem minutter og fjern snooze; overtag sensoren på uret,
vent på første direkte måling, slå derefter iPhonens Bluetooth og Wi-Fi fra i
Indstillinger og noter starttidspunktet. Lad uret være urørt i 90 minutter,
genetabler derefter telefonens forbindelser og giv ejerskabet tilbage. Hent
friske Watch- og iPhone-logs. Godkendelseskriterierne er mindst 86/90 modtagne
sensorminutter, ingen pause over tre minutter og en ubrudt workout. Rapportér
første 60 og sidste 30 minutter hver for sig; skeln mellem planlagt alarm og
dokumenteret alarmlevering. Se `WATCH-RSSI-ALARM-DIAGNOSTICS.md`.

<!-- testflight-7.1.1-4281:start -->
### TestFlight 7.1.1 (4281)

- Kildecommit og tag: `047aa57602bcee24bb801fb2dd645db756e6f169` / `testflight-7.1.1-4281`.
- Tests: 1106/1106 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-28T04:48:23.155985+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/25b1127d-bd3c-4475-b8c5-b616a50776fa).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4281:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4280:start -->
### TestFlight 7.1.1 (4280)

- Kildecommit og tag: `f1a4d29a7aa3ce299031f5d2b3188bd6992bbdc4` / `testflight-7.1.1-4280`.
- Tests: 1104/1104 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-27T20:12:25.005363+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9657eca6-acc5-426c-bd0a-16473c1a7430).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4280:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Alarmrettelse efter den fysiske 4279-test

Build 4280 retter kun afrundingen af Watch-notifikationers baseline.
Alle fem alarmtyper er gennemgået; otte nye tests reproducerer fejlen og
beskytter blandt andet snooze, ejerskab og telefonens valgte alarmforsinkelse.
Bluetooth, runtime, målebehandling og levering bevares.
Se [rettelse og RSSI-analyse](WATCH-ALARM-TIMESTAMP-REVIEW.md).
Trendudfyldning er kun en [plan til en senere diagnosebuild](WATCH-TREND-SHADOW-PLAN.md).


### Verifikation og fysisk afgrænsning for 4280

Afrundingsfejlen blev først reproduceret mod 4279-koden: tre af otte nye
testmetoder fejlede med i alt 11 assertions. Med rettelsen bestod alle otte.
Den endelige 4280-kilde bestod 1.104/1.104 XCTest-tests, Python-kontrollerne
og begge simulatorbuilds. Kilde-tag, alle fem signerede bundles og den
eksporterede IPA er verificeret. Rettelsen ændrer ingen Bluetooth-logik,
timeouts, alarmindstillinger eller trendbehandling.

Den parrede iPhone blev læst via lokalnettet og havde 4279 installeret.
4280-arkivets udviklingsprofiler omfatter ikke denne iPhone, så ingen ny kode
blev installeret eller startet direkte på telefonen. Enhedsregistrering og
signeringskonfiguration er uændret. Dette er en verificeret trådløs
enhedskontrol, ikke en fysisk smoke-test af 4280 eller dokumentation for
faktisk lyd/haptik fra urets alarmer. Det sidste skal fortsat observeres på uret.
Lokal kontrol: `build/testflight-7.1.1-4280/physical-iphone-preflight.json`.

IPA SHA-256: `4372ce058bb78320503f52b81d81db99b3c3e2e6cf2ce91d730e3f7351688cc5`.
Regressionens før/efter-resultater og den eksisterende 4279-tests
RSSI-beregning med kildehash findes i `build/alarm-timestamp-fix/`.
Se [alarmgennemgang og RSSI](WATCH-ALARM-TIMESTAMP-REVIEW.md) og
[plan for en senere skyggetest af trendværdier](WATCH-TREND-SHADOW-PLAN.md).


<!-- testflight-7.1.1-4279:start -->
### TestFlight 7.1.1 (4279)

- Kildecommit og tag: `5dd3ac9b23ee59bfc8ccd44a2bea73aae0c295ca` / `testflight-7.1.1-4279`.
- Tests: 1096/1096 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-27T17:27:16.077433+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/9c25d000-4250-46a7-b41b-8953386fa3d2).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4279:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Diagnoseforløb efter 4278

Apple Watch-sysdiagnose er verificeret fra en prøve kl. 18:45 den 27. september:
trådløs hentning via iPhone, bekræftet Watch-oprindelse og læsbar HCI-log i
PacketLogger. Prøven dokumenterer ikke årsagen til det tidligere Libre-udfald.
Diagnoseudgivelsen 4279 tilføjer kun RSSI og automatisk kontrol af
alarmberedskab; genopkobling, timeout, runtime og måleflow bevares.
Se [afgrænsning, logbegrænsninger og 90-minutters test](WATCH-RSSI-ALARM-DIAGNOSTICS.md).


### Verifikation og fysisk afgrænsning for 4279

Den præcise release-kilde bestod 1.096/1.096 XCTest-tests uden fejl eller
skipped tests, inklusive 22 nye RSSI-/alarmtests, Python-kontrollerne og begge
simulatorbuilds. Den signerede IPA er kontrolleret mod kilde-tagget og alle
fem bundles. Apple-status og kildecommit står i releaseblokken ovenfor.

Den parrede iPhone kunne læses trådløst med devicectl og havde 4278 installeret
som en udviklerapp. 4279-arkivets udviklingsprofiler omfatter ikke denne iPhone.
Der blev derfor ikke installeret eller startet ny kode på telefonen, og ingen
appdata blev ændret. Et valgfrit opslag af enhedsregistrering hos Apple blev
afvist af automatisk godkendelseskontrol på grund af manglende særskilt
tilladelse til at sende enheds-id'et; opslaget blev ikke gentaget. Profiler,
enhedsregistrering og signeringskonfiguration blev ikke ændret for at omgå det.
Den trådløse loghentning er verificeret, men er ikke en fysisk smoke-test af 4279.
Lokal kontrol: `build/testflight-7.1.1-4279/physical-iphone-preflight.json`.

Ingen fysisk stabilitetsforbedring eller faktisk alarmlevering er endnu bevist
med 4279. Den næste afgrænsede Watch-test varer 90 minutter som beskrevet i
diagnosevejledningen. En kodegennemgang bemærkede desuden en mulig eksisterende
race mellem overlappende almindelige permission-refresh-svar; den er ikke
observeret i denne test og blev ikke ændret som del af diagnosen.

<!-- testflight-7.1.1-4278:start -->
### TestFlight 7.1.1 (4278)

- Kildecommit og tag: `8f860214eb82d1ea751566eda02af654d338d157` / `testflight-7.1.1-4278`.
- Tests: 1074/1074 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-27T10:48:30.158334+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/7a7c2de9-fa7d-4b81-8f32-d69039162b02).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4278:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4277:start -->
### TestFlight 7.1.1 (4277)

- Kildecommit og tag: `1983fe38c2dcebe4468a5c8324bce4b14fc7a590` / `testflight-7.1.1-4277`.
- Tests: 1067/1067 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-26T19:37:06.774887+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/863a5e25-9fae-4224-872c-bdf535019514).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4277:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4276:start -->
### TestFlight 7.1.1 (4276)

- Kildecommit og tag: `d559492dd82bf107f9fb48d121f3594ce0d74a40` / `testflight-7.1.1-4276`.
- Tests: 1055/1055 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-26T16:56:30.768485+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/59fdbc59-c502-427e-81a6-e61ee0c40943).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4276:end -->

## Lokal Watch-genopkobling efter 4276-testen

Testen viste 56 af 62 sensor-minutter og to uplanlagte afbrydelser under
aktiv udvidet runtime. Alle 56 indsamlede målinger nåede iPhone. Den lokale
rettelse giver efter bekræftet cancellation én ekstra, tidsbegrænset
forbindelsesrunde til den tidligere frame-bekræftede sensor, før scan bruges
som fallback. Der ændres ikke runtime-type, timeoutgrænser eller databehandling.

Før release bestod 1067/1067 lokale tests samt iPhone- og
Watch-simulatorbuilds. Den efterfølgende releasekvittering står øverst i
dokumentet. Fysisk forbedring er endnu ikke påvist; næste Watch-test bør
vare 80–90 minutter med den nye version. Se
[analyse, sikkerhedsgrænser og validering](WATCH-RECONNECT-4276-REVIEW.md).


De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænset intern test af Watch-runtime

Næste TestFlight-build ændrer kun Watch-appens `WKBackgroundModes` fra
`self-care` til `physical-therapy` i den installerede app. Signerings- og
arkivkontrollerne forventer samme ene værdi. Der tilføjes ingen batterilog,
træningsfunktion, automatisk forlængelse, trend-backfill eller BLE-ændring.
Formålet er en personlig diagnose af, om længere udvidet runtime forbedrer
Libre-forbindelsen, når iPhone er utilgængelig. Det er endnu ikke en påvist
varig løsning.

4275 bevares komplet som sammenligningsbuild under denne release. Efter
installation testes Watch som sensorejer i cirka 70–75 minutter med iPhone
utilgængelig. Vi sammenligner minutmålinger, uplanlagte BLE-afbrydelser og
runtime-udløb før og efter 60-minuttersgrænsen. Testen afgør ikke alene
forbindelsens stabilitet ved alle fremtidige forhold.

## Selektiv release-cacheoprydning, 26. september 2026

Build 4275 blev frisk bekræftet via Apples officielle API som VALID,
INTERNAL_ONLY og IN_BETA_TESTING med Ole Internal-tilknytning kl. 09:37 UTC.
Den sikkerhedskontrollerede oprydning fjernede 88.845 gendannelige cachefiler
fra afsluttede builds 4266 og 4268–4273. Filernes rapporterede allokerede
størrelse var 12.561.162.240 byte (11,70 GiB); den målte stigning i ledig
plads på disken var 2.359.599.104 byte (2,20 GiB). APFS/File Provider kan
dele eller håndtere disse blokke anderledes end filernes summerede størrelse.

Finder holdt kortvarigt en cachemappe åben under første gennemløb, så den
løbende kontrol standsede efter 61.741 filer. Et nyt, idempotent gennemløb
bestod alle kontroller og fjernede de resterende 27.104 filer. Rapporterne
ligger i de ignorerede lokale mapper
`build/release-automation/cleanup/20260926T093551.019829Z/` og
`build/release-automation/cleanup/20260926T093801.092191Z/`.
Den afsluttende rapport bekræfter uændret Git-tilstand og uændrede bevarede
releasefiler. Hele 4275, det ufuldendte 4274-forsøg, arkiver, IPA, dSYM,
XCResult, logs, JSON, Apple-status og øvrige uklare mapper er bevaret.

Release-automationen forsøger fortsat selektiv oprydning efter en fuldført
Internal / Testing-statuscommit/push. Den kræver frisk Apple-status,
bevarede releaseartefakter, proces- og åben-filkontrol samt fælles værtslås
med buildscriptet. Hele DerivedData slettes aldrig; se MAC-BUILD.md.
File Provider-hydrering ændrede metadata-ctime uden observeret ændring af
filidentitet, størrelse eller mtime. Cacheidentiteten kontrolleres nu via
filsystem, inode, type, størrelse og
mtime, mens hardlink-antallet også kontrolleres umiddelbart før sletning.
29 isolerede oprydningstests og 28 release-tests bestod efter rettelsen.
Intet nyt Xcode-/TestFlight-build eller upload blev startet.

<!-- testflight-7.1.1-4275:start -->
### TestFlight 7.1.1 (4275)

- Kildecommit og tag: `d36cb9c84176e23a9fbfb8ed9bcf29da7fb6d9d2` / `testflight-7.1.1-4275`.
- Tests: 1055/1055 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-26T08:26:21.583113+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/36833269-7361-4950-98de-08c560688c59).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4275:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4273:start -->
### TestFlight 7.1.1 (4273)

- Kildecommit og tag: `817fa1b81e81658b8eca03a8597e34b5d8659366` / `testflight-7.1.1-4273`.
- Tests: 1055/1055 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-25T17:38:08.665227+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/916b33b2-766e-400b-92ea-416cce1915b6).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4273:end -->

## Målrettet runtime-diagnostik efter den fysiske 4273-test

Den selvstændige Watch-test den 26. september kl. 06:19–07:21 gav 52 af 62
sensor-minutnumre. Ni uplanlagte Core Bluetooth-afbrydelser genoprettedes;
alle 52 dekodede målinger blev gemt lokalt på Watch og senere varigt lagret
på iPhone. De otte registrerede målehuller havde ingen afkodnings-,
framesamlings- eller notification-fejl. Den nye grænse for et uændret native
forbindelsesforsøg blev ikke udløst. Den bevarede detaljerede analyse og
originale testfiler ligger uden for Git. Dette forløb dokumenterer derfor
fortsat ustabil sensormodtagelse efter runtime-udløb, men ikke en bestemt
kodefejl eller et tab i Watch-til-iPhone-leveringen.

Ved udløbet af den udvidede Watch-runtime eksporterede 4273 kun
`error=other/1`. Fejldomænet blev bevidst erstattet med `other` i begge
eksportveje, så det rå domæne ikke kan genskabes fra denne test. Den nye
ændring lader de eksisterende sikre domæner og et kort, syntaktisk
begrænset `com.apple.*`-runtime-domæne følge med i både lokal Watch-evidens
og iPhones aktivitetslog. Den eksporterer fortsat hverken fri fejltekst eller
sensoridentitet. Ukendte eller mistænkelige domæner forbliver `other`, og
andre hændelsestyper får ikke udvidet domænelisten. Der tilføjes ingen
Bluetooth-operationer, timere, journalposter eller ændring i genopkoblingen.
Det er diagnostik og **ikke en eftervist rettelse af de ni radioafbrydelser**.

De to berørte XCTest-suiter og det færdige XCResult bekræfter 132/132
bestået, 0 fejl og 0 skipped. Xcode ventede efter selve testene på en
separat `simctl diagnose`-indsamling med 600 sekunders timeout; ved andet
testforsøg blev netop den indsamling stoppet, hvorefter xcodebuild
afsluttede med exit 0 og skrev en gyldig XCResult-pakke. Separate
usignerede iPhone- og Watch-simulatorbuilds afsluttede med exit 0.
En ny TestFlight-build kræver fortsat den præcise release-kildes fulde
testforløb og verifikation. Den næste fysiske kontrol
skal især måle sensor-minutter og linkbrud efter runtime-udløb med telefonen
utilgængelig og urets skærm i hvile.

Arkivforsøg for 7.1.1 (4274) den 26. september bestod den præcise
release-kildes 1055/1055 XCTest-tests, begge simulatorbuilds og
checkpoint/push/tag (`031a3e40f6d0a5e5307aff50ad5e621814666298` /
`testflight-7.1.1-4274`). Arkiveringen stoppede før IPA og upload:
File Provider satte `com.apple.FinderInfo` og
`com.apple.fileprovider.fpfs#P` på den genererede Watch-komplikation, og
`codesign` afviste dens ressourceattributter. Den fejlede buildmappe,
testresultaterne og tagget bevares. Fejlen siger ikke noget om BLE-stabilitet.

Release-scriptet kan nu lade den ignorerede `build/…/build` pege på en ny,
lokal, vedvarende mappe uden for File Provider via
`XDRIP_SIGNING_OUTPUT_ROOT`. Kilde-, test-, signatur- og uploadkontroller
er uændrede. Da procesændringen er ny kildekode efter det uforanderlige
4274-tag, skal et senere build allokeres og testes fuldt igen.

Build 4275 blev arkiveret og eksporteret fra den lokale mappe, men den første
udpakning til den afsluttende `codesign --verify` skete stadig i File Provider
og fik igen `FinderInfo`. Den fejlede udpakning er bevaret; et link til en ny
lokal verifikationsmappe gjorde det muligt at gennemføre den uændrede
release-verifikation og upload. Efter 4275-tagget er release-scriptet rettet,
så fremtidige builds opretter både build- og verify-link automatisk. Dette er
kun release-automatisering; den installerede 4275-app er uændret.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

## Afgrænset genoprettelse af fastlåst Watch-forbindelse efter 4272

4272-testen den 25. september kl. 18:22–18:53 dokumenterede fire uplanlagte
Bluetooth-afbrydelser. Watch afkodede 20 af 31 forventede minutpladser frem
til den manuelle retur. Alle 20 blev lagret lokalt og senere varigt kvitteret
af telefonen. Den afsluttende pause begyndte efter sidste Watch-måling kl.
18:44:17; samme system-genforbindelse ventede fra kl. 18:44:23 til returen
kl. 18:52:51. Den fulde lokale analyse og originalfilerne er bevaret uden
for Git; telefonens præcise radioskiftetid er ikke dokumenteret.

Kode og log viser, at det eksisterende 90-sekunders eksekveringsbudget blev
sat på pause ved inaktiv app uden udvidet runtime. Der var stadig 66,6
sekunder tilbage efter over otte faktiske minutter. Dette er en begrænsning
i genoprettelsespolitikken, ikke en nulstilling af budgettet. De nye
callbackmålinger viste højst cirka 423 ms for en afsluttet callback og
forklarer ikke den lange ventetid som en tilsvarende blokering i callbacken.

Den efterfølgende ændring tilføjer en separat grænse på 180 sekunders
monoton forløbstid for samme uændrede, native `connecting`-forsøg.
Den eksisterende engangsopgave vælger den tidligste grænse: det gamle
eksekveringsbudget eller forbindelsesforsøgets alder. Alder vurderes kun,
når aktiv app eller gyldig runtime giver den eksisterende politik lov til
genoprettelse. En kølagt forbindelse/opsætningscallback får stadig forrang,
og session, sensoridentitet, generation, native tilstand og ejerskab
kontrolleres igen før kontrolleret afbrydelse. Afbrydelsesbevis og den
eksisterende afskærmning af pensionerede peripherals bevares. Rask modtagelse
og GATT-opsætning beholder deres eksekveringsbudgetter. Der oprettes ingen
ny periodisk timer, runtime-forlængelse eller alternativ sensoridentitet.

Watch-visningen adskiller nu genforbindelse fra en forbindelse, der afventer
en måling eller mangler friske målinger. Sidste direkte målings alder vises
med en tydelig tekst. En gemt Watch-måling beskriver ikke iPhones forbindelse,
når telefonen har ejerskabet. Glukoseberegning, alarmer og iPhone-grafens
layout ændres ikke som del af dette arbejde.

**Afgrænsning og fysisk test:** Ændringen håndterer en dokumenteret fastlåsning;
den beviser ikke, at årsagen til de oprindelige radioafbrydelser er løst.
Den kan ikke vække en suspenderet Watch-app ved treminuttersgrænsen. Næste
fysiske kontrol skal ske med samme nye build på begge enheder, telefonen
utilgængelig og urets skærm i hvile det meste af tiden. Mål de faktisk
afkodede sensor-minutter, genoprettelsestid, udløsningsårsag og behov for
manuel åbning særskilt. Fuldt uovervåget modtagelse er fortsat et åbent mål.
Den automatiske releaseblok registrerer testresultater og faktisk Apple-status,
når releasekontrollerne er afsluttet.

<!-- testflight-7.1.1-4272:start -->
### TestFlight 7.1.1 (4272)

- Kildecommit og tag: `923bccc178e75b02d0e3929e4825c872887d28cd` / `testflight-7.1.1-4272`.
- Tests: 1033/1033 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-25T15:39:28.381651+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/bf5babe7-fe17-4c76-a02c-cf2cc2db54b4).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4272:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4271:start -->
### TestFlight 7.1.1 (4271)

- Kildecommit og tag: `24b1657d2e3f4f01b1c481a7440fe6c36acfb210` / `testflight-7.1.1-4271`.
- Tests: 1022/1022 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-25T14:01:07.193058+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/cc25aefe-fe5a-4161-9b8a-e3bc7d2b5d1c).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4271:end -->

## Afgrænset måling af Watch-modtagelsesarbejde efter 4271

4271-testen den 25. september kl. 16:05–16:55 viste tre uplanlagte
linkafbrydelser og 44 af 49 sensor-minutter. Alle 44 dekodede målinger blev
gemt på Watch og senere varigt kvitteret af iPhone. Den sidste periode
kl. 16:37–16:54 havde 18/18 minutter. Retur til telefonen afsluttedes
kl. 16:55:06 uden et ekstra minut-hul. Telefonens Bluetooth og Wi-Fi var
tændt i begyndelsen og blev ifølge brugeren slukket omtrent en halv time
inde i testen; det præcise tidspunkt er ukendt. Resultatet er derfor ikke
en hel times kontrol uden telefonforbindelse og beviser ikke, at 4271 har
løst BLE-udfaldene. De originale testfiler og den detaljerede optælling
er bevaret lokalt uden for Git.

Den længste afsluttede `value`-callback havde cirka 1,239 sekunders work og
næsten ingen efterfølgende collector-diagnostic-flush. Work omfatter også
synkrone leveringsdiagnoser, den varige målingskø, lokale opdateringer og
transport/genforsøg. Kodegennemgangen fandt ikke en dokumenteret fejl, der
forklarer linkbruddene. Identiske, allerede gemte køer undgår allerede
gentagne filwrites, og OS-overførsler med samme ID beskyttes mod genindlevering.

Den nye kandidat tilføjer derfor en lille tidsopdeling i hukommelsen i
den eksisterende callbackopsummering: leveringsdiagnostik, kølagring,
lokal visning/komplikation/alarmer, transport/genforsøg og øvrigt arbejde.
Indlejrede trin tælles eksklusivt, så eksempelvis journalarbejde under
afsendelse ikke tælles to gange. Den dekodede frames eksisterende payload-ID
knytter opsummeringen til leveringsloggen; transporttrinnet kan desuden
genforsøge ældre payloads. Trintællerne er operationer, ikke antal disk-writes.
Varighederne er monoton forløbstid inklusive ventetid, ikke CPU-tid eller
isoleret disk-/radiotid. Arbejde uden for en aktiv callback tilskrives ikke
callbacken. Den afsluttende collector-diagnostic-flush måles fortsat separat.

Felterne er valgfrie i JSON og aktivitetslog, så ældre logs bevarer ukendt
som ukendt. Målingerne følger de eksisterende diagnose- og checkpointmuligheder;
der tilføjes ingen timer eller journalpost pr. måletrin. Varig kølagring,
lokal alarmbehandling, sensorprotokol, runtime og genopkoblingspolitik
ændres ikke. Dette er målrettet diagnostik, **ikke en eftervist BLE-rettelse**.
Næste fysiske kontrol skal vise, hvilket arbejde der fylder i callbacken,
mens telefonen er utilgængelig, og tælle de faktiske sensor-minutter særskilt.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4270:start -->
### TestFlight 7.1.1 (4270)

- Kildecommit og tag: `5ec013da0c16c24327bc322a42739985ad4d348f` / `testflight-7.1.1-4270`.
- Tests: 1015/1015 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-25T10:26:16.935056+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/da5ed95c-bacc-47df-a8c1-3e59ed7f86dc).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4270:end -->

## Mindre diagnostikarbejde under Watch-modtagelse

7.1.1-kandidaten, som Apple-allokeringen har nummereret **4271**, reducerer arbejdet i Bluetooth-callbacks uden at
ændre sensorprotokol, system-autoreconnect, runtime-politik eller beregning
af glukose. Diagnosesnapshots lagres fortsat synkront i journal og outbox.
Kun den efterfølgende transportafsendelse flyttes til en samlet opgave på
main-køen. Hvis watchOS suspenderer før afsendelsen, kan diagnoserne leveres
senere fra de gemte poster. Den direkte målings-, alarm-, unlock- og
overdragelsesvej beholder sin eksisterende afsendelse og lokale lagring.

Uændrede journaler genserialiseres ikke længere blot for at kontrollere
størrelsesgrænsen. Valideringen glemmes efter genstart og ugyldiggøres ved
ændringer, herunder kvitteringsfelter og rotationstællere. Allerede køede
journalposter genkodes ikke ved replay; deres payload og genforsøgsfrist
bevares. Journalens bytegrænse kontrolleres også efter opdatering af
rotationstællerne i den nyeste post.

En isoleret syntetisk Mac-måling med samme optimerede Swift-compiler og
64 allerede køede diagnostikposter viste cirka **47 ms før og 4,4 ms efter**
for 100 prune/replay-gentagelser. Begge varianter bevarede 64 ID'er,
25.983 journalbytes og samme kø/backoff. Målingen isolerer genbehandling af
uændrede poster; den omfatter ikke disk, WatchConnectivity eller fysisk
Watch-hardware og dokumenterer ikke forbedret BLE-stabilitet.

Syv nye regressionstests dækker udløb/genstart, størrelsesgrænser og metadata,
replay/backoff, samlet afsendelse, ny afsendelse under callbackbehandling og
lokal lagring ved suspension før transport. En syntetisk test på 64 poster
med 100 gentagelser rapporterer tid uden en ustabil tidsgrænse. De afsluttede
releasekontroller og Apple-status registreres i den automatiske releaseblok.

**Fysisk efterprøvning:** dette er en konkret reduktion af diagnosebelastning,
men ikke en eftervist løsning på de observerede BLE-linkbrud. Efter samme nye
build er installeret på begge enheder, sammenlignes én times Watch-ejerskab
med telefonens Bluetooth/Wi-Fi slukket med 4270-resultatet på 47/60 minutter.
Lad urets skærm være i hvile det meste af tiden. Efter retur eksporteres både
lokal Watch-leveringslog og telefonlog. Vurder manglende sensor-minutter,
linkafbrydelser, callbackarbejde og diagnoseflush særskilt; flyttet transport
kan sænke callbacktiden uden i sig selv at bevise bedre BLE-modtagelse.

## Standalone 4270-test, 25. september 2026 kl. 13:54–14:57

Brugerens hovedmål er stabil direkte sensormodtagelse på Watch uden telefonen.
Under denne test blev telefonens Bluetooth og Wi-Fi slået fra efter overdragelsen.
Watch-ejerskab er logget kl. 13:54:13, første dekodede måling kl. 13:55:15,
og den manuelle retur til telefonen kl. 14:56:35. Første efterfølgende
telefonmåling kl. 14:57:15 introducerer ikke et ekstra minut-hul.

Den bevarede lokale Watch-snapshot er eksporteret kl. 14:57:32 og dækker
forløbet, selv om den efterfølgende hentestatus siger, at en helt frisk
snapshot ikke kunne hentes. Optællingen er afgrænset til build 4270 og den
aktuelle Watch-proces. De 266 lokale testposter har sammenhængende sekvensnumre.

- **47/60 sensor-minutter** kl. 13:55–14:54. Hele perioden kl. 13:55–14:56
  indeholder **49/62**, altså 13 manglende minutter fordelt på ni frame-gap-poster.
- Det længste interval mellem dekodede målinger er cirka **240 sekunder**
  (kl. 14:07–14:11). Alle ni huller registrerer linkafbrydelse; ingen af dem
  registrerer samlings-, dekodnings- eller notification-fejl. De ti
  linkafbrydelser i disse hulposter er ikke en total for alle testens afbrydelser.
- Alle **49 dekodede målinger** er accepteret og bekræftet skrevet i urets
  lokale kø; alle 49 er senere lagret og varigt kvitteret af telefonen.
  Efterlevering, mens telefonen igen er tilgængelig, må ikke forveksles med
  de minutter, som uret slet ikke dekodede.
- Telefonens bevarede Watch-journal dokumenterer ni uplanlagte afbrydelser
  med efterfølgende vellykket genopkobling. Journalen har sekvenshuller omkring
  kl. 14:37–14:49; lokal frame-gap-evidens viser yderligere linkafbrydelser i
  dette tidsrum. Der kan ikke udledes et fuldstændigt disconnect-forløb alene
  fra telefonens journal.
- Runtime startede kl. 13:54:13 og stoppede kl. 14:04:14. Der blev dekodet
  40 målinger efter stoppet; første manglende minut er kl. 14:08. Tidsfølgen
  beviser ikke, at runtime-stop forårsager afbrydelserne. Sceneaktivering under
  testen betyder også, at fuldt uovervåget genopkobling ikke er eftervist.
- Længste afsluttede callback i testen kl. 14:46:18 tog cirka **893 ms**,
  heraf **545 ms** til efterfølgende diagnostikarbejde. Det er monoton
  forløbstid, ikke CPU-tid eller bevis for årsagen til linkbruddene.

**Nuværende udviklingsfokus:** reducer konkret, gentaget diagnostikarbejde i
Bluetooth-callbacks, mens synkron lokal lagring af målinger og diagnoser
bevares. En uafhængig kodegennemgang fandt ingen begrundet ændring af
system-autoreconnect, generationer eller runtime-politik: de dokumenterede
forløb genopkobler allerede uden parallelle app-initierede forbindelsesforsøg.
En performanceændring skal testes som sådan; forbedret fysisk BLE-stabilitet
skal eftervises i næste test og må ikke påstås på baggrund af simulatorchecks.
Denne prioritet erstatter leveringsfokus fra den tidligere test med telefonen
i nærheden. Historikken nedenfor bevares.

## Fysisk 4270-test, 25. september 2026 kl. 12:29–13:13

Brugeren afsluttede den planlagte time cirka 16 minutter tidligere. Det
tilgængelige forløb er tilstrækkeligt til den aftalte 30-minutters kontrol.
Telefonloggen er eksporteret kl. 13:14:15; den lokale Watch-snapshot er fra
kl. 13:14:09 og leveringsfilen fra kl. 13:14:54. Begge enheder identificerer
4270 og taggets kildecommit. Optællingen nedenfor bruger kun den aktuelle
Watch-proces/build og entydige målings-ID'er; historiske rotationstællere,
ældre builds og den blandede døgnprocent indgår ikke.

- **43/44 sensor-minutter** fra kl. 12:29 til og med 13:12; kun kl. 12:41
  mangler. Alle 43 er dekodet, accepteret og bekræftet skrevet lokalt på uret.
- Én uplanlagt BLE-afbrydelse kl. 12:41:14 (`CBErrorDomain/7`), efterfulgt af
  første gyldige frame kl. 12:42:15. Frame-gap-sporet tæller ét manglende
  sensor-minut og én linkafbrydelse, uden registrerede samlings-,
  dekodnings- eller notification-fejl i dette hul. De næste **31/31**
  sensor-minutter kl. 12:42–13:12 er til stede.
- Retur til iPhone anmodet kl. 13:12:46 og afsluttet kl. 13:12:47. Denne
  manuelle afbrydelse tælles særskilt. Første efterfølgende iPhone-måling
  er kl. 13:13:14; overdragelsen introducerer ikke et ekstra målehul.
- **43/43** entydige Watch-målinger er lagret og varigt kvitteret af iPhone.
  Leveringen er dog forsinket: 13 når telefonlagring inden for tre minutter,
  30 senere. Medianen er cirka 7 minutter, maksimum cirka **27 minutter**
  (12:45:13 til 13:12:16). Det er forskelle mellem enhedernes vægure, ikke
  en synkroniseret transportmåling. Den store efterlevering begynder før
  den manuelle retur; returen er derfor ikke dokumenteret som dens årsag.
- Der er 177 læsningsforsøg/-modtagelser for de 43 ID'er, heraf 176 via
  `transferUserInfo` og ét via `sendMessage`. Telefonen klassificerer 134
  som dubletter. Koden kontrollerer allerede igangværende OS-overførsler
  med samme ID og beholder målingen til varig kvittering; antallet beviser
  ikke i sig selv en fejl i afsendelseslåsen eller tab af målinger.

Den ekstra runtime startede kl. 12:27:52, havde oplyst udløb kl. 12:37:52
og blev invalideret kl. 12:37:53. Tiden svarer til projektets `self-care`-
session på ti minutter. Stopposten indeholder dog reason `-1`, fejlobjekt,
kode `1` og det sanitiserede domæne `other`; den præcise fejl kan derfor
ikke klassificeres ud fra koden alene. Uret dekodede **34 målinger efter
stoppet**. Dette forløb underbygger ikke, at runtime-stop alene stopper BLE.
Den længste afsluttede Bluetooth-callback i sammendraget er cirka 469 ms,
heraf 448 ms til diagnostiklagring. Det er forløbstid, ikke CPU-forbrug,
og dokumenterer hverken en CPU-kvoteoverskridelse eller årsagen til linkbruddet.

**Vurdering og næste fokus:** BLE-resultatet er bedre end 4269-kontrollens
47/60 minutter og 13 uplanlagte afbrydelser, men én kortere test af en
diagnostikændring beviser ikke en stabilitetsrettelse. Undersøg nu den
forsinkede Watch→iPhone-levering og omkostningen ved diagnostiklagring.
Brugeren har efterfølgende bekræftet, at telefonen lå forholdsvis tæt på
uret under en lur, mens uret ejede sensoren. Forløbet skal derfor undersøges
som baggrundslevering med en telefon i nærheden; fysisk nærhed alene beviser
ikke, at WatchConnectivity rapporterede live-reachability.

En opfølgende optælling af de 43 ID'er afgrænser forsinkelsen: Fra Watch-
accept til første indlevering til transport gik højst **1,204 sekunder**
(median 0,117). Fra telefonens første `transportReceived` til `phoneStored`
gik højst **2,569 sekunder** (median 2,519). Telefonens transportpost skrives
i WCSession-delegatevejen **før** `DispatchQueue.main.async` til modtagerens
behandling. Den lange ventetid ligger dermed før denne registrerede
modtagelse, ikke i den efterfølgende databasebehandling. Logs adskiller ikke
OS-transportventetid, radiosituation og ventetid før delegatelevering.

Næste kodeundersøgelse skal fokusere på WatchConnectivity-baggrundslevering,
afsendelsesprioritet og genforsøg/kvitteringer. Den eksisterende kø sender
allerede nye målinger hurtigt og beskytter mod genindlevering af samme ID,
mens OS rapporterer overførslen som igangværende; denne beskyttelse må ikke
fjernes i et forsøg på at gøre leveringen hurtigere. Den konkrete test skal
ikke gentages alene for at nå en time. Ingen appkode eller ny TestFlight-
upload er ændret som led i denne loganalyse.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4269:start -->
### TestFlight 7.1.1 (4269)

- Kildecommit og tag: `87064b28e624cf1f9fe3f48c3f8579c284e1df31` / `testflight-7.1.1-4269`.
- Tests: 1007/1007 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-24T19:31:11.013219+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/0d274227-ee1b-440a-b87e-9618f21e9a5a).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4269:end -->

## Målrettet Watch-diagnostik efter den fysiske sammenligning

25. september 2026 er næste 7.1.1-kandidat klar til release-kontroller.
Kodegennemgangen fandt, at runtime-invalideringens frie fejltekst ikke indgår
i den delbare log af hensyn til privatliv, mens den strukturerede fejlkode
slet ikke blev udfyldt. Den tidligere manglende tekst beviser derfor ikke,
at watchOS leverede en tom fejl.

Kandidaten eksporterer nu tilladt fejldomæne og kode, om et fejlobjekt var
til stede, sessionens tilstand og oplyste udløbstid samt tidspunktet for
appens modtagelse af runtime-startcallbacken. Den seneste runtime-stoppost
gemmes straks lokalt med sin oprindelige build-/proceskontekst og følger
Watch-leveringsloggen, også hvis telefonens journaloverførsel forsinkes.
Fri fejltekst og userInfo tilføjes ikke til den delbare log.

Et afgrænset sammendrag måler desuden monoton forløbstid i leverede
Bluetooth-callbacks, opdelt i callbackarbejde og efterfølgende lagring af
diagnostik. Det er ikke CPU-tid eller ventetid før watchOS leverer callbacken.
Sammendraget beholder sidste og længste afsluttede callback for collectorens
levetid; der oprettes ingen ekstra timer eller logpost pr. notification.
Lokale sammendrag følger den eksisterende checkpointfrekvens. Nye felter er
valgfrie, så ældre logs fortsat kan læses uden at gøre ukendt til nul.

De otte fokuserede suites har foreløbigt kørt **502 tests uden fejl**; den
endelige releasekvittering kræver stadig hele suiten, begge simulatorbuilds
og kontrol af det af Apple valgte buildnummer. Den automatiske releaseblok
ovenfor registrerer de faktisk afsluttede kontroller og Apple-status.

**Dette er diagnostik, ikke en eftervist BLE-stabilitetsrettelse.** Efter
installation af samme nye build på iPhone og Watch er næste fysiske kontrol
én 30-minutters Watch Direct-test med skærmen i hvile det meste af tiden.
Notér start og retur til telefonen, og eksportér både den friske lokale
Watch-leveringslog og telefonens aktivitetslog. Kontroller især runtime-fejl,
callbacktider og sensor-minutter før/efter runtime-stop. En ny lang
telefonkontrol er ikke nødvendig. BLE-genforbindelse, runtime-politik,
alarmer og glukoseberegning er ikke ændret af denne kandidat.

## Fysisk Watch-/iPhone-sammenligning, 25. september 2026

4269-loggen eksporteret kl. 11:44:56 afslutter telefonkontrollen efter
brugerens overdragelse **fra Watch tilbage til iPhone** kl. 08:47.
Kontrollen er optalt efter målingstid og entydige minutintervaller, ikke efter
telefonens modtagelsestid eller den blandede 24-timers dækningsprocent:

- Watch kl. 07:48–08:47: **47/60** forventede minutmålinger.
- iPhone kl. 08:48–09:47: **60/60** forventede minutmålinger.
- Hele iPhone-kontrollen kl. 08:48–11:44: **177/177**, ingen manglende
  minutintervaller, højst to sekunder mellem målingstid og logregistrering.
  Der er ingen loggede telefon-Bluetooth-fejl eller appstarter i intervallet.
- Watch-returen blev anmodet kl. 08:47:23 og afsluttet kl. 08:47:25
  (iPhone-modtagelse kl. 08:47:26). Sidste Watch-måling og første
  iPhone-måling ligger i på hinanden følgende minutter; overdragelsen
  introducerede ikke et ekstra målehul.

Den tilhørende lokale Watch-leveringslog viste **55/55** dekodede/accepterede
målinger lagret og kvitteret af iPhone i det fulde Watch-forløb. Ti frame-gap-
hændelser omfattede 13 manglende sensor-minutter og hver en linkafbrydelse;
ingen samlings-/dekodningsfejl var registreret i disse huller. Den senere
telefonlog indeholder fortsat de samme 13 manglende minutter.

Der var 13 uplanlagte Watch-disconnects: ti `CBErrorDomain/7` og tre `/6`.
Alle skete med `scene=inactive`, `runtime=false`, og alle fulgtes af
`recoverySucceeded`. Samme proces og central fortsatte. Ingen app-iværksat
annullering er logget før den udtrykkelige retur. Den ekstra runtime blev
invalideret kl. 07:49:55 med reason `-1`, uden eksporteret runtime-fejltekst.
Det er en tidsmæssig sammenhæng, ikke bevis for normal udløbstid,
baggrundskvote, sensorfejl eller en bestemt watchOS-fejl.

**Næste udviklingsfokus:** Watch-modtagelse og genforbindelse efter
runtime-invalidering. Telefonkontrollen skal ikke gentages uden en ny
hypotese eller kodeændring. Kodegennemgangen har endnu ikke eftervist en
konkret fejl, der forklarer disse afbrydelser; en ny runtime-kæde,
baggrundsopgave-handler eller kortere timeout er derfor ikke en dokumenteret
rettelse. Afklar først callback-eksekvering og runtime-fejlen; eventuel ekstra
diagnostik skal beskrives som diagnostik. Ingen appkode, signering eller
TestFlight-upload er ændret som led i denne loganalyse.

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4268:start -->
### TestFlight 7.1.1 (4268)

- Kildecommit og tag: `eb7d20981a4c34f9a26e7a5887975e15b76804e5` / `testflight-7.1.1-4268`.
- Tests: 1006/1006 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-24T18:48:58.775113+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/84bc1f6b-db58-4080-a82e-1bb384f27739).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4268:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

<!-- testflight-7.1.1-4267:start -->
### TestFlight 7.1.1 (4267)

- Kildecommit og tag: `c11e27b135565c6fd971bdd7d4dc632986806c5a` / `testflight-7.1.1-4267`.
- Tests: 1001/1001 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-24T14:58:33.150542+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/db8aeb8a-6980-47c5-952f-ae98c7a6a286).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4267:end -->

## Opfølgning på fysisk 4268-test af Home-grafen

24. september 2026 meldte brugeren, at Home-grafen med kulhydrat/insulin stadig
giver et kort dyk ved hver åbning af den installerede 4268. 4268 ændrede ikke
grafens akseberegning eller Watch-forbindelsens BLE-genopretning.

Den efterfølgende kodegennemgang fandt to mulige årsager til dykket:
IOB/COB-kurverne indlæses asynkront, og først når de er til stede, udvides
grafens nederste akse fra den almindelige glukosegrænse til terapiområdet.
Desuden nulstillede et almindeligt Home-/forgrundsskift den beholdte øverste
akse før den asynkrone dataopdatering. Den lokale næste kandidat reserverer
terapiområdet fra første tegning, når kurverne er slået til, og bevarer den
øverste akse under almindeligt Home-/forgrundsskift. Et eksplicit dobbelttryk
på grafen kan fortsat nulstille aksen. **1007/1007** lokale XCTest-tests og
begge simulatorbuilds bestod for denne kildeændring; fysisk 4268-observation
kan ikke bevise, at kandidatens visuelle effekt er korrekt, før den er testet
på iPhone.

Der foreligger endnu ingen ny fysisk 4268-Watch-log, som viser BLE-hullerne
med de nye frame-gap-spor. De ni manglende minutter i 4267-forløbet og den
særskilte modtagerkontekst-risiko nedenfor er fortsat åbne. En grafrettelse
må ikke beskrives som en rettelse af Watch Direct-forbindelsen.

## Fysisk 4267-stabilitetstest og næste interne kandidat

24. september 2026 blev en times Libre 2 Plus EU Direct Watch-forløb sammenholdt
med den lokale Watch-leveringslog og iPhone-log. For intervallet ca. 17:05–18:05
blev 51 entydige Watch-målinger dekodet og accepteret; alle 51 blev lagret og
kvitteret af iPhone. Ni forventede sensor-minutter manglede allerede **før** en
vellykket Watch-dekodning. Flere huller lå nær CoreBluetooth-afbrydelser
(`CBErrorDomain` 6/7), men loggen kan ikke alene skelne sensor/radio/watchOS fra
delvise BLE-frames. Watch-runtime blev også invalideret i intervallet, så
timerbaseret genopretning kunne ikke forventes at køre kontinuerligt. Der blev
ikke observeret en app-iværksat annullering under de pågældende huller.

Aktivitetsloggen var tung ved åbning med mange lange Watch-poster. Skærmbilledet
"Watch transport is not reachable" beskrev øjeblikkets iPhone/Watch-transport;
en lokal Watch-log blev senere faktisk modtaget. Home-indholdets højde kunne
ændre sig ved første datavisning og ved et kortvarigt lokalt terapi-cache-miss.
Den næste interne kandidat retter disse reproducerbare UI-forløb og tilføjer
afgrænset Watch-diagnostik for fremtidige BLE-huller. Det er ikke dokumentation
for, at de ni minutters målinger nu er genoprettet; fysisk gentest er påkrævet.

En særskilt risiko er fortsat åben: Telefonen kan klassificere midlertidigt
manglende sensor-/kalibreringskontekst som terminal `invalidPayload`, hvorefter
Watch fjerner en måling fra leveringskøen. Det forekom ikke i den undersøgte
51/51-sekvens. Rettelse kræver fokuserede tests for genforsøg, uændret
kalibreringsrevision og reelt sensorskift før ændring af modtagersemantik.

Det følgende afsnit beskriver featuregrundlaget og den fysiske afprøvning;
ældre releasehistorik følger derefter.

# Apple Sundhed-bolus og kulhydrater – TestFlight 7.1.1 (4267)

Opdateret 24. september 2026. Funktionen er uploadet fra
`feature/healthkit-bolus-carbs` som **Internal / Testing** til den eksisterende
Ole Internal-gruppe i TestFlight 7.1.1 (4267). Ingen app er automatisk
installeret eller startet på fysiske enheder. 4266-tagget og dets kilde er
uændret.

- Udgivet udgangspunkt: `testflight-7.1.1-4266`, kildecommit
  `a54cbcb492d3c1c411de5ed52cc6260350c69cb9`. Featuregrenen blev
  oprettet fra den efterfølgende videreførte commit
  `74f69be9bed5bc56b5eceefaa453526683341b23`, så release- og
  statusændringerne efter 4266 blev bevaret. Den testede appkode, nye tests og
  funktionsvejledning er gemt i commit
  `eaf4773d2204a5c0330cddd4af7bf9d9315c1d06` (tree
  `decbd3298473b5a2b18ac94cd5488e107237e0a8`). Buildnummerændringen blev
  testet særskilt, committet som release-checkpoint
  `c11e27b135565c6fd971bdd7d4dc632986806c5a` og tagget
  `testflight-7.1.1-4267`, før arkiv og IPA blev bygget fra tagget.
- To importkontakter er som standard slukket. Brugeren giver separat læseadgang
  og vælger en faktisk Apple Sundhed-kilde for insulin og kulhydrater. Den
  eksisterende glukoseeksport er uafhængig. Kun eksplicit bolusklassificerede,
  tidsmæssigt entydige insulindoser og enkelte kulhydratposter bliver
  behandlinger; basal og uklare poster bidrager ikke til IOB/COB. Oprindeligt
  tidspunkt, HealthKit-UUID og kilde bevares i Core Data-model v33.
- Observer- og anchored queries håndterer paginering, genstart, efterregistrering,
  dokumenterede sletninger, kildevalg og genforsøg. Et anker flyttes først efter
  varig lokal lagring. Status er ufuldstændig under fler-siders import, ved
  læse-/skrivefejl og ved relevante uklare poster. Samme HealthKit-UUID
  genimporteres ikke. Eksakt delt oprindelses-ID giver en eksisterende ekstern
  import forrang; tid og mængde alene slår aldrig to behandlinger sammen.
  Health-importerede behandlinger sendes ikke automatisk til Nightscout eller
  tilbage til Sundhed. Eksisterende beregningsmodeller, ekstern kildeprioritet,
  Watch-transport og friskhedsregler anvendes uændret.
- Syntetiske, isolerede tests: **17/17** i `HealthKitTherapyImportTests`.
  Den **fulde XCTest-suite bestod 1001/1001**, 0 fejl og 0 skipped, inklusive
  backup-provenienstesten og relevante Watch/Libre-, Nightscout- og
  TherapyMetrics-tests. Projektets offline Python-kontroller bestod
  **12/12, 30/30, 17/17, 24/24 og 40/40**. Både iPhone- og
  Watch-simulatorbuilds bestod. Det autoritative release-tree-`.xcresult`,
  build-, arkiv-, eksport- og uploadlogs ligger lokalt under
  `build/testflight-7.1.1-4267/` (ignoreret af Git). Featurekontrol før
  versionsændringen ligger i `build/local/healthkit-feature-final-3/`.
  De tidligere **983/983** hører alene til 4266-baselinen.
- Åbent for intern afprøvning af 4267: rigtige HealthKit-kilder, faktisk læseadgang,
  baggrundslevering, korrektion/sletning og iPhone/Watch-friskhed skal
  efterprøves fysisk. Apple afslører ikke fuld læseadgang; et
  synkroniseringstidspunkt er ikke bevis på komplette data. Kilder uden delt
  oprindelses-ID kan ikke deduplikeres sikkert
  mod en anden import alene ud fra tid og mængde. Den særskilte
  `invalidPayload`-risiko og de historisk dokumenterede full-suite-fejl nedenfor
  er fortsat åbne. Se [førstegangsopsætning og fysisk testplan](HEALTHKIT-THERAPY-IMPORT.md).

4267 fulgte den faste tag-baserede proces. Det næste TestFlight-build kræver
en ny, versionsspecifik **GO UPLOAD**. Ingen ny API-nøgle eller ændring af
releaseautomatiseringen indgik i denne feature.

---

<!-- testflight-7.1.1-4266:start -->
### TestFlight 7.1.1 (4266)

- Kildecommit og tag: `a54cbcb492d3c1c411de5ed52cc6260350c69cb9` / `testflight-7.1.1-4266`.
- Tests: 983/983 bestået; 0 fejlet; 0 skipped. iPhone- og Watch-simulatorbuilds bestod.
- Apple-status (2026-09-24T13:36:52.453398+00:00): [Internal / Testing](https://appstoreconnect.apple.com/apps/6795645396/testflight/ios/ebccc754-ccd5-4354-8b6e-063f3dd05248).
- Eksisterende intern gruppe: Ole Internal er bekræftet tilknyttet.
- Åbne problemer og fysisk testbehov: se de øvrige afsnit i dette dokument; TestFlight-uploaden løser dem ikke.
<!-- testflight-7.1.1-4266:end -->

De følgende afsnit bevarer integrations- og testhistorikken før denne udgivelse.

# 7.1.1-releaseforløb før endeligt upload

Opdateret 24. september 2026. Brugeren har nu givet udtrykkeligt **GO UPLOAD for
7.1.1**, inklusive automatisk buildnummer, tracked versionsændring,
checkpoint/push/tag, signering, arkiv/IPA, upload til app `6795645396`,
tilknytning til **Ole Internal** og efterfølgende statuscommit. Tilladelsen
skal genbruges for denne release; der skal ikke spørges om et nyt GO UPLOAD
eller et manuelt buildnummer.

## Permanent automatisering og faktisk verifikation

- Udgangspunkt: integrationsgren `integration/upstream-7.1.1`,
  dokumentationscommit `48a1ccc59fba38c752c8dddff778fdf836307d71` og uændret
  appkodecommit `f90b1dcb1d716aea41a0c68be7c6a47cc405ceee`.
- `scripts/apple_release.py` læser Apples offentlige API med en ekstern ES256
  API-nøgle. Alle sider af builds og buildUploads samt den aktuelle versions
  eksplicitte resultater kontrolleres. Nummeret vælges automatisk over alle
  registrerede numre; igangværende og fejlede uploads medregnes.
- `scripts/release-testflight.py release` håndterer automatisk allokering,
  tracked buildnummer, fuld release-tree-test, checkpoint/push/tag, arkiv og
  IPA fra tagget, source/signaturkontrol, direkte upload af den verificerede
  IPA, op til 15 minutters processing, intern gruppetilknytning og statuscommit.
  En optaget slot før upload medfører nyt nummer og nye test-/buildprodukter;
  gamle tags bevares. Uklar upload undersøges uden blind gentagelse.
- `AGENTS.md`, `docs/MAC-BUILD.md` og `docs/workspace-AGENTS.md` beskriver den
  faste proces. Den lokale parent-workspace `../AGENTS.md` peger nu også på
  den aktuelle 7.1.1-worktree. Personlig API-konfiguration er ignoreret/afvist
  fra Git. Ingen nye værktøjer eller dependencies er installeret.
- Nye lokale Python-resultater: **12/12, 30/30, 17/17, 24/24 og 40/40**.
  De 24 release-guards inkluderer syntetisk Git-checkpoint/push/tag/status,
  fuld genallokering/gentest ved nummerkonflikt, versionsspecifik uploadtilladelse,
  uændrede tags, direkte IPA-upload og afvisning af usikker status.
  De 40 API-tests dækker authentication, pagination, numerisk valg, processing,
  transient GET-retry og bekræftet intern gruppetilknytning. Alle tests er offline
  med syntetiske data og midlertidige repositories; fixture-numre i logs er ikke
  rigtige Apple-buildnumre.
- Shell-/Python-syntaks og diff-kontrol består. **1149 app-/projekt-/XCTest-filer**
  matcher den tidligere testede appkode byte-for-byte. Der er ikke lavet ny
  appkode. Den senere 4264-release-tree blev testet særskilt med **983/983**
  XCTest og begge simulatorbuilds; et nyt nummer udløser igen alle kontroller.
- GitHubs eksisterende adgang fungerer med release-scriptets normale Git-kald;
  `push --dry-run` bestod uden nye credentials eller konfigurationsændringer.
- Logs og bevis ligger lokalt under `build/release-automation-7.1.1/`:
  `python/logs/`, `auth-check/result.log`, `auth-check/release-attempt.log` og
  `source-scope.json`. De pushes ikke.

## Signering og nummerering før næste forsøg

App Store Connect-adgangen er nu konfigureret uden for Git med en Admin-teamnøgle
og ejerbegrænsede filrettigheder. Et læsende opslag på den eksisterende app
`6795645396` lykkedes. Xcodes CLI kunne ikke bruge det synlige Apple-login til
lokal distributionseksport, og en App Manager-teamnøgle blev afvist til
cloud-signering. Den godkendte Admin-teamnøgle gennemførte derefter en
**lokal distributionssigneret eksport** fra det eksisterende 4264-arkiv.
Ingen nøgleindhold er lagt i projektet.

Det første automatiske releaseforsøg testede **983/983 XCTest** uden fejl eller
skipped, byggede både iPhone og Watch til simulator, checkpointede/pushede
`435115f7f7d434030c8be468d6a628aa8e5b2b33` og oprettede det uflyttede
tag `testflight-7.1.1-4264`. Det lokale udviklingssignerede arkiv blev kontrolleret
for alle fem bundles. Eksporttrinnet i den daværende proces stoppede, før der
blev uploadet. Apples API viser nu 4264 som `AWAITING_UPLOAD`, ikke som et
modtaget eller testbart build. Den efterfølgende manuelle eksport var kun en
signeringsprøve; den er ikke uploadet.

Den næste automatiske kørsel valgte **4265** og testede netop den release-tree
med **983/983** beståede XCTest, 0 fejl/skipped og begge simulator-builds.
Checkpoint `e150560769e467c6c801b931c586e3c5b811118f` blev pushet med det
uflyttede tag `testflight-7.1.1-4265`. Både det signede Release-arkiv og den
distributionssignerede IPA blev oprettet og kontrolleret for de fem bundles.
Ingen IPA er uploadet: Xcodes eksport oprettede selv et tomt `AWAITING_UPLOAD`
hos Apple, som den gamle upload-guard fejlagtigt klassificerede som et fremmed
upload. Apple viser nu både 4264 og 4265 som `AWAITING_UPLOAD`, uden modtaget
Build for 7.1.1. Begge tags og de lokale produkter bevares.

Release-scriptet er nu rettet til at sende Admin-teamnøglens eksterne sti og
ikke-hemmelige ID'er til Xcodes understøttede signeringsflag. Det registrerer
Apple-status før eksport og det præcise ID på en ny, tom eksportreservation efter
eksport. Kun samme tomme ID må accepteres før altool-upload; andre poster
stopper eller udløser ny allokering. **24/24** syntetiske release-guards består,
inklusive den nye reservationstest. Den næste allokerede kandidat er **4266**;
den skal testes, checkpointes, tagges, bygges og verificeres særskilt før upload.

Den separate `invalidPayload`-risiko og fysisk Watch-afprøvning er stadig åbne.
Ingen fysisk iPhone eller Watch er installeret, startet eller ændret. De følgende
integrationsafsnit bevarer tidligere resultater og fejl som historik.

---

# Projektstatus – officiel 7.1.1-integration

Opdateret 24. september 2026. Den officielle opdatering er integreret på
`integration/upstream-7.1.1` i `../xdripswift-upstream-7.1.1`.
**Dette er ikke en TestFlight-udgivelse. Der er ikke uploadet eller installeret
noget på fysiske enheder.** 7.0.0 (4263) er fortsat det seneste bekræftede
Internal / Testing-build; dets historiske kildebeskrivelse nedenfor er bevaret.

## Rettelser efter integrationens første testkørsel

Brugeren godkendte de konkrete releaseblokeringer rettet med “fix det” og har
allerede godkendt upload af 7.1.1 med “opload”. Der kræves ikke et nyt GO UPLOAD
for denne samme udgivelse. **Upload er endnu ikke udført**: App Store Connect
har ikke kunnet kontrolleres gennem det tilgængelige browserværktøj, og næste
buildnummer må fortsat ikke gættes. Intet release-tag, signeret 7.1.1-arkiv
eller IPA er oprettet.

Kode-/testrettelserne er committet som
**`f90b1dcb1d716aea41a0c68be7c6a47cc405ceee`**, oven på
`200afbb03e525e4ce70f9c16eb491db17c874fa5`
(integrationskoden `a0a4a101c921b41e2942873f2bf58883bddb707f` med efterfølgende
statusdokumentation). Den præcise testede lokale diff og 1220 hashes af
versionerede filer uden dokumentation er bevaret lokalt i
`build/release-fixes-7.1.1/source-before-tests.patch` og
`tested-source-hashes.json`. Resultaterne nedenfor er nye kørsler af den rettede
kode; de historiske fejl og deres oprindelige bevis er bevaret længere nede.

De konkrete ændringer er:

- Dexcom-batteriets seks timers opstartsfilter gælder kun de to
  Dexcom-batterialarmtyper. Andre alarmtyper, herunder glukose og manglende
  målinger, bliver ikke undertrykt af dette batterifilter. Alarmgrænser,
  snooze, delegation og Watch-lokal alarmkode er uændrede.
- Nightscout-treatment-download gemmer URL/port før forespørgslen og bruger
  samme kilde ved præcise ID-opslag. Forældede svar og fortsættelser afvises
  igen på Core Data-køen før import, kvittering eller sletningsmarkering.
  Seks isolerede tests dækker URL-/portskift og den uændrede normale vej.
  Dette er en afgrænset rettelse af download/afstemning, ikke en ny atomisk
  transaktion for alle treatment-uploadveje. Glukosehistorikkøen er uændret.
- Statistikvisningens heltalsfordeling håndterer matematisk ens decimalrester
  deterministisk trods binær afrundingsstøj. Reelle forskelle bevarer deres
  rækkefølge; procent- og minuttotaler bevares. Glukoseberegning ændres ikke.
- CareLinks syntetiske hukommelseslager beskytter samtidig load/save/clear.
  Logout-testen holder et mock-svar eksplicit tilbage, og therapy-testen
  isolerer sin patientopsætning fra separat auto-selection/KVO-polling.
  Appens Keychain-lager og loginadfærd er uændrede.
- Core Data-roundtriptestene venter på afsluttet save i parent-testlageret, bruger
  permanente object-ID'er
  og nulstiller begge konteksters cache. Roundtriptestene bruger et
  hukommelseslager; de er ikke bevis for diskvarighed. Migrationstesten bruger sine private
  konteksters køer. Appens Core Data-manager og migrationsmodeller er uændrede.
- Tre GS1-testforventninger er rettet til de faktisk indkodede serienumre;
  en ekstra regression bevarer et ægte indledende 1-tal. Parseren er uændret.
  Dexcom-statustesten sammenligner de korrekte lokaliseringsnøgler frem for
  engelske tekster på en dansk simulator. Submission-kontrollerne er bevaret.

Alle 228 eksisterende metoder i de seks ændrede testfiler er bevaret, og
11 regressioner er tilføjet. Ingen tests er slået fra eller gjort til forventede
fejl. Bluetooth/reconnect, sensoridentitet/-overdragelse, Watch/Libre,
durability/restore, kalibrering, smoothing, alarmansvar og snooze er uændrede.
Ingen nye funktioner, dependencies, Apple-ændringer eller fysiske installationer.

Den første kompilering i denne rettelsesrunde stoppede ved en ældre test, som
læste og skrev direkte til det nu private syntetiske tokenfelt; ingen XCTest
blev kørt. Den bruger nu samme trådsikre load/save-API som andre forbrugere. Loggen
`build/release-fixes-7.1.1/logs/all-xctest.log` er bevaret særskilt.

Den afsluttende kørsel har **983/983 beståede tests, 0 fejl, 0 skipped** i den
færdige `.xcresult`; `xcodebuild` afsluttede med exit 0 / `TEST SUCCEEDED`.
De ti konkrete tidligere fejl er hver især slået op som bestået i resultattræet.
Den tidligere røde kørsel nedenfor ændres ikke til grøn med tilbagevirkende kraft.

| Kontrol på den rettede kode | Resultat | Lokalt bevis under `build/release-fixes-7.1.1/` |
| --- | --- | --- |
| Hele `xdripTests`, iPhone 17 / iOS 27 simulator | **983/983**, 0 fejl/skipped | `full-v2/results/AllTests.xcresult`, `logs/all-xctest-v2.log` |
| De otte krævede suites, som delmængde af samme fulde kørsel | **490/490** | `full-v2/results/stability-summary.json` og tilhørende Xcode-summary/test-tree |
| De otte Windows-durability-tests plus restore-regressionen | **9/9**, hver metode kontrolleret | `regression-comparison.json` |
| De 11 nye regressioner og de ti tidligere fejlede metoder | **Alle bestået**, navne kontrolleret i resultattræet | `regression-comparison.json` |
| Offline Python-kontroller | **12/12, 30/30, 17/17, 8/8** | `python/logs/` |
| iPhone-simulatorbuild, scheme `xdrip` | **Bestået** | `simulator-builds/logs/iphone-build.log` |
| Watch-simulatorbuild, scheme `xDrip Watch App` | **Bestået** | `simulator-builds/logs/watch-build.log` |
| Fem produktidentiteter, version og Watch-indlejring | **Bestået**, version 7.1.1 / udviklingsfallback 4231 | `simulator-products.json` |

De otte krævede suites består af LibreWatch 259, Troubleshooting 87,
WatchRefresh 41, PhoneRefresh 25, Snapshot 6, Delivery 30, NightscoutHistory 26
og RootHomeInteraction 16. De berørte øvrige suites består også: CareLink
108/108, DexcomG6SensorLabel 22/22, DexcomG7Calibration 41/41,
FollowerBackgroundKeepAlive 26/26 og GlucoseRangeDistribution 16/16.
Disse tal er delmængder af 983, ikke ekstra testkørsler.

De 11 nye metoder, alle bestået:

- `testMemoryTokenStoreConcurrentAccessKeepsWholeCredentials`
- `testSerialPreservesLeadingDigitsAfterApplicationIdentifier`
- `testDexcomBatterySettlingNeverSuppressesOtherAlertKinds`
- `testAllocatorKeepsDecimalTiesStableAcrossEquivalentWeights`
- `testAllocatorKeepsGenuinelyDifferentRemaindersOrdered`
- `testTreatmentBulkResponseAfterSiteSwitchCannotImportUpdateOrAcknowledge`
- `testTreatmentBulkResponseAfterPortSwitchCannotImportUpdateOrAcknowledge`
- `testTreatmentSiteSwitchDuringExactLookupPreservesEntriesAndStopsLookups`
- `testTreatmentPortSwitchDuringExactLookupPreservesEntriesAndStopsLookups`
- `testTreatmentReconciliationRechecksSourceBeforeApplyingExactResponse`
- `testTreatmentUnchangedSourceImportsUpdatesAndConfirmsDeletion`

Xcodes efterfølgende diagnoseindsamling ramte samme 600-sekunders timeout som
før; testkørslen selv sluttede normalt uden host-crash. Den færdige resultatpakke
og exitstatus er kontrolleret efter timeouten. Den er ikke talt som en testfejl
eller skjult i loggen. Simulator- og testbuilds genbrugte eksisterende DerivedData
fra første 7.1.1-kørsel; de nye logs/resultatpakker har egne stier og overskriver
ikke de tidligere fejlbeviser. Ingen fysisk enhed eller ekstern testtjeneste blev
brugt. Alle 1220 ikke-dokumentationsfiler matcher den efterfølgende kodecommit
byte-for-byte; manifestet angiver både testens oprindelige HEAD og kodecommitten.

Den separate `invalidPayload`-risiko og fysisk Watch-test er stadig åbne.
Simulatorresultater beviser ikke fysisk Bluetooth-stabilitet eller hørbare
alarmer. Når Apples buildnummer er bekræftet, skal det sættes i den tracked
versionsfil **før** release-scriptets nye testkvittering, checkpoint/push, tag,
arkiv/IPA fra tagget og verifikation. Udviklingsfallback 4231 må ikke uploades.

## Kildegrundlag og konfliktløsning

- Uændret checkpoint før opdateringen: `checkpoint/post-testflight-4263`,
  `5a0ce985c86909e3827970f4487ca573bd46a7a5`.
- Officiel kilde: `JohanDegraeve/xdripswift`, tag **7.1.1**, verificeret til
  `c268542e64626c564e626658fa9a6b90a059ada4`.
- Integrationskodecommit: **`a0a4a101c921b41e2942873f2bf58883bddb707f`**,
  med checkpointet og det officielle tag-commit som de to forældre. Det er et
  integrationscheckpoint, ikke et release-tag. Statuscommitten `200afbb03e525e4ce70f9c16eb491db17c874fa5`
  efter denne kodecommit ændrede kun dokumentation; den nyere rettelsesrunde
  er beskrevet ovenfor.
  Det lokale reference-tag hedder
  `upstream/7.1.1`; det er ikke et TestFlight-tag og pushes ikke.
- Der er foretaget en konkret trevejssammenfletning, ikke en erstatning med
  upstream-filer. De 16 konfliktfiler er løst enkeltvis.
- Projektfilen indeholder både alle officielle nye kildefiler og vores
  Watch-/testfiler, uden dobbelte source-memberships. Team, fem bundle IDs,
  entitlements/App Groups og kildecommit-stempling er bevaret. Alle fem
  simulatorprodukter har marketingversion **7.1.1**.
- Watch-status har fået upstreams therapy metrics gennem den eksisterende
  samlede statuslevering. Watch-ejerskab, handoff, recovery, lokal målingskø,
  restore-rettelse, alarmansvar og snooze er bevaret. Ingen ny statuskoordinator
  eller Apple Sundhed-insulinimport er tilføjet.
- Telefonens officielle Libre-frameassembler og ankomsttid bruges sammen med
  vores ejerskabs-/pausekontroller. Den eksisterende pausekontrol blev flyttet
  før upstreams udtrukne fælles connect-helper, så den fortsat stopper discovery.
  Watch-modtagerens lagrings-/kvitteringsmetoder og parent-store completion er
  uændrede. Køskrivefejl blokerer fortsat ikke Watch-lokal visning eller alarmer.
- Nightscouts officielle upsert-ændring var allerede tilbageført med stærkere
  historikkø-/site-/revisionkontroller. Den er ikke implementeret dobbelt.
  Vores præcise SGV-sletning og kvitteringskø er bevaret; officiel afstemning
  af slettede treatments er indarbejdet.
- HealthKit beholder vores versionerede, serielle retry-kø. Officielle
  forgrund-/unlock-genforsøg, validering mod aktuelle Core Data-værdier og
  præcis sletning af skjulte målings-ID'er er integreret i samme kø. En ny
  syntetisk regression dækker bevarede revisioner og sen completion efter
  sletning/genoprettelse.
- Officiel trend-/model-/backup-/UI-/Dexcom-funktionalitet er med. Diagnosejournal
  og klinisk kø forbliver adskilte. Accepterede direkte målinger logges efter
  efterbehandling; Watch-historik går fortsat uden om live-alarmvejen.
- Testens telefonparser har fået det krævede `newestReadingDate`-argument.
  En forældet logfilter-forventning er tilpasset det officielle format, hvor
  enheden står i rapporthovedet. Ingen test er deaktiveret.
- Resultatparseren skelner nu mellem XCTest-klassen og dens extensions, når
  upstream placerer flere testklasser i samme Swift-fil. De syv nye
  `RootHomeStatisticsEasterEggTests` tilskrives ikke længere fejlagtigt
  `RootHomeInteractionTests`. Intet krav eller testudvalg er fjernet;
  parserens syntetiske ejerskabs-/resultatkontroller er udvidet til 30.
- Mac-værktøjer og signeringsopsætning er genbrugt uden installationer eller
  Apple-ændringer. `codemagic.yaml` er urørt. Release-commitbeskeden har nu
  `[skip ci]`; workflows har ingen aktive push/tag-triggere.

## Historisk verifikation før release-rettelserne

Resultaterne for 4263 nedenfor må ikke bruges som bevis for denne integration.
De nye logs og `.xcresult` ligger under `build/upstream-7.1.1-integration/`.
Den første kompilering stoppede ved det nye parserargument; den er bevaret i
`initial-full/`. Den efterfølgende fulde suite og den afsluttende Watch-regression
rapporteres separat:

| Kørsel | Faktisk resultat | Bevis |
| --- | --- | --- |
| Fuld `xdripTests`, før logtest-tilpasning | **972 udført; 962 bestået, 10 fejlet, 0 skipped** | `full-v2/results/AllTests.xcresult`, `full-v2-summary.json`, `full-v2-test-tree.json` |
| Afsluttende otte Watch/Libre-suiter | **484 udført; 484 bestået, 0 fejlet, 0 skipped**, bekræftet i færdig `.xcresult` og parser | `final-ci/results/Verification.xcresult`, `final-ci/results/stability-summary.json`, `final-ci/logs/xctest-verification.log` |
| Officiel Dexcom G7-statustest med engelsk sprog | **1/1 bestået** | `english-status.xcresult`, `english-status-summary.json` |
| Offline Python-kontroller | **12/12, 30/30, 17/17 og 8/8** | `python-final/logs/` |

Den fulde suites afsluttende konsollinje talte kun sidste test-host-proces
(748 tests); de **972** ovenfor er Xcodes samlede `.xcresult` inklusive
host-genstarter. Den fulde suite er ikke efterfølgende omklassificeret som grøn.
Appkoden er den samme i fuld kørsel og afsluttende regression; logtestens
forventning og resultatparseren er de beskrevne efterfølgende testværktøjstilpasninger.
Alle 617 kilde-/test-/projekt-/modelhashes fra den afsluttende kandidat blev
kontrolleret uændrede ved integrationens commit. Manifestet er
`tested-source-hashes.json`; testens oprindelige Git HEAD var basiscommitten,
fordi sammenfletningen endnu ikke var committet, da XCTest startede.

Den afsluttende udvælgelse består af `LibreWatchValuePipelineTests` 259,
`TroubleshootingLogTests` 87, `WatchRefreshCoordinatorTests` 41,
`WatchPhoneRefreshServiceTests` 25, `WatchSnapshotSemanticsTests` 6,
`WatchDeliveryEvidenceTests` 30, `NightscoutHistoryWriteTests` 20 og
`RootHomeInteractionTests` 16. De otte `testSubmission…`-metoder og
`testSubmissionRestoreSelectsNewerFileReadingAfterInitialReadFailure`, som
navngives i 4263-afsnittet nedenfor, er genkørt og bestået i denne integration.
Den nye `testHealthKitCadenceDeletionRetainsOtherRevisionsAndSurvivesRestart`
er også bestået. Dette er nye resultater, ikke genbrug af de historiske 475/475.

Den fulde kørsel indeholder desuden blandt andet beståede officielle suites:
`BasalInjectionTests` 24/24, `BatteryHistoryTests` 20/20,
`BgReadingTrendTests` 4/4, `BluetoothSignalStrengthTests` 17/17,
`GMIStatisticsTests` 6/6, `Libre2FrameAssemblerTests` 3/3,
`LiveActivityWarmupTests` 7/7, `TherapyMetricsTests` 48/48 og
`RootHomeStatisticsEasterEggTests` 7/7. Ingen fysiske enheder eller
personlige testdata blev brugt.

Xcodes efterfølgende simulator-diagnoseindsamling bruger igen op til 600 sekunder
og kan melde timeout, ligesom baseline. XCTest-resultaterne ovenfor kommer fra
selve testkørslerne; diagnoseindsamlingen er ikke talt som beståede tests.

Begge separate simulatorbuilds er bestået (iPhone `xdrip` og Watch
`xDrip Watch App`), med logs i `simulator-builds/logs/`. Kontrollen i
`simulator-products.json` bekræfter korrekt indlejring og alle fem identiteter.
Build **4231** er alene den bevarede udviklingsfallback i disse simulatorprodukter,
**ikke** et valgt eller bekræftet næste TestFlight-buildnummer.

En isoleret native macOS/Core Data-kontrol migrerede en SQLite-database oprettet
med checkpointets præcise v27-model til den officielle v32-model og genåbnede
den i en tredje proces. Otte syntetiske records og 22 værdi-/relationskontroller
bestod ved både migration og genåbning: målings-ID/værdi/tid, kalibrering/sensor,
alarmer, snooze og periferidata. Den gamle kilde-model var utilgængelig under
migrationen. Derfor blev de officielle historiske modeller ikke ændret.
Bevis: `build/migration-v27-v32-audit/summary.json`, `authoritative.log` og
`reopen.log`. Dette er macOS-migrationsbevis, ikke test på alle understøttede
fysiske iOS-versioner.

## Historiske fund før release-rettelserne

Dette afsnit bevarer de tidligere fejl og vurderinger. Deres aktuelle status
fremgår af rettelsesafsnittet ovenfor; de er ikke slettet fra historikken.
Den daværende fulde suite var ikke grøn. Nye fund må ikke kaldes gamle fejl alene på grund
af tidligere suiteproblemer. Sammenligningen bruger den oprindelige rå log
`../xdripswift/build/local-setup-20260923/logs/all-xctest-iphone17.log` og den nye
resultatpakke (`baseline-comparison.json`):

| Test | Sammenligning/status |
| --- | --- |
| `BluetoothPeripheralDisplayStatusTests.testNewPeripheralPersistsFalseActivationSuccessByDefault` | Tidligere fejlet, nu bestået. |
| `DexcomG6SensorLabelTests.testDecodesAllObservedSensorLabels` | Samme tre strengafvigelser som baseline; stadig fejlet. |
| `DexcomG6SensorLabelTests.testRoundTripsSensorStartMetadataThroughCoreData` | Samme Core Data 133000-fejl som baseline. |
| `DexcomG6SensorLabelTests.testMigratesExistingSensorFromV26ToV27` | Crash; den gamle rå log viser også host-genstart ved denne metode, selv om den tidligere oversigt ikke navngav den. Den særskilte v27→v32-migration ovenfor er en anden test. |
| `CareLinkTests.testBlockedTherapyImportCannotBlockGlucoseOrAnotherPoll` | Tidligere crash; nu assertion-fejl. Fejltypen er ændret og fortsat åben. |
| `CareLinkTests.testSlowLogoutCannotClearANewerSession` | Tidligere bestået, nu crash. **Ny uafklaret regression**, ikke mærket som kendt baselinefejl. |
| `DexcomG6SensorLabelTests.testRoundTripsDexcomG7LabelAndConnectionSettingsThroughCoreData` | Ny officiel test fejler med Core Data 133000; ingen tilsvarende baseline-metode. Uafklaret. |
| `DexcomG7CalibrationTests.testCalibrationStatusShortDescriptionsAndSubmissionGating` | Fejler på danske strenge; uændret test består med engelsk sprog. |
| `GlucoseRangeDistributionTests.testClinicalTIRBucketsShareWholePercentAndMinuteAllocation` og `testLargestRemainderPreventsIndependentRoundingFromProducing101Percent` | To nye officielle testfejl, reproduceret fra uændret upstream-kode. |
| `TroubleshootingLogTests.testActivityLogFilterMatchesRenderedMessagesAndRestoresFullListForBlankText` | Fejlede i fuld kørsel; logformat-forventningen er tilpasset, og testen består i afsluttende regression. |

De fem tidligere CareLink-crashmetoder `testAllPersonalGlucoseFamilies`,
`testCarePartnerResolvesLinkedPatientsAndScopesPeriodicRequest`,
`testPeriodicCompatibilityEndpointFallback`,
`testPumpOnlyPeriodicPayloadRemainsUsableDuringSensorGap` og
`testSuccessfulEmptyRouteTakesPrecedenceOverLaterFallbackErrors` består nu.
Ingen af disse resultater ændrer den historiske 4263-rapport.

Følgende er holdt adskilt fra integrationen:

- Officiel afrundingskode giver `[3, 88, 9]`, hvor to nye tests forventer
  `[4, 87, 9]`. Uændrede kilde-/testfiler er sammenlignet byte-for-byte med
  `c268542`, og resultatet er reproduceret i en native Swift-kørsel.
  Bevis: `build/upstream-baseline-reproduction/`.
- En ny officiel Dexcom G7-test forventer engelske statustekster, men får de
  officielle danske lokaliseringer på denne simulator. Den samme uændrede test
  er efterfølgende kørt isoleret med `-testLanguage en -testRegion US` og bestod
  **1/1**, dokumenteret i `english-status.xcresult` og
  `english-status-summary.json`. Den danske fejl er bevaret, ikke skjult.
- **Officiel Dexcom-alarmfejl:** den nye batteri-opstartskontrol i
  `AlertManager.checkAlertAndFire` tester ikke alarmtypen. Ved en Dexcom-batteripakke
  og hardware yngre end seks timer eller ukendt alder kan den også undertrykke
  glukosealarmer og missed-reading-planlægning. Kaldesti og kode er verificeret
  mod upstream; der er ikke foretaget fysisk alarmtest. Almindelige Libre-pakker
  og vores Watch-lokale alarmvej går ikke gennem denne kontrol. En rettelse af
  selve alarmreglen er en særskilt opgave, ikke udført her.
- Officiel Nightscout-treatment-afstemning tager site-snapshot efter den første
  netværksrespons. Et serverskift under forespørgslen kan derfor føre til kontrol
  mod en forkert server. Dette er et kodegennemgangsfund i den uændrede officielle
  treatment-vej; vores sitebundne glukosekø er bevaret. Ikke fysisk reproduceret.
- Den separate `invalidPayload`-risiko fra 4263 og fysisk Watch-test af
  forgrund/baggrund, reconnect, offline-efterlevering, alarmer og snooze er fortsat
  åbne. Simulatorresultater dokumenterer ikke fysisk Bluetooth-stabilitet eller
  hørbare alarmer.

Der er **intet nyt release-checkpoint/tag, signeret arkiv eller IPA**.
Release kræver afklaring af de nye relevante testfejl samt et aktuelt bekræftet
buildnummer hos Apple. Browserkontrollen afviste adgang til App Store Connect;
der er ikke forsøgt omgåelse, og der er ikke gættet på 4264 eller kopieret et
upstream-buildnummer. Når det er afklaret, sættes nummeret i den versionerede
`xDrip/Version.xcconfig` **før** release-scriptets tests, checkpoint/push, tag og
arkiv/IPA fra tagget. Brugerens senere “opload” godkender upload af denne version; Apple-nummeret og
den faste releaseproces mangler fortsat som beskrevet ovenfor.

---

# Projektstatus – post-TestFlight 4263 checkpoint

Opdateret 24. september 2026. Version **7.0.0 (4263)** er uploadet til den
eksisterende TestFlight-app og står som **Internal / Testing**. Den indeholder
Windows-patchen til Watch-målingskøen, de nyere Mac-rettelser og den testede
restore-rettelse. **475/475 relevante XCTest-tests bestod før upload.**
Ingen fysisk enhed blev installeret eller startet under opgaven.

**4263 er sidste build efter den gamle proces.** Det blev bygget fra den lokale
integrations-worktree med ikke-committede ændringer, **ikke** fra et på forhånd
pushet release-tag. Branch `checkpoint/post-testflight-4263` bevarer koden og
den nye release-proces *efter* uploaden; der oprettes intet retroaktivt
`testflight-7.0.0-4263`-tag. Fra næste build gælder
**test → checkpoint/push → tag → build fra tag → verify → GO UPLOAD → TestFlight → status**.
Se [AGENTS.md](../AGENTS.md) og [Mac-build-processen](MAC-BUILD.md).

## Kilde og adskilte arbejdskopier

- Remote: `https://github.com/Don-Olsen/xdripswift.git`.
- Den bevarede integrationsworktree er `../xdripswift-watch-reading-integration`.
  Den permanente branch er `checkpoint/post-testflight-4263`. Første commit
  `bbd19bdef2a97847e82b12e08e7c2a28993d3d74` gemmer præcis de fire
  Swift-kode- og testfiler, som 4263 brugte. En efterfølgende commit gemmer
  release-proces, projektmetadata og dokumentation.
- Den historiske integrationsbasis var overleveringscommitten
  `7656891576a25246cf12c33214efa81cc88076dd`.
- Overleveringscommitten ligger oven på den nyere appkode
  `d09bac575d9622d1368cbba0dc3039862d997ed3` og ændrer kun dokumentation.
  Den oprindelige Mac-arbejdskopi `../xdripswift` står fortsat på
  `fix/nightscout-safe-history-upsert` ved `d09bac57`.
- Windows-udkastets basis var
  `e11a6f4d3674b0ef58f1ac5159fcf0aac7ca8c21`. Den bevarede patch er
  [watch-reading-durability.patch](handoff/watch-reading-durability/watch-reading-durability.patch)
  (SHA-256 `ced1bf72d67cc9839cfc9907d1a0060895d28b3a32ef4dedb8df49eb127918ed`).
  [README](handoff/watch-reading-durability/README.md) og
  [code-review](handoff/watch-reading-durability/code-review.md) beskriver
  overførslen og den kendte restore-fejl. Det oprindelige udkast var ikke bygget
  eller testet på Mac.

Swift-integrationscommitten ændrer kun fire filer:
`xDrip Tests/LibreWatchValuePipelineTests.swift`,
`xDrip Watch App/DataModels/WatchStateModel.swift`,
`xDrip Watch App/Views/LibreDirectView.swift` og
`xDrip/Managers/Watch/LibreWatchDirectSession.swift`.
Den præcise diff, som XCTest og simulator-builds brugte, ligger i
`build/integration-20260924/integrated-swift-tested.patch`
(SHA-256 `cfc9262a113f78b639cdbe358eb541cea0a7133b018efa8bcd664d54cdf3ef9f`).
Den er 416 tilføjelser og 28 sletninger i forhold til overleveringscommitten.
`docs/MAC-BUILD.md` og `scripts/local-build.sh` kom oprindeligt fra den
tidligere Mac-arbejdskopi. Signaturkontrollen blev siden rettet til Apples
standard-Keychain-gruppe og genkontrol af arkiv/IPA; den permanente version
af filerne ligger i procescommitten. Denne efterfølgende procesændring ændrer
ikke 4263-appkoden. Den ignorerede
`xDripConfigOverride.xcconfig` er også kopieret lokalt; den indeholder
teamvalg, ikke nøgler eller certifikater. `codemagic.yaml` er urørt.

## Integreret adfærd

Det overførte udkast forsøger at gemme et accepteret Watch-payload i den
begrænsede, atomisk skrevne leveringskø **før** lokal visning og alarm.
Målingens ID og oprindelige tidspunkt bevares. Skrivefejl rapporteres, men
lokal visning og eksisterende alarmvej fortsætter; køen kan forsøges gemt igen
ved en eksisterende eksekveringsmulighed. Den nyere
`d09bac57`-registrering af afvisning, accept og faktisk køskrivning er
bevaret under sammenfletningen. En transportafsendelse tæller ikke som
telefonlagring.

Den dokumenterede restore-fejl er rettet ved at vælge den nyeste gyldige
måling **efter**, at en tidligere ulæselig køfil er genlæst og sammenflettet.
Regressionen simulerer en fejlet første læsning, en ældre cachemåling A og en
nyere kømåling B. B bliver gendannet uden nyt ID eller friskere tidsstempel.
Bluetooth, sensorejerskab, glukoseberegning, kalibrering, alarmansvar og snooze
er ikke ændret.

## Verifikation

Før upload udførte den serielle Codemagic-relevante XCTest-kørsel på iPhone-simulatoren
**475 tests, 0 fejl**. Alle otte overførte metoder blev kørt og bestod:

1. `testSubmissionCommitsRealOutboxBeforePublishingAndAllowsDiagnosticReads`
2. `testSubmissionRestartBetweenQueueAndDisplayCacheRecoversNewestReading`
3. `testSubmissionRepairsLegacyAndFailedWriteCacheOnceWithoutChangingID`
4. `testSubmissionConfirmedAndAcknowledgedCacheIsNotRequeuedOnRestart`
5. `testSubmissionFailedWriteKeepsRAMAndClinicalPublicationThenRetries`
6. `testSubmissionRestartRepairsLatestCachedReadingAfterQueueWriteFailure`
7. `testSubmissionDuplicateOutOfOrderAndWrongSessionDoNotPersistOrPublish`
8. `testSubmissionRestorePreservesSessionCalibrationAndAgeBounds`

Den niende, nye regression
`testSubmissionRestoreSelectsNewerFileReadingAfterInitialReadFailure`
blev også kørt og bestod. `xcodebuild` afsluttede med exitkode 0 og
`TEST SUCCEEDED`. Den færdige
`build/integration-20260924/results/Verification.xcresult` og projektets
`stability-summary.json` bekræfter 475/475 beståede, 0 fejlede og 0 skipped;
`LibreWatchValuePipelineTests` udgør 258/258. Kørslens log er
`build/integration-20260924/logs/xctest-verification.log`. Begge separate
simulator-builds bestod:
`build/integration-20260924/logs/iphone-build.log` og
`build/integration-20260924/logs/watch-build.log`.
De to runtime-advarsler i `.xcresult` (SwiftUI-publicering under view-opdatering
og QoS-prioritetsinversion) findes også i den tidligere 466/466-baseline; de
er ikke undersøgt eller skjult af denne integration. Xcodes efterfølgende
simulator-diagnoseindsamling timed out efter 600 sekunder som ved den tidligere
Mac-kørsel; testresultatpakken blev færdig og viser `Passed`.

Den komplette `xdripTests`-suite blev ikke genkørt. Den tidligere Mac-kørsels
kendte BluetoothPeripheral-/Dexcom-fejl og CareLink-crash er fortsat synlige i
den oprindelige arbejdskopis `docs/MAC-BUILD.md` og
`build/local-setup-20260923/`; de blev hverken rettet, deaktiveret eller
omklassificeret af denne integration. Simulator-tests påviser ikke stabil
fysisk Bluetooth-drift eller hørbare alarmer.

## Release og resterende arbejde

Den eksisterende App Store Connect-app har app-id
`6795645396`, team `GFZ896KN66`. Build `4263` var ledigt ved
kontrol af version `7.0.0`, hvor seneste tidligere upload var `4262`.
Lokal Release-preflight bestod for samme team, alle fem eksisterende bundle
IDs, Automatic Signing og tomme manuelle profilvalg.

Det faktisk signerede Release-arkiv er
`build/release-upload-20260924/archive/xdrip.xcarchive`. Det blev bygget
fra en isoleret kopi af **den lokale integrationskode**, ikke fra
overleveringscommitten alene. Kildebeviset ligger i
`build/release-upload-20260924/results/archive-source-state.txt`,
`archive-tracked-changes.patch` (SHA-256
`d148464e1f031980c53ae7a25395de21cdd3e259ec2a3db217a16da96c3fbbaf`),
`archive-untracked-files.txt` og `archive-staged-files.json`. De fire
staged Swift-filer blev sammenlignet byte-for-byte med den testede worktree.
Arkivet er development-signeret af det eksisterende team.

Den lokalt eksporterede, distributionssignerede IPA ligger i
`build/release-upload-20260924/export/xdrip.ipa`
(SHA-256 `58ac0488d1a85f0831bdb8ea3540d7d82dc660de52ba74ed00088a654b277466`).
Xcodes eksportresume angiver **Cloud Managed Apple Distribution**.
`archive-development-signed-bundles.json` og
`export-distribution-signed-bundles.json` i samme `results/`-mappe
kontrollerer signaturer, profiler, team, version/build `7.0.0 (4263)`,
App Groups, standard-Keychain-adgang, HealthKit, NFC og indlejring af
iPhone-app, Widget, Notification-extension, Watch-app og Watch complication.
Eksporten havde `destination=export` og uploadede ikke.

Arkivbuildet lykkedes, men det oprindelige lokale kontrolscript stoppede
før eksport, fordi det krævede et eksplicit `keychain-access-groups`-felt.
Den signerede kode har ikke dette valgfrie felt; Apple bruger da appens ID
som standardgruppe, og alle fem profiler autoriserer den. CareLink-koden
angiver ingen særskilt Keychain-gruppe. Kun den lokale verifikator blev
rettet, hvorefter samme arkiv og IPA bestod fuld kontrol.
Se [Apples dokumentation om standard-Keychain-gruppen](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps).

Xcode uploadede **én gang** fra dette arkiv med
`method=app-store-connect`, `destination=upload`,
`testFlightInternalTestingOnly=true` og
`manageAppVersionAndBuildNumber=false`. Loggen
`build/release-upload-20260924/logs/upload.log` ender i
`Upload succeeded`. App Store Connect viste først **Processing** og derefter
**Complete** for build-uploaden. Build 7.0.0 (4263) står nu som
**Internal / Testing** under app `6795645396`.
Den eksisterende interne testergruppe blev tilknyttet automatisk. Ingen ny
gruppe, ny tester, ekstern test eller App Store-udgivelse er oprettet.

Det tidligere unsigned kontrolarkiv i
`build/release-integration-20260924/unsigned/xdrip.xcarchive` er ikke
uploadproduktet.

En separat, ældre kodevurdering peger på, at telefonens midlertidigt manglende
sensor-/kalibreringskontekst kan blive klassificeret som terminal
`invalidPayload`. Denne modtagervej er ikke ændret i den aftalte integration;
fundet er hverken en ny regression eller dokumenteret årsag til en fysisk
måling, der forsvandt. Fysisk test af forgrund, urskive/baggrund,
offline-efterlevering og alarmer er stadig nødvendig før en udgivelsesbeslutning.
Uploaden er kun til intern afprøvning og dokumenterer ikke, at disse
separate fejl eller fysiske Watch-forløb er løst. `invalidPayload`-risikoen og
de tidligere dokumenterede full-suite-fejl står fortsat åbne.

## Lokal release-proces til fremtidige builds

Efter uploaden af 4263 er den lokale proces udvidet med
`AGENTS.md`, `scripts/release-testflight.py`, release-spærretests og
opdateret `scripts/local-build.sh`/`docs/MAC-BUILD.md`. Nye builds skal have
det bekræftede nummer i **Git-versionerede** `xDrip/Version.xcconfig`, et
testet checkpoint, pushet branch og annoteret TestFlight-tag, før et arkiv
kan bygges. Arkivet udtrækker præcis taggets Git-træ. Buildsettingen
`XDRIP_SOURCE_COMMIT` udfylder iPhone- og Watch-Info.plist uden at ændre den
taggede kildekode. Et separat uploadtrin kræver udtrykkeligt `GO UPLOAD` og
frisk kontrol i App Store Connect; et forsøgsstempel hindrer automatisk
gentagelse ved uklar status. Efterfølgende Apple-status skrives i en separat
dokumentationscommit uden at flytte tagget.

Procesfilerne og de nye Info.plist-/xcconfig-felter er bevaret i den anden
commit på checkpoint-branchen. De er fra **efter** 4263-uploaden og var ikke
input til det historiske arkiv. Swift-kodecommitten bevarer de præcise fire
appkode-/testfiler; det lokale arkivs kildebevis ovenfor beskriver også de
dengang genererede buildnummer- og commitstempler. Der er ikke oprettet et
nyt 4263-arkiv eller et retroaktivt tag. De nye
syntetiske release-spærretests bestod **8/8**, inklusive et isoleret lokalt
checkpoint, push, tag og efterfølgende dokumentationscommit uden tagflytning.
De eksisterende offline
Python-kontroller bestod 12/12, 12/12 og 17/17. iPhone- og Watch-simulatorbuilds
med den nye Info.plist-metadata bestod begge; logs ligger i
`build/release-process-smoke-escalated/logs/`. Produkterne viste
`XDripSourceCommit=untagged` i en almindelig simulatorbuild, som forventet;
Release-buildsettings for både iPhone- og Watch-schemes accepterer samme
eksplicitte 40-tegns SHA. Et tagged Release-build får checkpoint-SHA derfra og
kontrolleres efter signering. XCTest blev ikke genkørt for denne rene
release-konfigurationsændring; de 475/475 ovenfor tilhører den faktisk
uploadede integrationskode. Intet nyt arkiv eller upload blev startet.
