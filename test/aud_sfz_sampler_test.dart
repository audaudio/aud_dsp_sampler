// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler_ffi.dart';
import 'package:aud_dsp_sampler/src/aud_dsp_sampler_bindings_generated.dart'
    as bindings;
import 'package:aud_dsp_sampler/testing.dart';
import 'package:aud_midi_standard/aud_midi_standard.dart';
import 'package:test/test.dart';

void main() {
  group('AudSfzSampler', () {
    test('names what the native node declares', () {
      final graph = AudGraphFfi(listen: false, maxFrames: 256);
      addTearDown(graph.dispose);
      AudDspSampler.registerWith(graph.hostApi);
      final descriptor = graph.nodeType(AudSfzSampler.typeId)!;
      expect(descriptor.version, AudSfzSampler.version);
      expect(descriptor.params.map((p) => p.id), AudSfzSampler.params);
      // max_voices: real time and automatable, 1 to 256, no limit by default.
      final maxVoices = descriptor.params.last;
      expect(
        (
          maxVoices.min,
          maxVoices.max,
          maxVoices.defaultValue,
          maxVoices.automatable,
          maxVoices.stepped,
          maxVoices.ramped,
          maxVoices.steps,
        ),
        (1.0, 256.0, 256.0, true, true, false, 255),
      );
      expect(descriptor.stringKeys.map((k) => k.id), AudSfzSampler.strings);
      expect(descriptor.stringKeys.map((k) => k.key), [0, 1, 2, 3, 4]);
      expect(descriptor.eventInputs.single.id, AudSfzSampler.midi);
      expect(descriptor.capabilities.strings, isTrue);
      expect(descriptor.capabilities.tail, isTrue);
      expect(descriptor.capabilities.messages, isTrue);
      expect(descriptor.outputBuses.single.defaultChannels, 2);
    });

    test('follows the indices of the C header', () {
      expect(AudSfzSampler.typeId, bindings.AUD_DSP_SAMPLER_SFZ_TYPE_ID);
      expect(AudSfzSampler.params, hasLength(bindings.AUD_SFZ_NUM_PARAMS));
      expect(
        {for (final (index, id) in AudSfzSampler.params.indexed) id: index},
        {
          AudSfzSampler.volume: bindings.AUD_SFZ_PARAM_VOLUME,
          AudSfzSampler.polyphony: bindings.AUD_SFZ_PARAM_POLYPHONY,
          AudSfzSampler.sampleQuality: bindings.AUD_SFZ_PARAM_SAMPLE_QUALITY,
          AudSfzSampler.oscillatorQuality:
              bindings.AUD_SFZ_PARAM_OSCILLATOR_QUALITY,
          AudSfzSampler.tuningFrequency:
              bindings.AUD_SFZ_PARAM_TUNING_FREQUENCY,
          AudSfzSampler.stretchTuning: bindings.AUD_SFZ_PARAM_STRETCH_TUNING,
          AudSfzSampler.maxVoices: bindings.AUD_SFZ_PARAM_MAX_VOICES,
        },
      );
      expect(
        {for (final (index, id) in AudSfzSampler.strings.indexed) id: index},
        {
          AudSfzSampler.sfzFile: bindings.AUD_SFZ_KEY_FILE,
          AudSfzSampler.sfzVirtualPath: bindings.AUD_SFZ_KEY_VIRTUAL_PATH,
          AudSfzSampler.sfzText: bindings.AUD_SFZ_KEY_TEXT,
          AudSfzSampler.scalaFile: bindings.AUD_SFZ_KEY_SCALA_FILE,
          AudSfzSampler.scalaText: bindings.AUD_SFZ_KEY_SCALA_TEXT,
        },
      );
    });
  });

  group('messages from Dart', () {
    late AudGraphFfi graph;
    late AudNode node;
    late AudOfflineRenderer renderer;
    final answers = <AudOscMessage>[];

    setUp(() {
      final directory = Directory.systemTemp.createTempSync('aud_messages_');
      addTearDown(() => directory.deleteSync(recursive: true));
      final instrument = AudSfzTestInstrument.write(directory.path);
      graph = AudGraphFfi(listen: false, maxFrames: 256);
      addTearDown(graph.dispose);
      AudDspSampler.registerWith(graph.hostApi);
      node = graph.createNode(
        AudSfzSampler.typeId,
        preset: instrument.preset(polyphony: 8),
      );
      graph.transaction((tx) => tx.connect(node, graph.io));
      graph.start();
      expect(
        graph.waitLoads(node: node, timeout: const Duration(seconds: 10)),
        isTrue,
      );
      renderer = AudOfflineRenderer(graph);
      answers.clear();
      final subscription = graph.messages.listen(
        (answer) => answers.add(answer.message),
      );
      addTearDown(subscription.cancel);
    });

    // Sends [message], renders a block and returns what the node answered.
    Future<List<AudOscMessage>> send(AudOscMessage message) async {
      answers.clear();
      graph.sendMessage(node, message);
      renderer.render(frames: 256);
      graph.pump();
      await pumpEventQueue();
      return [...answers];
    }

    test('a loop range of plain ints changes the loop of a region', () async {
      expect(
        await send(AudOscMessage('/region0/loop_range', [1000, 2000])),
        isEmpty,
      );
      expect(await send(AudOscMessage('/region0/loop_range')), [
        AudOscMessage('/region0/loop_range', [1000, 2000]),
      ]);
      // And one that states its width.
      expect(
        await send(
          AudOscMessage('/region0/loop_range', [
            const AudOscInt64(1100),
            const AudOscInt64(2100),
          ]),
        ),
        isEmpty,
      );
      expect(await send(AudOscMessage('/region0/loop_range')), [
        AudOscMessage('/region0/loop_range', [1100, 2100]),
      ]);
    });

    // A tone of 375 Hz for 12,800 frames, then one of 750 Hz: the pitch tells
    // where in the file the voice plays. The loop moves under the held note
    // from the first to the second at frame 24,000, and its crossfade grows at
    // 48,000. Within 1e-5 of the file in test/goldens, within 1e-3 on Windows
    // (ticket 38); UPDATE_GOLDENS=1 writes it.
    test('a loop moves under a held note like the golden', () async {
      final directory = Directory.systemTemp.createTempSync('aud_loop_');
      addTearDown(() => directory.deleteSync(recursive: true));
      final samples = Float32List(48000);
      for (var i = 0; i < samples.length; i++) {
        final frequency = i < 12800 ? 375 : 750;
        samples[i] = 0.5 * sin(2 * pi * frequency * i / 48000);
      }
      AudWavFile.write(
        '${directory.path}/tones.wav',
        AudWavData(channels: [samples], sampleRate: 48000),
      );
      graph
        ..setString(
          node,
          AudSfzSampler.sfzVirtualPath,
          '${directory.path}/loop.sfz',
        )
        ..setString(
          node,
          AudSfzSampler.sfzText,
          '<region> sample=tones.wav pitch_keycenter=69 '
          'loop_mode=loop_continuous loop_start=2560 loop_end=8959',
        );
      expect(
        graph.waitLoads(node: node, timeout: const Duration(seconds: 10)),
        isTrue,
      );
      renderer.render(frames: 1024);
      final start = graph.samplePosition;
      const note = MidiNoteOn(channel: 0, note: 69, velocity: 100);
      for (final event in AudUmpEvent.fromMessage(note)) {
        graph.sendEvent(node, event, at: AudTimestamp.sample(start));
      }
      graph
        ..sendMessage(
          node,
          AudOscMessage('/region0/loop_range', [14080, 20479]),
          at: AudTimestamp.sample(start + 24000),
        )
        ..sendMessage(
          node,
          AudOscMessage('/region0/loop_crossfade', [0.05]),
          at: AudTimestamp.sample(start + 48000),
        );
      final left = renderer.render(frames: 60000, blockFrames: 128)[0][0];
      graph.pump();
      await pumpEventQueue();
      expect(answers, isEmpty);
      final file = File('test/goldens/loop_moved.wav');
      if (Platform.environment['UPDATE_GOLDENS'] == '1') {
        AudWavFile.write(
          file.path,
          AudWavData(channels: [left], sampleRate: 48000),
        );
      }
      final golden = AudWavFile.read(file.path).channels.single;
      expect(golden.length, left.length);
      var largest = 0.0;
      for (var i = 0; i < left.length; i++) {
        largest = max(largest, (left[i] - golden[i]).abs());
      }
      expect(largest, lessThan(Platform.isWindows ? 1e-3 : 1e-5));
    });
  });
}
