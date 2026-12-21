/// A stretch of one episode to skip during playback (an OP, an insert song,
/// an ED, ...), in milliseconds.
class SkipSegment {
  const SkipSegment(this.startMs, this.endMs, {this.auto = false});

  final int startMs;
  final int endMs;

  /// Found by automatic detection (may be replaced by a later detection),
  /// as opposed to marked or adjusted by hand (never overwritten).
  final bool auto;

  Duration get start => Duration(milliseconds: startMs);
  Duration get end => Duration(milliseconds: endMs);
  int get lengthMs => endMs - startMs;

  bool overlaps(SkipSegment o) => startMs < o.endMs && o.startMs < endMs;

  List<int> toJson() => [startMs, endMs, if (auto) 1];

  factory SkipSegment.fromJson(List<dynamic> json) => SkipSegment(
        (json[0] as num).toInt(),
        (json[1] as num).toInt(),
        auto: json.length > 2 && json[2] == 1,
      );

  @override
  bool operator ==(Object other) =>
      other is SkipSegment && other.startMs == startMs && other.endMs == endMs;

  @override
  int get hashCode => Object.hash(startMs, endMs);

  @override
  String toString() => 'SkipSegment($startMs-$endMs${auto ? ', auto' : ''})';
}
