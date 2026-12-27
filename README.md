# sqwhere

Du callst, und auf dem Bildschirm tanzt ein Square mit. sqwhere läuft auf dem Mac und
auf dem iPad und kennt Mainstream und Plus.

![Zwei Waves nach sechs Calls, daneben der Verlauf](docs/app.png)

Die Calls rufst du ins Mikrofon oder tippst sie ein. Ob ein Call geht und wo danach alle
stehen, rechnet [Sd](https://www.challengedance.org/sd/) von William B. Ackerman aus. Die
Wege dazwischen kommen aus den Animationen von
[Taminations](https://github.com/bradchristie/taminations-flutter) von Brad Christie.

Die App ist noch in Arbeit. Mit laufender Musik im Raum und auf einem echten iPad ist das
Zuhören noch nicht getestet. Was als Nächstes kommt, steht im [Projektplan](docs/PLAN.md).

## Installieren

Fertige Downloads gibt es nicht, du baust die App selbst. Dafür brauchst du macOS 27, Xcode
und Homebrew.

```
brew install cmake xcodegen
tools/fetch_vosk.sh
cd app
xcodegen generate
open sqwhere.xcodeproj
```

In Xcode startest du sie mit ⌘R. `fetch_vosk.sh` lädt einmalig 46 MB für die
Spracherkennung. Ohne sie kannst du nur tippen.

### Für das iPad

Das iPad braucht iPadOS 27. Die Spracherkennung Vosk gibt es dafür nicht fertig. Ruf deshalb
einmal im Hauptordner dieses Skript auf. Es lädt etwa 100 MB Quelltext und baut ein paar
Minuten:

```
tools/build_vosk_ios.sh
```

Danach wählst du in Xcode einen iPad-Simulator oder dein iPad als Ziel. Auf dem iPad muss der
Entwicklermodus an sein, und in die Datei `app/Local.xcconfig` gehört dein Apple-Team:

```
DEVELOPMENT_TEAM = ABCDE12345
```

## Bedienen

Mit „Zuhören“ tanzt der Square, was du rufst. Die Erkennung läuft auf dem Gerät, nichts
wird gespeichert oder verschickt. Ist sich die App bei einem Call nicht sicher genug, bleiben
alle stehen, und du siehst, was sie verstanden hat. „Square your sets“ stellt neu auf.

Du musst nicht warten, bis ein Call zu Ende getanzt ist. Die nächsten reihen sich ein, und
der Square tanzt etwas schneller, bis er dich eingeholt hat.

Auf dem iPad gibt es für alles Knöpfe. Mit Tastatur geht es so:

| Taste | |
|---|---|
| Eingabe | Call tanzen |
| ↓ ↑ | Vorschlag auswählen |
| Tab | Vorschlag übernehmen und weitertippen |
| ⌘K | Zuhören ein und aus |
| ⌘Z | letzten Call zurücknehmen |
| ⌘R | neu aufstellen |
| ⌘L | Laufwege zeigen oder gleich die Endstellung |
| ⌘I | Mental Image: nur Boy 1 ist zu erkennen |

Das Level wählst du auf dem Mac in den Einstellungen und auf dem iPad unten in der App. Es
gilt ab dem nächsten Start.

## Mehr

- [Calls](docs/calls.md): welche Formulierungen gehen und welche nicht
- [Aufnahme und Sprachtest](docs/aufnahme.md): Mischpult anschließen, eigene Stimme testen
- [Entwicklung](docs/entwicklung.md): Aufbau, Tests und die Engine im Terminal

## Lizenz

[GPL 3](LICENSE) oder später. Sd steht unter der
[GPL 2 oder später](third_party/sd/COPYING.txt), Taminations unter der GPL 3.
