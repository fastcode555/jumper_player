import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:jump_player/domain/playback/audio_fingerprint.dart';
import 'package:jump_player/domain/playback/audio_pcm_source.dart';
import 'package:media_kit/media_kit.dart';

/// Decodes audio with a private, silent libmpv instance (the one media_kit
/// already bundles), so no external ffmpeg is needed. mpv's `pcm` audio
/// output writes a WAV file, and `untimed` makes it run as fast as it can
/// decode instead of in real time.
class MpvAudioPcmSource implements AudioPcmSource {
  static int _seq = 0;

  @override
  Future<Duration> probeDuration(String path) async {
    final player = Player();
    try {
      final np = player.platform as NativePlayer;
      await np.setProperty('ao', 'null');
      await np.setProperty('vid', 'no');
      final duration = player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 20));
      await player.open(Media(path), play: false);
      return await duration;
    } finally {
      await player.dispose();
    }
  }

  @override
  Future<Int16List> decode(String path, Duration start, Duration length) async {
    final out = File(
        '${Directory.systemTemp.path}/jp_pcm_${pid}_${_seq++}.wav');
    final player = Player();
    try {
      final np = player.platform as NativePlayer;
      final props = {
        'ao': 'pcm',
        'ao-pcm-file': out.path,
        'ao-pcm-waveheader': 'yes',
        'untimed': 'yes',
        'vid': 'no',
        'sid': 'no',
        'audio-channels': 'mono',
        'audio-samplerate': '$kFingerprintSampleRate',
        'audio-format': 's16',
        'start': _seconds(start),
        'length': _seconds(length),
        'keep-open': 'no',
      };
      for (final e in props.entries) {
        await np.setProperty(e.key, e.value);
      }
      final done = player.stream.completed
          .firstWhere((c) => c)
          .timeout(const Duration(minutes: 3));
      await player.open(Media(path), play: true);
      await done;
    } finally {
      // Disposing closes the audio output, which finalizes the WAV file.
      await player.dispose();
    }
    try {
      return _readWav(await out.readAsBytes());
    } finally {
      if (out.existsSync()) out.deleteSync();
    }
  }

  static String _seconds(Duration d) =>
      (d.inMicroseconds / 1000000).toStringAsFixed(3);

  /// Extracts the samples of the `data` chunk of a 16-bit PCM WAV file.
  static Int16List _readWav(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    var i = 12; // after "RIFF" <size> "WAVE"
    while (i + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes, i, i + 4);
      var size = view.getUint32(i + 4, Endian.little);
      final body = i + 8;
      if (id == 'data') {
        // mpv may leave the size unset if it was killed; use the rest.
        if (size == 0 || body + size > bytes.length) {
          size = bytes.length - body;
        }
        final samples = Int16List(size ~/ 2);
        for (var k = 0; k < samples.length; k++) {
          samples[k] = view.getInt16(body + k * 2, Endian.little);
        }
        return samples;
      }
      i = body + size + (size & 1);
    }
    return Int16List(0);
  }
}
