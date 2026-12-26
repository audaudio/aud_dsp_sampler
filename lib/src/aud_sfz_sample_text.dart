// @license
// Copyright (c) Audanika. All Rights Reserved.
//
// Use of this source code is governed by terms that can be
// found in the LICENSE file in the root of this package.

import 'dart:convert';
import 'dart:typed_data';

import 'aud_sfz_sampler.dart';

// #############################################################################
/// Puts samples into the SFZ text of an instrument, so that one an app
/// generated or recorded reaches the sampler without a file.
///
/// ```dart
/// final text =
///     '${AudSfzSampleText.header('take 1.wav', wavBytes)}'
///     '<region> sample=take 1.wav pitch_keycenter=60';
/// graph.setString(node, AudSfzSampler.sfzText, text);
/// ```
///
/// Setting the text ([AudSfzSampler.sfzText]) is a load like any other. A
/// sample in the text stays in memory whole, as 32-bit floats and once per
/// node: it streams from no file and the sample store does not share it.
abstract final class AudSfzSampleText {
  /// The line with the `<sample>` header that holds the [bytes] of a WAV or
  /// FLAC file as Base64 under [name]. It stands before the regions that play
  /// it with `sample=<name>`.
  ///
  /// Throws an [ArgumentError] for empty [bytes] and for a [name] the text
  /// could not carry: an empty one, one with a space at an end, a control
  /// character, `<`, `=`, `$`, a backslash, `//`, `/*`, `#define` or
  /// `#include`, and one that starts with `*`, which names a generator.
  ///
  /// - [name] the name the regions give as `sample`, with the `default_path`
  ///   of their `<control>` header in front, if it has one
  /// - [bytes] the content of a WAV or FLAC file
  static String header(String name, Uint8List bytes) {
    if (name.isEmpty || name.trim() != name || _forbidden.hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'SFZ text cannot carry it');
    }
    if (bytes.isEmpty) {
      throw ArgumentError.value(bytes, 'bytes', 'Must not be empty');
    }
    return '<sample> name=$name base64data=${base64Encode(bytes)}\n';
  }

  // ...........................................................................
  static final RegExp _forbidden = RegExp(
    r'^\*|[\x00-\x1F\x7F<=$\\]|//|/\*|#(define|include)',
  );
}
