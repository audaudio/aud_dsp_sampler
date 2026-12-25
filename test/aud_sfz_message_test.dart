// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:io';

import 'package:aud_audio_core/aud_audio_core.dart';
import 'package:aud_audio_graph/aud_audio_graph_ffi.dart';
import 'package:aud_dsp_sampler/aud_dsp_sampler_ffi.dart';
import 'package:aud_dsp_sampler/testing.dart';
import 'package:test/test.dart';

void main() {
  group('AudSfzLoopMode', () {
    test('has the words of the opcode', () {
      expect(AudSfzLoopMode.values.map((mode) => mode.opcode), [
        'no_loop',
        'one_shot',
        'loop_continuous',
        'loop_sustain',
      ]);
    });
  });

  group('AudSfzMessage', () {
    test('addresses a region and takes frames as 64 bits', () {
      expect(
        [
          AudSfzMessage.offset(0, 10),
          AudSfzMessage.end(1, 47999),
          AudSfzMessage.loopRange(12, 1000, 2000),
          AudSfzMessage.loopMode(0, AudSfzLoopMode.loopSustain),
          AudSfzMessage.loopCrossfade(0, 0.02),
          AudSfzMessage.loopCount(0, 3),
          AudSfzMessage.loopCount(0, null),
          AudSfzMessage.region(2, 'filter0/cutoff', 800.0),
          AudSfzMessage.allRegions('ampeg_dynamic', true),
        ],
        [
          AudOscMessage('/region0/offset', [const AudOscInt64(10)]),
          AudOscMessage('/region1/end', [const AudOscInt64(47999)]),
          AudOscMessage('/region12/loop_range', [
            const AudOscInt64(1000),
            const AudOscInt64(2000),
          ]),
          AudOscMessage('/region0/loop_mode', ['loop_sustain']),
          AudOscMessage('/region0/loop_crossfade', [0.02]),
          AudOscMessage('/region0/loop_count', [3]),
          AudOscMessage('/region0/loop_count', [null]),
          AudOscMessage('/region2/filter0/cutoff', [800.0]),
          AudOscMessage('/regions/ampeg_dynamic', [true]),
        ],
      );
    });

    test('refuses a region, a frame and a count below 0', () {
      for (final build in [
        () => AudSfzMessage.offset(-1, 0),
        () => AudSfzMessage.offset(0, -1),
        () => AudSfzMessage.end(0, -1),
        () => AudSfzMessage.loopRange(0, -1, 10),
        () => AudSfzMessage.loopCount(0, -1),
        () => AudSfzMessage.region(-1, 'volume', 0.0),
      ]) {
        expect(build, throwsRangeError);
      }
    });

    test('refuses a loop that ends before it starts', () {
      expect(() => AudSfzMessage.loopRange(0, 11, 10), throwsArgumentError);
      expect(AudSfzMessage.loopRange(0, 10, 10).address, '/region0/loop_range');
    });
  });

  group('AudSfzMessage on a node', () {
    late AudGraphFfi graph;
    late AudNode node;
    late AudOfflineRenderer renderer;
    final answers = <AudOscMessage>[];

    setUp(() {
      final directory = Directory.systemTemp.createTempSync('aud_message_');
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

    // Sends [message], which nothing answers, and returns the arguments of
    // the answer to its path without arguments.
    Future<List<Object?>> set(AudOscMessage message, {String? ask}) async {
      expect(await send(message), isEmpty);
      return (await send(AudOscMessage(ask ?? message.address)))
          .single
          .arguments;
    }

    test('sets what its builders say', () async {
      expect(await set(AudSfzMessage.offset(1, 10)), [10]);
      expect(await set(AudSfzMessage.end(1, 30000)), [30000]);
      expect(await set(AudSfzMessage.loopRange(1, 1000, 2000)), [1000, 2000]);
      for (final mode in AudSfzLoopMode.values) {
        expect(await set(AudSfzMessage.loopMode(1, mode)), [mode.opcode]);
      }
      expect(
        (await set(AudSfzMessage.loopCrossfade(1, 0.02))).single,
        closeTo(0.02, 1e-6),
      );
      expect(await set(AudSfzMessage.loopCount(1, 3)), [3]);
      expect(await set(AudSfzMessage.loopCount(1, null)), [null]);
      expect(await set(AudSfzMessage.region(1, 'filter0/cutoff', 900.0)), [
        900.0,
      ]);
      expect(await set(AudSfzMessage.region(1, 'filter0/type', 'hpf_2p')), [
        'hpf_2p',
      ]);
      for (final region in [0, 4]) {
        expect(
          await set(
            AudSfzMessage.allRegions('ampeg_release', 0.5),
            ask: '/region$region/ampeg_release',
          ),
          [0.5],
        );
      }
    });

    test('answers with its error what the sampler does not take', () async {
      Future<(String, List<Object?>)> fail(AudOscMessage message) async {
        final answer = (await send(message)).single;
        return (answer.address, answer.arguments);
      }

      final cutoff = AudSfzMessage.region(0, 'filter0/cutoff', 900);
      final (path, arguments) = await fail(cutoff);
      expect(path, AudSfzMessage.error);
      expect(arguments, ['/region0/filter0/cutoff', 'i', 'unmatched']);
      final (_, index) = await fail(AudSfzMessage.offset(5, 10));
      expect(index, ['/region5/offset', 'h', 'index']);
      final (_, refused) = await fail(AudSfzMessage.allRegions('volume', -3.0));
      expect(refused, ['/regions/volume', 'f', 'refused']);
    });
  });
}
