# sqwhere

Du callst ins Mikro, und auf dem Bildschirm tanzt ein virtueller Square mit.
Eine macOS-App in Arbeit, siehe [Projektplan](docs/PLAN.md).

Fertig ist bisher die Engine: Call als Text hinein, Positionen der acht Tänzer
oder der Grund, warum der Call nicht geht, heraus. Darunter arbeitet
[Sd](https://www.challengedance.org/sd/) von William B. Ackerman.

## Bauen und testen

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

`undo`, `reset` und `state` sind Befehle, `? boys` listet passende Calls auf.
Alles andere gilt als Call.

## Aufbau

| Pfad | Inhalt |
|---|---|
| `engine/include/sqwhere/engine.h` | Schnittstelle in C, für Swift direkt nutzbar |
| `engine/src/engine.cpp` | Anbindung an Sd |
| `engine/tests/` | Tests, darunter der Vergleich mit dem originalen `sdtty` |
| `third_party/sd/` | Sd, unverändert |

## Gut zu wissen

- **Eine Engine pro Programmlauf.** Sd arbeitet mit globalen Variablen. Ein
  Wechsel zwischen Mainstream und Plus erfordert einen Neustart.
- **Nur vollständige Calls.** Sd selbst nimmt auch eindeutige Anfänge wie
  „ferris“ an. Bei Spracheingabe würden so halb verstandene Wörter ausgeführt,
  deshalb meldet die Engine sie als unvollständig und nennt Vorschläge.
- **Fehler bewegen niemanden.** Nach einem unmöglichen oder unbekannten Call
  steht der Square unverändert.

## Lizenz

GPL 3 oder später, siehe [LICENSE](LICENSE). Sd steht unter der GPL, siehe
[COPYING.txt](third_party/sd/COPYING.txt).
