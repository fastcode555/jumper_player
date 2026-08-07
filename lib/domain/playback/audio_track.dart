class AudioTrackInfo {
  const AudioTrackInfo({required this.id, this.title, this.language});

  final String id;
  final String? title;
  final String? language;

  String get label => title ?? language ?? id;

  @override
  bool operator ==(Object other) => other is AudioTrackInfo && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
