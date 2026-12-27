# Entwicklung

```
app/App/          Fenster und Zeichnung des Squares
app/Core/         Wege, Warteschlange, Anbindung der Engine
app/Audio/        Toneingang, Pegel, WAV-Dateien
app/Speech/       Call-Liste, Spracherkennung, Auswertung
app/Voice/        verbindet Mikrofon, Spracherkennung und Square
app/Recorder/     „sqwhere Aufnahme“
app/Sprachtest/   „sprachtest“
app/project.yml   Vorlage für das Xcode-Projekt
engine/           Sd als Bibliothek mit C-Schnittstelle, dazu sqwhere-cli
third_party/      Sd und die Animationen aus Taminations, beide unverändert
tools/            holt und baut Vosk
```

Das Xcode-Projekt ist nicht eingecheckt. Nach Änderungen an `project.yml` oder neuen Dateien
erzeugst du es mit `xcodegen generate` neu. Die Engine baut Xcode über CMake mit.

Sd arbeitet mit globalen Variablen. Pro Programmlauf gibt es deshalb nur eine Engine, und ein
anderes Level braucht einen Neustart.

## App testen

In Xcode mit ⌘U oder im Ordner `app`:

```
xcodebuild -project sqwhere.xcodeproj -scheme sqwhere -destination 'platform=macOS,arch=arm64' test
```

Für den iPad-Simulator ein anderes Ziel angeben, zum Beispiel
`'platform=iOS Simulator,name=iPad Air 11-inch (M4)'`. Fehlt Vosk, überspringen die Tests den
Teil mit der echten Spracherkennung.

## Engine testen

Die Engine braucht nur CMake und einen C++17-Compiler und baut auch unter Linux. Mit Python 3
vergleichen die Tests sie zusätzlich mit `sdtty`, dem originalen Sd.

```
cmake -S . -B build
cmake --build build -j8
ctest --test-dir build --output-on-failure
```

Ob sie Calls so versteht, wie Caller sie sagen, zeigt die
[Choreo-Datenbank von Vic und Debbie Ceder](https://www.ceder.net/choreodb/):

```
python3 engine/tests/dance_choreodb.py build/sqwhere-cli build/sd_calls.dat build/ceder
```

Das Skript tanzt die Mainstream-Sequenzen „Zero Box → Resolve“ nach „heads square thru 4“ und
nennt alle, die nicht nach Hause führen. Beim ersten Mal lädt es sie nach `build/ceder`. Sie
gehören ihren Autoren und deshalb nicht ins Repository.

Übliche Formulierungen übersetzt `engine/src/wording.cpp` in Sds Schreibweise. `engine.cpp`
daneben bindet Sd an.

## Engine im Terminal

`sqwhere-cli` nimmt Calls zeilenweise an. Mit `--square` zeichnet es den Square von oben, der
Caller steht unten, Boys in eckigen und Girls in runden Klammern:

```
$ build/sqwhere-cli --square build/sd_calls.dat plus
> heads square thru four

                 [4→]  (3←)  [3→]  (2←)


                 (4→)  [1←]  (1→)  [2←]

                         Caller

1: HEADS square thru 4
```

Neben Calls versteht es `undo`, `reset` und `state`. `? boys` listet passende Calls auf,
`+ recycle, sweep 1/4` zerlegt einen Text in einzelne Calls. Nur mit `--square` gehen mehrere
Calls in einer Zeile und der Befehl `mental` für das Mental Image.
