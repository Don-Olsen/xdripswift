# Måltidshistorik og lydløs evaluering på iPhone

Ved valg af en favorit viser beregneren seneste registrerede portion og op til
fem timers **målte** værdier. Den oprindelige prognose er fortsat højst to
timer. Pizzapåmindelsen følger sin hidtidige visning. Historikken læses lokalt
ved behov og bruger favoritens ID. Den opretter ingen nye behandlinger.

For den seneste portion og op til ni ældre med samme ID, gram og madtype
sammenlignes forløb med samme optagelsestid, højst 1 mmol/L forskel ved
start og samme tilknyttede bolusmængde med højst 15 minutters forskel i
placering i forhold til måltidet, eller uden tilknyttet bolus i begge.
Et sammenhængende femtimersforløb kræves. Ekstra registreret mad eller
insulin udelukker forløbet fra sammenligningen. Det seneste forløb skal
selv opfylde kravene. Ved mindst to vises antal og medianen af tiden til
højeste sensormåling. Det er et observeret mønster. Aktivt insulin fra
tidligere doser, aktivitet, manglende registreringer og andre forhold kan
påvirke det. En top i slutningen af perioden kan være efterfulgt af en
yderligere stigning.

## Langsom mad og pizzapåmindelse

På iPhone vælger man først måltidets optagelse. For et nyt langsomt måltid
kan man dernæst vælge **Delt forslag og påmindelse**, når pizzafunktionen
er tilladt i indstillingerne. Uden deling kan man registrere mad alene,
indtaste sin dosis eller selv overføre det aktuelle forslag. Ved en
pizzapåmindelse åbner beregneren med et nyt beregningsgrundlag.

En gemt langsom favorit husker valget. Ældre langsomme favoritter uden et
gemt valg følger den hidtidige pizzaindstilling. En ændring i kladden huskes
ved registrering. Man kan også ændre valget i favorittens redigering.

## Prognosens timing

Under en favorits historik kan man folde **Prognosens timing** ud og vælge
et fælles lokalt starttidspunkt for sammenligningen. Hvert måltid sammenlignes
med sin egen gemte grundprognose. Appen ser efter den første stigning på
1 mmol/L (18 mg/dL) fra prognosens start i både prognosen og de efterfølgende
sensormålinger. Forskellen vises i minutter for stigninger inden for den
oprindelige prognoses 60 eller 120 minutter.

Visningen bruger op til ti seneste registreringer med favoritens ID og
sammenligner portioner med samme gram, madtype og optagelsestid. Senere mad
eller insulin, manglende prognoser og ufuldstændig sensordækning fremgår af
optællingen. Et behandlingsskift kan bruges til at afgrænse perioden. Andre
forhold kan samtidig påvirke forløbene.

## Hvad der opsamles

Før lagring fastholder iPhone-beregneren beregningsgrundlaget i hukommelsen.
Først efter bekræftet ny registrering af positiv insulin gemmes en observation
i den beskyttede lokale prognoselog. Dosisforslag, registreret dosis, IOB,
anvendt COB, måltid og tidspunkter holdes adskilt. Kun en aktuel, kontrolleret
beregning med samme dosis som registreret nu kan give et par kurver.
Manuel glukose, ændret dosis, planlagte måltider, blokeringer og mangelfuldt
grundlag kan ikke indgå som gyldige par. Et annulleret udkast giver ingen post.

Grundkurven sammenlignes med det samme grundlag plus registreret straksdosis
og eventuel samtidig mad fra registreringstidspunktet. Delt dosis tæller kun
med for den registrerede del. Begge kurver slutter ved sensortid plus 120
minutter. En observation beskriver registreringen, som den så ud på tidspunktet.
Den er hverken en bekræftelse fra pennen eller en opdateret behandlingsjournal.
Registreringsfejl og senere rettelser skal tages i betragtning ved fortolkning.

Den eksisterende logkø skriver daglige *.pen.jsonl i GlucoseForecastLog med
samme oprydningsvindue på 400 UTC-dage. Penfilerne er udeladt fra sikkerhedskopi
og normal deling. Logningen er opportunistisk. Fejl skal aldrig forhindre Log.
Observationerne ændrer ingen forslag, advarsler, prognoseindstillinger eller ML.

## Lokal gennemgang

Brug en privat lokal kopi af journalmappen fra iPhone (Library/Application Support/GlucoseForecastLog)
sammen med actual-glucose.csv fra den eksisterende prognoseeksport.
Brug kun én persons journal og den tilhørende eksport fra samme kilde pr.
kørsel. Filformatet har intet person-id, så journaler må ikke blandes.
Hold alle filer og den valgfrie tidsgrænse uden for Git.

```sh
python3 -B scripts/evaluate_pen_outcomes.py "$JOURNAL" "$ACTUAL_CSV" --change-at "$CHANGE_AT"
```

CHANGE_AT angives i ISO 8601 med tidszone. Uden parameteren vises den
samlede periode. Med parameteren opdeles data i 14 døgn før, 14 døgn efter
og de næste 14 døgn til separat kontrol. Se altid datadækning, antal og
udelukkelser. Tidligere sensormålinger kan beskrives uden penfiler. Manglende
historiske dosispar kan ikke rekonstrueres ved at bruge senere oplysninger.

Evalueringen undersøger, hvor ofte de to kurver forudså en senere måling
under 3,9 og 3,0 mmol/L. Den viser også fem timers målte udfald, særskilt
for langsomme måltider. Huller og skift af sensor må ikke tælle som et
forløb uden lave værdier.

Begge prognosekurver sammenlignes med samme måling fra den oprindelige
sensor efter 30, 60 og 120 minutter regnet fra referencemålingen.
Feltet `absolute_error_by_reference_minute` viser den gennemsnitlige
absolutte fejl i mg/dL for hver kurve, antal par og antal uden match.
Målingen skal ligge inden for 150 sekunder af tidspunktet, efter lagring
og senest ved afslutningen af vinduet.

Senere mad og insulin findes på tværs af journalens pen- og alarmregistreringer.
En bekræftet post kan derfor tælle, selv om den mangler sensor-id.
Både hændelsen og kendskabet til den skal ligge senest ved vinduets slutning.
Ved uafklarede poster eller utilstrækkelig dækning bliver forløbet holdt
ude af gruppen uden kendte efterfølgende behandlinger. Sidst kendte
tidsstempler er ikke en fuld behandlingslog.
Flere registreringer kan have overlappende vinduer. En lav prognose uden
målt lav værdi kan skyldes efterfølgende handlinger. Sammenligningen kan
ikke påvise en medicinvirkning, et ændret insulinbehov eller effekten af en
anden dosis. Der udsendes ingen ekstra beskeder.
