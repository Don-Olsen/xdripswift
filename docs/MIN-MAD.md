# Min mad på iPhone

Hold **+** på Home nede i 0,4 sekunder for at åbne kameraet direkte. Et kort
tryk åbner som før bolusberegneren. Med VoiceOver vælges handlingen **Scan mad**.
Annullering fra genvejen fører tilbage til Home. Først efter godkendelse af
madkladden starter beregneren med aktuelle data.

I den almindelige bolusberegner kan du trykke på kameraet ved tandhjulet
eller vælge **Scan mad eller vælg foto** under stjernen ved Kulhydrater.
Annullering her bevarer den åbne kladde. Pizzapåmindelsens genberegning har
ingen madindtastning. Ved et kamerafoto kan brugbar LiDAR-dybde og en kendt
fødevaretæthed give et portionsskøn for én madvare. Portionslinjen viser kilden.

Vælg kamera eller foto. Kontrollér resultatet og tryk **Brug … g i beregneren**.
Dette erstatter madkladden. Det registrerer ingen behandling. Kontrollér madtype,
tid og de øvrige felter i beregneren før Log. Det sædvanlige dosisforslag kan
ændre sig, når gram eller madtype ændres. Der er ingen ny dosisregel.

## Vare og tallerken

- Vision læser EAN-8/EAN-13 og tekst lokalt. En entydig stregkode slår kun op i
  egne gemte varer. Tag evt. et nyt foto af næringsdeklarationen og kontrollér
  at den hører til samme kode. Kontrollér altid originaletiketten, også ved genkøb.
  Etiketteksten i appen er selv maskinlæst. Tjek både tal, enhed og kolonne.
- Ved to tydeligt mærkede kolonner vælges pr. 100 g/ml. En ren portionsangivelse
  er også mulig. Ingen omregning mellem vægt og volumen. Uden sikker aflæsning
  indtastes værdier manuelt. Hel og Halv forudsætter en kendt pakkestørrelse.
- Ved en tallerken kan Apples lokale billedmodel på iOS 27 foreslå navne og antal,
  hvis modellen er tilgængelig og understøtter billeder og struktureret svar.
  Kun billedet uden metadata og et begrænset udvalg af navne sendes til den lokale
  model. Ved tvivl kan Vision afgrænse dele af tallerkenen, og en lokal
  SigLIP 2-billedmodel kan foreslå madvarer til et udsnit. Forslagene vises til
  valg. Tryk på varen for at rette den, eller søg fx efter »appelsin« i
  fødevarelisten. De øvrige dele af måltidet beholder deres portioner.
  Fotos og udsnit bruges kun under gennemgangen. Gemte retter og manuel
  indtastning kan også bruges. Hver del kræver et bekræftet
  kulhydratgrundlag eller en manuel angivelse. Kontrollér især skjulte ingredienser,
  antal, portionsstørrelse og manglende mad. En optalt genstand er ikke en vejet portion.
- Ved valg af en gemt ret erstattes hele madudkastet med de gemte dele.
  Portionsrettelser i udkastet ændrer summen. Nye varer starter med Normal,
  gemte retter med deres eksisterende madtype. Kontrollér især Langsom, der fortsat
  kan være knyttet til pizzafunktionen. Modellen vælger aldrig madtype eller dosis.
- Den eksisterende favoritliste husker godkendte portioner efter vellykket Log af
  mad nu. Gamle favoritter beholder identitet og standardportion. En rettelse af
  totalen i beregneren bliver et særskilt valg ved genkendelse af samme portion.
  Ved planlagt mad, annullering eller manglende bekræftet lagring læres ingen ny portion.
  En senere ændring i behandlingshistorikken træner ikke madgenkendelsen.
  Appen hverken gemmer billeder i favoritlisten eller sender dem til behandlingsintegrationer.

## Prøve på en fysisk iPhone

1. Prøv både kameratilladelse, afvist adgang og fotovalg. Afbryd en scanning og
   kontrollér, at den gamle kladde er urørt. Ingen prøve kræver fiktiv logning.
2. Brug varens trykte kulhydratlinje som reference. Prøv to næsten ens varianter
   og en halv flaske. Sammenlign g med etiketværdi gange valgt mængde divideret
   med deklarationens reference. Notér tvetydige og manglende svar særskilt.
3. Test en kendt ret samt en ukendt blandet ret med og uden tilgængelig lokal AI.
   Sammenlign genkendte ingredienser og antal med det faktiske indhold. Ret tre
   stykker til to. Brug vejede portioner og kendte opskrifter til at vurdere gramfejl.
   Prøv også et foto med brød og en frugt ved siden af. Ret kun frugten,
   kontrollér at brødets portion er den samme, og annullér eller overfør kladden.
4. Ved næste rigtige måltid kan en portion genfindes efter Log og genstart.
   Tæl tryk fra åben beregner til overført kladde og kontrollér forkerte varianter.

Simulatorbilleder og syntetiske etiketter dækker layout og udvalgte tilfælde.
De dokumenterer hverken genkendelsesprocent, gramfejl i praksis eller klinisk præcision.
Ved afprøvning på Mac gav den lokale arbejdsgang en genkendelig rugbrødsskive
og gulerødder. Til en hel citrusfrugt tilbød den appelsin og mandarin. På
offentlige Food-101-billeder kunne den stadig kalde nachos for tacos og foreslå
en forkert ekstra del til en dessert. Gennemgå derfor delene, også når summen er
udfyldt. Vægten af en hel citrusfrugt på en køkkenvægt omfatter skrællen.
Feltet **Uden skræl** gælder den del, man spiser.
Ingen ændring af måltidsprognoser, aktiv insulin, alarmer eller eksisterende
registreret insulin. Den normale vej til manuel indtastning er fortsat tilgængelig.

## Kontrol af kameragenveje

- Fra Home åbnes scanneren med et langt tryk. Afbryd og kontrollér, at kun
  Home vises. Ved kort tryk skal den almindelige beregner åbne.
- Afprøv også kameraet fra beregneren. Afbryd med en igangværende kladde.
  Kontrollér, at mad og manuelt indtastet insulin bevares.
- Brug en syntetisk etiket med 8,5 g kulhydrat og 5,0 g sukkerarter pr. 100 ml
  samt 500 ml nettoindhold. Halv giver 21,25 g og hel giver 42,5 g. Skriv et
  navn og tryk Brug med tastaturet åbent. Kontrollér igen efter tastaturet er
  væk, at kladden stadig står i beregneren. Luk uden at logge.
- Ved en intern Vision-fejl prøves tekst og stregkoder samlet én gang på CPU.
  Kameraoptagelse og vibration skal afprøves på en fysisk enhed.
