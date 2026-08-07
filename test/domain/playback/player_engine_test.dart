import 'package:flutter_test/flutter_test.dart';
import 'package:jump_player/domain/playback/audio_track.dart';
import 'package:jump_player/domain/playback/player_engine.dart';

void main() {
  group('FakePlayerEngine', () {
    test('open records the opened path', () async {
      final engine = FakePlayerEngine();
      await engine.open('/movies/ep01.mkv');
      expect(engine.openedPath, '/movies/ep01.mkv');
    });

    test('play and pause emit on playingStream', () async {
      final engine = FakePlayerEngine();
      final emitted = <bool>[];
      final sub = engine.playingStream.listen(emitted.add);
      await engine.play();
      await engine.pause();
      await Future<void>.delayed(Duration.zero);
      expect(emitted, [true, false]);
      await sub.cancel();
    });

    test('seek pushes position onto positionStream', () async {
      final engine = FakePlayerEngine();
      final emitted = <Duration>[];
      final sub = engine.positionStream.listen(emitted.add);
      await engine.seek(const Duration(seconds: 42));
      await Future<void>.delayed(Duration.zero);
      expect(emitted, [const Duration(seconds: 42)]);
      await sub.cancel();
    });

    test('emitCompleted pushes onto completedStream', () async {
      final engine = FakePlayerEngine();
      final emitted = <bool>[];
      final sub = engine.completedStream.listen(emitted.add);
      engine.emitCompleted();
      await Future<void>.delayed(Duration.zero);
      expect(emitted, [true]);
      await sub.cancel();
    });

    test('FakePlayerEngine emitDuration pushes onto durationStream', () async {
      final e = FakePlayerEngine();
      addTearDown(e.dispose);
      final f = expectLater(e.durationStream, emits(const Duration(minutes: 24)));
      e.emitDuration(const Duration(minutes: 24));
      await f;
    });

    test('FakePlayerEngine records seekedTo', () async {
      final e = FakePlayerEngine();
      addTearDown(e.dispose);
      await e.seek(const Duration(seconds: 90));
      expect(e.seekedTo, const Duration(seconds: 90));
    });

    test('FakePlayerEngine records setVolume calls', () async {
      final e = FakePlayerEngine();
      addTearDown(e.dispose);
      await e.setVolume(0);
      expect(e.volume, 0);
      await e.setVolume(100);
      expect(e.volume, 100);
    });

    test('emitAudioTracks pushes onto audioTracksStream', () async {
      final e = FakePlayerEngine();
      addTearDown(e.dispose);
      const tracks = [
        AudioTrackInfo(id: '1', title: '中文'),
        AudioTrackInfo(id: '2', title: 'English'),
      ];
      final f = expectLater(e.audioTracksStream, emits(tracks));
      e.emitAudioTracks(tracks);
      await f;
    });

    test('setAudioTrack records the call and emits on currentAudioTrackStream',
        () async {
      final e = FakePlayerEngine();
      addTearDown(e.dispose);
      const track = AudioTrackInfo(id: '2', title: 'English');
      final f = expectLater(e.currentAudioTrackStream, emits(track));
      await e.setAudioTrack(track);
      expect(e.audioTrackSet, track);
      await f;
    });
  });

  group('AudioTrackInfo', () {
    test('equality is based on id only', () {
      const a = AudioTrackInfo(id: '1', title: '中文');
      const b = AudioTrackInfo(id: '1', title: 'Chinese');
      const c = AudioTrackInfo(id: '2', title: '中文');
      expect(a, b);
      expect(a, isNot(c));
    });
  });
}
