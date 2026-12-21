import 'dart:typed_data';

/// Decodes a media file's audio for fingerprinting: mono, signed 16-bit,
/// at kFingerprintSampleRate.
abstract class AudioPcmSource {
  Future<Duration> probeDuration(String path);

  /// Audio from [start] for up to [length] (shorter at end of file).
  Future<Int16List> decode(String path, Duration start, Duration length);
}
