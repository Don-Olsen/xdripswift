# OpenAI i Madfoto og Prognose

Madgenkendelse kræver en [privat server](../scripts/assistant/README.md)
med adgang til OpenAI. Uden den kan du fortsat bruge etiketter, søgning,
egne retter og manuel indtastning. De faste spørgsmål og statistikken
virker lokalt.

## Sådan bruger du tilvalget

1. Åbn **Madfoto → Genkendelse**. Indsæt den private opsætningskode
   eller angiv servernavn og kode separat. Tjek servernavnet.
2. Slå **Genkend mad automatisk** til, hvis dine nye madfotos må deles
   med OpenAI via din server. Tryk **Gem**. Ser du **Aktivér vareopslag**
   i kameraet, dækker din tidligere tilladelse kun almindelige madfotos.
   Tryk på knappen, vælg **Aktivér vareopslag og etiketter** og tryk
   **Gem** én gang. Appen tjekker forbindelsen med en fast testbesked
   uden foto, før den gemmer tilvalget og serverkoden i telefonens nøglering.
3. Tag eller vælg et billede. Gennemgå kladden og ret mængderne.
   Tryk **OpenAI · Auto** i kameraet for at slå deling fra eller fjerne
   forbindelsen. OpenAI-nøglen hører kun til på serveren.

- **Madfoto** sender en ny JPEG uden originalfilens metadata. Telefonen
  tjekker først for ansigter, private dokumenter og følsom tekst. Ved
  en pause kan du vælge **Beskær foto**, gennemgå udsnittet og selv
  vælge at sende det. Udsnittet kontrolleres igen. Med vareopslag kan
  billedet også vise en næringsdeklaration eller stregkode. Tekst eller en lille
  produktstregkode i baggrunden stopper ikke i sig selv et madfoto.
  Kontrollen kan overse noget. Undgå altid private oplysninger i billedet.
  Med vareopslag kan telefonen beskære en tydelig deklaration. Hvis den
  kun fylder lidt på det første foto, kan hele billedet sendes, så resten
  af maden også kommer med. Telefonen kan sende
  op til 1.600 pixels på den lange led ved emballage og tydelig tekst,
  ellers op til 1.024 pixels. Den tidligere tilladelse har en grænse på 720.
- **Emballage** kan fotograferes fra forsiden. Når mærke og variant
  er tydelige, kan serveren i version 2 slå op til to forskellige varer
  op med OpenAIs betalte websøgning. Opslaget får kun det foreslåede varenavn og evt.
  pakningsstørrelse med enhed. Tryk på linket i kladden for at tjekke
  kilden. Modellen kan fejllæse en side eller finde en anden variant.
  Ved tvivl kan du vælge **Scan næringsdeklaration**. Dette foto
  bruges kun til aflæsning, uden nyt webopslag. Vælg **Hel**, **Halv**
  eller skriv **Min portion**. Kontrollér enheden på din emballage.
- **Svar fra OpenAI** giver én kladde. OpenAI kan foreslå navne, antal
  og samlet spiselig vægt. Antallet ganges aldrig på den samlede vægt.
  Kulhydrat beregnes på telefonen fra en valgt vare, Frida eller en
  kontrolleret produktværdi. Mad og drikke kan indgå i samme svar, hvis
  serveren understøtter Madfoto v2. Du kan få et særskilt AI-skøn ved
  manglende match. Tjek både mængde og kulhydrat, før du godkender.
  LiDAR kan supplere vægten ved én afgrænset
  vare med kendt massefylde og god dybde. Ved tydelig uenighed kan
  du vælge mellem skønnene eller skrive vægten. Intet logges automatisk.
- **Rettelser** kan skrives eller dikteres med tastaturet. Enkle
  mængder kan rettes lokalt. Ved en særskilt godkendelse sendes teksten
  og varernes navne, enheder og id'er til din server. OpenAI får teksten
  og varerne med rækkenumre og enheder. Der sendes intet foto med
  rettelsen. Skriv kun om maden. Der kan være et gebyr pr. kald.
  Du kan tjekke, hvilke funktioner serveren svarer på, med
  **Tjek forbindelse uden foto**. En ældre server kan stadig svare på
  madfotos, selvom den ikke kan modtage rettelser.
- **Prøv opslag igen** gentager kun det afbrudte vareopslag én gang
  via en midlertidig kode. Der sendes intet billede. En rettet variant
  kan også få et nyt opslag med dit eksisterende samtykke til vareopslag.
  Disse opslag kan koste API-forbrug. Websøgningen får kun det filtrerede
  varenavn og eventuelt størrelse og enhed.
- **Prøv igen** for selve fotogenkendelsen bruger billedet fra den
  åbne kladde. Ved udfald eller
  manglende svar kan du også fortsætte selv. Ingen lokal model overtager.
  Et sent svar må ikke erstatte dine ændringer. Hvis du har tilføjet
  noget før et nyt forsøg, kan du godkende nye varer separat.
  Uden automatisk genkendelse kan du vælge **Send foto til OpenAI**.
- **Test med prøvebillede** under OpenAI-forbindelse sender en fast
  tegning af en gulerod via den gemte server. Testen bruger API-kredit.
  Den viser, om varen og vægten kan blive til en kladde med en lokal
  kulhydratværdi. Den måler ikke nøjagtighed på rigtig mad. Tryk på
  status ved et almindeligt foto for at se en midlertidig reference
  og tiden fra udløseren til kladden. Ved et nyt forsøg regnes tiden
  fra **Prøv igen**. Se [metoden til modeltest](../scripts/assistant/README.md).
- **Spørg om prognosen** har lokale knapper og et tekstfelt til korte
  danske spørgsmål, fx »Hvad forventer kurven om en time?«. Kun det
  indtastede spørgsmål sendes ved tryk på Send. Undlad personoplysninger,
  målinger og behandlingsdata i teksten. Serveren kontrollerer ord og
  tidspunkt. Appen kan kun bruge 30, 60 eller 120 minutter og henter
  selv svaret fra en stadig gyldig visning. Den viser aldrig frit
  modelgenererede prognosetal eller behandlingsråd.

Begge valg går via din server til OpenAI og kan koste API-forbrug.
Ingen automatisk genafsendelse. Rå dybdekort, gemte retter, sensorserier,
insulinlog og indstillinger vedlægges aldrig. Ved opsætning skal du
gennemgå serverens og OpenAIs vilkår for databehandling. Serverens
anmodning bruger `store: false`. Det er ikke en garanti for nul opbevaring.

[Apples krav om samtykke ved deling](https://developer.apple.com/app-store/review/guidelines/#data-use-and-sharing)
· [OpenAIs datakontrol](https://developers.openai.com/api/docs/guides/your-data)
· [OpenAIs servicevilkår](https://openai.com/policies/service-terms/)

## Sådan vurderer vi, om prognosen bliver bedre

Første forsøg er at forbedre måltidsoplysningerne. En forklaring af en
eksisterende kurve ændrer i sig selv ingen prognose. Der er forskning i
[personligt tilpassede prognosemodeller](https://pubmed.ncbi.nlm.nih.gov/40188577/).
Den dokumenterer ikke præcisionen af et almindeligt API-kald i denne app.

- Sammenlign først genkendelse og portionsfejl med vejede portioner.
  Tæl oversete ingredienser, forkerte tilføjelser og nødvendige rettelser.
  LiDAR må kun indgå, når billedet giver brugbar geometri. Dybde alene
  giver ingen fordeling af vægten mellem ingredienserne i en skål.
- Gem i et separat forsøg både den almindelige prognose og en prøvekurve
  med de forbedrede måltidsoplysninger. Brug kun oplysninger, der fandtes,
  da prognosen blev lavet. Hold senere testdage adskilt fra træningen.
  Prøvekurven må ikke vises som aktuel prognose eller styre behandling.
- Sammenlign begge kurver på de samme tidspunkter, samme sensor og samme
  efterfølgende målinger. Opgør pr. tidshorisont gennemsnitlig absolut
  fejl, systematisk skævhed, store fejl, oversete lave og høje værdier,
  falske forudsigelser og manglende data. Vis også antal uafhængige
  måltider og dage. Flere nærliggende målinger kan tilhøre samme forløb.
- Behold den eksisterende prognose ved sparsomt grundlag eller modstridende
  resultater. En lavere gennemsnitsfejl kan skjule flere oversete lave
  værdier. En separat vurdering kræves før enhver ændring af livefunktionen.

[Det lokale testværktøj](GLUCOSE-FORECAST.md#local-evaluation) tæller nu
også oversete og falsk forudsagte lave og høje punkter for de eksisterende
kurver. Det er ikke en afprøvning af OpenAI på personlige målinger.
