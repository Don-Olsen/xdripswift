# Min mad på iPhone

På Hjem har du tre faste genveje, når du ser aktuelle målinger og dine lokale
behandlingsdata er klar.

- **Mad** åbner Min mad. Søg, vælg noget fra Senest spist, eller begynd et nyt måltid.
- **Kamera** åbner Madfoto direkte. Tag et billede af maden eller en etiket.
  Tjek navn og mængde for hver vare. Brug **Tilføj vare** til det, der mangler.
- **Insulin** åbner beregneren med insulin øverst. Du kan også angive kulhydrat
  eller søge efter en vare fra en tom madkladde.

Fra **Mad** eller **Kamera** kan du kontrollere mængderne og vælge **Registrér kun mad**
for at registrere måltidet nu uden insulin. **Åbn Bolus med …** åbner
måltidet i beregneren uden at registrere noget. Kontrollér tidspunkt og indhold før du logger.
Appen giver aldrig insulin. At gemme en favorit registrerer ingen behandling.

Når du scanner en pakke, viser kladden grundlaget for kulhydrattallet.
Hvis oplysningerne er forskellige, vælger du mellem den nye deklaration,
den gemte vare og en eventuel tidligere aflæsning. **Brug gemt** beholder
den gemte vares næringstal og enhed. Tjek den mængde du vil spise eller drikke.
Et AI-skøn står som et skøn, også når du gemmer varen i Min mad.
Du kan rette varen og mængden selv.

Kameraet fokuserer og justerer lyset løbende, hvis det understøttes.
Kameraikonet ved **Tilføj vare** føjer flere varer til den åbne portion.
Hvis det næste foto også viser noget, du allerede har med, viser kladden
de genkendte gengangere for sig. Tjek listen, og vælg **Tilføj kun nye varer**. Et nyt foto, der erstatter en kladde, kræver bekræftelse.

**Ret portion** og **Tilføj ingrediens** ændrer din aktuelle portion.
**Skift** giver adgang til andre retter og til at rydde måltidet.
Tryk på rækken med spisetid og optagelse for at ændre dem.

Annullering fra kameragenvejen fører tilbage til Hjem. Et eventuelt skøn for
hurtige kulhydrater vises under genvejene. Et tryk åbner beregneren til en ny
vurdering uden at overføre mængden eller registrere noget.

Tryk på billedet for at se det større. Under **Madfoto → Genkendelse**
kan du tilvælge [automatisk genkendelse med OpenAI](OPENAI-OG-PROGNOSE.md).
Når der står **OpenAI · Auto** i kameraet, skal du blot tage et foto
og vente på måltidet. Appen finder varerne med OpenAI og
beregner kulhydrat for de portioner, den kan vurdere. Du kan rette en
vare eller dens vægt direkte i måltidet. Tjek resultatet, før du logger.
**Indtast selv** afbryder genkendelsen. Er billedet allerede sendt,
kan det ikke trækkes tilbage. Tryk på **OpenAI · Auto** for at ændre
tilvalget. Uden automatisk genkendelse kan du vælge **Send foto til OpenAI**.

### Ét foto af mad og drikke

[Se test før og efter samt de resterende fysiske kontroller](MADFOTO-TEST-4420.md).

Når kameraet er klar, du allerede har givet tilladelse til automatisk
genkendelse med vareopslag, og kladden er tom, er den korte vej for en
entydig pakke **Kamera → Tag billede → Hel eller Halv**. Du ser først
varen, kulhydrat, størrelsen og kilden. Dit valg bekræfter oplysningerne
og åbner en redigerbar boluskladde. Intet registreres ved portionsvalget.

Hvis størrelsen alene kommer fra nettet, står den som et forslag. Kontrollér
den mod din pakke. Brug **Anden mængde** til din egen portion. **Sidst**
kan vise en anden kendt portion af samme vare. Ved en ny variant bruges
**Ret varen**. Du kan vælge **Scan bagsiden**, hvis det er nødvendigt.
En sikker nulvare kan afsluttes uden at åbne Bolus. Mangler et tal,
forbliver varen uafklaret.

Med det nye svarformat kan et rundstykke og en juice stå i samme kladde.
Øverst ser du det samlede kulhydrat. Under hver vare står portionen og
grundlaget for tallet. Mangler en værdi, spørger appen om én vare ad gangen.

- Tryk på en vare og ret mængden, eller skriv fx »Jeg drikker kun halvdelen
  af juicen«. Du kan bruge mikrofonen på tastaturet. Pilen opdaterer
  portionen, hvis rettelsen er entydig. Tjek den nye total og de øvrige varer.
- På en genkendt vare kan du trykke på vægten og rette den. Ved citrus
  gælder gram for frugten uden skræl. Du kan også skrive eller diktere
  »Den vejer 205 g« for én vare. Først når du vælger **Jeg har vejet
  portionen**, kan vægten bruges som en personlig vejning.
- Ved **Anden mængde** følger kulhydrattallet din indtastning.
- Enkle rettelser sker på telefonen. Hvis der er brug for OpenAI, ser du
  først teksten og listen med varer og enheder. Vælg **Send rettelse** eller
  **Annuller**. Ved fejl bevares kladden. Appen prøver ikke igen af sig selv.
- »Kun halvdelen« og »200 ml« kan bruges, hvis det er klart, hvilken
  linje du retter. »Det er vanilje« kan skifte varianten. Kun den rettede
  vare mister sine gamle tal og sin kilde. Ved et nyt opslag af en variant
  sendes de rensede produktoplysninger. Du kan prøve et afbrudt
  vareopslag én gang med **Prøv opslag igen** uden at gensende fotoet.
- Ved en uafklaret vare kan du rette den eller fjerne den fra måltidet.
  Appen venter med totalen, så du får alle de valgte varer med.
  **Scan etiketten** hører til
  den valgte vare. Kontrollér, at det er samme pakke. Ved uenighed kan
  du rette oplysningerne selv. **Vis detaljer** åbner den øvrige redigering.
- **Godkend skøn og åbn Bolus** åbner en redigerbar kladde. **Registrér
  kun mad** gemmer måltidet med det samme uden insulin. Vælg **Luk** for
  at gå tilbage uden at registrere det.

For en mærkevare kan du starte med forsiden. OpenAI kan læse en synlig
deklaration eller foreslå næringsindhold fra producentens side med et
link til kilden. Kontrollér navn, variant og tal for den angivne mængde.
Står der fx 12 g kulhydrat pr. 330 ml, giver 165 ml præcis 6 g. En kolonne
pr. 100 g kan ikke bruges til en portion angivet i ml.
Tryk **Hel** eller **Halv**, når pakningsstørrelsen er kendt, eller
skriv din egen mængde. Hvis hele pakken er foreslået, skal du tjekke
din faktiske portion. Du kan supplere navnet med
et foto af bagsiden. Kontrollér altid, at billederne viser samme vare.

For [almindelig danskvand](https://frida.fooddata.dk/food/81) kan Madfoto
vise **0 g kulhydrat** uden at spørge om mængden. Hvis kun mærket
[Egekilde](https://royalunibrew.dk/brands/laeskedrikke/egekilde) er tydeligt,
kan du bekræfte, at det er rent vand. **Ja, luk uden at registrere** lukker
kameraet og lader en åben kladde i Bolus være uændret. Vælg **Ret varen**
eller **Scan bagsiden** ved en anden variant, f.eks.
[Egekilde Juicy](https://royalunibrew.dk/brands/laeskedrikke/egekilde-juicy)
med frugtjuice.

**AI-skøn** angiver den samlede spiselige vægt for den viste vare, også
når der er flere stykker. Tryk på gram for at rette vægten. Tryk på
**Kulhydrat i alt** for at rette totalen. Med **Fortryd** kan du gå
én ændring tilbage, mens du gennemgår portionen.
**Ret med stemmen** åbner et felt til tastaturets mikrofon. Sig for
eksempel »Kun én skive« eller »80 gram banan«, og tryk **Ret**.
Det kræver et entydigt match i den åbne kladde. Du kan også skrive
rettelsen. Denne funktion kan hverken registrere mad eller ændre insulin.

Hvis der allerede er kulhydrat i Bolus, kan du vælge at erstatte det
eller lægge det nye måltid til. Du ser den nye total før dit valg og
kan annullere eller fortryde. Retter du en ingrediens, skal du igen
kontrollere en tidligere manuelt rettet total.
Når flere varianter passer, kan du trykke på den rigtige direkte i
måltidet. Et brugbart fotoskøn følger varen, når du præciserer varianten.
Vil du søge efter en anden vare, kan du åbne menuen ved navnet. Ved et
uafklaret forslag er søgefeltet udfyldt med navnet fra billedet.

Hvis svaret udebliver, kan du fortsætte selv eller vælge **Prøv igen**.
Har du allerede rettet i kladden, kan du beholde den eller tilføje nye
varer fra svaret. Se efter manglende eller dobbelte ingredienser.
Ved flere citrusfrugter angiver du vægten uden skræl for alle frugterne.

**Smørrebrød.** Når appen kun kender navnet på den samlede mad, kan du
vælge brødtype og trykke på **1 skive** eller **2 skiver**. Gram under
skiverne gælder alene brødet. Tjek pålægget, og tilføj det, der mangler,
med **Tilføj vare**. Er brødet allerede genkendt separat, skal det
kun med én gang.

**Køkkenvægt.** Når én vare og et tydeligt display kan aflæses, kan du
bekræfte, at tallet kun gælder maden. Kontrollér enheden og at skålen er
trukket fra. Ellers kan du indtaste nettovægten selv. Tryk kun på
**Jeg har vejet portionen**, hvis du har vejet den. Efter logning kan
gentagne vejninger for samme vare og antal give et forslag til din typiske
portion og vise, hvor meget fotoskønnene i gennemsnit ramte ved siden af.
Vælg selv, om dagens portion svarer til din typiske portion.

**Småkager og andre varer i stykker.** Når du ser størrelser under en vare,
kan du vælge én og rette antallet med plus og minus. Gramfeltet viser
vægten af hele portionen. Du kan altid skrive den samlede vægt selv.
Et fotoskøn eller en gemt portion gælder hele mængden. Kun ved valg af
en stykvægt ganges gram med antallet.
Ved tvivl om varen skal du først vælge den variant, der passer.

Størrelserne kommer fra [DTU's tabel over vægt pr. styk](https://backend.orbit.dtu.dk/ws/portalfiles/portal/54035130/maal_vaegt_portionsstoerrelser_marts_13.pdf#page=47).
De er eksempler til sammenligning. Småkager og amerikanske cookies har
forskellige størrelser. For nogle varianter, fx vaniljekranse, vises den
almindelige småkage som sammenligning. Kulhydraterne beregnes ud fra den
valgte vares deklaration i Frida. Brug vægten på pakken eller en køkkenvægt,
hvis du kender den faktiske mængde.

I den almindelige bolusberegner kan du vælge **Kamera** eller åbne
kameraet øverst i **Min mad**.
Annullering her bevarer den åbne kladde. Pizzapåmindelsens genberegning har
ingen madindtastning. Ved et kamerafoto kan brugbar LiDAR-dybde og en kendt
fødevaretæthed give et portionsskøn for én entydigt genkendt madvare,
der ligger for sig selv på et fladt underlag. Tag billedet lige oppefra.
Kameraet forsøger automatisk at bruge LiDAR, når det er muligt. Under
varens navn kan du se kilden til et skøn. Retter du skønnet manuelt, står
der **Indtastet vægt**. Du kan stadig tage billeder uden LiDAR. Hvis
kameraet beder dig tage billedet igen, skal du selv trykke på udløseren.
Når Madfoto lukkes eller appen går i baggrunden, stopper LiDAR-kameraet.

Fotograferer du ét helt råt æble lige oppefra på et fladt underlag, kan du
sammenligne **Helt æble · LiDAR** med køkkenvægtens tal. Skønnet kræver
brugbar dybde på samme foto og en sammenhængende, rundet form. Appen
anslår frugtens ydre volumen ud fra dens omrids og højde. Hvis du vælger
**Brug … g uden kernehus**, overføres den anslåede spiselige del til
madkladden. Gram kan rettes inden registrering. Et almindeligt foto fra
biblioteket kan stadig give et fotoskøn.

Omregningen bruger 0,83 g/ml for et helt æble og ca. 90 % som spiselig
andel med skræl. Begge er gennemsnitlige skøn. Sammenlign det første tal
med vægten af hele æblet og det andet med vægten af den spiste del.
Den fysiske nøjagtighed kræver flere vejede æbler og nye kameraoptagelser.
[Målt tæthed for æblesorter](https://doi.org/10.1007/s10341-016-0316-4) ·
[DTU's målinger af fraskåret kernehus m.m., bilag B1 og C1](https://www.food.dtu.dk/-/media/institutter/foedevareinstituttet/publikationer/pub-2023/rapport-naeringsstofindhold-i-frugter.pdf#page=31).

Fra en åben beregner kan du vælge kamera eller foto. Kontrollér resultatet og tryk **Gennemse måltid**.
Dette erstatter madkladden. Det registrerer ingen behandling. Kontrollér madtype,
tid og de øvrige felter i beregneren før Log. Det sædvanlige dosisforslag kan
ændre sig, når gram eller madtype ændres. Der er ingen ny dosisregel.

## Find og gem mad

Åbn **Mad** fra Hjem eller **Min mad** fra beregneren. Du kan søge på
navn, en ingrediens eller en gemt stregkode. Du kan også oprette din egen
vare fra søgningen, selv om listen allerede indeholder lignende varer.

- **Overblik** viser gemte portioner og seneste måltider. Tryk på
  stjernen for at fastgøre eller fjerne en favorit fra listen. Den bliver
  liggende under **Retter** eller **Varer**.
- **Retter** samler retter med flere ingredienser og favoritter gemt
  med et kulhydrattal alene.
- **Varer** viser dine gemte enkeltvarer og et udvalg fra Frida.
  Søg for at se flere varer.

Vælg **Nyt måltid** for at starte uden et billede. Vælg en gemt vare,
søg i Frida eller vælg **Indtast selv**. Skriv mængden og tryk på
**Tilføj vare** for at tilføje flere varer. Hver vare har sin egen
mængde. Kontrollér enheden. Tryk på navnet for at udskifte en vare,
rette næringsindhold eller fjerne en ingrediens.

Stjernen ved måltidet gemmer en favorit under det viste navn,
når det er entydigt. Ellers kan du blive bedt om et navn. Vælg
**Gem navn og kulhydrat**, hvis du kun kender det samlede antal gram kulhydrat.
Et bekræftet, navngivet måltid kan også findes under **Senest spist** uden
at være en favorit. Forskellige portioner kan vises hver for sig.

Tryk på en gemt ret for at se portionen. Ret mængderne til dagens måltid.
Når du logger, følger de med i maddagbogen. Din gemte standardportion bevares.
Brug stjernen for at gemme en ændret portion som en ny favorit.
En portion kan huskes uden at blive fastgjort som favorit. En stregkode
kan kun tilhøre én vare. Vil du opdatere selve favoritten, skal du vælge
blyanten og **Gem ændringer**. Tidligere måltider bevares.

## Vare og tallerken

- Vælg **Tilføj vare** efter et madfoto eller en etiket. Skriv først
  varens navn og den mængde du spiser. Søg derefter efter næste ingrediens,
  og angiv dens mængde. Når en vare indgår i en ret, beholder den sin
  næringsdeklaration. En fotograferet pakke kan huske størrelse og kilde
  på sin egen linje. Dagbogen gemmer ingen stregkode.
- Under **Tidligere valgt sammen** kan der stå op til tre varer fra Frida,
  som du har gemt sammen med ingredienserne før. Vælg selv varen og
  indtast dagens mængde.
- Brug **Gem en ingrediens som vare**, hvis du også vil gemme en ny vare
  fra et sammensat måltid. Vælg den fuldt udfyldte vare på listen.
  Når du lukker gennemgangen, bevares den tidligere kladde i beregneren.
- Vision læser EAN-8/EAN-13 og tekst lokalt. En entydig stregkode slår kun op i
  egne gemte varer. Tag evt. et nyt foto af næringsdeklarationen og kontrollér
  at den hører til samme kode. Kontrollér altid originaletiketten, også ved genkøb.
  Etiketteksten i appen er selv maskinlæst. Tjek både tal, enhed og kolonne.
- Tjek at kolonnen passer til pakkens enhed. Både en værdi pr. 100 og en
  anden tydeligt angivet reference kan bruges. Hel og Halv kræver en
  pakkestørrelse. Du godkender selv eventuelle skøn.
- OpenAI kan foreslå madvarer, antal og samlet vægt pr. vare. Appen slår
  varerne op på iPhone og beregner kulhydrat. Mangler du en vare eller er
  den forkert, kan du søge, vælge en gemt vare eller skrive selv.
  De øvrige dele af måltidet beholder deres portioner. Kontrollér især
  skjulte ingredienser, antal og portionsstørrelse.
- I madkladden ser du fotoet, hver madvares bidrag til kulhydrat og den
  spiselige portion. Tryk på portionen for at rette gram. Er fotoskønnet
  for fx én skive rugbrød 120 g og appens standardskive 50 g, kan du
  vælge standardskiven direkte. Du kan også angive den vejede portion.
- Ved genkendte frugtstykker eller citrus uden sikkert antal står vægten
  åben. Indtast den spiste vægt, for citrus uden skræl. Hvis appen genkender
  én hel mandarin, appelsin eller grapefrugt uden et vægtskøn, kan den
  vise en **Standardportion** uden skræl. Ret vægten, hvis den afviger.
  Står feltet tomt uden skøn, kan du også vælge ½, 1 eller 2 frugter.
  Vægtene er eksempler for mellemstore
  frugter uden skræl fra [DTU's portionsguide, s. 35–37](https://backend.orbit.dtu.dk/ws/portalfiles/portal/54035130/maal_vaegt_portionsstoerrelser_marts_13.pdf#page=40).
  Hvis der er et fotoskøn, kan du trykke på navnet og vælge ¼, ½, ¾
  eller hele skønnet. En gemt vægt kan være et særskilt valg.
  Appen bruger ingen af dem før dit valg. Et foto
  kan stadig forveksle stykker med hel frugt. Kontrollér vægten før brug.
- Hvis flere varianter passer, kan du blive bedt om at vælge den rigtige.
  En tidligere logget rettelse
  kan flytte en aktuel kandidat øverst. Et annulleret valg gemmes ikke.
- Under **Fra Min mad** kan du vælge en gemt ret, der ligner hele måltidet.
  Andre retter findes i **Erstat med en gemt ret**. Valget erstatter hele
  fotokladden med den gemte portion. På en urørt fotokladde kan du
  fortryde valget, indtil du redigerer. Har du allerede rettet i kladden,
  beder appen om bekræftelse først. Du vælger stadig selv, hvornår du logger.
  Portionsrettelser i udkastet ændrer summen. Nye varer starter med Normal,
  gemte retter med deres eksisterende madtype. Kontrollér især Langsom, der fortsat
  kan være knyttet til pizzafunktionen. Modellen vælger aldrig madtype eller dosis.
- Madfoto husker den senest bekræftede portion efter vellykket Log af
  mad nu. Favoritterne beholder deres standardportion i Min mad. En rettelse af
  totalen i beregneren bliver et særskilt valg ved genkendelse af samme portion.
  Ved planlagt mad, annullering eller manglende bekræftet lagring læres ingen ny portion.
  En senere ændring i behandlingshistorikken træner ikke madgenkendelsen.
  Appen hverken gemmer billeder i favoritlisten eller sender dem til behandlingsintegrationer.

## Maddagbog

Ved genbrug af en gemt ret kan du åbne **Hvordan gik det sidst?**
for at se den tidligere portion, registreret insulin og tilgængelige
oplysninger om blodsukker og gåture. Visningen ændrer ingen registreringer.

Åbn **Historik → Maddagbog** og vælg dag. Her står dagens samlede
kulhydratmængde og en sum for hver kategori. Kun bekræftede måltider med
et registreret tidspunkt frem til nu tæller med. Filtrene under
**Behandlinger** påvirker ikke dagbogen. Hurtige kulhydrater tæller med
i oversigten, men har ingen genvej til genbrug.

I beregneren kan du åbne rækken med spisetid og optagelse, når du har
indtastet kulhydrat. Her kan du vælge kategori og angive fedt og protein.
Lad kategorien stå på automatisk, eller vælg den selv.
Auto bruger spisetidspunktet i lokal tid. Morgenmad er fra kl. 05 til før
11, frokost fra 11 til før 15 og aftensmad fra 17 til før 22. Øvrige
tidspunkter vises som snack. Fedt og protein er valgfrie gram for hele
måltidet og indgår ikke i insulinberegningen. Et tomt felt betyder ukendt.

Når du logger en ret med ingredienser i beregneren, gemmes en lokal kopi af
ingredienser og mængder ved måltidet. Tryk på måltidet i dagbogen for at
se dem. Hvis du har rettet kulhydrattallet i beregneren, viser dagbogen
den rettede total og de oprindelige mængder. Ændrer du senere kun
kulhydratmængden i Historik, vises den tidligere portion som reference.
Fedt og protein fra den tidligere portion overføres ikke til den rettede total.
Genbrug tager kun maden med. Tidligere slettede detaljer kan ikke genskabes. En ændring af selve favoritten
ændrer ikke tidligere registreringer. Gamle måltider får ingen gættede
ingredienser.

Med **Brug igen** åbner du en ny kladde i beregneren. Vælg for eksempel
**Ret portion** for at ændre mængden af en enkelt ingrediens.
Hvis du tidligere rettede totalen og ingredienserne stadig er uændrede,
vælger du selv mellem den rettede total og summen af ingredienserne.
Når mængder eller ingredienser ændres, skal du indtaste eventuelle
oplysninger om fedt og protein igen. Den oprindelige registrering
bevares. Tidligere insulin og spisetid kopieres ikke.

## Genbrug et måltid

**Gentag** på Hjem viser én tidligere, navngivet portion og gram kulhydrat.
Genvejen vises kun, når der er en egnet portion og plads til den aktuelle
handling. En besked om hurtige kulhydrater har forrang.
Tryk på måltidet for at åbne en ny kladde. Kontrollér mængderne på
**Registrér**. Knappen viser, hvad der bliver gemt. Et ændret grundlag
kræver et nyt eftersyn. Den tidligere insulindosis kopieres aldrig med.
Hvis der allerede står insulin i feltet, kan du vælge **Registrér …
g kulhydrat uden insulin** og bekræfte mængden. Aktivt kulhydrat fra
tidligere måltider bliver aldrig registreret igen via den nye knap.

Ved genbrug kan du se, hvordan mængderne i den gemte portion blev bestemt.
Fold ingredienserne ud ved flere varer. Et gemt fotoskøn er stadig et skøn.
En tidligere vejning tæller aldrig som en ny. Ældre måltider kan mangle
oplysninger om kilden.

I den tomme beregner kan du genbruge det nærmeste bekræftede måltid
i går inden for en time på hver side af det aktuelle klokkeslæt. Her står
tidspunktet, det registrerede antal gram kulhydrat og navnet, hvis det kendes.
Hurtige kulhydrater er fortsat udeladt. Ved tryk kontrolleres måltidet igen.
Portionen bliver en redigerbar kladde. Det tidligere måltids insulin følger
aldrig med. Beregnerens almindelige regler for et nyt forslag gælder fortsat.
**Skift → Ryd måltid og kulhydrater** fjerner madkladden og en eventuel planlagt spisetid.

Du ser først ét forslag. Et navngivet forslag vises før et måltid fra i går
uden navn. **Flere måltider** viser de øvrige muligheder.
Ud over gårsdagens måltid kan der stå op til tre
navngivne, lokale måltider fra de foregående 90 hele dage. Appen ser højst
tre timer til hver side af det aktuelle klokkeslæt. Hyppighed, nyere
registreringer, lignende tidspunkt og hverdag eller weekend har betydning
for rækkefølgen. Genvejen fra i går gentages ikke. Hvert forslag viser en
faktisk registreret portion. Et billede kræver, at der blev gemt en
miniature ved det pågældende måltid. Genvejen kontrolleres igen ved tryk.
Hvis der mangler egnede registreringer, er listen kortere eller skjult.

**Min mad** viser også genvejen. Under **Overblik** står de fastgjorte
favoritter først. Her vises op til tre standardportioner ad gangen.
Vælg **Vis alle gemte** for at folde resten af listen ud.
**Senest spist** viser først op til tre registreringer med de mængder du
brugte dengang. Vælg **Vis flere** for at se resten. Ved tryk kontrollerer
appen, at den viste registrering stadig
findes og er uændret, før den kopieres til beregneren.
Det er måltidets gemte favorit-ID, der knytter det til tidligere forløb.
Ens gram alene er aldrig tilstrækkeligt. Ved et nyt Log følger navnet med
som en lokal kopi. Ved gamle registreringer uden kopi vises eventuelt den
tilknyttede favorits nuværende navn.

Ved manuel indtastning i beregneren kan du skrive et navn under gramfeltet.
I Historik kan du vælge **Giv navn** eller stryge en lokal måltidsrække mod
højre for at ændre navnet. Det ændrer hverken behandlingen, favoritten eller
en gemt prognose.

Nye madfotos bruges kun i den åbne kladde. Ældre fotos i maddagbogen
følger fortsat den oprindelige registrering og fjernes ved sletning af
dette måltid. Stryg mod højre i Historik og vælg **Fjern foto** for at
fjerne billedet alene.

**Hvordan gik det sidst?** bruger den eksisterende måltidskurve. Ved
tilstrækkelige femtimersforløb vises laveste og højeste måling og tid til
højeste måling. Flere sammenlignelige forløb giver også medianen for
tidspunktet og antal forløb med målinger under eller over rapportens
målområde. Senere mad, insulin og huller i data begrænser sammenligningen.
Det er historik, som ikke styrer dosisforslag eller alarmer.

## Hvad deles fra et madfoto?

Madgenkendelse kræver en forbindelse til OpenAI via din server. Appen
sender et nedskaleret billede uden originale metadata. Der medsendes ingen
favoritliste, sensordata eller behandlingshistorik. Ved manglende
forbindelse får du ingen automatisk madgenkendelse. Du kan stadig
læse etiketter, søge og indtaste mad på iPhone.

Kontrollér også baggrunden inden optagelse. Appen tjekker for ansigter,
dokumenter, skærmbilleder og tegn på private oplysninger. Kontrollen kan
overse noget. Hvis et foto blokeres, kan du vælge **Beskær foto** og
derefter **Send foto til OpenAI**. Appen tjekker udsnittet igen.

En mælkekarton med lidt tekst eller en lille stregkode i baggrunden
behøver ikke stoppe et madfoto. Telefonen kontrollerer altid billedet
før deling. Den tidligere indstilling for automatisk genkendelse lader
fortsat tydelige etiketter og produktkoder blive på telefonen, indtil
du vælger **Aktivér vareopslag og etiketter** og **Gem**. Med tilvalget
kan OpenAI også se disse fotos. Et særskilt webopslag kan få et varenavn
og evt. den synlige størrelse med enhed. Ved forskellige stregkoder
eller tvivl om koden skal du tage et billede af én vare ad gangen.

## Prøve på en fysisk iPhone

1. Prøv både kameratilladelse, afvist adgang og fotovalg. Afbryd en scanning og
   kontrollér, at den gamle kladde er urørt. Ingen prøve kræver fiktiv logning.
2. Brug varens trykte kulhydratlinje som reference. Prøv to næsten ens varianter
   og en halv flaske. Sammenlign g med etiketværdi gange valgt mængde divideret
   med deklarationens reference. Notér tvetydige og manglende svar særskilt.
3. Test en kendt ret samt en ukendt blandet ret med og uden automatisk genkendelse.
   Sammenlign genkendte ingredienser og antal med det faktiske indhold. Ret tre
   stykker til to. Brug vejede portioner og kendte opskrifter til at vurdere gramfejl.
   Prøv også et foto med brød og en frugt ved siden af. Ret kun frugten,
   kontrollér at brødets portion er den samme, og annullér eller overfør kladden.
4. Ved næste rigtige måltid kan en portion genfindes efter Log og genstart.
   Tæl tryk fra åben beregner til overført kladde og kontrollér forkerte varianter.
5. Sammenlign en hel skrællet mandarin med enkelte vejede både. Kontrollér
   madnavn, valg af vægt og gram kulhydrat hver for sig. Tjek også nyt foto, manglende
   forbindelse og annullering. Undlad at logge testmåltider.
6. Prøv en vare foran en karton, en næringsdeklaration i fokus og to
   forskellige stregkoder. Prøv også et syntetisk dokument uden persondata.
   Tjek at et blokeret billede kun kan sendes efter ny kontrol af udsnittet.

Simulatorbilleder og syntetiske etiketter dækker layout og udvalgte tilfælde.
De dokumenterer hverken genkendelsesprocent, gramfejl i praksis eller klinisk præcision.

## Tidligere test af den udgåede lokale madgenkendelse

Ved afprøvning på Mac gav den lokale arbejdsgang en genkendelig rugbrødsskive
og gulerødder. Til en hel citrusfrugt tilbød den appelsin og mandarin. På
offentlige Food-101-billeder kunne den stadig kalde nachos for tacos og foreslå
en forkert ekstra del til en dessert. Gennemgå derfor delene, også når summen er
udfyldt. Vægten af en hel citrusfrugt på en køkkenvægt omfatter skrællen.
Ved **Uden skræl** skal du angive vægten af den del, man spiser.
Ingen ændring af måltidsprognoser, aktiv insulin, alarmer eller eksisterende
registreret insulin. Den normale vej til manuel indtastning er fortsat tilgængelig.

På samme Mac blev 4389 og det nye forløb sammenlignet med 12 hidtil
ubenyttede Food-101-billeder og otte citrusbilleder fra Fruits-360.
Første foreslåede navn var ens på alle 20 billeder. Ét mandarinfoto, der
før kun foreslog appelsin, krævede nu valg mellem appelsin og mandarin.
De øvrige 19 gav samme navne og billedalternativer. De otte citrusbilleder
omfatter flere vinkler af samme frugter. På tre særskilte brugerfotos gav
begge versioner gulerødder, kernerugbrød og citrusfrugt. Skiver og stykker
manglede vejet spiselig vægt. Forsøget måler dermed hverken generel
genkendelsespræcision eller fejl i kulhydratgram.

## Kontrol af kameragenveje

- Åbn **Kamera** fra Hjem. Afbryd og kontrollér, at Hjem vises.
  Kontrollér, at **Insulin** åbner beregneren med insulin øverst.
- Afprøv også kameraet fra beregneren. Afbryd med en igangværende kladde.
  Kontrollér, at mad og manuelt indtastet insulin bevares.
- Brug en syntetisk etiket med 8,5 g kulhydrat og 5,0 g sukkerarter pr. 100 ml
  samt 500 ml nettoindhold. Halv giver 21,25 g og hel giver 42,5 g. Skriv et
  navn og tryk Brug med tastaturet åbent. Kontrollér igen efter tastaturet er
  væk, at kladden stadig står i beregneren. Luk uden at logge.
- Ved en intern Vision-fejl prøves tekst og stregkoder samlet én gang på CPU.
  Kameraoptagelse og vibration skal afprøves på en fysisk enhed.
