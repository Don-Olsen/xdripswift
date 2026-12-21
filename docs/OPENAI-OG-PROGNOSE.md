# OpenAI i Madfoto og Prognose

Tilvalget kræver en [privat server](../scripts/assistant/README.md).
TestFlight installerer appen alene. Server og API-adgang er endnu ikke
aktiveret. Den lokale madgenkendelse, de faste spørgsmål og statistikken
virker uafhængigt af serveren.

## Sådan bruger du tilvalget

Åbn **Få forslag fra OpenAI** under et madfoto eller **Spørg om prognosen**
i **Forklar kurven**. Vælg **Opsæt privat forbindelse** og angiv din egen
servers værtsnavn og adgangskode. Adgangskoden gemmes i telefonens nøglering.
Fjern den under **Administrer forbindelse**. OpenAI-nøglen hører kun til
på serveren. Brug aldrig en offentlig demo eller en fremmed server.

- **Madfoto** sender først ved et ekstra tryk en ny JPEG af de viste pixels
  uden originalfilens metadata. Tjek hele billedet for personlige oplysninger.
  OpenAI foreslår navne, usikkerhed og synlige dele. Det kan være svært at
  skelne skyr fra yoghurt. Vælg selv, om forslaget skal erstatte kladden.
  Telefonen slår madvarer op og beregner mængder og kulhydrater lokalt.
  Kontrollér hver linje. Ved en fejl bevares den eksisterende kladde.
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
