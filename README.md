# officina
Workflow GitHub Actions condivisi da copista, postino e custode

## Gate PR (`pr.yml`)

`.github/workflows/pr.yml` è il Gate PR riusabile delle app Flutter: si chiama con `workflow_call`, senza secret e con tre input facoltativi (`golden-runs-on`, `test-shards`, `linux-packages`), e lavora sul repo chiamante. I job:

- `controlli`: `dart format`, codice generato committato, `flutter analyze --fatal-infos`
- `test`: i test senza il tag `golden`, su Linux; con `test-shards` maggiore di 1, un job per parte
- `golden`: i test con il tag `golden`, su macOS
- `sicurezza`: osv-scanner su `pubspec.lock` e gitleaks su tutti i commit della PR o del push (`script/gate/gitleaks.sh`)
- `changes`: rileva se la PR tocca codice nativo e quali piattaforme ha l'app, e prepara l'elenco delle parti dei test
- `test-windows`: i test senza il tag `golden`, su `windows-2022`, a ogni PR se l'app ha `windows/`; diviso in parti come `test`
- `build`: la Build nativa, un job per piattaforma, solo se la PR tocca codice nativo; senza firma e senza segreti

Per `changes` è codice nativo ogni file in `android/`, `ios/`, `macos/`, `windows/`, `linux/`, `packages/`, `tool/ci/` e `.github/workflows/`, più `pubspec.yaml`, `pubspec.lock` e `.fvmrc`. Con un evento diverso da `pull_request` (push, avvio manuale) la Build nativa gira sempre. Le piattaforme sono le cartelle `android/`, `ios/`, `macos/`, `windows/` e `linux/` presenti alla radice.

| Piattaforma | Runner | Comando standard |
| --- | --- | --- |
| `android` | `ubuntu-latest`, JDK 17 | `flutter build apk --debug` |
| `ios` | `macos-26` | `flutter build ios --release --no-codesign` |
| `macos` | `macos-26` | `flutter build macos --release`, con la firma disattivata |
| `windows` | `windows-2022` | `flutter build windows --release` |
| `linux` | `ubuntu-latest` | `flutter build linux --release` |

Nelle PR la build `macos` è solo arm64 (`FLUTTER_MACOS_ARM64_ONLY`, che vale anche dentro `tool/ci/build.sh`); con un evento diverso da `pull_request` è universale. Un errore che riguarda solo i Mac Intel si vede quindi su `main`, dopo il merge.

Un job saltato non fa fallire il gate. Se fallisce `changes`, `test`, `test-windows` e `build` sono saltati, ma il gate fallisce.

### Pacchetti Linux

`linux-packages` è l'elenco, separato da spazi o a capo, dei pacchetti apt che servono all'app nei job `controlli` e `test`, per esempio per i native assets di `flutter test`; i pacchetti di `build (linux)` li mette il gate. L'app non chiama `apt-get` da `tool/ci/`: in ognuno dei tre tentativi il gate dà un tempo massimo (120, 120 e 300 secondi) all'aggiornamento degli elenchi e altrettanto al download e, se uno dei due scade o fallisce, riprova senza il mirror del cloud. I pacchetti raccomandati non si installano.

### Contratto del repo chiamante

- `.fvmrc` alla radice: è l'unica fonte della versione di Flutter.
- `tool/ci/codegen.sh` (facoltativo, eseguibile): rigenera il codice. Se dopo `git status --porcelain` non è vuoto (file modificati, nuovi o in stage), il job fallisce.
- `tool/ci/test.sh` (facoltativo, eseguibile): sostituisce `flutter test`. Riceve `--exclude-tags golden` oppure `--tags golden` e deve inoltrarli a `flutter test`. Gira su Linux, macOS e Windows (Git Bash). Nei job `test` e `test-windows` riceve anche `TEST_SHARD` (da 1) e `TEST_SHARDS` (l'input `test-shards`): con `TEST_SHARDS` maggiore di 1 deve eseguire solo la sua parte, e ogni test deve stare in una parte sola. Nel job `golden` le due variabili non ci sono.
- `tool/ci/build.sh` (facoltativo, eseguibile): sostituisce il comando standard della Build nativa, per esempio se l'app ha dei flavor. Riceve `android`, `ios`, `macos`, `windows` o `linux` e deve gestire tutte le piattaforme dell'app. Gira senza segreti: la build deve riuscire anche senza `--dart-define`.
- I test golden portano il tag `golden`. Se il test runner non trova test con quel tag (exit 79, "No tests ran"), il job `golden` passa con un avviso; ogni altro exit non zero lo fa fallire.

### Esempio di chiamata

Il job `pr-ok` sta nel chiamante: è l'unico controllo da rendere obbligatorio nella protezione del ramo.

```yaml
name: PR

on:
  pull_request:

permissions:
  contents: read

jobs:
  gate:
    uses: camillobucciarelli/officina/.github/workflows/pr.yml@<sha>

  # Segnaposto: i controlli propri dell'app.
  app:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - run: echo "controlli specifici dell'app"

  pr-ok:
    if: always()
    needs: [gate, app]
    runs-on: ubuntu-latest
    steps:
      - run: jq -e 'all(.[]; .result == "success" or .result == "skipped")' <<< '${{ toJSON(needs) }}'
```

### Input

- `golden-runs-on` (stringa JSON, default `'"macos-15"'`): runner del job `golden`. Le app private possono usare il Mac self-hosted per non consumare minuti hosted: `golden-runs-on: '["self-hosted","macOS"]'`.
- `test-shards` (numero da 1 a 99, default `1`): in quante parti parallele dividere `test` e `test-windows`. Con `1` i job e i loro nomi restano quelli di prima. Con più parti i job si chiamano `test (1/3)`, `test-windows (1/3)` e così via. Senza `tool/ci/test.sh` il gate passa a `flutter test` `--total-shards` e `--shard-index`.
- `linux-packages` (stringa, default vuota): pacchetti apt da installare nei job `controlli` e `test`, separati da spazi o a capo; vuota, non si installa nulla. Vedi [Pacchetti Linux](#pacchetti-linux).

Ogni job ha un `timeout-minutes` (5 min `changes`, 15 min `sicurezza`, 20 min `golden`, 30 min `controlli` e `test`, 45 min `test-windows`, 60 min `build`).

Si consiglia di aggiungere nel chiamante la `concurrency`, così un nuovo push annulla l'esecuzione precedente della stessa PR:

```yaml
concurrency:
  group: pr-${{ github.event.pull_request.number }}
  cancel-in-progress: true
```

Esempio per un'app privata con il Mac self-hosted:

```yaml
jobs:
  gate:
    uses: camillobucciarelli/officina/.github/workflows/pr.yml@<sha>
    with:
      golden-runs-on: '["self-hosted","macOS"]'
```

Un workflow chiamato non può avere più permessi di quelli concessi dal chiamante: il chiamante deve concedere `contents: read`.

## Release (`release.yml`)

`.github/workflows/release.yml` è la release completa: ogni app chiama solo questo, con un file uguale per tutte. I job:

- `controlli`: si ferma prima di creare il tag se qualcosa manca (vedi sotto).
- `versione`: crea il tag ([Versione](#versione-versioneyml)).
- `macos` e `chrome`: ognuno solo se è in `platforms` ([macOS](#macos-macosyml), [Chrome](#chrome-chromeyml)).

`platforms` accetta `macos`, `ios`, `android`, `windows`, `linux` e `chrome`. Oggi sono collegate solo `macos` e `chrome`: con un'altra, o con un nome sconosciuto, la release si ferma prima del tag.

### File dell'app

`.github/workflows/release.yml` nel repo dell'app. Cambia solo la riga `platforms`; i segreti si elencano tutti, anche quelli che l'app non ha.

```yaml
name: Release

on:
  workflow_dispatch:
    inputs:
      channel:
        type: choice
        options: [beta, release]
        default: beta

permissions:
  contents: read

jobs:
  release:
    permissions:
      contents: write # tag e GitHub Release
    uses: camillobucciarelli/officina/.github/workflows/release.yml@<sha> # vX.Y.Z
    with:
      channel: ${{ inputs.channel }}
      platforms: macos # l'unica riga che cambia da un'app all'altra
    secrets:
      ENV_DART_DEFINE: ${{ secrets.ENV_DART_DEFINE }}
      APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
      MACOS_CERTIFICATE_P12_BASE64: ${{ secrets.MACOS_CERTIFICATE_P12_BASE64 }}
      MACOS_CERTIFICATE_PASSWORD: ${{ secrets.MACOS_CERTIFICATE_PASSWORD }}
      MACOS_PROVISION_PROFILE_BASE64: ${{ secrets.MACOS_PROVISION_PROFILE_BASE64 }}
      APP_STORE_CONNECT_API_KEY_BASE64: ${{ secrets.APP_STORE_CONNECT_API_KEY_BASE64 }}
      APP_STORE_CONNECT_KEY_ID: ${{ secrets.APP_STORE_CONNECT_KEY_ID }}
      APP_STORE_CONNECT_ISSUER_ID: ${{ secrets.APP_STORE_CONNECT_ISSUER_ID }}
      SPARKLE_ED_PRIVATE_KEY: ${{ secrets.SPARKLE_ED_PRIVATE_KEY }}
      R2_ACCESS_KEY_ID: ${{ secrets.R2_ACCESS_KEY_ID }}
      R2_SECRET_ACCESS_KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }}
      R2_ACCOUNT_ID: ${{ secrets.R2_ACCOUNT_ID }}
      R2_BUCKET: ${{ secrets.R2_BUCKET }}
      # Valori nell'environment `app-store`.
      MAS_CERTIFICATE_P12_BASE64: ${{ secrets.MAS_CERTIFICATE_P12_BASE64 }}
      MAS_CERTIFICATE_PASSWORD: ${{ secrets.MAS_CERTIFICATE_PASSWORD }}
      MAS_PROVISION_PROFILE_BASE64: ${{ secrets.MAS_PROVISION_PROFILE_BASE64 }}
      # Valori nell'environment `chrome-web-store`.
      CHROME_WEB_STORE_CLIENT_ID: ${{ secrets.CHROME_WEB_STORE_CLIENT_ID }}
      CHROME_WEB_STORE_CLIENT_SECRET: ${{ secrets.CHROME_WEB_STORE_CLIENT_SECRET }}
      CHROME_WEB_STORE_REFRESH_TOKEN: ${{ secrets.CHROME_WEB_STORE_REFRESH_TOKEN }}
      CHROME_WEB_STORE_PUBLISHER_ID: ${{ secrets.CHROME_WEB_STORE_PUBLISHER_ID }}
      CHROME_WEB_STORE_EXTENSION_ID: ${{ secrets.CHROME_WEB_STORE_EXTENSION_ID }}
```

Che cosa contiene ogni segreto e dove si crea: [Segreti di macOS](#segreti) e [Segreti di Chrome](#segreti-1). GitHub rifiuta il workflow se il file non ne passa uno; se invece il segreto è passato ma non esiste, arriva vuoto e lo trovano i controlli.

### Controlli prima del tag

- L'avvio è dal ramo predefinito.
- `platforms` contiene solo piattaforme collegate.
- I segreti di repo delle piattaforme attive esistono.
- Se l'app ha `.env.dart.define.example.json` alla radice, `ENV_DART_DEFINE` è un oggetto JSON con tutte le sue chiavi, non vuote e diverse dal valore d'esempio. Nel file di esempio vanno quindi solo segnaposto, mai un valore valido.

I segreti di un environment non sono leggibili qui: li controlla, dopo il tag, il job che li usa. Se ne manca uno, crearlo e usare "Re-run failed jobs" (vedi [Riprendere una release fallita](#riprendere-una-release-fallita)).

## Versione (`versione.yml`)

`.github/workflows/versione.yml` calcola il numero di build e crea il tag della release sul commit di avvio: `vX.Y.Z+N` (canale `release`) o `vX.Y.Z-beta+N` (canale `beta`). Non fa commit. L'output `tag` è il tag creato: i job successivi estraggono quello e prendono N da lì, non dal file di versione.

- X.Y.Z e +N vengono da `pubspec.yaml` alla radice; se non c'è, da `Info.plist` (`CFBundleShortVersionString` e `CFBundleVersion`).
- N è un contatore unico per app: il più alto fra il +N del file e quelli dei tag `v*` (beta comprese), più 1.
- Una beta di una X.Y.Z già rilasciata è rifiutata; una nuova release della stessa X.Y.Z no.

```yaml
name: Release

on:
  workflow_dispatch:
    inputs:
      channel:
        type: choice
        options: [beta, release]
        default: beta

permissions:
  contents: read

jobs:
  versione:
    permissions:
      contents: write # push del tag
    uses: camillobucciarelli/officina/.github/workflows/versione.yml@<sha>
    with:
      channel: ${{ inputs.channel }}

  # Segnaposto: i job di build e pubblicazione.
  build:
    needs: versione
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          ref: ${{ needs.versione.outputs.tag }}
```

Se un job successivo fallisce, usare "Re-run failed jobs": riparte con lo stesso tag. "Re-run all jobs" riesegue anche `versione` e crea un nuovo numero e un nuovo tag.

I job di release stanno nello stesso workflow: un tag creato con il token del workflow non avvia i workflow con `on: push: tags`.

## Pubblicazione (`pubblica.sh`)

`script/release/pubblica.sh <macos|android|windows|linux> <cartella>` è il passo unico con cui i workflow di piattaforma pubblicano: prima su R2, poi nella GitHub Release del tag. La cartella contiene i file da distribuire, `version.json` e, solo per macOS, `appcast.xml`.

| Chiave R2 | Scritta da |
| --- | --- |
| `<piattaforma>/<versione>/<App>-<versione>.<ext>`, con `X.Y.Z.N` o `X.Y.Z-beta.N` | ogni release, una volta sola |
| `<piattaforma>/beta-latest/<App>.<ext>` e `version.json` | beta e release |
| `<piattaforma>/latest/<App>.<ext>` e `version.json` | solo release |

- `version.json` è `{version, build, url}`; `url` punta al file con la versione.
- Con `SOLO_BETA=true` anche una release scrive solo `beta-latest`: è la piattaforma ancora in prova. Il file con la versione e la GitHub Release ci sono comunque.
- Un file extra può avere un nome fisso, senza versione: resta uguale in tutte le chiavi e nella GitHub Release.
- `latest` e `beta-latest` avanzano solo se X.Y.Z **e** N sono maggiori o uguali a quelli pubblicati. Un hotfix di una linea vecchia esce quindi con i suoi file e la sua GitHub Release, senza essere offerto a chi ha una versione più nuova; il job lo segnala con un avviso.
- Si può rilanciare con gli stessi file dopo un errore a metà. Con byte diversi per un file già pubblicato si ferma.
- Ogni job che lo chiama dichiara la stessa coda, perché tutte le piattaforme scrivono nella stessa GitHub Release. `queue: max` serve in **ogni** job: senza, GitHub annulla il job già in attesa quando ne arriva un altro.

  ```yaml
  concurrency:
    group: officina-pubblica
    queue: max
  ```
- Nel repo dell'app le release immutabili di GitHub restano disattivate: la prima piattaforma pubblica la release e le altre vi aggiungono i loro file.

## Sito (`site.yml`)

`.github/workflows/site.yml` compila il sito dal ramo principale e lo carica su R2, ogni file alla chiave uguale al suo percorso. Non ha input: conta l'evento che avvia il chiamante.

| Avvio | Che cosa esce |
| --- | --- |
| push su `site/**` | le pagine senza versione |
| job `pagina` alla fine di una release, o avvio manuale di `Site` | tutto il sito, comprese le pagine download di entrambi i canali |

- Non cancella nulla da R2 e si ferma se il sito contiene un file in `macos/`, `ios/`, `android/`, `windows/`, `linux/` o `chrome/`: quelle chiavi sono delle release.
- `build` esegue il codice dell'app senza segreti; `pubblica` riceve i file su un'altra macchina e aspetta il suo turno nella coda di [Pubblicazione](#pubblicazione-pubblicash).

### Contratto dell'app

- Sorgente in `site/`. `tool/ci/site.sh` (facoltativo, eseguibile) gira dalla radice su `ubuntu-latest`, senza argomenti né variabili, e lascia il sito in `build/site`. Senza, si pubblica `site/` così com'è.
- `tool/ci/site.sh` non conosce le versioni pubblicate: scrive i segnaposto, che `pubblica` sostituisce in ogni file, anche `.json`.

  | Segnaposto | Valore |
  | --- | --- |
  | `__VERSION__` | `X.Y.Z.N` o `X.Y.Z-beta.N`, come nelle chiavi R2 |
  | `__SHORT_VERSION__` | `X.Y.Z` |
  | `__BUILD__` | `N` |
  | `__TESTFLIGHT_URL__`, `__PLAY_TEST_URL__`, `__CHROME_TEST_URL__` | la variabile di repo `TESTFLIGHT_URL`, `PLAY_TEST_URL` o `CHROME_TEST_URL`; se manca e il sito la usa, il job fallisce |

- I file in una cartella `beta` (`beta/download.html`, `en/beta/download.html`) prendono la versione da `beta-latest`, tutti gli altri da `latest`: la più alta fra i `version.json` di macOS, Android, Windows e Linux su R2.
- I link ai file della release si scrivono `<piattaforma>/__VERSION__/<App>-__VERSION__.<ext>`, relativi alla pagina. Le pagine di un canale escono solo se tutti quei file sono su R2:
  - canale senza versioni: le sue pagine non escono, con un avviso. L'indirizzo risponde 404 fino alla prima release di quel canale: le altre pagine lo collegano solo da allora;
  - una piattaforma non ancora alla versione delle altre (release in corso o fallita): resta online la pagina di prima, con un avviso;
  - piattaforme tutte alla stessa versione, ma un file manca: il link è sbagliato e il job fallisce prima di caricare.
- Le estensioni ammesse sono in `pubblica_sito.sh`. Un `.woff2` resta in cache un anno: se cambia, cambia anche il nome.

### Esempio di chiamata

`.github/workflows/site.yml` dell'app:

```yaml
name: Site

on:
  push:
    branches: [main]
    paths: ['site/**', 'tool/ci/site.sh', '.github/workflows/site.yml']
  workflow_dispatch:

permissions:
  contents: read

jobs:
  site:
    # Un sito alla volta, dalla compilazione al caricamento: altrimenti il più vecchio può arrivare per ultimo.
    concurrency:
      group: officina-sito
      queue: max
    uses: camillobucciarelli/officina/.github/workflows/site.yml@<sha>
    secrets:
      R2_ACCESS_KEY_ID: ${{ secrets.R2_ACCESS_KEY_ID }}
      R2_SECRET_ACCESS_KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }}
      R2_ACCOUNT_ID: ${{ secrets.R2_ACCOUNT_ID }}
      R2_BUCKET: ${{ secrets.R2_BUCKET }}
```

Nella release il job `pagina` è lo stesso, con la stessa `concurrency` e `needs` su tutte le piattaforme. Se fallisce, basta avviare `Site` a mano: non serve una nuova release.

## Windows e Linux (`windows.yml`, `linux.yml`)

Pubblicano l'app Flutter dal tag creato da `versione`: `<App>-<versione>.zip` per Windows, `<App>-<versione>.tar.gz` per Linux, con dentro una cartella `<App>-<versione>/`. I job:

- `site`: compila su `windows-2022` o `ubuntu-24.04`, senza i segreti di pubblicazione, e prepara archivio e `version.json`.
- `pubblica`: su una macchina nuova, con le regole di [Pubblicazione](#pubblicazione-pubblicash).

| Input | Valore |
| --- | --- |
| `tag` | l'output `tag` di `versione` |
| `app` | nome dell'app nei file, per esempio `Postino` |
| `site-url` | `https://<dominio del bucket R2>`, senza `/` finale |
| `solo-beta` (default `false`) | `true` finché la piattaforma è in prova: anche una release esce solo su `beta-latest`, e l'app riceve `APP_CHANNEL=beta`, così cerca lì gli aggiornamenti |

Segreti, tutti nel repo: `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_ACCOUNT_ID`, `R2_BUCKET` e, facoltativo, `ENV_DART_DEFINE`. Il chiamante concede `contents: write`.

```yaml
  windows: # `linux` è uguale
    needs: versione
    permissions:
      contents: write # GitHub Release
    uses: camillobucciarelli/officina/.github/workflows/windows.yml@<sha>
    with:
      tag: ${{ needs.versione.outputs.tag }}
      app: Prova
      site-url: https://prova.example
      solo-beta: true
    secrets:
      ENV_DART_DEFINE: ${{ secrets.ENV_DART_DEFINE }}
      R2_ACCESS_KEY_ID: ${{ secrets.R2_ACCESS_KEY_ID }}
      R2_SECRET_ACCESS_KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }}
      R2_ACCOUNT_ID: ${{ secrets.R2_ACCOUNT_ID }}
      R2_BUCKET: ${{ secrets.R2_BUCKET }}
```

### Contratto dell'app

- `.fvmrc` alla radice. Il comando è `flutter build <windows|linux> --release --build-number=N`, con `ENV_DART_DEFINE` come `--dart-define-from-file` e le costanti `APP_VERSION`, `APP_BUILD` e `APP_CHANNEL`.
- `tool/ci/release_extra.sh` (facoltativo, eseguibile): aggiunge file al pacchetto prima dell'archivio. Riceve la piattaforma (`windows` o `linux`) e la cartella, un percorso assoluto, e come variabili `VERSION`, `BUILD` e `CHANNEL`. Su Windows gira in Git Bash.
- Windows: `windows/CMakeLists.txt` copia il runtime Visual C++ accanto all'eseguibile (`InstallRequiredSystemLibraries`). Se manca una sua DLL la release si ferma, perché su un PC senza il Redistributable l'app non partirebbe.
- Windows: `Runner.rc` è quello del modello di Flutter. La quarta parte di `FILEVERSION` è N mod 65536, controllata nell'eseguibile; il testo della versione resta `X.Y.Z+N`.
- Linux: i pacchetti apt di compilazione sono quelli della Build nativa del Gate PR, letti da `pr.yml`.

## macOS (`macos.yml`)

`.github/workflows/macos.yml` pubblica l'app macOS dal tag creato da `versione`, unico input. I job:

- `build-site` e `build-store`: compilano le due varianti. Sono gli unici job che eseguono codice dell'app, e non ricevono certificati né chiavi.
- `site`: firma con Developer ID, notarizza e prepara DMG, appcast di Sparkle e `version.json`. Non pubblica nulla.
- `pubblica`: carica quei file su R2 e il DMG, con gli eventuali extra, nella GitHub Release del tag (prerelease per la beta).
- `store`: firma e carica il pkg su App Store Connect. Non dipende da `site`.

Tutti tranne `pubblica` girano sul runner hosted `macos-26` (arm64), una macchina nuova per ogni job, con un keychain temporaneo dove serve una firma. Il repo chiamante non deve registrare runner.

Chiavi R2 e regole sono quelle di [Pubblicazione](#pubblicazione-pubblicash), con il DMG come file. In più c'è l'appcast di Sparkle: `macos/appcast.xml` accanto agli alias `latest`, `macos/beta-latest/appcast.xml` accanto a `beta-latest`.

### Contratto dell'app

- `site` è la build predefinita, con Sparkle; `store` è il flavor `store` (schema Xcode `store`), senza Sparkle né chiavi `SU*`.
- App Flutter: `.fvmrc` alla radice. Il comando è `flutter build macos --release --build-number=N`, con `--flavor store` per lo store, `ENV_DART_DEFINE` passato come `--dart-define-from-file` e le costanti `APP_VERSION`, `APP_BUILD` e `APP_CHANNEL` (`beta` o `release`). Xcode non firma: la firma ad hoc con gli entitlement del progetto arriva dopo (`firma_adhoc.sh`), quindi non servono modifiche al progetto né profili per compilare.
- `tool/ci/release.sh` (facoltativo, eseguibile) sostituisce quel comando. Riceve `macos site` o `macos store` e, come variabili, `VERSION`, `BUILD`, `CHANNEL` ed `ENV_DART_DEFINE`. Deve lasciare una sola `.app` in `build/macos/Build/Products/Release/` (`site`) o `Release-store/` (`store`), con versione e build del tag, firmata ad hoc con i suoi entitlement.
- `tool/ci/release_extra.sh` (facoltativo, eseguibile) prepara pacchetti `.pkg` da distribuire accanto al DMG. Riceve `macos <cartella>` e, come variabili, `VERSION`, `BUILD`, `CHANNEL` e `PUBLIC`. Per ogni pacchetto lascia `<cartella>/<nome>.pkg/<identificatore del pacchetto>/`, una cartella con ciò che va installato a partire da `/`; gli eseguibili sono firmati ad hoc con i loro entitlement. Non riceve certificati: officina firma gli eseguibili, crea il pacchetto con versione `X.Y.Z.N`, lo firma e lo notarizza.
- Un'app può avere una sola estensione (`.appex`), con la stessa versione dell'app, un identificatore che comincia con quello dell'app, un profilo suo e il gruppo di portachiavi dell'app: `$(AppIdentifierPrefix)<identificatore dell'app>`. Nessuno dei due bundle può chiederne altri.
- `Info.plist` di `site`: `SUFeedURL` uguale a `https://<dominio del bucket>/macos/appcast.xml` (nella beta il workflow lo sposta su `macos/beta-latest/`), `SUPublicEDKey` e `SURequireSignedFeed`.
- `store`: App Sandbox, `LSApplicationCategoryType` e `ITSAppUsesNonExemptEncryption` a `false`.
- Un bucket R2 per app.

### Segreti

| Segreto | Dove |
| --- | --- |
| `ENV_DART_DEFINE` (facoltativo): JSON o `.env` | repo |
| `APPLE_TEAM_ID` | repo |
| `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD`: Developer ID Application, più Developer ID Installer nello stesso p12 se l'app ha `release_extra.sh` | repo |
| `MACOS_PROVISION_PROFILE_BASE64`: profilo Developer ID | repo |
| `MACOS_EXTENSION_PROVISION_PROFILE_BASE64`: profilo Developer ID dell'estensione, solo per le app che ne hanno una | repo |
| `APP_STORE_CONNECT_API_KEY_BASE64`, `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`: anche per la notarizzazione | repo |
| `SPARKLE_ED_PRIVATE_KEY` | repo |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_ACCOUNT_ID`, `R2_BUCKET` | repo |
| `MAS_CERTIFICATE_P12_BASE64`, `MAS_CERTIFICATE_PASSWORD`: Apple Distribution e Mac Installer nello stesso p12 | environment `app-store` |
| `MAS_PROVISION_PROFILE_BASE64`: profilo Mac App Store | environment `app-store` |
| `MAS_EXTENSION_PROVISION_PROFILE_BASE64`: profilo Mac App Store dell'estensione, solo per le app che ne hanno una | environment `app-store` |

Il chiamante passa per nome anche i segreti dell'environment. L'environment va creato prima della prima release: se manca, GitHub lo crea vuoto e senza protezioni.

### Esempio di chiamata

```yaml
name: Release

on:
  workflow_dispatch:
    inputs:
      channel:
        type: choice
        options: [beta, release]
        default: beta

permissions:
  contents: read

jobs:
  versione:
    permissions:
      contents: write # push del tag
    uses: camillobucciarelli/officina/.github/workflows/versione.yml@<sha>
    with:
      channel: ${{ inputs.channel }}

  macos:
    needs: versione
    permissions:
      contents: write # GitHub Release
    uses: camillobucciarelli/officina/.github/workflows/macos.yml@<sha>
    with:
      tag: ${{ needs.versione.outputs.tag }}
    secrets:
      ENV_DART_DEFINE: ${{ secrets.ENV_DART_DEFINE }}
      APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
      MACOS_CERTIFICATE_P12_BASE64: ${{ secrets.MACOS_CERTIFICATE_P12_BASE64 }}
      MACOS_CERTIFICATE_PASSWORD: ${{ secrets.MACOS_CERTIFICATE_PASSWORD }}
      MACOS_PROVISION_PROFILE_BASE64: ${{ secrets.MACOS_PROVISION_PROFILE_BASE64 }}
      APP_STORE_CONNECT_API_KEY_BASE64: ${{ secrets.APP_STORE_CONNECT_API_KEY_BASE64 }}
      APP_STORE_CONNECT_KEY_ID: ${{ secrets.APP_STORE_CONNECT_KEY_ID }}
      APP_STORE_CONNECT_ISSUER_ID: ${{ secrets.APP_STORE_CONNECT_ISSUER_ID }}
      SPARKLE_ED_PRIVATE_KEY: ${{ secrets.SPARKLE_ED_PRIVATE_KEY }}
      R2_ACCESS_KEY_ID: ${{ secrets.R2_ACCESS_KEY_ID }}
      R2_SECRET_ACCESS_KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }}
      R2_ACCOUNT_ID: ${{ secrets.R2_ACCOUNT_ID }}
      R2_BUCKET: ${{ secrets.R2_BUCKET }}
      MAS_CERTIFICATE_P12_BASE64: ${{ secrets.MAS_CERTIFICATE_P12_BASE64 }}
      MAS_CERTIFICATE_PASSWORD: ${{ secrets.MAS_CERTIFICATE_PASSWORD }}
      MAS_PROVISION_PROFILE_BASE64: ${{ secrets.MAS_PROVISION_PROFILE_BASE64 }}
```

### Riprendere una release fallita

- "Re-run failed jobs" rilancia solo i job falliti, con lo stesso tag. Se è fallito `pubblica` riusa gli stessi file, senza ricompilare né rifirmare.
- Se il DMG con la versione è già su R2, rilanciare `site` non serve: la nuova firma dà byte diversi e `pubblica` si ferma. Serve una nuova release, con un nuovo tag.
- App Store Connect rifiuta un numero di build già caricato: se `store` fallisce per questo, il caricamento precedente era riuscito.
- "Re-run all jobs" crea un nuovo tag (vedi [Versione](#versione-versioneyml)).

## iOS (`ios.yml`)

`.github/workflows/ios.yml` carica l'app su App Store Connect (TestFlight) dal tag creato da `versione`, unico input. I job, su runner hosted `macos-26`:

- `build`: compila l'archivio senza firma e lo firma ad hoc con gli entitlement del progetto. È l'unico che esegue codice dell'app e non riceve la chiave di App Store Connect.
- `store`: su una macchina nuova esporta l'IPA, controlla che contenga tutti gli entitlement del progetto e lo carica. Certificato e profili li crea e li gestisce Apple con la chiave API: nessun certificato nei segreti.

### Contratto dell'app iOS

- `.fvmrc` alla radice, schema `Runner`. Il comando è `flutter build ipa --release --no-codesign --build-number=N`, con le stesse costanti di macOS.
- `tool/ci/release.sh` (facoltativo) sostituisce quel comando. Riceve `ios store` e le variabili di macOS più `APPLE_TEAM_ID`; lascia `build/ios/archive/Runner.xcarchive` con l'app firmata ad hoc con i suoi entitlement.
- `ITSAppUsesNonExemptEncryption` a `false`; le estensioni hanno la stessa versione dell'app e un identificatore che comincia con il suo.
- Gli identificatori dell'app e delle estensioni, con le loro capability, esistono già nel portale Apple.

### Chiamata

Il chiamante concede `contents: read` e passa `ENV_DART_DEFINE` (facoltativo), `APPLE_TEAM_ID`, `APP_STORE_CONNECT_API_KEY_BASE64`, `APP_STORE_CONNECT_KEY_ID` e `APP_STORE_CONNECT_ISSUER_ID`, gli stessi segreti di [macOS](#segreti). La chiave API deve avere il ruolo Admin: con App Manager si può caricare, ma Apple non fa usare a una chiave i certificati che gestisce lei.

```yaml
  ios:
    needs: versione
    permissions:
      contents: read
    uses: camillobucciarelli/officina/.github/workflows/ios.yml@<sha>
    with:
      tag: ${{ needs.versione.outputs.tag }}
    secrets:
      ENV_DART_DEFINE: ${{ secrets.ENV_DART_DEFINE }}
      APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}
      APP_STORE_CONNECT_API_KEY_BASE64: ${{ secrets.APP_STORE_CONNECT_API_KEY_BASE64 }}
      APP_STORE_CONNECT_KEY_ID: ${{ secrets.APP_STORE_CONNECT_KEY_ID }}
      APP_STORE_CONNECT_ISSUER_ID: ${{ secrets.APP_STORE_CONNECT_ISSUER_ID }}
```

"Re-run failed jobs" su `store` riusa lo stesso archivio. App Store Connect rifiuta un numero di build già caricato: in quel caso il caricamento precedente era riuscito.

## Chrome (`chrome.yml`)

`.github/workflows/chrome.yml` pubblica l'estensione Chrome dal tag creato da `versione`, unico input. I job:

- `build`: costruisce lo zip con l'hook dell'app, senza environment né segreti.
- `store`: su una macchina nuova, senza eseguire codice dell'app, controlla che la versione dello zip sia quella del tag, lo carica sul Chrome Web Store (API v2) e lo manda in revisione. Dopo l'approvazione la versione esce da sola.

Sullo store vanno solo le release. Con un tag beta gira solo `build`, `store` è saltato e il workflow riesce. Il motivo: nell'API v2 il pubblico non si sceglie a ogni invio ([`publishTarget` è stato tolto](https://developer.chrome.com/docs/webstore/api/migration)), vale l'unica visibilità salvata nell'elemento, quindi una beta arriverebbe a tutti. Per lo stesso motivo `store` si ferma prima di caricare se l'elemento non è pubblico.

### Contratto dell'app

- `tool/ci/release_chrome.sh` (obbligatorio, eseguibile) costruisce lo zip. Riceve, come variabili, `VERSION`, `BUILD` e `CHANNEL`; gira su `ubuntu-latest`, senza argomenti né segreti. È separato da `tool/ci/release.sh`, che se esiste sostituisce la build delle altre piattaforme.
- Deve lasciare un solo zip in `build/chrome/`, con `manifest.json` alla radice e `version` uguale a `X.Y.Z.N`. Chrome accetta parti fino a 65535.
- L'elemento si crea a mano nella dashboard e la prima versione si pubblica da lì: l'API non può farlo. Lo stesso vale dopo un cambio di visibilità.

### Segreti

Tutti nell'environment `chrome-web-store`, da creare prima della prima release; il chiamante li passa comunque per nome.

| Segreto | Contenuto |
| --- | --- |
| `CHROME_WEB_STORE_CLIENT_ID`, `CHROME_WEB_STORE_CLIENT_SECRET` | client OAuth di Google Cloud |
| `CHROME_WEB_STORE_REFRESH_TOKEN` | refresh token con lo scope `chromewebstore` |
| `CHROME_WEB_STORE_PUBLISHER_ID` | ID dell'editore, dalla dashboard |
| `CHROME_WEB_STORE_EXTENSION_ID` | ID dell'elemento |

### Esempio di chiamata

```yaml
  chrome:
    needs: versione
    permissions:
      contents: read
    uses: camillobucciarelli/officina/.github/workflows/chrome.yml@<sha>
    with:
      tag: ${{ needs.versione.outputs.tag }}
    secrets:
      CHROME_WEB_STORE_CLIENT_ID: ${{ secrets.CHROME_WEB_STORE_CLIENT_ID }}
      CHROME_WEB_STORE_CLIENT_SECRET: ${{ secrets.CHROME_WEB_STORE_CLIENT_SECRET }}
      CHROME_WEB_STORE_REFRESH_TOKEN: ${{ secrets.CHROME_WEB_STORE_REFRESH_TOKEN }}
      CHROME_WEB_STORE_PUBLISHER_ID: ${{ secrets.CHROME_WEB_STORE_PUBLISHER_ID }}
      CHROME_WEB_STORE_EXTENSION_ID: ${{ secrets.CHROME_WEB_STORE_EXTENSION_ID }}
```

### Riprendere una release fallita

- "Re-run failed jobs" è sicuro e riusa lo stesso zip, conservato 30 giorni: se la versione è già in revisione o pubblicata il job finisce verde senza ricaricarla; se è approvata ma non pubblicata, la pubblica.
- Se un'altra versione è in revisione, o approvata e non pubblicata, il job si ferma prima di caricare: si attende l'esito, o la si annulla dalla dashboard, e si rilancia.
- Una versione respinta non si rimanda: serve una correzione e un nuovo tag.
- Il job verde vuol dire "inviata", non "approvata": l'esito della revisione arriva per email e nella dashboard.

## Android (`android.yml`)

`.github/workflows/android.yml` pubblica l'app Android dal tag creato da `versione`. I job, tutti su `ubuntu-latest`:

- `build`: compila le due varianti, l'APK `site` e l'AAB `store`. È l'unico job in cui gira codice dell'app e non riceve la chiave di upload né i segreti di pubblicazione.
- `firma`: su una macchina nuova, firma i due file con la chiave di upload (`apksigner` per l'APK, `jarsigner` per l'AAB) e controlla certificato, `versionCode` (N del tag), `versionName` e che non siano build di debug.
- `pubblica`: carica l'APK su R2 e nella GitHub Release, con le regole di [Pubblicazione](#pubblicazione-pubblicash).
- `store`: carica l'AAB su Google Play. È indipendente da `pubblica`.

### Input

- `tag`
- `app`: il nome nei file, per esempio `Postino` per `Postino-1.7.1.1007001.apk`.
- `site-url`: `https://<dominio del bucket>`, senza `/` finale.
- `android-cert-sha256`: impronta SHA-256 del certificato della chiave di upload, con o senza `:`. È pubblica: `apksigner verify --print-certs <apk già pubblicato>`, `keytool -printcert -jarfile <aab>` o, nella Play Console, il certificato della chiave di caricamento (non quello di firma dell'app).

### Contratto dell'app

- `.fvmrc` alla radice e due flavor, `site` e `store`, con lo stesso `applicationId`. I comandi sono `flutter build apk --release --flavor site` e `flutter build appbundle --release --flavor store`, con `--build-number=N`, `ENV_DART_DEFINE` passato come `--dart-define-from-file` e le costanti `APP_VERSION`, `APP_BUILD` e `APP_CHANNEL`.
- **Gradle non conosce la chiave di upload.** `android/app/build.gradle.kts` firma la release con la chiave di debug, come il modello di Flutter; `firma` la sostituisce. Niente `key.properties`, variabili `ANDROID_*` o plugin che carica su Play nella build di release:

  ```kotlin
  buildTypes {
      release {
          signingConfig = signingConfigs.getByName("debug")
      }
  }
  flavorDimensions += "distribution"
  productFlavors {
      create("site") { dimension = "distribution" }
      create("store") { dimension = "distribution" }
  }
  ```

  `versionCode` e `versionName` restano `flutter.versionCode` e `flutter.versionName`.
- `tool/ci/release.sh` (facoltativo, eseguibile) sostituisce il comando di Flutter. Riceve `android site` o `android store` e, come variabili, `VERSION`, `BUILD`, `CHANNEL` ed `ENV_DART_DEFINE`. Deve lasciare `build/app/outputs/flutter-apk/app-site-release.apk` o `build/app/outputs/bundle/storeRelease/app-store-release.aab`.

### Segreti e variabili

| Nome | Dove |
| --- | --- |
| `ENV_DART_DEFINE` (facoltativo): JSON o `.env` | segreto di repo |
| `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`: la chiave di upload | segreti di repo |
| `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_ACCOUNT_ID`, `R2_BUCKET` | segreti di repo |
| `PLAY_SERVICE_ACCOUNT_JSON_BASE64`: chiave JSON dell'account di servizio | segreto dell'environment `play-store` |
| `GOOGLE_PLAY_TRACK`: predefinito `internal`; `production` è rifiutato, si promuove dalla Play Console | variabile di repo |
| `GOOGLE_PLAY_RELEASE_STATUS`: `completed` (predefinito) o `draft`, in maiuscolo o minuscolo | variabile di repo |

Il chiamante concede `contents: write` e passa per nome tutti i segreti, anche quello dell'environment. Le variabili sono quelle del suo repo.

### Google Play

- Il primo AAB di un'app si carica a mano dalla Play Console: è nell'artefatto `android-store` della run.
- Finché l'app è in bozza nella Play Console, Play accetta solo release `draft`: lo script lo rileva e lascia una bozza da pubblicare a mano, con un avviso.
- `store` si può rilanciare: se il `versionCode` è già in un track non cambia nulla, se è più basso di quello del track si ferma con un avviso. Con "Re-run failed jobs" l'AAB è lo stesso; se si rilanciano `build` o `firma` i byte cambiano, e se quel `versionCode` è già su Play o su R2 serve un nuovo tag.
