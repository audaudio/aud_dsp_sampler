// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';

import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler_ffi.dart';
import 'package:aud_dsp_sampler/src/aud_dsp_sampler_bindings_generated.dart'
    as bindings;
import 'package:aud_dsp_sampler/testing.dart';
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
  });
}
