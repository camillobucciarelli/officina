# officina
Workflow GitHub Actions condivisi da copista, postino e custode

## Gate PR (`pr.yml`)

`.github/workflows/pr.yml` è il Gate PR riusabile delle app Flutter: si chiama con `workflow_call`, senza secret e con tre input facoltativi (`golden-runs-on`, `test-shards`, `linux-packages`), e lavora sul repo chiamante. I job:

- `controlli`: `dart format`, codice generato committato, `flutter analyze --fatal-infos`
- `test`: i test senza il tag `golden`, su Linux; con `test-shards` maggiore di 1, un job per parte
- `golden`: i test con il tag `golden`, su macOS
- `sicurezza`: osv-scanner su `pubspec.lock` e gitleaks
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

`linux-packages` è l'elenco dei pacchetti apt che servono all'app nei job `controlli` e `test`, per esempio per i native assets di `flutter test`; i pacchetti di `build (linux)` li mette il gate. L'app non chiama `apt-get` da `tool/ci/`: il gate dà al download un tempo massimo (120, 120 e 300 secondi) e, se scade o fallisce, riprova senza il mirror del cloud. I pacchetti raccomandati non si installano.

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
  pull-requests: read # richiesto da gitleaks nel job `sicurezza`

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

Ogni job ha un `timeout-minutes` (5 min `changes`, 15 min `controlli` e `sicurezza`, 20 min `golden`, 30 min `test`, 45 min `test-windows`, 60 min `build`).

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

Un workflow chiamato non può avere più permessi di quelli concessi dal chiamante: il chiamante deve concedere `contents: read` e `pull-requests: read`.
