# Sd

Square-Dance-Engine von William B. Ackerman, Version 39.86 vom 21. November 2026.

- Quelle: <https://www.challengedance.org/sd/sd_source.zip>
- SHA-256 des Archivs: `d5963f22bfd1e1c10649c586549b3fd161a0d59d0d910b7ecffb4b32aeefa415`
- Lizenz: GPL, siehe `COPYING.txt` und die Hinweise in den Dateien

Die Dateien sind unverändert. Weggelassen sind nur die Oberflächen für Windows
und X11, Icons, Makefiles und die Dokumentation. `sdui-tty.cpp` und
`sdui-ttu.cpp` (die Konsolenversion `sdtty`) dienen den Tests als Vergleich.

## Aktualisieren

Dateien aus dem neuen Archiv darüberkopieren, Version und Prüfsumme hier
anpassen, Tests laufen lassen.

## Bekannte Eigenheiten

AddressSanitizer meldet zwei Lesezugriffe knapp neben Tabellen: `get_hash` in
`sdmatch.cpp` und `get_index_from_coords` in `sd.h`. Beide stecken im Original
und haben in den Tests kein Ergebnis verfälscht.
