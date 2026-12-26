# aud_dsp_sampler

English | [Deutsch](README.de.md)

[![CI](https://github.com/audaudio/aud_dsp_sampler/actions/workflows/quick_check.yaml/badge.svg)](https://github.com/audaudio/aud_dsp_sampler/actions/workflows/quick_check.yaml)

SFZ sampler node of the Audanika Audio Engine on the sfizz fork: the node
`aud.sampler.sfz` plays SFZ instruments on the engine of `aud_audio`. It
loads them on a worker thread of the engine while the old instrument plays
on, shares their samples between every node of the process within the
sample cache budget and renders on the audio thread without allocating.
Built on the audaudio fork of sfizz.

Part of the Audanika Audio Engine; planned in [aud_audio_pm](https://github.com/audaudio/aud_audio_pm).

## Motivation

- SFZ instruments as a node of the engine, played from UMP of MIDI 1.0 and
  2.0 and stored as node presets in graph documents (ticket 25, step S9)
- Loads that block neither Dart nor the audio thread, with ids, progress
  and cancellation; the old instrument plays until the new one swaps in
  with a crossfade of 5 ms (sampler-003)
- One sample store per process within the sample cache budget of the
  engine (lifecycle-002)
- Playing hard does not overload the audio thread: a voice limit per node
  that changes in real time and one voice budget for all nodes of the
  process, kept by stealing voices with a fade of 10 ms (sampler-008)
- A voice costs a third of what it cost before ticket 30: the voice loop
  visits only the busy voices, fuses its gain and pan passes, interpolates
  and envelopes four frames at once on arm64 and renders whole envelope
  stages, with renders that stay the same bit for bit (sampler-009)
- Nothing allocates on the audio thread (interop-001); the native tests
  run the node under the engine's watchdog, the RealtimeSanitizer and the
  ThreadSanitizer
- Presets that share a sample set: they include its regions with
  `#include`, `$` variables and `default_path`, transpose it with
  `note_offset`, from files, the assets of an APK and SFZ text alike; a
  missing include fails the load, and `note_offset_open_bounds` keeps the
  outer keys of a transposed set (ticket 31)
- sfizz's message API on the routes of the node, answered through the
  engine (osc-002)
- An app that does not use the sampler ships without its native library
  (interop-001)
- A fork of sfizz under permissive licenses only (sampler-002,
  license-003)

## Installation

```yaml
dependencies:
  aud_dsp_sampler:
    git:
      url: git@github.com:audaudio/aud_dsp_sampler.git
      tag_pattern: "{{version}}"
    version: ^1.1.0
```

An app depends on `aud_audio` and on the DSP packages it uses, and
registers them with its engine (family-001). The build hook compiles the
node and the fork of sfizz with the C and C++ toolchain of the target; the
package itself needs no Flutter. The native tests need Node.js and
`clang++`; their RealtimeSanitizer build needs a clang that has it, e.g.
LLVM from Homebrew on macOS (`brew install llvm`), and is skipped without
one.

### Windows

The build hook compiles sfizz with MSVC: its C units as C11 with atomics,
its C++ units as C++14, with exceptions and `<cmath>` forced in for simde.
The native tests run with the "C++ Clang compiler for Windows" of Visual
Studio, with ASan and UBSan; Windows has neither TSan nor RTSan. The
goldens come from arm64 and match within 1e-3 on Windows.

## Usage

The sampler on the engine of `aud_audio` (`aud_audio_ffi.dart` on native
platforms):

```dart
import 'package:aud_audio/aud_audio_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler_ffi.dart';

Future<void> main() async {
  final engine = AudEngine(
    packages: [
      AudNativeNodePackage(AudDspSampler.name, AudDspSampler.register),
    ],
  );
  engine.prepare();
  final graph = engine.graph;
  final piano = graph.createNode(
    AudSfzSampler.typeId,
    preset: AudSfzPreset.file('/path/to/piano.sfz', polyphony: 32),
  );
  graph.transaction((tx) => tx.connect(piano, graph.io));
  engine.start();

  // The piano plays on until the organ is loaded and swaps in.
  final id = graph.setString(
    piano,
    AudSfzSampler.sfzFile,
    '/path/to/organ.sfz',
  );
  final load = await graph.loadEnded(id);
  print('${load.resultName} ${load.message}'); // AUD_OK, what it could not read
  graph.setParam(piano, AudSfzSampler.volume, -6);
  graph.messages.listen((m) => print('${m.path} ${m.arguments}'));
  graph.sendMessage(piano, AudOscMessage('/num_regions'));
  print('${AudDspSampler.storeFiles} files, ${AudDspSampler.storeBytes} bytes');

  // At most 24 voices for the piano, and 48 for all samplers of the
  // process, each minus a reserve of 4 free voices.
  graph.setParam(piano, AudSfzSampler.maxVoices, 24);
  AudDspSampler.voiceBudget = 48;
  final voices = AudDspSampler.voiceStats;
  print('${voices.sounding} voices sound, ${voices.stolen} were stolen');
}
```

An instrument as SFZ text, the way a preset carries it without a file:

```dart
import 'package:aud_dsp_sampler/aud_dsp_sampler.dart';

void main() {
  final preset = AudSfzPreset.text(
    '<region> sample=c4.wav pitch_keycenter=60',
    virtualPath: '/path/to/sketch.sfz', // c4.wav lies next to it
    name: 'Sketch',
    tuningFrequency: 442,
    scalaFile: '/path/to/werckmeister.scl',
  );
  print(preset.toJson()); // aud_node_preset.schema.json of aud_audio_core
}
```

A sample an app generated or recorded travels in the text itself, as the
bytes of a WAV or FLAC file:

```dart
import 'dart:typed_data';

import 'package:aud_dsp_sampler/aud_dsp_sampler.dart';

String instrumentOf(Uint8List wavOrFlac) =>
    '${AudSfzSampleText.header('take 1.wav', wavOrFlac)}' // ends its line
    '<region> sample=take 1.wav pitch_keycenter=60\n';
```

The text is a load like any other. On an Apple silicon Mac a text of 1 MB
loads in 9 ms, one of 10 MB in 78 ms and one of 50 MB in 0.4 s; of that,
building the header and setting the text hold the calling isolate for 3, 30 and
150 ms. Up to about 10 MB - 78 s of mono at 16 bits and 48 kHz - that is no
matter; a longer sample is better off in a file, which streams. A sample in
the text stays in memory whole, as 32-bit floats and once per node.

Messages change the instrument while it plays, without a load:

```dart
import 'package:aud_audio/aud_audio_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler.dart';

void edit(AudGraph graph, AudNode piano) {
  graph.messages.listen((m) {
    if (m.path == AudSfzMessage.error) print('not taken: ${m.arguments}');
  });
  // The loop of the first region, under a note that sounds.
  graph.sendMessage(piano, AudSfzMessage.loopRange(0, 24000, 47999));
  graph.sendMessage(piano, AudSfzMessage.loopCrossfade(0, 0.02));
  // The release of every region, from the next note on.
  graph.sendMessage(piano, AudSfzMessage.allRegions('ampeg_release', 0.5));
  // Any opcode sfizz has a message for, in the type sfizz takes.
  graph.sendMessage(piano, AudSfzMessage.region(0, 'filter0/cutoff', 800.0));
}
```

[Messages](#messages) says what reaches a note that sounds, and why the node
answers `/error`.

Tests and examples play the generated test instrument of `testing.dart`,
which ships no sample files (scope-002):

```dart
import 'dart:io';

import 'package:aud_audio/aud_audio_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler_ffi.dart';
import 'package:aud_dsp_sampler/testing.dart';
import 'package:aud_midi_standard/aud_midi_standard.dart';

void main() {
  final graph = AudGraphFfi(maxFrames: 128, listen: false);
  AudDspSampler.registerWith(graph.hostApi); // throws AudDspSamplerException
  final directory = Directory.systemTemp.createTempSync('aud_instrument_');
  final instrument = AudSfzTestInstrument.write(directory.path);
  final node = graph.createNode(
    AudSfzSampler.typeId,
    preset: instrument.preset(polyphony: 16),
  );
  graph.transaction((tx) => tx.connect(node, graph.io));
  graph.start();
  graph.waitLoads(node: node); // blocks: tests and offline renders
  const note = MidiNoteOn(channel: 0, note: 60, velocity: 100);
  for (final event in AudUmpEvent.fromMessage(note)) {
    graph.sendEvent(node, event);
  }
  final wav = AudOfflineRenderer(graph).renderWav(frames: 48000);
  AudWavFile.write('${directory.path}/c4.wav', wav);
  graph.dispose();
}
```

The example app of `aud_audio` plays the sampler on its sampler page;
`example/` of this package shows the ids of the node and a preset, and
proves the link hook. Its integration test loads an instrument from the
assets of its APK on an Android device:

```bash
cd example && flutter test integration_test/apk_assets_test.dart -d <device>
```

### Load instruments from Android assets

On Android the sampler reads SFZ files and their samples from the assets of
the APK in place, without copying them out, the way the legacy audio engine
of Audanika did. A path that starts with `apk:/` names an asset:

```dart
graph.setString(
  piano,
  AudSfzSampler.sfzFile,
  'apk:/content/sfz/presets/piano/main.sfz', // assets/content/sfz/... in the APK
);
```

- The path after `apk:/` is the path inside the assets of the APK:
  `apk:/content/sfz/x.sfz` for `android/app/src/main/assets/content/sfz/x.sfz`,
  `apk:/flutter_assets/assets/sfz/x.sfz` for the Flutter asset
  `assets/sfz/x.sfz`. The relative paths inside the SFZ file - `sample=`,
  `#include`, `default_path`, with `..` - resolve inside the APK as well,
  and so does a `scala_file` or the `sfz_virtual_path` of an SFZ text.
- Samples are read through `AAssetManager`: an uncompressed asset is mapped
  from the APK without a copy, a compressed one is inflated into memory
  while it is read. Keep the samples uncompressed; Android does not compress
  `.wav`, `.ogg` and `.mp3` by default, for `.flac` add it to `noCompress`.
  The loads and the streams of notes run on the workers of the engine, as
  with files.
- When the exact name of a sample is not there, the file name is matched
  without regard to case; the folders of the path must match exactly, since
  an APK lists the files of a folder, not its subfolders. No listing file
  is needed.
- The package gets the `AssetManager` itself: its Android plugin hands the
  one of the app to the native library when the process starts, before any
  Dart code runs. An app with its own JNI may call
  `aud_dsp_sampler_set_android_assets` instead. On iOS and the other
  platforms a load of an `apk:/` path ends with `AUD_ERROR_UNSUPPORTED` and
  a message that says so; normal paths work everywhere.
- The store keys a sample by its lexically normal path, so that presets in
  different folders that reach one sample through different relative paths
  share it.

### Share a sample set between presets

A sample set - its samples with their keys, roots and loop points - can
exist once, and every preset that plays it includes its regions instead of
copying them (ticket 31). A fixed loop point then reaches every preset:

```text
common/engine.sfz              blocks every preset shares, e.g. curves
samplesets/piano/regions.sfz   only the <region> lines of the set
samplesets/piano/samples/      060.flac, 072.flac, ...
presets/piano-up/main.sfz      a preset of the set, see below
```

```sfz
#define $SET piano
#include "../../common/engine.sfz"

<control>
default_path=../../samplesets/$SET/
// Transposed by +12: key n plays the sound of n + 12.
note_offset=-12
// Keys 116 to 127 play the highest region on.
note_offset_open_bounds=on

<group> ampeg_release=0.3
#include "../../samplesets/$SET/regions.sfz"
```

- sfizz resolves an `#include` against the folder of the root SFZ file,
  also inside a file that is itself included. `$` variables of `#define`
  expand in include paths and in opcode values.
- A sample resolves against the folder of the root file and the
  `default_path` of the last `<control>`, also in the regions of an
  included file. Every `<control>` sets `default_path` back to none: the
  `<control>` with `default_path` follows includes that bring a
  `<control>` of their own.
- Files, `apk:/` assets and an `sfz_text` with its `sfz_virtual_path`
  resolve their includes alike.
- An include that cannot be read fails the load with `AUD_ERROR_FAILED`
  and a message that names it relative to the folder of the SFZ file, like
  a sample: `sfizz could not read 1 include:
  ../../samplesets/piano/regions.sfz`. The name of the load holds the SFZ
  file. Before 0.3.4 such a load ended well as long as other regions
  loaded.
- FLAC samples play like WAV files of the same frames; the loop comes from
  `loop_start` and `loop_end`, or from a `smpl` chunk that
  `flac --keep-foreign-metadata` kept from a WAV file.

`note_offset_open_bounds` is an opcode of `<control>` that this fork adds:
`on` or `off` (also `1` or `0`), `off` by default. `note_offset` and
`octave_offset` shift the keys of every region and clamp them to 0 to 127:
shifted by -12, the highest region ends at key 115 and keys 116 to 127 fall
silent; shifted by +12, keys 0 to 11 do. With `note_offset_open_bounds=on`
a region whose key range started at key 0 before the shift still starts
there, and one that ended at key 127 still ends there; its new keys play at
the pitch its key center and `pitch_keytrack` give, like its other keys.
A region without a key range keeps all keys either way. The opcode holds
for the regions that follow it, until the next load. Without it nothing
changes.

## Limitations

- `apk:/` paths read the assets of an Android app only; on the other
  platforms such a load ends with `AUD_ERROR_UNSUPPORTED`
- Of MIDI 2.0 the node takes notes, control changes, pitch bend, channel
  and poly pressure and program changes; the other per-note messages have
  no counterpart in sfizz and count as `AUD_ERROR_UNSUPPORTED`
- A message with a blob, with two strings, with one of more than 64 bytes or
  with more than four arguments is refused: no path of sfizz takes it
- SFZ instruments are trusted input: an SFZ file can `#include` or play any
  file the app can read; the sandbox of the app bounds what it reaches
- A sample with more than 2^31 - 1 frames, or one that is neither mono nor
  stereo, is refused and named as missing
- The native tests run without the RealtimeSanitizer and the
  ThreadSanitizer on Windows, which has neither

## Documentation

- [The plan of ticket 25](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/tickets/2026-10-11-25-build-the-sfz-sampler-on-sfizz-for-ios-and-android.md)
  with the node, its measurements and findings
- [The plan of ticket 29](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/tickets/2026-10-13-29-limit-the-voices-by-the-cpu-power-of-the-device.md)
  with the voice limit, the voice budget and the stealing
- [The plan of ticket 30](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/tickets/2026-10-13-30-render-the-sampler-voices-faster-on-the-big-cores.md)
  with the faster voice loop and its measurements
- [The plan of ticket 32](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/tickets/2026-10-14-32-share-sample-sets-between-sfz-presets.md)
  with the sample sets that presets share, done in ticket 31
- The decisions behind the package:
  - [sampler-001](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/sampler-001.md):
    sfizz, forked, as the core of the sampler
  - [sampler-002](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/sampler-002.md):
    the package is the audaudio fork of sfizz
  - [sampler-003](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/sampler-003.md):
    loads into a standby synth, swapped in with a crossfade
  - [lifecycle-002](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/lifecycle-002.md):
    the resources of the process and the sample cache budget
  - [sampler-008](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/sampler-008.md):
    the voice limit per node and the voice budget of the process
  - [sampler-009](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/sampler-009.md):
    the faster voice loop of the fork
  - [osc-002](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/osc-002.md):
    messages to nodes and their answers
  - [license-003](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/decisions/license-003.md):
    the audit of the Faust-generated code
- [The sfizz topic](https://github.com/audaudio/aud_audio_pm/blob/main/doc/2026-Q4/concepts/topics/sfizz.md)
  with what ticket 25 found in sfizz
- The C API: [`src/aud_dsp_sampler.h`](src/aud_dsp_sampler.h)
- The components of the fork and their licenses:
  [`src/third_party/NOTICES.md`](src/third_party/NOTICES.md)
- The guides in [`doc/guides`](doc/guides)

## How it works

### The node

- `aud.sampler.sfz` has no input and one output bus `out` with 2 to 16
  channels in stereo pairs: sfizz's outputs, one pair each, which the SFZ
  opcode `output` picks per region.
- The event input `midi` takes UMP of MIDI 1.0 and 2.0: notes with their
  velocity, control changes, pitch bend, channel and poly pressure,
  program changes. The other per-note messages of MIDI 2.0 have no
  counterpart in sfizz and count as `AUD_ERROR_UNSUPPORTED`. Numeric
  controls set sfizz's CCs 0 to 511 by their id; messages reach sfizz's
  message API.
- The parameters, in the order of `AudSfzSampler.params`: `volume` (dB,
  -60 to +6, ramped), `polyphony` (1 to 256), `sample_quality` (0 to 10),
  `oscillator_quality` (0 to 3), `tuning_frequency` (400 to 480 Hz),
  `stretch_tuning` (0 to 1) and `max_voices` (1 to 256, see Voices). The
  stepped ones round to their step. A change of the polyphony or the
  tuning loads the instrument again, and the notes that sound fade out;
  `max_voices` takes effect at the next block without a load.
- The tail of the node is the longest amplitude release of its
  instrument, of the ADSR or of the flex EG that replaces it
  (`egN_ampeg`). The transport reaches sfizz - tempo, time signature,
  position and playing state - for its tempo-synced modulation. An
  offline render runs sfizz at its best quality.

### Voices

- In each block, after its events and before it renders, a
  node counts its voices that sound - they play and are neither turned off
  nor stolen - over the synth that plays and the one that fades out, from
  sfizz's list of active voices. Above its limits it steals the excess:
  released voices (key and pedal up) before held ones, the oldest first,
  all layers of a note together. A stolen voice fades out linearly over
  10 ms from the start of the block, ignores note-offs and the pedals,
  starts no release trigger and is free at the end of its fade, without
  sfizz's tail of 50 ms. New notes are never refused: the excess goes at
  the end of the block that started them.
- `max_voices` (1 to 256, default 256) limits a node in real time: below
  256 it keeps at most `max(1, max_voices - reserve)` voices sounding; 256
  sets no limit beyond the polyphony. It holds for offline renders too.
- One voice budget per process (`AudDspSampler.voiceBudget`, 0 by default:
  none) holds for the live renders of all nodes of all graphs: together
  they keep at most `max(1, budget - reserve)` voices sounding. The nodes
  publish their sounding and released voices to atomics of the process,
  and each takes its share of the excess: released voices first, shared
  out by the released voices of each node, then held voices by the held
  voices of each node; a node whose share rounds to 0 but is at least the
  average of the nodes with voices takes one, so that the excess shrinks
  with every block. Offline renders count no voices and steal none for the
  budget. A node withdraws its voices when it goes, when the graph stops or
  resets it, and while it renders offline or without an output.
- The reserve (`AudDspSampler.voiceReserve`, 0 to 16, default 4) keeps free
  voices below both limits, so that a new note finds a free voice at once
  while a stolen one fades.
- `AudDspSampler.voiceStats` reads the budget, the reserve, the voices the
  live nodes sound and released at the end of their last block, and two
  counters that only grow: the voices that `max_voices` and the budget
  stole in live blocks, and the voices rendered times the frames of their
  live blocks.
  sfizz's own polyphony limits and their 6 ms fades stay as they are.

### Loads

- `sfz_file` and `sfz_text` start a load on a worker thread of the engine
  and return its id at once; an empty file or text unloads the
  instrument, as does one without regions, e.g. a text with only a
  comment. `sfz_virtual_path` names the path the samples of the next
  text and its `#include`s resolve against; `scala_file` and `scala_text`
  load a tuning with the instrument.
- The load fills a standby synth configured like the one that plays. The
  audio thread adopts it at a block start and fades the old synth out
  over 5 ms; the new synth starts without notes and takes over the
  controllers, the pitch bend, the pressure and the program as restored
  values, so no region that a controller triggers starts.
- A newer load cancels one that runs; a failed load keeps the instrument
  that plays. A load fails when sfizz cannot read the instrument, or
  finds errors and no region in it (the message quotes the first error),
  when it cannot read a file the instrument includes (the message names
  it), when it can read none of its samples, or with `AUD_ERROR_CAPACITY`
  when the heads of its samples alone exceed the sample cache budget. A
  load that ends well names the samples it could not read and the effect
  types sfizz does not know, which pass the signal through.
- Before the first instrument the node ramps the volume and remembers the
  controllers for it. No exception crosses the C ABI: a load that runs out
  of memory ends with `AUD_ERROR_OUT_OF_MEMORY`. A host api that lacks a
  function the node calls, or whose engine takes no more caches, gets no
  node.

### The sample store

- One store per process holds the samples of every node of every engine,
  each file once. A load reads the head of every sample, 8192 frames,
  which stays while an instrument uses it; a note streams the whole file
  as a task of the engine.
- When the process holds more than the budget, the engine asks the store
  to trim: first the streamed data no voice reads, then the files no
  instrument holds, the least recently used first. A voice that outruns
  its stream plays silence, keeps its position and counts as
  `AUD_ERROR_UNDERFLOW`.
- A pool without a host - sfizz's C API, the host-less tests of the
  fork - reads whole files at once. A sample with more than 2^31 - 1
  frames, or one that is neither mono nor stereo, is refused and named as
  missing. A sample the memory cannot hold is dropped and named as
  missing; a stream that memory cannot hold leaves its voices on the head.
- SFZ instruments are trusted input: an SFZ file can `#include` or play any
  file the app can read - absolute paths and `../` work, which SFZ
  libraries use to share samples. The sandbox of the app bounds what it
  reaches.
- Besides the filesystem the fork reads files a backend serves, named by a
  scheme: `VirtualFile.h` holds the backends, the parser, the store, the
  audio readers and the Scala tuning ask it first. `apk:/` is the backend
  of the assets of an Android app (`src/aud_apk_assets.cpp`); the native
  tests serve a folder of the host as the assets.

### Messages

- A message below `/graph/<g>/node/<n>/msg/` reaches sfizz's message API:
  `/graph/1/node/2/msg/region0/ampeg_attack f 0.1` becomes sfizz's
  `/region0/ampeg_attack`. sfizz answers on the audio thread through the
  engine, and `AudGraph.messages` delivers the answers.
- An integer arrives as sfizz takes it: `offset`, `end`, `loop_range` and
  their kin count in 64 bits, and a message with 32-bit integers that matches
  no path goes to sfizz once more with 64-bit ones.
- One string of at most 64 bytes passes, for the opcodes that take a word:
  `loop_mode`, `trigger`, `off_mode`, the type of a filter, the switches.
  `sw_label`, `sw_up`, `sw_down` and `sw_previous` take no word: sfizz
  would copy it on the audio thread or read it as a number. The last three
  take the number of a key.
- A message that is not taken counts as `AUD_ERROR_UNSUPPORTED`, and the node
  answers `/error` with three strings, the path (cut to 96 bytes), the type
  tags and the reason:

  | Reason      | The message                                                |
  | ----------- | ---------------------------------------------------------- |
  | `refused`   | has a blob, two strings, a string of more than 64 bytes or more than four arguments, or sets an opcode on every region that is set per region only |
  | `unmatched` | has a path sfizz does not know with these types, e.g. an integer where sfizz expects a float, or a word its opcode does not know |
  | `index`     | names a region, a filter, an envelope, a controller or another part that is not there |

  Without an instrument nothing answers; the message only counts.
- The fork drops the messages that would grow its regions.
- A message below `/regions/` sets one opcode on every region of the
  instrument: `/regions/ampeg_release f 0.5`. It takes the opcodes of the
  amplitude envelope (`ampeg_...`), of the filter envelope (`fileg_...`) and
  of the first two filters (`filter0/...`, `filter1/...`), with the types of
  `/region<N>/`. A region without that filter or envelope is passed over.
  Every region of an instrument with 2,000 of them takes the release in 6.5 µs
  on an Apple silicon Mac, of the 3,750 µs of a block of 180 frames.
- What a message changes reaches a note that sounds, or the next one:

  | Opcode                          | Reaches                               |
  | ------------------------------- | ------------------------------------- |
  | `loop_range`, `loop_crossfade`, `loop_mode`, `loop_count` | the note that sounds, at its next pass |
  | `offset`, `end`                 | the next note                         |
  | `ampeg_...`, `fileg_...`        | the next note; the one that sounds too if `ampeg_dynamic` or `fileg_dynamic` was on when it started |
  | cutoff, resonance, type of a filter | the next note                     |

  A loop that is moved so that it ends before the position of a voice takes
  the voice back by whole loops at once and without its crossfade, which may
  click. A dynamic envelope takes new times and levels in the stages that are
  still to come or run; one that reached its sustain stays at that level until
  the release. It costs a voice one more calculation per chunk of a block.

### The fork of sfizz

- `src/third_party/sfizz` started as the subset of `audanika/sfizz` at
  `824afdc` that the linker pulls and is changed in place: the history of
  this package is the history of the fork. Every changed file says what
  changed in a "Modified by Audanika" note below its license header.
  Audanika's code in the fork - those changes and the new
  `RbjFilters.hpp` - is BSD-2-Clause like sfizz, so that the fork has one
  license and its fixes can go upstream.
- The build hook compiles the sources of `SOURCES.txt` with the include
  directories of `INCLUDES.txt`. `NOTICES.md` names the components and
  their licenses, and the result of the Faust audit: the RBJ filters are
  Audanika's own code after the Audio EQ Cookbook, the Faust-generated
  code that stays ships the STK-4.3 notice, and fverb, the metronome and
  cephes are gone.
- The synths of several nodes load on the workers of the engine at the
  same time. What they share in the process - the curves of the flex EG
  shapes, the silent wavetable, the table of the distortion, the CRC
  table of stb_vorbis and the CPU caps of dr_flac and dr_mp3 - is built
  once, atomic or guarded by a mutex that only loads take; `NOTICES.md`
  lists the audit (ticket 28).
- A host keeps the voices of a synth below a limit of its own while the
  synth renders (ticket 29): `Synth::countVoices()` counts the voices that
  sound, are released and render from the list of active voices,
  `Synth::stealVoices()` steals them in the order above, and
  `Voice::steal()` fades a voice out linearly and frees it at the end.
  The polyphony checks of sfizz skip stolen voices like voices it turned
  off and are unchanged otherwise; a stolen voice lets no release trigger
  start. `VoiceCount.h` is new; `NOTICES.md` lists the changed files.
- The hot spots of an app's audio thread are faster, with the same output
  bit for bit (ticket 28): the MIDI state flushes only the event vectors
  that received events; the compressor calls `log10` and `pow` only above
  its threshold and while it reduces the gain, and passes silence through
  while it is at rest; the gain effect converts its gain once per block; a
  bus whose input is silent skips its effects at rest; a voice converts its
  pitch and its volume modulation once per run of equal values.
  `NOTICES.md` lists the changed files.
- Presets share sample sets (ticket 31): the parser names the `#include`
  files it cannot read, the synth fails such a load and names them, and
  `<control>` takes `note_offset_open_bounds`, which keeps the outer keys
  of the regions under `note_offset` and `octave_offset`. Without the
  opcode the goldens render the same bit for bit. `NOTICES.md` lists the
  changed files.
- The library builds for every ABI of Android, the 32-bit `armeabi-v7a`
  among them, where Abseil's 128-bit integer has no compiler type and
  needs `int128.cc`. On Android it links with `--no-undefined`: a symbol
  the subset lacks fails the build instead of the load in the app.

### The Dart API

- `aud_dsp_sampler.dart` is platform-neutral and compiles for the web:
  `AudSfzSampler` holds the ids of the node, `AudSfzPreset.file` and
  `AudSfzPreset.text` build its presets, `AudSfzSampleText.header` puts a
  sample into the text of an instrument, `AudSfzMessage` builds the messages
  that change one, with `AudSfzLoopMode`, and `AudSfzVoiceStats` holds the
  voices of the process.
- `aud_dsp_sampler_ffi.dart` adds `AudDspSampler`: `register` is the
  register function for the package list of an engine, `registerWith`
  registers with the host api of a graph and throws an
  `AudDspSamplerException` with the result code when the engine refuses,
  `storeBytes` and `storeFiles` read the store of the process,
  `voiceBudget` and `voiceReserve` set the voice budget of the process and
  its reserve on any thread, and `voiceStats` reads its voices.
- The package is an Android plugin without a Flutter dependency: Flutter
  builds the Java shim in `android/`, a content provider that hands the
  `AssetManager` of the app to the native library when the process starts.
- Every member of `AudDspSampler` is recorded with `@RecordUse`: in a
  profile or release build the link hook keeps the native library only
  when the app uses one of them.
- `testing.dart` adds `AudSfzTestInstrument`: `write` writes saw waves on
  five root keys and their SFZ file, `preset` loads them.

### Tests

```bash
dart test
node scripts/test-native.js
```

- `dart test` runs the Dart tests, the golden renders of the test
  instrument (`test/goldens`, which `UPDATE_GOLDENS=1` writes) and the
  native tests.
- `scripts/test-native.js` builds the node, the fork and the engine of
  `aud_audio_graph` with the address and undefined behaviour sanitizers,
  the RealtimeSanitizer - with a probe that proves it catches an
  allocation on the audio thread - and the thread sanitizer, under the
  engine's watchdog. The tests of the fork compile as gnu++14, like sfizz.
- The tests of ticket 28 compare the faster code with the original: the
  MIDI state with the original flush on random event streams, the
  compressor and the gain with their original code on loud, quiet, silent,
  transient and one-sided signals, and the render of an instrument like an
  app's with `test/goldens/sfizz_app_instrument.wav`.
- `sfizz_voice_test.cpp` checks that a voice plays every frame of its file
  once and at its frame, for blocks of 64, 256 and 1,000 frames, with
  `offset` and `delay` and in a loop. Before 1.1.0 every voice played one
  frame twice, at the first border of a block behind its note; the six
  goldens were rendered again with that repair.
- The tests of ticket 29 check that `max_voices` takes effect at the next
  block without a load, that a stolen voice fades without a step and is
  free after 10 ms, the order of the steals and the layers that go
  together, the budget across the nodes of a graph and across graphs -
  also while two threads render and a third sets the budget -, the
  reserve, offline renders, and that a node that goes leaves no voices in
  the counts.
- The tests of ticket 31 (`test/native/aud_sfz_sample_set_test.cpp`) load
  presets that include a sample set - from files, from a folder served as
  the assets of an APK, and as SFZ text with a virtual path of either - and
  check includes relative to the root file, `$` variables in include paths
  and opcode values, `default_path` after an include and its reset by a
  second `<control>`, `note_offset` of -12 and +12 with and without
  `note_offset_open_bounds`, and the message of a missing include. FLAC
  samples, written by the test with their loop in the SFZ file or in a
  `smpl` chunk, render the same as the WAV of their frames.
  `sfizz_synth_test.cpp` checks the key ranges the opcode leaves.
- `--bench` builds the micro-benchmark `test/native/bench/sfizz_bench.cpp`
  at -O3 with the fork of release 1.1.0 (`AUD_BENCH_BASE` names another
  git ref; the renders of a fork before 1.1.0 differ by the frame that its
  voices play twice) and with the fork of now, prints what the flush of the MIDI
  state, the compressor, the gain, an idle synth and four synths cost per
  call before and after, and since ticket 30 the voices: a block with 1, 8
  and 32 held notes by interpolation (linear, Hermite, the windowed sinc of
  8 points), by envelope (ADSR, flex EG), on mono and stereo samples, with
  and without a moving pitch bend, from these the cost per voice and the
  fixed part of a block, the start of a burst of 10 note-ons, and a message
  that sets the release on 2,000 regions. It fails
  when the renders of both differ by more than 1e-5 of full scale
  (sampler-007); with `UPDATE_GOLDENS=1` it writes the golden with the fork
  of before. `--bench --android[=<adb serial>]` builds both for arm64-v8a with
  the Android NDK (`ANDROID_NDK_HOME`, else the newest of the SDK), runs
  them over adb (`ADB`) in `/data/local/tmp/aud_bench` on each cluster of
  the device's cores in turn, pinned with `taskset`, and prints a table per
  cluster.
- `--help` lists the options, `--only=asan|plain|rtsan|tsan` runs one
  build, and an unknown option, or `--android` without `--bench`, ends the
  run with exit code 2.
  `AUD_TEST_FILTER` runs the tests whose name contains it;
  `AUD_SFIZZ_PRISTINE=<sfizz checkout>` also compares the RBJ filters with
  the Faust originals. The build cache in `.dart_tool` keeps only the
  objects and binaries of the last run.
- On macOS the thread sanitizer names the files and lines of a report
  through LLVM's `llvm-symbolizer` and a dSYM bundle of the test binary
  that LLVM's `dsymutil` writes - from LLVM of Homebrew, or the
  `llvm-symbolizer` that `AUD_LLVM_SYMBOLIZER` names, with `dsymutil`
  beside it; Apple's `atos` hung on reports of races. `AUD_RTSAN_CXX`
  names the compiler of the RealtimeSanitizer build.

## Status

Before 1.0 — the API may change between minor versions. The node, its loads, the sample store, the voice
limits, the shared sample sets (tickets 25 and 28 to 31) and the messages that
change an instrument while it plays are done.

## Contributing

Tickets run through the `gg` workflow: see the
[Develop Guide](doc/guides/develop-guide.md) and the
[Review Guide](doc/guides/for-ai/ai-review-guide.md).

## License

MIT — see [LICENSE](LICENSE). The fork of sfizz under `src/third_party`
is BSD-2-Clause like sfizz and keeps the licenses of its components;
[`src/third_party/NOTICES.md`](src/third_party/NOTICES.md) names them and
the audit.
