<!--
@license
Copyright (c) Audanika. All Rights Reserved.

Use of this source code is governed by terms that can be
found in the LICENSE file in the root of this package.
-->

# Change an instrument while it plays

## Motivation

- An app that edits an instrument had to load it again for every change of a
  loop point or an envelope, which ends the notes that sound.
- The fork of sfizz could do more than the node let through: a loop range sent
  from Dart matched nothing and was dropped in silence.

## Strategy

- Repair the frame every voice played twice first, so that a loop point means the
  frame it names.
- Let the messages of sfizz arrive as an app sends them, and answer those that
  are not taken.
- Write down what a note that sounds follows, instead of forcing the rest onto
  it.

## Every frame once

- A voice played one frame twice, at the first border of a block behind its note
  on. A region with a `delay` of a block or more left out its first frame.
- Both are repaired. The six goldens moved by up to 0.07 and were rendered again
  in a commit of their own; no other test changed its result.

## Messages that arrive

- An integer of 32 bits reaches an opcode that counts in 64, such as
  `loop_range`, `offset` and `end`.
- One word of at most 64 bytes passes, for example `loop_mode`. An unknown word
  leaves the value as it is.
- `/error` answers what is not taken, with the path, the types and the reason:
  `refused`, `unmatched` or `index`.
- `sw_label`, `sw_up`, `sw_down` and `sw_previous` lost their setter with a word.
  It allocated on the audio thread or read a pointer as a number.

## What a note that sounds follows

- Loop range, crossfade, mode and count reach it at its next pass. Its step at a
  moved loop lies below −100 dBFS.
- Start, end, envelopes and filters reach the next note; envelopes also the one
  that sounds, if they were dynamic when it started.

## All regions at once

- `/regions/ampeg_release` sets the release of every region; the opcodes of both
  envelopes and of the first two filters work the same way.
- 2,000 regions take 6.5 µs on an Apple silicon Mac.

## Samples in the text

- `AudSfzSampleText.header` puts the bytes of a WAV or FLAC file into the text of
  an instrument. A text of 10 MB loads in 78 ms.
- `AudSfzMessage` builds the messages, so that no app spells a path.

## Dependency updates

- `aud_audio_core` 1.1.0 has `AudOscInt64`, which the builders send for frames.

## Open Points

- A loop moved so that it ends before the position of a voice takes the voice
  back at once and without a crossfade, which may click.
- An envelope that reached its sustain keeps that level until the release.
- The time for 2,000 regions is not measured on an Android tablet yet.
