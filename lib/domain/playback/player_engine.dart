import 'dart:async';

import 'package:jump_player/domain/playback/audio_track.dart';

abstract class PlayerEngine {
  Future<void> open(String filePath);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> setAudioTrack(AudioTrackInfo track);
  Future<void> setRate(double rate);
  Stream<Duration> get positionStream;
  Stream<bool> get playingStream;
  Stream<bool> get completedStream;
  Stream<Duration> get durationStream;
  Stream<List<AudioTrackInfo>> get audioTracksStream;
  Stream<AudioTrackInfo> get currentAudioTrackStream;
  Future<void> dispose();
}

class FakePlayerEngine implements PlayerEngine {
  String? openedPath;
  int openCount = 0;
  Duration? seekedTo;
  int seekCount = 0;

  /// When true, `seek` records the call but does NOT move the position stream,
  /// simulating an engine that drops a seek issued before it is ready.
  bool dropSeeks = false;
  double volume = 100;
  AudioTrackInfo? audioTrackSet;
  double rate = 1.0;
  final _position = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _completed = StreamController<bool>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _audioTracks = StreamController<List<AudioTrackInfo>>.broadcast();
  final _currentAudioTrack = StreamController<AudioTrackInfo>.broadcast();

  @override
  Future<void> open(String filePath) async {
    openedPath = filePath;
    openCount++;
  }

  @override
  Future<void> play() async => _playing.add(true);

  @override
  Future<void> pause() async => _playing.add(false);

  @override
  Future<void> seek(Duration position) async {
    seekedTo = position;
    seekCount++;
    if (!dropSeeks) _position.add(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
  }

  @override
  Future<void> setAudioTrack(AudioTrackInfo track) async {
    audioTrackSet = track;
    _currentAudioTrack.add(track);
  }

  @override
  Future<void> setRate(double rate) async {
    this.rate = rate;
  }

  @override
  Stream<Duration> get positionStream => _position.stream;

  @override
  Stream<bool> get playingStream => _playing.stream;

  @override
  Stream<bool> get completedStream => _completed.stream;

  @override
  Stream<Duration> get durationStream => _duration.stream;

  @override
  Stream<List<AudioTrackInfo>> get audioTracksStream => _audioTracks.stream;

  @override
  Stream<AudioTrackInfo> get currentAudioTrackStream =>
      _currentAudioTrack.stream;

  void emitCompleted([bool value = true]) => _completed.add(value);

  void emitDuration(Duration d) => _duration.add(d);

  void emitPosition(Duration p) => _position.add(p);

  void emitAudioTracks(List<AudioTrackInfo> tracks) =>
      _audioTracks.add(tracks);

  void emitCurrentAudioTrack(AudioTrackInfo track) =>
      _currentAudioTrack.add(track);

  @override
  Future<void> dispose() async {
    await _position.close();
    await _playing.close();
    await _completed.close();
    await _duration.close();
    await _audioTracks.close();
    await _currentAudioTrack.close();
  }
}
