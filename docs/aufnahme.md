# Aufnahme und Sprachtest

Wie gut dich die Spracherkennung versteht, kannst du messen. „sqwhere Aufnahme“ nimmt dich
auf, `sprachtest` wertet die Aufnahmen aus. Beide laufen nur auf dem Mac.

## Mischpult anschließen

Viele Anlagen haben einen Ausgang „Voice only“. Mit einem Behringer Xenyx 302USB kommt er so
zum Mac, für die Aufnahme wie für die App:

1. „Voice only“ mit INPUT LINE am Xenyx verbinden, das Xenyx per USB mit dem Mac.
2. Am Xenyx LINE/USB FROM auf LINE IN und LINE/USB TO auf MAIN MIX stellen, beide Tasten also
   oben. MIC ganz zu, MAIN MIX in die Mitte.
3. Laut callen und LINE/USB aufdrehen, bis der Strich im grünen Bereich landet.

Ein USB-Gerät wird von selbst ausgewählt. Die Tonausgabe des Macs bleibt, wie sie ist.

## Aufnehmen

In Xcode das Schema „Aufnahme“ wählen und starten, oder im Terminal im Ordner `app`:

```
xcodegen generate
xcodebuild -project sqwhere.xcodeproj -scheme Aufnahme -derivedDataPath ../build/aufnahme build
open "../build/aufnahme/Build/Products/Debug/sqwhere Aufnahme.app"
```

⌘R startet und beendet die Aufnahme. Ist kein USB-Gerät da, warnt das Programm. Die
WAV-Dateien liegen in `~/Music/sqwhere` (48 kHz, 16 Bit, mono).

## Auswerten

`sprachtest` spielt die Aufnahmen Vosk vor, das auch in der App steckt, und zum Vergleich
Apples Spracherkennung. Im Hauptordner:

```
tools/fetch_vosk.sh
(cd app && xcodegen generate && xcodebuild -project sqwhere.xcodeproj -scheme sprachtest -derivedDataPath ../build/sprachtest build)
build/sprachtest/Build/Products/Debug/sprachtest ~/Music/sqwhere/*.wav
```

Damit es Treffer zählen kann, legst du neben `Name.wav` eine Datei `Name.txt` mit den
gerufenen Calls, der Reihe nach und durch Kommas oder Zeilen getrennt:

```
heads square thru 4, swing thru, boys run
ferris wheel
```

Calls, die es nicht kennt, meldet das Programm mit Zeilennummer. Du kannst sie in
[`calls.txt`](../app/Speech/calls.txt) ergänzen.

`--wörter` zeigt jedes gehörte Wort. Mit `--echtzeit` misst das Programm auch bei Apple, wie
lange ein Call bis zur Erkennung braucht. macOS lädt für Apples Erkennung eventuell noch ein
Modell nach. Die Aufnahmen bleiben auf dem Mac.

Bisherige Ergebnisse stehen im [Projektplan](PLAN.md#was-geprüft-wurde).
