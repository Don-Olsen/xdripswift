# OpenAI i Madfoto og Prognose

Tilvalget kræver en [privat server](../scripts/assistant/README.md).
TestFlight installerer appen alene. Den lokale madgenkendelse, de faste
spørgsmål og statistikken virker uafhængigt af serveren.

## Sådan bruger du tilvalget

1. Åbn **Madfoto → Genkendelse**. Indsæt den private opsætningskode
   eller angiv servernavn og kode separat. Tjek servernavnet.
2. Slå **Genkend mad automatisk** til, hvis dine nye madfotos må deles
   med OpenAI via din server. Tryk **Gem**. Tidligere forbindelser kræver
   samme tilvalg. Appen tjekker forbindelsen med en fast testbesked
   uden foto, før den gemmer tilvalget og serverkoden i telefonens nøglering.
3. Tag eller vælg et billede. Gennemgå kladden og ret mængderne.
   Tryk **OpenAI · Auto** i kameraet for at slå deling fra eller fjerne
   forbindelsen. OpenAI-nøglen hører kun til på serveren.

- **Madfoto** deler kun en ny JPEG uden originalfilens metadata. Ved
  automatisk genkendelse tjekker telefonen først billedet lokalt.
  Registrerede ansigter, dokumenter og etiketter udelukker automatisk deling.
  Kontrollen kan overse noget. Undgå altid private oplysninger i billedet.
  OpenAI foreslår navne og markerer tvivl og delvise portioner. Med en
  opdateret server kan du også få et anslået antal og en samlet spiselig
  vægt i gram pr. vare. Vægten dækker alle synlige stykker af den vare.
  Telefonen slår maden op og beregner kulhydrat lokalt. Den arbejder med
  billedet samtidig med serveren. Et brugbart LiDAR-skøn for samme vare
  har forrang. Ved modstridende skøn kan du selv vælge eller taste gram.
  Når én model genkender en fødevaregruppe og den anden ser præcis én
  passende variant på samme foto, kan appen i visse tilfælde selv vælge
  varianten, fx rød peberfrugt. Du kan altid rette mængden i kladden.
  Hvis begge modeller svarer hurtigt, sammenlignes svarene med det samme.
  Efter seks sekunder kan et komplet forslag åbne kladden, mens den anden
  model stadig arbejder. Et tidligt svar skal indeholde brugbare fotoskøn
  for alle varerne. En standardportion alene afbryder derfor ikke et igangværende
  opslag. Et sent svar overskriver ikke kladden. Ved forbindelsesfejl bruges iPhones forslag.
  Hvis OpenAI svarer, at billedet ikke viser mad, kan du selv tilføje maden.
  Kladden registreres aldrig automatisk. Uden tilvalg kan du sende ét foto
  med **Få forslag fra OpenAI** og selv vælge at erstatte kladden.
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
