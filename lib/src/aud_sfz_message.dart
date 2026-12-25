// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'package:aud_audio_core/aud_audio_core.dart';

// #############################################################################
/// How a region plays its loop, the opcode `loop_mode`.
enum AudSfzLoopMode {
  /// Plays the sample once, until its end or the note off.
  noLoop('no_loop'),

  /// Plays the sample once to its end, whatever the note off.
  oneShot('one_shot'),

  /// Loops until the voice has faded out.
  loopContinuous('loop_continuous'),

  /// Loops while the key or the pedal is down, then plays on to the end.
  loopSustain('loop_sustain');

  /// Creates the mode with its [opcode] value.
  const AudSfzLoopMode(this.opcode);

  /// The value of the opcode `loop_mode`.
  final String opcode;
}

// #############################################################################
/// Builds the messages that change an instrument while it plays.
///
/// ```dart
/// graph.sendMessage(node, AudSfzMessage.loopRange(0, 24000, 47999));
/// graph.sendMessage(node, AudSfzMessage.allRegions('ampeg_release', 0.5));
/// ```
///
/// A region has the index of its place in the text of the instrument, from
/// 0; the answer to `AudOscMessage('/num_regions')` says how many there are.
/// Frames count at the rate of the sample.
///
/// The loop reaches a note that sounds at its next pass; [offset], [end],
/// the filters and the envelopes reach the next note. The envelopes reach a
/// note that sounds too if `ampeg_dynamic` or `fileg_dynamic` was on when it
/// started: `AudSfzMessage.allRegions('ampeg_dynamic', true)`.
///
/// A message the sampler does not take changes nothing and is answered with
/// [error].
abstract final class AudSfzMessage {
  /// The path of the answer to a message the sampler does not take. Its
  /// arguments are three strings: the path of the message, cut to 96 bytes,
  /// its type tags, and the reason `refused`, `unmatched` or `index`.
  static const String error = '/error';

  // ...........................................................................
  /// Starts the next notes of [region] at [frame] of the sample.
  static AudOscMessage offset(int region, int frame) =>
      _region(region, 'offset', [_frame(frame, 'frame')]);

  /// Ends the next notes of [region] at [frame] of the sample, as the opcode
  /// `end` does. A loop that reaches beyond it ends there at once.
  static AudOscMessage end(int region, int frame) =>
      _region(region, 'end', [_frame(frame, 'frame')]);

  /// Moves the loop of [region]: it starts with the frame [start] and [end]
  /// is its last frame. A voice behind [end] goes back into the loop at once
  /// and without the crossfade. Throws an [ArgumentError] when [end] lies
  /// before [start].
  static AudOscMessage loopRange(int region, int start, int end) {
    if (end < start) {
      throw ArgumentError.value(end, 'end', 'Lies before the start $start');
    }
    return _region(region, 'loop_range', [
      _frame(start, 'start'),
      _frame(end, 'end'),
    ]);
  }

  /// Sets how [region] loops.
  static AudOscMessage loopMode(int region, AudSfzLoopMode mode) =>
      _region(region, 'loop_mode', [mode.opcode]);

  /// Sets the length of the crossfade at the end of the loop of [region], at
  /// least a millisecond.
  static AudOscMessage loopCrossfade(int region, double seconds) =>
      _region(region, 'loop_crossfade', [seconds]);

  /// Sets how often [region] repeats its loop; null loops without an end.
  static AudOscMessage loopCount(int region, int? count) => _region(
    region,
    'loop_count',
    [if (count == null) null else RangeError.checkNotNegative(count, 'count')],
  );

  /// Sets any [opcode] of [region] that sfizz has a message for, e.g.
  /// `region(0, 'filter0/cutoff', 800.0)`.
  ///
  /// - [region] the index of the region
  /// - [opcode] the path of the message below `/region<N>/`
  /// - [value] the argument in the type sfizz takes for the opcode: a
  ///   [double] for one that has fractions - an [int] is `unmatched` there
  ///   -, an [int] or [AudOscInt64], a [bool] for a switch, or a [String]
  ///   for a word
  static AudOscMessage region(int region, String opcode, Object value) =>
      _region(region, opcode, [value]);

  /// Sets an [opcode] on every region of the instrument. It takes the
  /// opcodes of the amplitude envelope (`ampeg_...`), of the filter envelope
  /// (`fileg_...`) and of the first two filters (`filter0/...`,
  /// `filter1/...`), e.g. `allRegions('ampeg_release', 0.5)`; another one is
  /// `refused`. A region without that filter or envelope is passed over.
  ///
  /// - [opcode] the path of the message below `/regions/`
  /// - [value] the argument, as for [AudSfzMessage.region]
  static AudOscMessage allRegions(String opcode, Object value) =>
      AudOscMessage('/regions/$opcode', [value]);

  // ...........................................................................
  static AudOscMessage _region(
    int region,
    String opcode,
    List<Object?> arguments,
  ) => AudOscMessage(
    '/region${RangeError.checkNotNegative(region, 'region')}/$opcode',
    arguments,
  );

  static AudOscInt64 _frame(int frame, String name) =>
      AudOscInt64(RangeError.checkNotNegative(frame, name));
}
