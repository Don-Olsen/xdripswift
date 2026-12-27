# Alarmer og Madfoto efter 7.1.1 (4418)

27. december 2026 · Udgangspunktet er kildekoden i `testflight-7.1.1-4418` og den efterfølgende statuscommit. Se [projektstatus](PROJECT-STATUS.md) for det endelige buildnummer og Apples kvittering.

## Det ændrer sig i brug

| Fra Hjem | Før | Nu |
| --- | --- | --- |
| Start Diskret | Funktionen fandtes ikke | 2 tryk. Åbn højttaleren, vælg varighed |
| Afslut Diskret | Funktionen fandtes ikke | 1 tryk på Afslut på Hjem eller uret |
| Kendt vare til redigerbar kladde, når man vælger hel eller halv | 4 tryk. Kamera, udløser, portion, Åbn Bolus | 3 tryk. Kamera, udløser, portion |

Optællingen følger handlingerne i koden med givet kameratilladelse og tom kladde. Den er endnu ikke målt på en fysisk telefon. Andre mængder, dubletter, modstridende oplysninger og en åben kladde kan kræve flere valg. Et portionsvalg gemmer hverken mad eller insulin.

## Kontrollerne i arbejdsrækkefølge

1. **Alarmlevering.** De fem test fra bilaget blev indsat uændret efter `git apply --check`. På 4418 fejlede præcis `testAutomaticWatchLowAllowsEscalationAfterReload` og `testAutomaticWatchHighAllowsEscalationAfterReload`. De tre kontroltest bestod. Efter rettelsen bestod alle fem. Ur og telefon skelner mellem accepteret automatisk ventetid og brugerens pause. Kun entydige ældre kvitteringer behandles som automatiske. Test omfatter genstart, overdragelse i begge retninger, dubletter, afvisning, genforsøg uden billede, ny måling under ventetid, normalisering, manuelt stop og sensorskift. Ved samtidigt hurtigt fald og meget lav får meget lav prioritet med faldet angivet i samme varsel. Anmodning, systemaccept og brugerhandling registreres separat.
2. **Diskret.** Funktionen er fra som standard. Varigheder er 30 minutter og 1, 2 eller 3 timer. Seneste valg vises først. Hjem viser en eventuel manglende bekræftelse fra uret. Begge enheder bruger samme sluttid og afviser en gammel start efter stop. Genvejene Start Diskret og Afslut Diskret er valgfrie. Gentaget start forlænger ikke tiden. Pause for valgte alarmer og individuelle pauser fortsætter uafhængigt. Almindelig tvungen lyd og oplæsning dæmpes. Systemvarsler følger enhedens indstillinger. Meget lav, sensortab, manglende måling og kontrollen efter 15 minutter har fortsat deres egne regler. Allerede tidsbestemte systemvarsler med uændret lydpolitik beholder fristen.
3. **Tilladelse, frister og alder.** Brugeren får en relevant handling ved begrænsede advarsler. Nye overdragelser af alarmansvar kontrollerer tilladelse og mulighed for advarsler. To offline registreringer har hver sit ID og sin egen frist. Test dækker afvisning, genstart, manglende kvittering for den anden frist og overdragelse. Uret bruger samme kilde og tidsgrænse ved vurdering af farve, stort tal og komplikation.
4. **Madfoto.** Én entydigt gemt vare med verificerbar stregkode, variant, enhed, størrelse og næringsgrundlag kan genbruges lokalt før netkald. Ved valg genlæses varen. Indtast selv bevarer relevante aflæste felter. Erstat eller Læg til og godkendelse af skøn bevares. Forbindelsestesten adskiller produktstøtte fra støtte til skøn uden at sende foto. Koden til serveren i projektet er opdateret. Serveren i drift er uændret. Et ældre svar uden særskilt bekræftelse betyder uafklaret støtte til skøn.
5. **Historik og hastighed.** Én måling præcis på startgrænsen manglede før rettelsen. Testen bekræfter nu én eksport til hver af de to simulerede destinationer ved gentagen levering. Historik går uden om aktuelle værdier og alarmer. Ved langsomme Nightscout-svar manglede den ventende aktuelle overførsel før rettelsen. Den genoptages nu efter både HTTP 200 og 503 med ny kontrol af destination og indstillinger. De ændrede logveje bruger tekniske udfald, varighed og anonyme tællere. Hjems ur følger næste minutgrænse.

Dosisformler, alarmgrænser, sensorberegning og gemte alarmvalg er bevaret. Vurderingen af varsling er adskilt fra behandlingslogikken.

## Test og målinger

- `node --test scripts/assistant/test-*.mjs` bestod 49 af 49. En separat lokal HTTP-prøve uden foto bestod for alle fire kombinationer af ældre og ny klient og server.
- Første fulde `scripts/local-build.sh release-test` bestod 2.565 XCTest, 296 Python-test og begge simulatorbuilds. Efter den sidste gennemgang af kvitteringer og overlappende pauser bestod 828 målrettede XCTest. Den automatiske udgivelse kører hele pakken igen på det nummererede kildetræ. Resultatet står i projektstatus.
- Visuel kontrol i iPhone-simulator ved 320 punkters bredde med almindelig og stor tilgængelighedstekst dækkede Hel og Halv samt Diskret og overlappende pauser. Den særskilte ursimulator viste systemets anmodning om notifikationstilladelse.

| Isoleret prøve med syntetiske data | Før | Efter | Hvad der er målt |
| --- | ---: | ---: | --- |
| Alarm på telefon | 7,06 ms | 0,97 ms | Fra kald til alarmkontrol til første anmodning i et testmodul med 36 tidligere målinger. Akutte alarmer venter ikke på et grafbillede |
| Konstrueret varebillede til kladde | 1.348 ms | 1.289 ms | Tekstgenkendelse, lokal model og simuleret portionsvalg. Uden net, brugerens ventetid og fysisk kamera |
| Afgrænsede databaseopslag ved første historikimport | 4 | 2 | De instrumenterede opslag. Gentaget modtagelse kræver ét af disse opslag |
| Tidspunkter for urkontrol på Hjem over 30 simulerede minutter | 1.800 | 30 | Samme 30 viste minutter i 15 gentagelser. Måler kun minutvisningen |

Tider er enkeltkørsler og kan variere. De dokumenterer hverken leveringstid på håndleddet, hastighed på en fysisk telefon eller batteribesparelse. Vision på Mac aflæste 21 af 21 konstruerede stregkoder. iPhone-simulatoren læste deklarationen, men leverede ikke stregkoden. Derfor fik testen koden ved scannerens grænse. En rigtig pakning i kameraet mangler stadig.

## Fysisk kontrol før konklusion om oplevet levering

TestFlight-installationen er bevaret. Den fysiske iPhone blev læst som 4418. Den installerede udgave på uret kunne ikke bekræftes. Kontrollér begge nye versionsnumre før afprøvning.

- Brug **Indstillinger → Alarmer → Test nu**. Prøven er et separat systemvarsel efter 15 sekunder uden behandling eller pause. Kontrollér låst og oplåst telefon, app i baggrunden, ur på og af håndleddet, lydløs og Fokus. Notér hvilken enhed der viste varsel, om det kunne høres eller mærkes, og om brugeren kvitterede.
- Prøv Diskret med forbindelse og uden forbindelse, genforbindelse, stop på uret, automatisk udløb og en samtidig individuel pause. Kontrollér aktiv visning med stor tekst og VoiceOver.
- Afprøv de tre haptiske prøver med urappen i forgrunden. De er ikke slået til på virkelige alarmer. En godkendt systemanmodning dokumenterer ikke en mærkbar vibration.
- Gentag de syntetiske alarm- og fristforløb i et isoleret fysisk testmiljø. Fremkald aldrig et reelt højt eller lavt blodsukker. Registrér ingen prøvebehandlinger i en aktiv dagbog.
- Afprøv en tidligere bekræftet vare med fysisk kamera, begge portionsknapper, manuel rettelse, modstridende oplysninger på etiketten og eksisterende kladde. Afbryd før registrering.

## Ændrede filer

Ud over rapporten og `docs/PROJECT-STATUS.md` ændres følgende filer. Udgivelsesscriptet håndterer særskilt `xDrip/Version.xcconfig`.

- `scripts/assistant/relay.mjs`
- `scripts/assistant/server.mjs`
- `scripts/assistant/test-server.mjs`
- `xDrip Tests/LibreWatchValuePipelineTests.swift`
- `xDrip Tests/MealAssistantTests.swift`
- `xDrip Tests/NightscoutHistoryWriteTests.swift`
- `xDrip Tests/RootHomeInteractionTests.swift`
- `xDrip Tests/WatchSnapshotSemanticsTests.swift`
- `xDrip Watch App/DataModels/NotificationController.swift`
- `xDrip Watch App/DataModels/WatchStateModel.swift`
- `xDrip Watch App/Views/BigNumberView/BigNumberView.swift`
- `xDrip Watch App/Views/LibreDirectView.swift`
- `xDrip Watch App/Views/MainView/MainView.swift`
- `xDrip Watch App/Views/MainView/SubViews/MainViewHeaderView.swift`
- `xDrip Watch App/Views/RootView.swift`
- `xDrip Watch Complication/DataModels/ComplicationSharedUserDefaultsModel.swift`
- `xDrip Watch Complication/XDripWatchComplication+Entry.swift`
- `xDrip/AppShortcuts.swift`
- `xDrip/Core Data/accessors/BgReadingsAccessor.swift`
- `xDrip/Managers/Alerts/AlertManager.swift`
- `xDrip/Managers/Alerts/HighSoonAdvisory.swift`
- `xDrip/Managers/Application/RootApplicationCoordinator.swift`
- `xDrip/Managers/Nightscout/NightscoutSyncManager.swift`
- `xDrip/Managers/QuickActions/QuickActionsManager.swift`
- `xDrip/Managers/Speak/BGReadingSpeaker.swift`
- `xDrip/Managers/Therapy/LowFollowUp.swift`
- `xDrip/Managers/Watch/LibreWatchDirectSession.swift`
- `xDrip/Managers/Watch/WatchManager.swift`
- `xDrip/Managers/Watch/WatchState.swift`
- `xDrip/Storyboards/QuickActions.strings`
- `xDrip/Storyboards/da.lproj/HomeView.strings`
- `xDrip/Storyboards/da.lproj/SettingsViews.strings`
- `xDrip/SwiftUIViews/RootHome/RootHomeStatusViews.swift`
- `xDrip/SwiftUIViews/RootHomeState.swift`
- `xDrip/SwiftUIViews/RootHomeView.swift`
- `xDrip/SwiftUIViews/Settings/AlertsSettingsView.swift`
- `xDrip/SwiftUIViews/Settings/SettingsSharedUtilities.swift`
- `xDrip/SwiftUIViews/SnoozeView.swift`
- `xDrip/SwiftUIViews/Treatments/FoodLabelReader.swift`
- `xDrip/SwiftUIViews/Treatments/FoodPortion.swift`
- `xDrip/SwiftUIViews/Treatments/FoodScanView.swift`
- `xDrip/SwiftUIViews/Treatments/MealAssistant.swift`
- `xDrip/SwiftUIViews/Treatments/TreatmentEditorView.swift`
- `xDrip/Texts/TextsQuickActions.swift`
