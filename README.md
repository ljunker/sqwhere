# sqwhere

Du callst ins Mikro, und auf dem Bildschirm tanzt ein virtueller Square mit.
Eine macOS-App in Arbeit, siehe [Projektplan](docs/PLAN.md).

Fertig ist bisher die Engine: Call als Text hinein, Positionen der acht Tänzer
oder der Grund, warum der Call nicht geht, heraus. Darunter arbeitet
[Sd](https://www.challengedance.org/sd/) von William B. Ackerman.

## Stimme aufnehmen

„sqwhere Aufnahme“ ist ein eigenes kleines Programm. Es nimmt deine Stimme vom
Mischpult auf und ist die Vorstufe zum Mikrofoneingang der App. Voraussetzungen:
macOS 27, Xcode und XcodeGen (`brew install xcodegen`). Im Ordner `app`:

```
xcodegen generate
xcodebuild -project sqwhere.xcodeproj -scheme Aufnahme -derivedDataPath ../build/aufnahme build
open "../build/aufnahme/Build/Products/Debug/sqwhere Aufnahme.app"
```

So kommt der Ton vom Ausgang „Voice only“ über ein Behringer Xenyx 302USB zum Mac:

1. „Voice only“ der Anlage mit INPUT LINE am Xenyx verbinden, das Xenyx per USB
   mit dem Mac.
2. Am Xenyx LINE/USB FROM auf LINE IN und LINE/USB TO auf MAIN MIX stellen, beide
   Tasten also oben. MIC ganz zu, MAIN MIX in die Mitte.
3. Laut callen und LINE/USB aufdrehen, bis der Strich im grünen Bereich landet.
4. Mit ⌘R aufnehmen und beenden.

Das Programm wählt ein USB-Gerät von selbst aus und warnt, wenn keines da ist. Die
Tonausgabe des Macs verändert es nicht, und es gibt den Eingang nirgends wieder
aus. Die Aufnahmen liegen als WAV in `~/Music/sqwhere` (48 kHz, 16 Bit, mono).

## Sprachtest

Bevor die App zuhört, muss sich zeigen, welcher Spracherkenner deine Calls versteht.
`sprachtest` spielt Aufnahmen beiden Kandidaten vor, Vosk und Apple. Im Hauptordner:

```
tools/fetch_vosk.sh
(cd app && xcodegen generate && xcodebuild -project sqwhere.xcodeproj -scheme sprachtest -derivedDataPath ../build/sprachtest build)
build/sprachtest/Build/Products/Debug/sprachtest ~/Music/sqwhere/*.wav
```

`fetch_vosk.sh` lädt einmalig 46 MB nach `build/vosk`. macOS lädt für Apples Erkenner
eventuell ein eigenes Modell nach. Erkannt wird nur auf dem Mac, nichts wird verschickt.

Zum Zählen der Treffer gehört neben `Name.wav` eine Datei `Name.txt` mit den gerufenen
Calls der Reihe nach, durch Kommas oder Zeilen getrennt, in üblicher Schreibweise:

```
heads square thru 4, swing thru, boys run
ferris wheel
```

Was das Programm nicht kennt, meldet es mit Zeilennummer. Mit `--wörter` zeigt es jedes
gehörte Wort. Die Verzögerung von Apples Erkenner misst es nur mit `--echtzeit`. Neue
Calls und Formulierungen kommen in `app/Speech/calls.txt`.

## Engine bauen und testen

Voraussetzungen: CMake, ein C++17-Compiler und für den Vergleich mit dem
Original Python 3. Auf dem Mac:

```
xcode-select --install
brew install cmake
```

Dann:

```
cmake -S . -B build
cmake --build build -j8
ctest --test-dir build --output-on-failure
```

## Ausprobieren

```
$ build/sqwhere-cli build/sd_calls.dat plus
heads square thru 4
swing thru
undo
? boys
```

Mit `--square` zeichnet das Programm den Square, von oben gesehen und mit dem
Caller unten. Boys stehen in eckigen, Girls in runden Klammern:

```
$ build/sqwhere-cli --square build/sd_calls.dat plus
> heads square thru four

                 [4→]  (3←)  [3→]  (2←)


                 (4→)  [1←]  (1→)  [2←]

                         Caller

1: HEADS square thru 4
```

Der Befehl `mental` schaltet dort das Mental Image ein und wieder aus. Dann ist
nur noch Boy 1 zu erkennen, von allen anderen sieht man bloß Geschlecht und
Blickrichtung. Auch das Getout wird nicht verraten.

`undo`, `reset` und `state` sind Befehle, `? boys` listet passende Calls auf.
Alles andere gilt als Call.

## Aufbau

| Pfad | Inhalt |
|---|---|
| `app/Audio/` | Toneingang, Pegel und WAV-Dateien, ohne Oberfläche testbar |
| `app/Recorder/` | Fenster des Aufnahmeprogramms |
| `app/Speech/` | Call-Liste, Spracherkenner und Auswertung |
| `app/Sprachtest/` | Das Kommandozeilenprogramm für den Sprachtest |
| `tools/fetch_vosk.sh` | Lädt Vosk und sein Sprachmodell |
| `app/project.yml` | Vorlage für das Xcode-Projekt |
| `engine/include/sqwhere/engine.h` | Schnittstelle in C, für Swift direkt nutzbar |
| `engine/tools/` | Das Kommandozeilenprogramm |
| `engine/src/engine.cpp` | Anbindung an Sd |
| `engine/src/wording.cpp` | Übersetzt übliche Formulierungen in Sds Schreibweise |
| `engine/tests/` | Tests, darunter der Vergleich mit dem originalen `sdtty` |
| `third_party/sd/` | Sd, unverändert |

## Gut zu wissen

- **Eine Engine pro Programmlauf.** Sd arbeitet mit globalen Variablen. Ein
  Wechsel zwischen Mainstream und Plus erfordert einen Neustart.
- **Nur vollständige Calls.** Sd selbst nimmt auch eindeutige Anfänge wie
  „ferris“ an. Bei Spracheingabe würden so halb verstandene Wörter ausgeführt,
  deshalb meldet die Engine sie als unvollständig und nennt Vorschläge.
- **Calls so, wie man sie sagt.** „square thru four“, „men run“, „single hinge“
  oder „swing thru twice“ kennt Sd nicht. Die Engine übersetzt sie, ergänzt aber
  nichts: „square thru“ ohne Zahl bleibt unvollständig.
- **Ein Call pro Eingabe.** „Recycle, Sweep 1/4“ muss in zwei Schritten kommen.
- **Fehler bewegen niemanden.** Nach einem unmöglichen oder unbekannten Call
  steht der Square unverändert.

## Lizenz

GPL 3 oder später, siehe [LICENSE](LICENSE). Sd steht unter der GPL, siehe
[COPYING.txt](third_party/sd/COPYING.txt).
