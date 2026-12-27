# sqwhere

Du callst ins Mikro, und auf dem Bildschirm tanzt ein virtueller Square mit.
Eine App für Mac und iPad in Arbeit, siehe [Projektplan](docs/PLAN.md).

Du rufst die Calls oder tippst sie ein, und der Square tanzt sie mit den Animationen aus Taminations.
Ob ein Call geht und wo die acht Tänzer danach stehen, entscheidet
[Sd](https://www.challengedance.org/sd/) von William B. Ackerman.

## Die App

Voraussetzungen: macOS 27, Xcode, CMake und XcodeGen.

```
brew install cmake xcodegen
tools/fetch_vosk.sh
cd app
xcodegen generate
open sqwhere.xcodeproj
```

`fetch_vosk.sh` lädt einmalig 46 MB für die Spracherkennung nach `build/vosk`. Ohne
sie läuft die App auch, hört aber nicht zu.

Dann in Xcode starten (⌘R). Die Engine baut Xcode über CMake mit. Die Tests
laufen mit ⌘U oder im Terminal:

```
xcodebuild -project sqwhere.xcodeproj -scheme sqwhere -destination 'platform=macOS,arch=arm64' test
```

Bedienung:

| Taste | Wirkung |
|---|---|
| Eingabe | Call tanzen |
| ↓ ↑, dann Eingabe | Vorschlag auswählen |
| Tab | Vorschlag ins Eingabefeld übernehmen |
| ⌘K | zuhören: Calls vom Mikrofon oder Mischpult tanzen |
| ⌘Z | letzten Call zurücknehmen |
| ⌘R | neu aufstellen |
| ⌘L | Laufwege zeigen oder sofort die Endstellung |
| ⌘I | Mental Image: nur Boy 1 ist zu erkennen, das Getout bleibt verdeckt |

Du kannst weiter callen, während noch getanzt wird. Die Calls reihen sich ein,
und der Square tanzt sie etwas schneller. Mainstream oder Plus stellst du in den
Einstellungen ein, es gilt ab dem nächsten Start.

Sd kennt nur Anfang und Ende eines Calls. Die Bewegungen dazwischen und ihre Dauer
stammen aus [Taminations](https://github.com/bradchristie/taminations-flutter) von Brad
Christie. Die App nimmt eine Animation nur, wenn sie zum Call gehört und alle
genau dorthin bringt, wo Sd sie sieht. Für wenige Calls gibt es keine, etwa
„Swing Thru 1 1/2“. Dann gehen alle einen berechneten Weg.

Gefasste Hände sind als Arme mit einem Punkt in der Mitte zu sehen. Wer beim Tanzen
welche Hand bereit hat, steht in Taminations. Stehen alle still, fasst jeder die
Nachbarn an, die neben ihm stehen. So sind Waves und Lines leicht zu erkennen.

### Calls rufen

Mit „Zuhören“ (⌘K) tanzt der Square, was du rufst. Erkannt wird nur auf dem Gerät, nichts
wird aufgenommen oder verschickt. Die App wählt ein USB-Gerät von selbst aus. Wie der Ton
vom Mischpult zum Mac kommt, steht unter „Stimme aufnehmen“.

- Unter der Pegelanzeige steht der letzte gehörte Call und wie sicher er erkannt wurde.
  Unter 60 % tanzt niemand.
- Geht ein Call in der Aufstellung nicht, bleiben alle stehen, und die App sagt warum.
- „Left allemande“, „right and left grand“ und „promenade home“ bringen alle nach Hause,
  wenn es passt. Der nächste Call beginnt eine neue Sequenz.
- „Square your sets“ stellt den Square neu auf.
- Vosk entscheidet in Pausen. Mehrere Calls in einem Atemzug tanzt der Square deshalb erst
  nach dem letzten.
- Gehört wird nur, was in `app/Speech/calls.txt` steht.

### Auf dem iPad

Die App läuft auch auf dem iPad ab iPadOS 27, hochkant und quer. Statt der Tasten gibt es
Knöpfe, und das Level steht direkt in der App. Beim Zuhören nimmt sie das Mikrofon des
iPads, und der Bildschirm bleibt an.

Eine fertige Vosk-Bibliothek für das iPad gibt es nicht. Dieses Skript lädt etwa 100 MB
Quelltext und baut sie einmalig nach `build/vosk-ios`, das dauert ein paar Minuten:

```
tools/fetch_vosk.sh
tools/build_vosk_ios.sh
```

Für ein echtes iPad braucht Xcode dein Team. Es kommt in die Datei `app/Local.xcconfig`,
die nicht eingecheckt wird. Der Entwicklermodus des iPads muss an sein:

```
DEVELOPMENT_TEAM = ABCDE12345
```

Dann wie auf dem Mac `xcodegen generate`, in Xcode das iPad oder einen Simulator auswählen
und starten.

## Stimme aufnehmen

„sqwhere Aufnahme“ ist ein eigenes kleines Programm. Es nimmt deine Stimme vom
Mischpult auf, etwa um die Spracherkennung zu prüfen. Eingerichtet wird
es wie die App, nur mit einem anderen Schema: In Xcode „Aufnahme“ auswählen und
starten (⌘R), oder im Terminal im Ordner `app`:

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

`sprachtest` zeigt an Aufnahmen, wie gut deine Calls verstanden werden. Es spielt sie Vosk
vor, das auch in der App steckt, und zum Vergleich Apples Erkenner. Im Hauptordner:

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

Ob die Engine Calls so versteht, wie Caller sie sagen, zeigen die Sequenzen der
[Choreo-Datenbank von Vic und Debbie Ceder](https://www.ceder.net/choreodb/)
(Mainstream, Zero Box → Resolve). Das Programm lädt sie beim ersten Mal nach
`build/ceder`, tanzt sie nach „heads square thru 4“ mitsamt dem Abschluss und
nennt alle, die nicht nach Hause führen. Die Sequenzen gehören ihren Autoren und deshalb nicht ins Repository:

```
python3 engine/tests/dance_choreodb.py build/sqwhere-cli build/sd_calls.dat build/ceder
```

## Engine im Terminal ausprobieren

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

`undo`, `reset` und `state` sind Befehle, `? boys` listet passende Calls auf und
`+ recycle, sweep 1/4` die einzelnen Calls eines Textes. Alles andere gilt als
Call. Mehrere Calls in einer Zeile tanzt das Programm nur mit `--square`.

## Aufbau

| Pfad | Inhalt |
|---|---|
| `app/App/` | Fenster und Zeichnung des Squares, SwiftUI |
| `app/Core/` | Wege, Warteschlange und Anbindung der Engine, ohne Oberfläche testbar |
| `app/Audio/` | Toneingang, Pegel und WAV-Dateien, ohne Oberfläche testbar |
| `app/Recorder/` | Fenster des Aufnahmeprogramms |
| `app/Speech/` | Call-Liste, Spracherkenner und Auswertung |
| `app/Voice/` | Verbindet Mikrofon, Spracherkenner und Square |
| `app/Sprachtest/` | Das Kommandozeilenprogramm für den Sprachtest |
| `tools/fetch_vosk.sh` | Lädt Vosk und sein Sprachmodell |
| `tools/build_vosk_ios.sh`, `tools/vosk-ios/` | Baut Vosk für das iPad |
| `app/project.yml` | Vorlage für das Xcode-Projekt |
| `engine/include/sqwhere/engine.h` | Schnittstelle in C, für Swift direkt nutzbar |
| `engine/tools/` | Das Kommandozeilenprogramm |
| `engine/src/engine.cpp` | Anbindung an Sd |
| `engine/src/wording.cpp` | Übersetzt übliche Formulierungen in Sds Schreibweise |
| `engine/tests/` | Tests, darunter der Vergleich mit dem originalen `sdtty` |
| `third_party/sd/` | Sd, unverändert |
| `third_party/taminations/` | Animationen aus Taminations, unverändert |

## Gut zu wissen

- **Eine Engine pro Programmlauf.** Sd arbeitet mit globalen Variablen. Ein
  Wechsel zwischen Mainstream und Plus erfordert einen Neustart.
- **Nur vollständige Calls.** Sd selbst nimmt auch eindeutige Anfänge wie
  „ferris“ an. Bei Spracheingabe würden so halb verstandene Wörter ausgeführt,
  deshalb meldet die Engine sie als unvollständig und nennt Vorschläge.
- **Calls so, wie man sie sagt.** „square thru four“, „men run“, „single hinge“
  oder „swing thru twice“ kennt Sd nicht. Die Engine übersetzt sie. „Square thru“
  ohne Zahl ist wie beim echten Callen ein ganzer, also 4.
- **„Centers“ darf wegbleiben**, wenn niemand sonst den Call tanzen kann, etwa
  bei „two ladies chain“ im Trade-by. Im Verlauf steht dann „CENTERS …“. In Waves
  oder Lines bleibt ein solcher Call ein Fehler.
- **Was gesagt wird, muss stimmen.** Bei „girls run left“, „cast right 3/4“ oder
  „very center boys trade“ prüft die Engine Richtung, Hand und Geschlecht. Sd
  selbst kennt diese Angaben nicht.
- **Mehrere Calls pro Eingabe.** „Recycle, Sweep 1/4, Boys Run“ geht mit und ohne
  Kommas, auch mit „and“ und „then“. Jeder Call ist ein eigener Schritt im
  Verlauf. Ist einer davon nicht zu verstehen, bewegt sich niemand. Geht einer
  unterwegs nicht, tanzt der Square bis dahin, und der Rest bleibt im
  Eingabefeld stehen.
- **Abschluss-Calls führen nach Hause.** „Left Allemande“ (auch „Allemande Left“
  und „L.A.“), „Right and Left Grand“ („R.L.G.“), „Promenade Home“, „Swing and
  Promenade Home“ und „Wrong Way Promenade Home“ gehen nur, wo sie den Square
  wirklich auflösen. Danach stehen alle zu Hause. Der nächste Call beginnt eine
  neue Sequenz, ⌘Z führt vorher zurück in die Aufstellung vor dem Abschluss.
- **Zwei Gruppen gleichzeitig** gehen mit „while“: „centers pass thru while the
  ends star thru“ oder „heads square thru 4 while the sides half sashay“. Die
  zweite Gruppe muss das Gegenstück zur ersten sein. Run und Fold gehen dabei
  nicht, weil sie um die anderen herum getanzt werden.
- **Teile von Calls** nur, wo Sd sie kennt: „heads do the center part of load the
  boat“ (Plus). „Explode and …“ und „promenade halfway while the sides …“ nehmen
  einen weiteren Call auf.
- **Fehler bewegen niemanden.** Nach einem unmöglichen oder unbekannten Call
  steht der Square unverändert.

## Lizenz

GPL 3 oder später, siehe [LICENSE](LICENSE). Sd steht unter der GPL, siehe
[COPYING.txt](third_party/sd/COPYING.txt), Taminations unter der GPL 3 wie dieses
Projekt.
