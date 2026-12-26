<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Ein Instrument ändern, während es spielt

## Motivation

- Eine App, die ein Instrument bearbeitet, musste es für jede Änderung eines
  Loop-Punkts oder einer Hüllkurve neu laden, was die klingenden Noten beendet.
- Der Fork von sfizz konnte mehr, als der Knoten durchließ: Ein Loop-Bereich aus
  Dart passte zu nichts und wurde still verworfen.

## Strategie

- Zuerst den Frame reparieren, den jede Stimme doppelt spielte, damit ein
  Loop-Punkt den Frame meint, den er nennt.
- Die Nachrichten von sfizz so ankommen lassen, wie eine App sie sendet, und die
  beantworten, die nicht genommen werden.
- Aufschreiben, was eine klingende Note übernimmt, statt ihr den Rest
  aufzuzwingen.

## Jeder Frame einmal

- Eine Stimme spielte einen Frame doppelt, an der ersten Blockgrenze nach ihrem
  Note-on. Eine Region mit einem `delay` von einem Block oder mehr ließ ihren
  ersten Frame aus.
- Beides ist repariert. Die sechs Goldens verschoben sich um bis zu 0,07 und
  wurden in einem eigenen Commit neu gerendert; kein anderer Test änderte sein
  Ergebnis.

## Nachrichten, die ankommen

- Eine Ganzzahl mit 32 Bit erreicht einen Opcode, der in 64 zählt, etwa
  `loop_range`, `offset` und `end`.
- Ein Wort von höchstens 64 Bytes geht durch, zum Beispiel für `loop_mode`. Ein
  unbekanntes Wort lässt den Wert, wie er ist.
- `/error` beantwortet, was nicht genommen wird, mit dem Pfad, den Typen und dem
  Grund: `refused`, `unmatched` oder `index`.
- `sw_label`, `sw_up`, `sw_down` und `sw_previous` haben ihren Setter mit einem
  Wort verloren. Er belegte Speicher auf dem Audio-Thread oder las einen Zeiger
  als Zahl.

## Was eine klingende Note übernimmt

- Bereich, Crossfade, Modus und Anzahl des Loops erreichen sie bei ihrem nächsten
  Durchlauf. Ihr Sprung an einem verschobenen Loop liegt unter −100 dBFS.
- Anfang, Ende, Hüllkurven und Filter erreichen die nächste Note; Hüllkurven auch
  die klingende, wenn sie bei deren Beginn dynamisch waren.

## Alle Regionen auf einmal

- `/regions/ampeg_release` setzt das Release jeder Region; die Opcodes beider
  Hüllkurven und der ersten zwei Filter gehen genauso.
- 2.000 Regionen brauchen 6,5 µs auf einem Mac mit Apple-Chip.

## Samples im Text

- `AudSfzSampleText.header` legt die Bytes einer WAV- oder FLAC-Datei in den Text
  eines Instruments. Ein Text von 10 MB lädt in 78 ms.
- `AudSfzMessage` baut die Nachrichten, damit keine App einen Pfad ausschreibt.

## Aktualisierte Abhängigkeiten

- `aud_audio_core` 1.1.0 hat `AudOscInt64`, das die Builder für Frames senden.

## Offene Punkte

- Ein Loop, der so verschoben wird, dass er vor der Position einer Stimme endet,
  holt die Stimme sofort und ohne Crossfade zurück, was klicken kann.
- Eine Hüllkurve, die ihr Sustain erreicht hat, behält diesen Pegel bis zum
  Release.
- Die Zeit für 2.000 Regionen ist auf einem Android-Tablet noch nicht gemessen.
