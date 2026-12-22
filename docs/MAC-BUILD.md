# Lokal Mac-build af Don-Olsen/xdripswift

Maskin- og baselineoplysningerne nedenfor blev verificeret den 23. september
2026. Release-reglen nedenfor gælder fremtidige TestFlight-builds fra dette
repository. Det allerede uploadede 7.0.0 (4263) brugte den ældre proces og
må ikke efterfølgende beskrives som bygget fra et tag.
Den nuværende permanente checkpoint-branch er
`checkpoint/post-testflight-4263`; kode- og testcommitten er
`bbd19bdef2a97847e82b12e08e7c2a28993d3d74`. Den næste commit på
branchen bevarer denne vejledning og release-scriptet. Oplysningerne under
"Historisk Mac-baseline" beskriver den ældre checkout før integrationen.

## Aktuel 7.1.1-integrationsworktree

Det faste arbejdssted på denne Mac er nu **`~/Developer/xdripswift`**, branch
`integration/upstream-7.1.1`. Det er den lokale, selvstændige Git-kopi, som
byggede og uploadede 4288. Den blev flyttet uden kopiering den 3. oktober 2026;
hele træets 41.949 poster blev sammenlignet før/efter, og Git-status var ren.
`~/DeveloperBuildData/xDrip/release-4288-local` er bevaret som kompatibilitetslink,
så historiske kvitteringers absolutte stier stadig virker. Git og kildekode
ligger dermed uden for området til genererede lokale builddata.

Documents-kopien `~/Documents/Codex/xdrip-release-4288` og de øvrige historiske
worktrees bevares. De indeholder tidligere releases og lokale ændringer.
Brug dem ikke til nye builds, og nulstil dem ikke. Git-hjælpekopien
`~/Documents/Codex/xdrip-4288-object-recovery` er fortsat en nødvendig
object-alternate for det historiske repository og må ikke slettes.
Checkpointet for 4263 er urørt. Aktuel release-status findes i PROJECT-STATUS.md.

Codex-projektets primære mappe skal være `~/Developer/xdripswift`. Kontroller
arbejdsmappen ved nye opgaver; det gamle gemte projekt pegede ved denne
vedligeholdelse stadig på Documents-kopien. Projektmenuens **Edit project /
Rediger projekt** bruges til at vælge den lokale mappe som primær uden at
slette chats eller historiske projektfiler. Det er beskrevet i
[OpenAI Projects and chats](https://learn.chatgpt.com/docs/projects).

Før test, simulatorbuild eller arkivering kontrollerer `local-build.sh`
source-, output- og DerivedData-stier. File Provider-markører i en sti eller
dens forældre stopper kørslen før Xcode. Det samme gælder, hvis der er under
10 GiB fri diskplads, eller kontrollen ikke kan gennemføres. Det er en
forhåndskontrol, ikke en garanti for et bestemt maksimalt buildforbrug.
`XDRIP_OUTPUT_ROOT` og `XDRIP_SIGNING_OUTPUT_ROOT` bevarer deres betydning;
brug lokale, ikke-synkroniserede placeringer.

GO UPLOAD gælder den konkrete udgivelse. Vedligeholdelse og oprydning starter
ingen release, ændrer intet versionsnummer og uploader ikke. Marketingversionen
er fortsat 7.1.1 på alle fem bundles. Fallback 4231 må ikke uploades.

## Grafisk simulator i Xcode 27.1

På denne installation åbnes simulatorens brugerflade gennem
`/Applications/Xcode.app/Contents/Applications/DeviceHub.app` (**Device Hub**).
Vælg enheden mærket **Simulator** i sidepanelet. Den separate gamle sti
`Contents/Developer/Applications/Simulator.app` findes ikke på denne
installation; det kræver ikke i sig selv geninstallation af Xcode.
Dette forløb blev verificeret med iPhone 18 Pro-simulatoren den 19. oktober 2026.
`xcrun simctl` bruges fortsat af de eksisterende automatiske tests og builds.

## Test af Beregner og Min mad med begrænset kaldestak

Ved ændringer i beregnerens opbygning kan du fra projektets rod køre

```sh
XCODE_XCCONFIG_FILE="$PWD/scripts/calculator-stack-test.xcconfig" ./scripts/local-build.sh test-ci
```

Kørslen bruger en optimeret app med 1 MiB hovedtrådsstak i iPhone-simulatoren.
Med simulatorens normale 8 MiB kunne samme test åbne begge skærme i 4405,
selv om appen på telefonen løb tør for stakplads. Kontrollér både at de to
genvejstest i `RootHomeInteractionTests` består, og at testappen gennemfører
uden genstart. Indstillingerne gælder kun denne lokale kørsel. Den almindelige
test af den præcise udgivelseskode køres fortsat separat.

Hvis du bevidst vil genskabe et nedbrud i en ældre version, så vælg en
separat testsimulator med `XDRIP_SIMULATOR_ID`. Ved nedbrud kan testen ikke
gendanne sine midlertidige indstillinger for datakilder, og efterfølgende
test på den samme simulator kan derfor mangle syntetiske registreringer.

## Permanent automatisk TestFlight-proces

Læs [AGENTS.md](../AGENTS.md) og [PROJECT-STATUS.md](PROJECT-STATUS.md).
Forløbet er **test → Apple-buildstatus → automatisk nummer → tracked version/build
→ test release-tree → commit/push → tag → arkiv/IPA fra tag → verify → autoriseret
upload → Apple-status/Ole Internal → statuscommit/push**.

Agenten gennemgår/stager den ønskede kode, tests og projekt-/procesfiler.
Den almindelige lokale buildproces uploader aldrig. Efter brugerens GO UPLOAD
for den konkrete version køres:

TestFlight er normal installationsvej for både iPhone og Watch. Kontroller
fortsat den parrede iPhone læsende via Xcode/device-værktøjer før upload.
Installer kun en lokal udviklingsbuild over en aktiv TestFlight-app, når
brugeren udtrykkeligt ønsker det, og efter en verificeret datakopi. En sådan
installation kan ændre, hvordan TestFlight viser Installer/Opdater, og beviser
ikke, at Watch-appen blev opdateret. Bekræft altid urets faktiske build fra
en frisk Watch-log før en fysisk Watch-test. Hvis direkte installation ikke er
sikker eller mulig, rapporteres begrænsningen; TestFlight-forløbet fortsætter.

```sh
# Kun efter agentens gennemgang af den præcise staged diff og brugerens GO UPLOAD:
XDRIP_STAGED_DIFF_REVIEWED=YES \
XDRIP_GO_UPLOAD=YES XDRIP_GO_UPLOAD_VERSION=7.1.1 \
  python3 -B scripts/release-testflight.py release
```

Ingen buildnummer- eller Apple-statusvariabler udfyldes manuelt. `release`
genoptager det registrerede forløb og kører selv prepare, checkpoint, publish,
build, verify, upload, processing-kontrol og status. Ved en afsluttet release
og nye kildeændringer vælges et nyt nummer; uændret kode gen-uploades ikke.

Historisk kunne File Provider tilføje `com.apple.FinderInfo` til genererede
app-bundles og få `codesign` til at afvise arkivet. Byg nu fra den lokale
checkout ovenfor; ekstern signering alene gør ikke en synkroniseret kilde sikker.
`XDRIP_SIGNING_OUTPUT_ROOT` kan stadig sættes til en **ny, absolut sti på lokal
disk uden for worktree**, f.eks. under
`~/Library/Application Support/xDrip4iOS/TestFlight/`. Release-scriptet
opretter links fra de ignorerede `build/testflight-…/build` og
`build/testflight-…/verify` til denne sti, så både signering og udpakning af
IPA til signaturkontrol sker uden for File Provider.
Testkvittering, kilde-tag, arkivkontrol, IPA-hash og upload-gates er de samme.
Den eksterne mappe må ikke allerede eksistere og skal bevares sammen med
releaseartefakterne; en afbrudt arkivering overskrives ikke automatisk.
En anden marketingversion kræver sin egen brugerautorisation og matchende
`XDRIP_GO_UPLOAD_VERSION`.

Deltrinene kan køres særskilt, f.eks. under en teknisk undersøgelse:

```sh
python3 -B scripts/release-testflight.py apple-status  # Read-only Apple-opslag
XDRIP_STAGED_DIFF_REVIEWED=YES python3 -B scripts/release-testflight.py prepare
XDRIP_STAGED_DIFF_REVIEWED=YES python3 -B scripts/release-testflight.py checkpoint
python3 -B scripts/release-testflight.py publish
python3 -B scripts/release-testflight.py build
python3 -B scripts/release-testflight.py verify
# Upload kræver stadig versionsspecifik GO UPLOAD, også som selvstændigt trin.
XDRIP_GO_UPLOAD=YES XDRIP_GO_UPLOAD_VERSION=7.1.1 \
  python3 -B scripts/release-testflight.py upload
python3 -B scripts/release-testflight.py status
```

`prepare` kontrollerer API-adgang, kører de indledende Python-kontroller og
henter alle sider af Apples builds og buildUploads samt eksplicit den aktuelle
versions builds/uploads. App-ID, bundle-ID og iOS-platform valideres. Nummeret
vælges numerisk over alle registrerede numre, også igangværende, fejlede og
andre marketingversioner. Dotted buildnumre sammenlignes numerisk; ukendte
formater eller ufuldstændige svar stopper uden at gætte. Et allerede brugt eller
lokalt reserveret tag/nummer genbruges ikke. `allocation.json` gemmer valgt
nummer og det sanitiserede API-snapshot under `build/testflight-<version>-<build>/`.
Aktivt forløb registreres i `build/release-automation/active.json`.

Kun `xDrip/Version.xcconfig` stages automatisk efter nummerændringen. Andre
ændringer skal allerede være gennemgået og staged. Personlige konfigurationer,
secrets og buildprodukter afvises fra indekset. `checkpoint` kører nu
`local-build.sh release-test`: alle Python-kontroller, **hele XCTest-suiten**,
resultatkontrol af de otte krævede Watch/Libre-suiter samt begge simulatorbuilds.
Den fulde suite omfatter også CareLink, Dexcom og statistikrettelserne.
Git tree-hash kontrolleres før/efter test og efter commit. Tidligere 983/983 er
baseline, ikke release-kvittering for en senere ændret versionsfil.

`publish` pusher checkpointet og et uforanderligt annoteret
`testflight-<version>-<build>`-tag; begge fjernrefs verificeres. `build` kræver
rent working tree, matching testkvittering og Apple-allokering. Kilden udtrækkes
fra tagget med `git archive`. Xcode genbruger team GFZ896KN66 og automatisk
signering. Ved headless arkiv/eksport sender release-scriptet den konfigurerede
eksterne **Admin-teamnøgles sti, Key ID og Issuer ID** til Xcodes understøttede
`-authenticationKeyPath`, `-authenticationKeyID` og
`-authenticationKeyIssuerID` sammen med `-allowProvisioningUpdates`.
Nøgleindholdet sendes ikke via argumenter eller logs. Eksisterende
signeringsaktiver bevares. Alle fem bundles kontrolleres,
inklusive entitlements, profiler, version/build og indbygget source commit.
`verify` pakker den faktiske IPA ud igen og verificerer den, inden IPA- og
arkivhashes gemmes.

Umiddelbart før Xcode-eksport og igen før upload læses Apple. Eksporten kan selv
oprette et tomt `AWAITING_UPLOAD`-objekt for den valgte version og build.
Kun hvis præcis ét sådant objekt **ikke fandtes før eksporten**, blev set med sit
konkrete ID efter eksporten og stadig har samme ID og tomme status før upload,
må den verificerede IPA sendes til denne plads. Et faktisk Build, et andet ID,
en anden status eller flere konkurrerende poster er en kollision. Ved en sådan
optaget plads **før eget uploadforsøg** vælges automatisk et nyt nummer,
versionsfilen ændres og release-kontrollerne køres igen før nyt
checkpoint/tag/arkiv. Det gamle tag flyttes aldrig. Der tillades højst tre
automatiske kollisionsrunder.
Upload bruger Apples `xcrun altool --upload-package` på den verificerede IPA;
der laves ikke en ny eksport med andre bytes i uploadtrinnet. Eksporten har
`testFlightInternalTestingOnly=true` og `manageAppVersionAndBuildNumber=false`.

En eksklusivt oprettet `upload-attempt.json` gemmer source commit, tag og
IPA-hash **før** upload. Ved uklar afslutning undersøges Apple, men et matchende
buildnummer alene bruges ikke som bevis for, at vores bytes blev modtaget.
Der startes ikke automatisk et nyt upload eller vælges et nyt nummer i denne
situation. Et dokumenteret modtaget upload fortsætter til processing-kontrol.

Der følges med i op til 15 minutter. `VALID` og `INTERNAL_ONLY` kontrolleres,
og kun den eksisterende interne gruppe **Ole Internal** tilknyttes. Den faktiske
buildrelation og `IN_BETA_TESTING` skal være bekræftet, før status bliver
**Internal / Testing**. Der oprettes ingen grupper/testere eller ekstern test.
Manglende compliance-erklæringer, aftaler og rettigheder gættes ikke.
En processing-timeout registreres som faktisk modtaget/behandles, ikke som
mislykket upload. `status` gemmer Apples observerede status i PROJECT-STATUS.md
og laver/pusher en separat dokumentationscommit uden at flytte release-tagget.

## Automatisk og selektiv oprydning efter TestFlight

Efter en fuldført statuscommit/push med `Internal / Testing` forsøger
`release-testflight.py` automatisk oprydning. Den installerede app ændres ikke.
Det aktuelle build bevares fuldstændigt, også DerivedData, den eksterne lokale
signeringsmappe og verifikationsudpakningen. Nyere lokale builds bevares også.

Oprydning af releases omfatter kun dette worktrees `build/testflight-<version>-<nummer>`
med lavere nummer end det aktive build, en afsluttet `status-recorded` /
`internal-testing`-kvittering, korrekt Git-tag, verificeret IPA-hash, eksisterende
XCArchive/dSYMs, XCResult og Apple-status. Fejlede, uafsluttede, ukendte og
uregistrerede historiske lokale buildmapper samt andre worktrees og globale
Xcode-caches ryddes ikke automatisk. Registrerede lokale testcaches behandles
separat efter reglerne nedenfor i den samme oprydningsmekanisme. Et tidligere eksternt signeringsoutput accepteres kun,
når build-linket matcher den registrerede sti og ikke overlapper et beskyttet build
eller kildekataloget. Ældre releases kan have et `verify`-link; kun et direkte
link til `verification` under samme godkendte eksterne signeringsoutput
accepteres. Andre mål, manglende mål, ekstra linkled og overlap afvises.
De godkendte links kontrolleres igen før og under sletningen. Dette ændrer
ikke kravene til IPA, arkiv, testresultater eller verificeret release-status.

Der slettes kun navngivne, gendannelige filer fra **ældre afsluttede** builds,
aldrig hele DerivedData: compiler-/SDK-moduler, indeks- og compilercache samt
objekt-, dependency- og Swift-modulfiler under `Build/Intermediates.noindex`.
Det omfatter også genererede `*.debug.dylib` præcis under
`Objects-normal/<arkitektur>/Binary/` i dette mellemproduktområde. Andre
biblioteker og beskyttede bundles/artefakter omfattes ikke af denne udvidelse.
I ældre afsluttede releases ryddes også Swift-kompilerens `*-primary.priors`
og `*.swiftconstvalues` direkte under `<target>.build/Objects-normal/arm64/`
eller `<target>.build/Objects-normal/x86_64/` i dette mellemproduktområde.
Den aktuelle og den seneste tidligere verificerede release bevares i fuld form.
Desuden må genererede filer under `Build/Products` ryddes, mens kilde-, log-,
JSON-, plist-, database- og releaseartefakter bevares. Udvidede kopier af en IPA
under `build/export-verification` eller `verify/ipa-*` må kun ryddes, hvis hver
fil er byteidentisk med en fil i den bevarede, SHA-256-verificerede IPA, og der
ikke findes ekstra filer. Derved bevares IPA, XCArchive, dSYM, XCResult, logs,
JSON/status, kildekode og ukendte filer. Andre links end de udtrykkeligt
godkendte build-/verify-links, hardlinks og uklare stier afviser den pågældende
release. Det aktuelle, nyere og uafsluttede build er urørt.
Derfor forsvinder DerivedData-mappen ikke nødvendigvis.
Filidentitet, type, størrelse og ændringstid kontrolleres før sletning;
linkantallet kontrolleres igen ved hver fil. macOS File Provider kan ændre
cachefilers metadata-ctime ved hydrering uden observeret ændring af
filidentitet, størrelse eller mtime, så ctime alene
er ikke et afvisningskriterium.

Før første sletning kræves en frisk, skrivebeskyttet officiel Apple-kontrol af
aktuelt build og Ole Internal. Et nyere/ukendt Apple-build eller upload,
API-fejl, åbent Xcode, build/test/signering/uploadproces, åbne filer i kandidatens
DerivedData eller uklar proces-/filkontrol stopper uden sletning. Hele planen
kontrolleres før første unlink. Processer kontrolleres igen under oprydningen;
opstår en blokering senere, stoppes yderligere sletning, og allerede slettede
cachefiler fremgår af rapporten. En ekstern manuelt startet Xcode-proces kan
ikke låses af Python; luk derfor Xcode og undlad manuelle builds under oprydning.

`local-build.sh`, release-scriptet og oprydningen deler en eksklusiv værtslås
(`/private/tmp/xdrip-build-cleanup-<uid>.lock`). Underprocesser arver den åbne lås.
Et nyt forløb kan ikke starte gennem disse scripts, mens et andet forløb holder
låsen. Låsefilen må ikke slettes for at omgå et aktivt forløb. En kernel-lås
frigives, når sidste proces med den åbne lås afslutter.

Git-status, HEAD, index og refs for alle registrerede worktrees kontrolleres før
og efter. Flyttede historiske worktrees inspiceres via deres eksisterende
Git-administration uden at reparere eller prune metadata. Alle bevarede
releasefiler får desuden en før/efter-metadatafingerprint; IPA-indhold verificeres
særskilt for sletningskandidater. Hver kørsel gemmer `report.json` med den præcise
plan og en `deleted.jsonl` med faktisk slettede stier under
`build/release-automation/cleanup/`. Rapporter indeholder både slettede filers
allokerede byteantal og den observerede ændring i ledig diskplads. APFS-snapshots,
kloner og andet diskforbrug kan få tallene til at afvige.

Oprydningen forsøges efter hver verificeret Internal / Testing-release, også
når buildområderne samlet er over 15 GiB. Rapporten måler buildområderne i
alle registrerede worktrees og kendte eksterne signeringsmapper samt det
centrale lokale buildområde. Hvis 15 GiB ikke kan nås med de godkendte
sletteregler, rapporteres overskridelsen; der slettes ikke mere aggressivt.
Den seneste tidligere verificerede release beholder IPA, XCArchive/dSYM,
XCResult, logs og status. Ældre afsluttede releases beholder foreløbig også
disse artefakter, da arkiver og testresultater endnu ikke er klassificeret som
sikre at undvære ved symbolikering, geneksport og fejlsøgning.

Nye almindelige lokale runs bruger som standard
`~/DeveloperBuildData/xDrip/local-runs/<worktree>/<tidspunkt>/` til logs og
resultater samt én genbrugt cache under
`~/DeveloperBuildData/xDrip/DerivedData/<worktree>/`. Dermed dannes ikke en
ny stor DerivedData for hvert lokalt run. `XDRIP_OUTPUT_ROOT` bevarer sin
eksisterende betydning: når den er sat, ligger logs, resultater og DerivedData
under den valgte sti, så TestFlight-flowet fortsat bruger samme layout.
Signeringsoutput kan fortsat styres med `XDRIP_SIGNING_OUTPUT_ROOT`. Den
centrale placering er på den interne disk og er ikke et eksternt backup-arkiv.

### Afsluttede lokale testkørsler

`local-build.sh` registrerer lokale test- og simulatorbuilds med en
`local-run-receipt.json` og en henvisning i
`build/release-automation/local-runs/`. Den delte standardcache bevares og
genbruges. En isoleret cache valgt med `XDRIP_OUTPUT_ROOT` kan først blive
kandidat efter dokumenteret succes og en efterfølgende verificeret release.
Brug en ny outputmappe til et nyt isoleret run; eksisterende kvitteringer må
ikke overskrives for at genbruge en gammel mappe. Almindelige release-testmapper
følger fortsat release-statusmaskinen og får ikke denne ekstra kvittering.

Rå XCResult og slutmarkører i test-/buildlogs verificeres. Logs og testresultater
bevares med SHA-256-kontrol, og alle cachefiler registreres med filidentitet,
størrelse og ændringstid. Nyere, delte, aktive, fejlede eller ændrede caches
bevares. Sletning bruger de eksisterende selektive filregler, proceskontroller,
lås, journal og før/efter-kontrol; ingen hel mappe slettes.

Gamle runs får ikke automatisk efterkonstrueret succes. Efter konkret analyse
kan `local_run_receipt.py inspect-legacy` kontrollere rå XCResult, logs,
eksisterende summary og den registrerede kildecommit. `register-legacy` gemmer
resultatet som **legacy-inspected** med eksplicit proveniens, ikke som et nyt
historisk exit-resultat. En registreret commit er ikke dokumentation for, at
kilden dengang var uden lokale ændringer. Registreringen sletter intet;
`release-testflight.py cleanup` planlægger, og `cleanup --apply` udfører den
samme sikre kontrol og oprydning. Genkørsel skal slette nul yderligere filer.

Den konkrete oprydning og validering den 3. oktober 2026 er beskrevet i
[BUILD-STORAGE-20261003.md](BUILD-STORAGE-20261003.md).

En afvist automatisk oprydning registreres som `blocked-*.json`; den ændrer ikke
den færdige release og starter aldrig upload igen. Efter årsagen er afklaret:

```sh
# Plan og kontroller; ingen sletning eller nyt build:
python3 -B scripts/release-testflight.py cleanup
# Udfør samme kontroller igen og slet de godkendte cachefiler:
python3 -B scripts/release-testflight.py cleanup --apply
```

Offline validering uden TestFlight-build: `scripts/local-build.sh python`.
Oprydningstests bruger udelukkende syntetiske midlertidige mapper og mocked Apple;
de tester bevaring, proces-/API-spærrer, manglende artefakter, forkert IPA,
symlinks, hardlinks, ændrede filer, lås, gentagen kørsel og automatisk release-hook.
Arkiver, IPA og diagnosehistorik bevares. Den 22. november 2026 godkendte ejeren
særskilt arkivering af ældre afsluttede releases i sin iCloud Drive. Det ændrer
ikke cacheoprydningens sletteregler; arkivering har egne verificerede kvitteringer.

### Kildekode i iCloud Drive

Når TestFlight har bekræftet intern test, og status er gemt og pushet,
forsøger releaseværktøjet at gemme en selvstændig Git-kopi. Hver version
får sin egen mappe i `xDrip-arkiv/Kildekode/<tag>`. En fejl afbryder hverken
den afsluttede udgivelse eller den sædvanlige oprydning. Den udløser ingen
ny upload til TestFlight.

Kopien kræver både aktiveret iCloud-arkivering nedenfor og
`"enabled": true` i den lokale, Git-ignorerede JSON-fil
`build/release-automation/source-backup/config.json`. Slå kun kildekopier
fra ved at sætte samme felt til `false`. Værktøjet kontrollerer iCloud-mappens
delingsstatus og afviser en delt eller ukendt placering.

Git-pakken indeholder historikken fra releasegrenen frem til statuscommitten
samt det præcise annoterede tag. Andre grene, stash, ugemte ændringer,
nøgler uden for Git, lokale indstillinger og byggeprodukter tilføjes ikke.
Ved den første kopi af 4399 blev de tre lokale grene med de oprindelige
ændringer, apprettelserne og det separate oprydningsforslag valgt eksplicit.
Fremtidige automatiske kopier medtager kun releasegrenen og tagget.

Programmet venter på upload, frigiver pakkens lokale download, henter den
igen og sammenligner SHA-256. Det indlæser alle valgte referencer i et
tomt lokalt Git-lager og kontrollerer objekterne med `git fsck --strict`.
Derefter frigiver det kun iCloud-downloaden af den nye pakke.
Kildekode, eksisterende sikkerhedskopier og tidligere versioner bevares.

Kør følgende fra den aktive projektmappe for først at se de valgte referencer
og derefter oprette eller genoptage kopien af den aktive udgivelse.

```sh
python3 -B scripts/release_source_backup.py
python3 -B scripts/release_source_backup.py --apply
```

En gentaget kørsel bruger den lokale kvittering i
`build/release-automation/source-backup/<tag>.json` og kontrollerer skyens
status uden at hente en allerede verificeret pakke. Hvis overførslen blev
afbrudt før filen nåede iCloud, skal samme Git-grene stadig være tilgængelige.
Brug eventuelt de samme eksplicitte `--include-branch local/<navn>` som
første gang. Ved uoverensstemmelse skal de eksisterende filer bevares og
undersøges. Start ikke en ny release for at gentage sikkerhedskopieringen.

Ved gendannelse hentes både `Gendan.txt` og `<tag>.gitbundle` i Finder.
Følg vejledningen i tekstfilen, kontrollér summen og klon til en ny, tom
placering uden for iCloud Drive. Kontrollér origin, signering og lokale
indstillinger før brug. Denne kopi dækker projektets Git-kode. Den
erstatter hverken de særskilte releasearkiver eller en hel Mac-backup.

### iCloud-arkiv og gendannelse

Den aktive release og den seneste tidligere verificerede release bliver på Mac'en
i fuld form. Ældre afsluttede releases kan pakkes enkeltvis sammen med deres
registrerede eksterne signeringsoutput. Kildecheckout, Git, objektgendannelse,
delte byggecaches og uafsluttede/ukendte releases flyttes ikke.

Lokal aktivering sker i den ignorerede fil
`build/release-automation/archive/config.json` med `enabled: true` og `icloudRoot`
sat til `~/Library/Mobile Documents/com~apple~CloudDocs/xDrip-arkiv` som absolut sti.
Efter en fuldført releaseoprydning forsøger releaseværktøjet også arkivering,
når denne konfiguration er aktiveret. En arkiveringsfejl ændrer ikke Apples
uploadstatus eller starter en ny udgivelse.

```sh
# Planlæg uden at flytte eller fjerne releasefiler:
python3 -B scripts/release-testflight.py archive
# Fortsæt den aktiverede arkivering med alle kontroller:
python3 -B scripts/release-testflight.py archive --apply
# Planlæg gendannelse af en valgt udgivelse til et nyt lokalt katalog:
python3 -B scripts/release-testflight.py restore-archive testflight-7.1.1-4340 \
  --destination ~/DeveloperBuildData/xDrip/restored/4340
# Tilføj --apply for at hente og gendanne det kontrollerede arkiv.
```

Arkiver placeres i iCloud, mens et lille lokalt katalog og kvitteringsmapper
bevarer udgivelsesidentitet, kontrolsummer og oprindelige filplaceringer.
Almindelige builds og cachekontroller skal kunne genkende arkiverede releases
uden at hente gamle arkiver fra skyen. Gendannelse sker til en lokal placering
uden for File Provider, og overskriver ikke eksisterende arbejde.

Den lille Swift-hjælper bruger offentlige Foundation-funktioner til uploadstatus,
`evictUbiquitousItem` og `startDownloadingUbiquitousItem`. En uploadmarkering alene
er ikke nok: filen skal have været frigivet lokalt og hentet tilbage med korrekt
SHA-256, og gendannede filer skal matche før lokal fjernelse. Komprimerede macOS-
symbolfiler, filattributter og godkendte links bevares. En afbrudt overførsel
bevarer originalerne og kan genoptages; samme build får ikke en ny identitet.
Den delte buildlås, den læsende Apple-kontrol samt proces- og filkontroller
bevares. Kun den lokale download af det færdige iCloud-arkiv frigives.

Arkiver i iCloud kræver internet og ledig lokal plads ved gendannelse. De er
synkroniserede filer: almindelig sletning i iCloud sletter skyfilen. Brug kun
arkiveringsværktøjets lokale frigivelse eller Finders Fjern overførsel.

Bevar det lokale katalog
`build/release-automation/archive/<release>/{manifest.json,transaction.json}`
og release-mappens `archive-receipt.json`: disse ignorerede kontrolfiler er
nødvendige for gendannelseskommandoen og findes ikke i Git. Hver sky-pakke
indeholder også `__xdrip_archive_manifest__.json`, så indhold og oprindelige
placeringer er bevaret ved katalogtab. Automatisk genopbygning af et manglende
katalog er ikke implementeret; det kræver særskilt verificeret gendannelse.

`restore-archive --apply` kræver aktiveret lokal arkivkonfiguration og en helt
ny, absolut lokal destinationssti. Den oprindelige mappestruktur gendannes
under destinationen. `RESTORE-MAP.json` viser både release- og eksterne
signeringsmapper. Absolutte symbolske links bevares nøjagtigt og kan derfor
pege på en gammel, nu fjernet placering; brug den tilsvarende gendannede mappe
fra kortet. Et afbrudt gendannelsesforsøg efterlader destinationen; inspicér den
og vælg en ny destination før genforsøg. Gendannelse efterlader både de udpakkede
filer og skyfilens lokale download. Frigiv sidstnævnte med Finders Fjern overførsel,
når den ikke længere skal bruges.

På denne Mac er arkivering aktiveret fra 22. november 2026 med normal ventetid
på 120 sekunder pr. iCloud-trin. Den første engangskørsel brugte længere ventetid.
Der oprettes ingen ny periodisk baggrundsservice; vedligeholdelsen følger den
allerede eksisterende releaseprocedure.

## App Store Connect API-adgang

Apples offentlige REST API kræver en Apple-udstedt ES256 `.p8`-nøgle; der findes ikke en understøttet
konvertering fra et almindeligt Xcode-login til denne API-adgang.
På denne Mac kan Xcode-CLI ikke bruge det synlige Xcode-login til eksport.
Den bekræftede automatiske metode er en separat Admin-teamnøgle til både
API-opslag og Xcodes cloud-managed distributionseksport. En App Manager-teamnøgle
kunne læse buildstatus, men Apple afviste dens cloud-signeringstilladelse;
Admin-teamnøglen gennemførte en lokal distributionseksport. Den private nøgle
ligger uden for Git med ejeradgang alene. Fremtidige releases bruger samme
konfiguration automatisk; normal `local-build.sh build` uploader stadig aldrig.
`scripts/apple_release.py` bruger Python-standardbiblioteket og macOS' eksisterende
OpenSSL. Der installeres ikke Homebrew, Fastlane eller nye Python-pakker.
Ingen browsercookies, Xcode-login-tokens eller private Apple-API'er bruges.

Genbrug en eksisterende API-nøgle, hvis den findes. Ellers skal kontoejeren via
Apples normale App Store Connect-konto oprette/downloade en individuel API-nøgle
eller en teamnøgle med de nødvendige app-/TestFlight-rettigheder. En individuel
nøgle arver brugerens adgang og kan bruges til denne proces; Xcode håndterer
fortsat provisioning. Hvis generering ikke er tilladt, skal en administrator
give den relevante API-adgang. Private nøgledata må aldrig indsættes i chatten.

Konfigurationen ligger som standard uden for Git i
`~/.config/xdrip-release/app-store-connect.json` (eller stien i
`XDRIP_ASC_CONFIG`). Både konfigurationen og `.p8` skal ejes af den aktuelle
Mac-bruger og have adgang `600`. Eksempel med fiktive, offentlige ID'er:

```json
{
  "keyID": "ABCDEFGHIJ",
  "privateKeyPath": "/Users/<bruger>/.appstoreconnect/private_keys/AuthKey_ABCDEFGHIJ.p8"
}
```

Ved en teamnøgle tilføjes dens `issuerID`; ved en individuel nøgle udelades det.
Nøglen og konfigurationen må ikke ligge i nogen Git-worktree. JWT signeres og
beholdes i hukommelsen; hverken private nøgledata eller JWT skrives i logs/Git.
Kun `https://api.appstoreconnect.apple.com/v1/` tillades, inklusive pagination;
redirects videresender ikke authentication. Midlertidige GET-fejl genforsøges
begrænset, men mutationer gentages ikke blindt. Et usikkert gruppesvar kontrolleres
ved efterfølgende læsning af relationen.

Manglende API-adgang er en reel authentication-/rettighedsblokering. Agenten
skal afklare denne adgang og fortsætte de uafhængige lokale trin; den må ikke
omgå problemet ved at bede om et manuelt buildnummer. Den endelige upload må
ikke påstås udført, før Apple faktisk har kvitteret.

Officielle kilder:

- [API-nøgler](https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api)
- [JWT-autentifikation](https://developer.apple.com/documentation/appstoreconnectapi/generating-tokens-for-api-requests)
- [Buildoversigt](https://developer.apple.com/documentation/appstoreconnectapi/get-v1-builds)
- [Build uploads, inklusive processing og fejl](https://developer.apple.com/documentation/appstoreconnectapi/get-v1-apps-_id_-builduploads)
- [Intern gruppetilknytning](https://developer.apple.com/documentation/appstoreconnectapi/post-v1-betagroups-_id_-relationships-builds)

## Historisk Mac-baseline 23. september 2026

- Daværende projektmappe: den ældre søster-checkout `../xdripswift`
- Remote (fetch og push): `https://github.com/Don-Olsen/xdripswift.git`
- Aktiv branch: `fix/nightscout-safe-history-upsert`
- Commit: `d09bac575d9622d1368cbba0dc3039862d997ed3`
- Upstream-afvigelse ved start: `+0/-0`
- Klonen er shallow.
- Den oprindelige tracked/untracked-status var ren. Ingen branch blev skiftet, og der blev ikke kørt merge, rebase, reset, commit eller push.
- Tidligere analyse ligger uden for Git i `../ANALYSE-XDRIP-WATCH.md`.

Denne opsætning tilføjede dengang to untracked projektfiler, som nu er bevaret
i procescommitten på checkpoint-branchen:

- `docs/MAC-BUILD.md`
- `scripts/local-build.sh`

Følgende lokale filer er med vilje ignoreret af Git:

- `xDripConfigOverride.xcconfig`, som vælger det eksisterende team `GFZ896KN66` og lader arkivfasen bruge `Apple Development`
- `build/`, som indeholder logs, DerivedData og testresultater

På dette historiske tidspunkt var `codemagic.yaml`, projektfilen og appkoden
urørte. Den senere Watch-integration er dokumenteret i `PROJECT-STATUS.md`.

Det verificerede workspace er `xdrip.xcworkspace`. Xcode viser disse delte schemes:

- `xdrip`
- `xDrip Notification Context Extension`
- `xDrip Watch App`
- `xDrip Watch Complication Extension`
- `xDrip Widget Extension`

## Mac og Xcode

- macOS 27.0, build `26A428`
- Apple Silicon `arm64`
- Cirka 123 GiB ledig diskplads efter verificeringen; der var cirka 142 GiB før build-artefakterne blev oprettet
- Xcode 27.0, build `27A266a`, i `/Applications/Xcode.app`
- Valgt developer directory: `/Applications/Xcode.app/Contents/Developer`
- Swift 6.4 og Apple Clang 21.0.0
- Apple Git 2.54.0
- Python 3.9.6 i `/usr/bin/python3`
- iOS 27.0- og watchOS 27.0-SDK'er installeret
- iOS 27.0- og watchOS 27.0-simulator-runtimes installeret

Xcode-licensen er accepteret, og førstegangsopsætningen er gennemført. Der kræves ingen administratoradgangskode eller licenshandling nu.

Der blev ikke installeret software. Homebrew, CocoaPods og Fastlane er ikke installeret og er ikke nødvendige for den lokale `xcodebuild`-proces. Projektet har ingen submodules, Pods eller Swift Package-afhængigheder. `git submodule sync/update` blev kørt og var en no-op. `Gemfile.lock` låser kun det valgfrie Codemagic/Fastlane-releaseværktøj og blev ikke ændret.

Apples aktuelle uploadkrav siger, at iOS- og watchOS-builds skal være bygget med Xcode 26 eller nyere; siden 28. april 2026 kræves iOS/watchOS 26-SDK eller nyere. Xcode 27 med SDK 27 opfylder dette. Apple har også varslet SDK 27 som minimum fra april 2027. Se [Upload builds](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds), [Upcoming Requirements](https://developer.apple.com/news/upcoming-requirements/) og [Submitting](https://developer.apple.com/app-store/submitting/).

## Eksisterende appidentitet

Den eksisterende Codemagic-konfiguration er kilden til produktionsidentiteten:

| Target | Bundle ID |
| --- | --- |
| iPhone-app | `com.GFZ896KN66.xdripswift` |
| Widget | `com.GFZ896KN66.xdripswift.xDripWidget` |
| Watch-app | `com.GFZ896KN66.xdripswift.watchkitapp` |
| Watch complication | `com.GFZ896KN66.xdripswift.watchkitapp.xDripWatchComplication` |
| Notification extension | `com.GFZ896KN66.xdripswift.xDripNotificationContextExtension` |

- Apple Developer Team: `GFZ896KN66`
- App Store Connect-app: `6795645396`
- Marketingversion: `7.0.0`
- Checked-in fallback-buildnummer ved den historiske baseline: `4231`

Buildnummer `4231` må ikke bruges som gæt på næste TestFlight-build. Det næste nummer skal først læses i App Store Connect for app `6795645396`.

Hovedappen bruger HealthKit, NFC, Bluetooth-baggrundstilstand og disse App Groups efter team-substitution:

- `group.com.GFZ896KN66.loopkit.LoopGroup`
- `group.org.nightscout.GFZ896KN66.trio.trio-app-group`

Watch, complication, Widget og Notification-extension bruger LoopGroup. Der er ingen brugerdefineret `keychain-access-groups`-entitlement; CareLink bruger den standardgruppe, som signeringen indsprøjter. Samme team og bundle IDs skal derfor bevares.

## Verificerede tests og builds

Resultaterne ligger i `build/local-setup-20260923/` og fylder cirka 7,6 GiB inklusive DerivedData.

De vigtigste gemte artefakter er:

- `results/Verification-serial.xcresult` og `results/stability-summary.json`
- `logs/xctest-verification-serial.log`
- `logs/iphone-build.log` og `logs/watch-build.log`
- `results/AllTests-iphone17-incomplete.xcresult` og `logs/all-xctest-iphone17.log`

### Bestået

- `scripts/test-check-apple-processing.py`: 12/12
- `scripts/record-watch-test-results.py --self-test`: 12/12 syntetiske kontroller
- `scripts/verify-watch-release.py --self-test`: 17/17 syntetiske kontroller
- Codemagics otte krævede XCTest-suiter: 466 bestået, 0 fejlet, 0 skipped
- Projektets egen xcresult-parser bekræftede samtlige 466 deklarerede metoder
- iPhone simulator-build, scheme `xdrip`: bestået
- Watch simulator-build, scheme `xDrip Watch App`: bestået

Den byggede iPhone-app indeholder Widget, Notification-extension og Watch-app. Watch-appen indeholder complication-extensionen. Alle fem bundles havde teamets korrekte bundle IDs, version `7.0.0` og build `4231` i simulatorproduktet.

Xcode 27 brugte op til 600 sekunder på automatisk simulator-diagnostik efter den beståede XCTest-kørsel og meldte timeout på selve diagnoseindsamlingen. XCTest-kørslen sluttede stadig med `TEST SUCCEEDED`, og det færdige `.xcresult` bestod projektets parser.

### Fejlet og holdt uden for opsætningsændringer

Den komplette `xdripTests`-kørsel er ikke grøn. Xcodes afsluttende konsolresume viste 578 udførte tests og 2 fejl. Den rå log indeholder desuden en tidligere Core Data-fejl før en test-host-genstart samt seks CareLink-tests, der afsluttede processen med `URLComponents` fatal error. Det ufuldstændige resultatbundle og den komplette log er bevaret som henholdsvis `AllTests-iphone17-incomplete.xcresult` og `all-xctest-iphone17.log`.

De registrerede app/testfejl er:

- `BluetoothPeripheralDisplayStatusTests.testNewPeripheralPersistsFalseActivationSuccessByDefault`
- `DexcomG6SensorLabelTests.testDecodesAllObservedSensorLabels`
- `DexcomG6SensorLabelTests.testRoundTripsSensorStartMetadataThroughCoreData`
- `CareLinkTests.testAllPersonalGlucoseFamilies`
- `CareLinkTests.testBlockedTherapyImportCannotBlockGlucoseOrAnotherPoll`
- `CareLinkTests.testCarePartnerResolvesLinkedPatientsAndScopesPeriodicRequest`
- `CareLinkTests.testPeriodicCompatibilityEndpointFallback`
- `CareLinkTests.testPumpOnlyPeriodicPayloadRemainsUsableDuringSensorGap`
- `CareLinkTests.testSuccessfulEmptyRouteTakesPrecedenceOverLaterFallbackErrors`

De er dokumenteret som en separat app/testopgave. Ingen af dem er rettet eller deaktiveret i denne opsætning.

En indledende parallel XCTest-kørsel blev også afbrudt, fordi Xcode 27 ikke kunne starte flere klonede simulatorer og derefter hang. Den autoritative CI-kørsel bruger derfor `-parallel-testing-enabled NO` på én fuldt startet simulator. Den tidligere log og det ufuldstændige bundle er bevaret med `parallel-incomplete` i navnene.

## Lokal daglig proces

Kør fra repoets rod:

```sh
./scripts/local-build.sh all
```

Kommandoen kører de tre oprindelige Python-kontroller samt release-scriptets
syntetiske spærretests, de otte Codemagic XCTest-suiter serielt og iPhone-/
Watch-simulatorbuilds. Den uploader aldrig. Hver kørsel gemmes under
`build/local/<UTC-timestamp>/`.

Andre nyttige kommandoer:

```sh
./scripts/local-build.sh status
./scripts/local-build.sh python
./scripts/local-build.sh test-ci
./scripts/local-build.sh test-all
./scripts/local-build.sh build
./scripts/local-build.sh release-preflight
```

Sæt eventuelt en bestemt simulator uden at ændre scriptet:

```sh
XDRIP_SIMULATOR_ID=<simulator-udid> ./scripts/local-build.sh test-ci
```

## Cloud-managed signering

Den oprindelige Mac-gennemgang fandt én Xcode Apple ID-konto. Ved build 4263
oprettede automatic signing det nødvendige lokale development-certifikat og
profiler, mens eksporten brugte **Cloud Managed Apple Distribution**. Der
kræves fortsat ikke import af Codemagics private distributionsnøgle.

Alle fem Release-targets skal fortsat bruge team `GFZ896KN66`, Automatic
Signing, tomme manuelle profilvalg og de eksisterende bundle IDs. Arkiv og
eksport bruger `-allowProvisioningUpdates`; der bruges ikke
`-allowProvisioningDeviceRegistration`. Preflight og de signerede produkter
kontrolleres før upload. Brug aldrig `match_nuke`, `nuke_certs` eller andre
kommandoer, der tilbagekalder eksisterende assets. Ved capability- eller
App ID-konflikt stoppes processen til særskilt vurdering.
