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
