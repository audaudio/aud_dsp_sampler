// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler_ffi.dart';
import 'package:aud_dsp_sampler/testing.dart';
import 'package:aud_midi_standard/aud_midi_standard.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('aud_sample_text_');
    addTearDown(() => directory.deleteSync(recursive: true));
  });

  // The load of [preset] and the left channel of a note on key 60, [frames]
  // frames long.
  Future<(AudLoad, Float32List)> play(
    AudNodePreset preset, {
    int frames = 9600,
  }) async {
    final graph = AudGraphFfi(listen: false, maxFrames: 256);
    addTearDown(graph.dispose);
    AudDspSampler.registerWith(graph.hostApi);
    final node = graph.createNode(AudSfzSampler.typeId);
    graph.transaction((tx) => tx.connect(node, graph.io));
    graph.start();
    final ids = [
      for (final entry in preset.strings.entries)
        graph.setString(node, entry.key, entry.value),
    ];
    final load = graph.loadEnded(ids.last);
    expect(
      graph.waitLoads(node: node, timeout: const Duration(seconds: 60)),
      isTrue,
    );
    graph.pump();
    const note = MidiNoteOn(channel: 0, note: 60, velocity: 100);
    for (final event in AudUmpEvent.fromMessage(note)) {
      graph.sendEvent(node, event);
    }
    final output = AudOfflineRenderer(graph).render(frames: frames);
    return (await load, output.single.first);
  }

  double peakOf(Float32List samples) =>
      samples.fold(0, (peak, sample) => max(peak, sample.abs()));

  group('AudSfzSampleText', () {
    test('writes the bytes as Base64 below the name', () {
      final bytes = Uint8List.fromList([82, 73, 70, 70, 0, 255]);
      expect(
        AudSfzSampleText.header('take 1.wav', bytes),
        '<sample> name=take 1.wav base64data=${base64Encode(bytes)}\n',
      );
    });

    test('refuses what SFZ text cannot carry', () {
      final bytes = Uint8List(4);
      for (final name in [
        '',
        ' a.wav',
        'a.wav ',
        'a\nb.wav',
        'a<b.wav',
        r'a$b.wav',
        r'a\b.wav',
        'a key=60.wav',
        'a//b.wav',
        'a/*b.wav',
        'a #define.wav',
        '*sine',
      ]) {
        expect(
          () => AudSfzSampleText.header(name, bytes),
          throwsArgumentError,
          reason: name,
        );
      }
      expect(
        () => AudSfzSampleText.header('a.wav', Uint8List(0)),
        throwsArgumentError,
      );
    });

    for (final name in ['c4.wav', 'take 1, A#3 (Flöte).wav', 'sub/c4.wav']) {
      test('plays "$name" from the text like from a file', () async {
        final bytes = AudSfzTestInstrument.wav(60);
        final file = File('${directory.path}/$name');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(bytes);
        final region = '<region> sample=$name pitch_keycenter=60\n';
        final virtualPath = '${directory.path}/instrument.sfz';
        final (_, fromFile) = await play(
          AudSfzPreset.text(region, virtualPath: virtualPath),
        );
        // Without the file: only the text has the sample.
        file.deleteSync();
        final (load, fromText) = await play(
          AudSfzPreset.text(
            '${AudSfzSampleText.header(name, bytes)}$region',
            virtualPath: virtualPath,
          ),
        );
        expect((load.result, load.message), (0, ''));
        expect(peakOf(fromFile), greaterThan(0.05));
        for (var i = 0; i < fromFile.length; i++) {
          expect(fromText[i], closeTo(fromFile[i], 1e-5), reason: 'frame $i');
        }
      });
    }

    for (final megabytes in [1, 10, 50]) {
      test('loads a text of $megabytes MB', () async {
        // The text is four thirds of the file, which has 4 bytes a frame.
        final samples = Float32List(megabytes * 1000000 ~/ 4 * 3 ~/ 4);
        for (var i = 0; i < samples.length; i++) {
          samples[i] = 0.5 * sin(2 * pi * 375 * i / 48000);
        }
        final bytes = AudWavFile.encode(
          AudWavData(channels: [samples], sampleRate: 48000),
        );
        final text =
            '${AudSfzSampleText.header('big.wav', bytes)}'
            '<region> sample=big.wav pitch_keycenter=60\n';
        expect(text.length, closeTo(megabytes * 1000000, 1000));
        final (load, output) = await play(
          AudSfzPreset.text(text, virtualPath: '${directory.path}/big.sfz'),
        );
        expect((load.result, load.message), (0, ''));
        expect(peakOf(output), greaterThan(0.05));
      });
    }
  });
}
