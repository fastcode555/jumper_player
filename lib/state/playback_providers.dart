import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:jump_player/domain/playback/audio_track.dart';
import 'package:jump_player/domain/playback/player_engine.dart';
import 'package:jump_player/infra/playback/media_kit_player_engine.dart';

final playerEngineProvider = Provider<PlayerEngine>((ref) {
  throw UnimplementedError(
    'playerEngineProvider must be overridden at app startup',
  );
});

final isPlayingProvider = StreamProvider<bool>((ref) {
  return ref.watch(playerEngineProvider).playingStream;
});

final positionProvider = StreamProvider<Duration>((ref) {
  return ref.watch(playerEngineProvider).positionStream;
});

final durationProvider = StreamProvider<Duration>((ref) {
  return ref.watch(playerEngineProvider).durationStream;
});

final videoControllerProvider = Provider<VideoController?>((ref) {
  final engine = ref.watch(playerEngineProvider);
  return engine is MediaKitPlayerEngine ? engine.videoController : null;
});

final audioTracksProvider = StreamProvider<List<AudioTrackInfo>>((ref) {
  return ref.watch(playerEngineProvider).audioTracksStream;
});

final currentAudioTrackProvider = StreamProvider<AudioTrackInfo>((ref) {
  return ref.watch(playerEngineProvider).currentAudioTrackStream;
});

/// Playback speeds offered in the control bar's speed menu.
const playbackRates = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

/// Current playback speed. mpv keeps its speed across `open()`, so this
/// stays in sync when switching episodes without re-applying it.
final playbackRateProvider = StateProvider<double>((ref) => 1.0);
