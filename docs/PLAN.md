# sqwhere: Projektplan

Du callst ins Mikro, und auf dem Bildschirm tanzt ein virtueller Square mit. Zielplattform ist eine native macOS-App.

Stand: Die Engine (Phase 2) ist fertig und besteht ihre Tests unter Linux und auf dem Mac. Die App (Phase 3) steht: Der Square tanzt eingetippte Calls mit den Animationen aus Taminations. Seit Dezember 2026 hört sie auch zu (Phase 4), mit Vosk. Sie läuft auch auf dem iPad, dort mit dem eingebauten Mikrofon. Im iPad-Simulator versteht Vosk die echte Aufnahme genauso wie auf dem Mac, alle 27 Calls. Auf einem echten iPad ist sie noch nicht geprüft.

## Kurzfassung

- **Engine:** Sd entscheidet, ob ein Call legal ist und wo die acht Tänzer danach stehen.
- **Bewegung:** Sd kennt nur Anfangs- und Endpositionen, keine Wege. Die Wege kommen aus den Animationsdaten von Taminations. Wo eine passende Animation fehlt, wird ein einfacher Weg berechnet.
- **Sprache:** offline auf dem Mac, mit einem Erkenner, der nur Square-Dance-Calls kennt. Freies Diktat ist unbrauchbar (Messung unten).
- **Größtes Risiko:** die Spracherkennung mit echter Stimme und Musik. Eine erste Messung ist gut (dritte Messung unten), der Test an der Anlage steht noch aus. Der Ausgang „Voice only“ senkt das Risiko.

## Was geprüft wurde

| Frage | Ergebnis |
|---|---|
| Baut Sd aus dem Quellcode? | Ja, Version 39.86 ohne Änderungen, unter Linux und auf dem Mac. |
| Lässt sich Sd steuern? | Ja. Eine Testfolge (Heads Square Thru 4, Swing Thru, Boys Run, Ferris Wheel, Centers Pass Thru, Star Thru) lief per Skript durch. |
| Lässt sich eine eigene Oberfläche anbinden? | Ja, über die abstrakte Klasse `iobase` in `sd.h`. SquareDesk (macOS) macht das bereits so. |
| Gibt es Bewegungsdaten? | Ja. Taminations enthält 1590 Animationen für Mainstream und Plus, mit Wegen, Handhaltungen und Dauer in Beats. |
| Passen die Namen zusammen? | Teilweise. Direkt über den Namen treffen 70 von 185 Mainstream- und 35 von 52 Plus-Einträgen aus Sd. Viele der übrigen sind Varianten wie „1/2 press ahead“ oder Bausteine wie „@0 and roll“. |
| Kennt der Erkenner die Wörter? | Fast alle. Im kleinen englischen Vosk-Modell fehlen für Mainstream und Plus nur `allemande`, `beaus`, `acey` und `deucey`. |

### Messung zur Spracherkennung

30 Calls, jeweils mit synthetischer Stimme gesprochen, ohne Musik, Modell `vosk-model-small-en-us-0.15`:

| Modus | Richtig | Rechenzeit pro Call |
|---|---|---|
| Freies Diktat, alle Stimmen | 9 von 90 | 0,91 s |
| Feste Call-Liste, alle Stimmen | 65 von 90 | 0,08 s |
| davon englische Stimmen (US und GB) | 58 von 60 | |
| davon deutsche Stimme | 7 von 30 | |

Einschränkungen: Die Call-Liste hatte nur rund 50 Einträge. Die deutsche Stimme liest Englisch nach deutschen Regeln und ist damit deutlich schlechter als ein deutscher Caller. Die Zahlen zeigen, dass die feste Liste nötig ist. Sie sagen nichts darüber, wie gut es mit echter Stimme und Musik läuft.

„Acey Deucey“ scheiterte bei beiden englischen Stimmen und braucht eine eigene Aussprache.

### Zweite Messung mit dem Sprachtest

Dezember 2026, mit `sprachtest` (siehe README) und der vollen Call-Liste. 44 Calls, fünf synthetische Stimmen, keine Musik:

| | Vosk | Apple mit eigenem Sprachmodell |
|---|---|---|
| Richtig, alle Stimmen | 207 von 220 (94 %) | 122 von 220 (55 %) |
| davon vier englische Stimmen | 175 von 176 | 113 von 176 |
| davon deutsche Stimme | 32 von 44 | 9 von 44 |
| Falscher Call | 1 | 7 |
| Verzögerung, Median | 0,49 s | 2,0 s (nur 12 Calls gemessen) |

- Vosk liegt klar vorn. Die Entscheidung fällt trotzdem erst mit echten Aufnahmen.
- Bei der deutschen Stimme scheitert Vosk vor allem an „thru“ ohne th. Andere Aussprachen in der Liste halfen nicht.
- Vosk wartet dafür auf kürzere Pausen als üblich, eingestellt in `tools/fetch_vosk.sh`. Macht der Caller mitten im Call eine Pause, werden die Teile zusammengesetzt.
- **Offen:** Vosk hört nur Calls und macht deshalb auch aus Ansagen welche: drei falsche in rund 90 Sekunden Gerede. Davon hatten zwei eine Sicherheit unter 80 %, eines 100 %. Eine Schwelle allein reicht also nicht.

### Dritte Messung mit echter Stimme

Dezember 2026, eine Aufnahme von 47 Sekunden mit drei Sequenzen, ohne Musik aufgenommen. Vosk verstand alle 24 Calls, nachdem zwei fehlende in die Liste kamen, Apple rund die Hälfte.

Dann mit Musik, digital in mehreren Lautstärken unter dieselbe Aufnahme gemischt. Je Zeile 144 Calls für Vosk und 48 für Apple:

| Musik unter der Stimme | Vosk richtig | Vosk falsch | Apple richtig |
|---|---|---|---|
| 20 dB leiser | 99 % | 0 % | 54 % |
| 15 dB leiser | 99 % | 1 % | 48 % |
| 10 dB leiser | 91 % | 5 % | 35 % |
| 5 dB leiser | 52 % | 11 % | 8 % |
| gleich laut | 3 % | 3 % | 0 % |

- Damit ist die Wahl auf Vosk gefallen.
- Musik allein ergab in knapp fünf Minuten keinen einzigen Call.
- Richtige Calls lagen bis 10 dB fast immer über 60 % Sicherheit. Darunter tanzt in der App niemand.
- **Offen:** eine Aufnahme an der Anlage, mit Hall, echter Musik und Ansagen. Die Verzögerung liegt in der Mitte bei 0,5 s, bei Calls ohne Pause dazwischen bei bis zu 1,7 s.

## Was es schon gibt

- **SquareDesk** (macOS): Musikplayer mit eingebautem Sd. Im aktuellen Quellcode ist keine Spracheingabe zu finden. Tänzer gleiten geradlinig zum Ziel.
- **Taminations**: Sequencer mit schönen Animationen und Mikrofonknopf. Er nutzt das Diktat des Betriebssystems und wartet nach jedem Call auf eine Pause.
- **Callarama 2** (Windows): laut CallerLab mit Spracheingabe für Englisch und Deutsch. Nicht selbst geprüft.

Neu an sqwhere: durchgehend zuhören, im Takt der Musik, mit einer Ansicht für Beamer oder Fernseher.

## Aufbau

```
Mikrofon („Voice only“)
  -> Spracherkennung     Audio zu Wortfolge, mit Konfidenz
  -> Call-Parser         Wortfolge zu Sd-Eingabe, Füllwörter verwerfen
  -> Sd-Engine           legal? neue Formation?
  -> Choreografie        Weg jedes Tänzers, in Beats
  -> Warteschlange       Calls kommen, während noch getanzt wird
  -> Anzeige             Square, erkannter Call, Verlauf
```

### Spracherkennung

Zwei Kandidaten hinter derselben Schnittstelle:

1. **Vosk mit fester Call-Liste.** Kann nur Wörter aus der Liste ausgeben. Im Vorabtest brauchbar. Nachteil: Das letzte Release im npm-Verzeichnis stammt von 2022.
2. **Apple Speech mit eigenem Sprachmodell** (ab macOS 14). Erlaubt eigene Aussprachen, etwa für „allemande“. Nachteil: Es bevorzugt Calls nur, statt sich auf sie zu beschränken.

Die Wahl ist auf Vosk gefallen, siehe dritte Messung.

Sd kann die in der aktuellen Formation möglichen Calls auflisten. Diese Liste dient nur als Entscheidungshilfe bei ähnlich klingenden Calls. Als harter Filter wäre sie falsch: Ein illegaler Call würde sonst still zu einem anderen, legalen umgedeutet.

### Call-Parser

- Schreibweisen angleichen: Sd verlangt „flutter wheel“, „flutterwheel“ lehnt es ab.
- Gesprochene Kurzformen ergänzen: „Heads Square Thru“ wird zu Heads starten, dann Square Thru 4.
- Aneinandergereihte Calls trennen: „Swing Thru, Boys Run, Ferris Wheel“ in einem Atemzug.
- Patter und Ansagen ignorieren.
- Sprachbefehle für „zurück“ und „neu aufstellen“, zusätzlich auf der Tastatur.

### Sd-Engine

- Sd läuft in einem eigenen Thread, weil seine Hauptschleife auf Eingaben wartet.
- Eine eigene `iobase`-Klasse nimmt Calls an und meldet Ergebnis oder Fehlertext.
- Positionen werden direkt aus dem internen Zustand gelesen, nicht aus der Textgrafik.
- Der Sd-Quellcode bleibt möglichst unverändert, damit neue Versionen leicht einzuspielen sind.

Sd deckt nicht alles ab, was man auf der Fläche ruft. Es meldet zum Beispiel „left allemande (at home)“ als möglichen Abschluss. „Right and Left Grand“, „Promenade“ und „Circle Left“ fehlen als einfache Calls in den Mainstream- und Plus-Einträgen. Diese Eröffnungen und Abschlüsse brauchen eine eigene kleine Logik um Sd herum. Für die Abschlüsse gibt es sie schon: Die Engine nimmt sie an, wenn Sds gemeldetes Getout passt, und stellt alle nach Hause.

### Choreografie

Für jeden Call der Reihe nach:

1. Taminations-Animation suchen, bei der Call und Startformation passen, auch gedreht oder gespiegelt.
2. Prüfen, ob sie dort endet, wo Sd die Tänzer sieht. Sd hat immer recht.
3. Sonst einen weichen Weg berechnen, der rechtsherum ausweicht und Zusammenstöße vermeidet.

So steht nach jedem Call garantiert die richtige Formation auf dem Bildschirm, auch ohne passende Animation.

### Anzeige

- Draufsicht mit Paarnummern, Farben, Blickrichtung und Handhaltungen.
- Publikumsfenster für den zweiten Bildschirm: groß, kontrastreich, ohne Bedienelemente.
- Caller-Fenster: erkannter Call, Konfidenz, Verlauf, Formation, möglicher Abschluss, Mikrofonpegel.
- Unmöglicher Call: Der Square bleibt stehen, die Meldung erscheint nur beim Caller.
- Tempo in BPM einstellbar. Staut sich die Warteschlange, tanzt der Square etwas schneller.

### Technik

- Swift und SwiftUI für die App, Sd als eingebundene C++-Bibliothek.
- Engine-Anbindung und Parser ohne Apple-Abhängigkeiten, damit sie überall automatisch testbar sind.
- App bauen, Mikrofon und Anzeige testen geht nur auf einem Mac.

## Phasen

| Phase | Inhalt | Fertig, wenn |
|---|---|---|
| 1. Sprachtest | Kleines Testprogramm, beide Erkenner gegen echte Aufnahmen vom Ausgang „Voice only“ | Mindestens 90 % der Calls richtig, unter 1 % falsch ausgeführt, Ergebnis höchstens 0,5 s nach Call-Ende |
| 2. Engine | Sd als Bibliothek mit eigener Schnittstelle, Undo, Neustart, Fehlermeldungen | Bekannte Sequenzen liefern dieselben Formationen wie `sdtty` |
| 3. Erste App | Calls eintippen, Square bewegt sich auf berechneten Wegen | Eine ganze Mainstream-Sequenz läuft sichtbar durch |
| 4. Mikrofon | Spracherkennung, Parser und Warteschlange anschließen | Eine Sequenz lässt sich ohne Tastatur callen |
| 5. Schöne Bewegung | Taminations-Daten, Handhaltungen, Takt | Die 50 häufigsten Calls haben echte Animationen |
| 6. Auftritt | Publikumsfenster, Eröffnungen und Abschlüsse, Einstellungen, signierte App | Ein kompletter Tip mit Musik läuft durch |

Verfehlt Phase 1 das Ziel, gibt es zwei Auswege: ein auf deine Stimme angepasstes Modell oder eine Sprechtaste, die nur beim Callen zuhört.

## Lizenz

Sd steht unter GPL 2 oder später, Taminations unter GPL 3. Zusammen ergibt das GPL 3 für die App. Für dich allein ist das egal. Gibst du sie weiter, musst du den Quellcode mitliefern. Der Mac App Store verträgt sich schlecht mit der GPL, die Weitergabe als signierter Download ist der einfachere Weg.

## Festgelegt

- **Level:** Mainstream und Plus. Höhere Level später.
- **Mac:** MacBook mit M2 Pro und aktuellem macOS. Die App muss nur dort laufen, ältere Versionen werden nicht unterstützt.
- **Ton:** Die meisten Anlagen haben einen Ausgang „Voice only“. Er ist der Standardeingang der App. Das Mikrofon hört trotzdem etwas Musik aus dem Raum mit.
- **Anlagen ohne „Voice only“:** Hier braucht es ein zweites Mikrofon oder eine Aufteilung des Mikrofonsignals. Das Gemisch aus Stimme und Musik ist kein Ziel.

Noch angenommen: Üben zuerst, Auftritt vor Publikum später.

## Nächste Schritte

1. **Test an der Anlage:** mit „Voice only“ und laufender Musik callen, dazu eine Aufnahme von 5 bis 10 Minuten mit „sqwhere Aufnahme“ (siehe README) und eine grobe Liste der gerufenen Calls.
2. **Verzögerung** bei Calls ohne Pause verkürzen: Vosk liefert schon Zwischenstände, die App wartet noch auf die Pause.
3. **Ansagen:** verhindern, dass aus normalem Reden Calls werden.
4. **Phase 5:** Die Animationen und Handhaltungen aus Taminations sind drin. Es fehlt noch der Takt der Musik.

Den Anschluss an den Mac übernimmt ein Behringer Xenyx 302USB. Die Kopfhörerbuchse des MacBooks ist nicht für Line-Pegel gemacht.

## Quellen

- Sd: <https://www.challengedance.org/sd/>
- Taminations: <https://github.com/bradchristie/taminations-flutter>
- SquareDesk: <https://github.com/mpogue2/SquareDesk>
- Callarama: <https://knowledge.callerlab.org/callarama/>
- Vosk-Modelle: <https://alphacephei.com/vosk/models>
- Apple, eigenes Sprachmodell: <https://developer.apple.com/documentation/speech/sfcustomlanguagemodeldata>
