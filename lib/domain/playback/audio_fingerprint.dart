import 'dart:math';
import 'dart:typed_data';

/// Audio fed to [fingerprint] must be mono signed 16-bit PCM at this rate.
const int kFingerprintSampleRate = 8000;

/// Analysis window (128 ms) and hop (25 ms). The hop is the time resolution
/// of a match.
const int _window = 1024;
const int _hop = 200;

/// 17 log-spaced bands between these frequencies give 16 bits per frame.
const double _minHz = 300;
const double _maxHz = 2000;
const int _bands = 17;

/// A match is accepted when at most this fraction of fingerprint bits differ.
/// Unrelated audio sits around 0.5.
const double kMaxBitErrorRate = 0.30;

Duration _framesToDuration(int frames) => Duration(
    microseconds: frames * _hop * 1000000 ~/ kFingerprintSampleRate);

/// Haitsma–Kalker style fingerprint: one 16-bit word per 25 ms frame, each
/// bit the sign of the band-energy difference's change over time. Robust to
/// volume changes and re-encoding, so the same song in two episodes yields
/// (almost) the same words.
Uint16List fingerprint(Int16List pcm) {
  final frameCount =
      pcm.length < _window ? 0 : (pcm.length - _window) ~/ _hop + 1;
  if (frameCount < 2) return Uint16List(0);

  final hann = Float64List(_window);
  for (var i = 0; i < _window; i++) {
    hann[i] = 0.5 - 0.5 * cos(2 * pi * i / (_window - 1));
  }
  final binHz = kFingerprintSampleRate / _window;
  final edges = List<int>.generate(_bands + 1, (b) {
    final hz = _minHz * pow(_maxHz / _minHz, b / _bands);
    return (hz / binHz).round();
  });

  final re = Float64List(_window);
  final im = Float64List(_window);
  var prev = Float64List(_bands);
  var cur = Float64List(_bands);
  final out = Uint16List(frameCount - 1);

  for (var f = 0; f < frameCount; f++) {
    final base = f * _hop;
    for (var i = 0; i < _window; i++) {
      re[i] = pcm[base + i] * hann[i];
      im[i] = 0;
    }
    _fft(re, im);
    for (var b = 0; b < _bands; b++) {
      var e = 0.0;
      for (var k = edges[b]; k < edges[b + 1]; k++) {
        e += re[k] * re[k] + im[k] * im[k];
      }
      // Log energy so the bits ignore overall loudness.
      cur[b] = log(e + 1);
    }
    if (f > 0) {
      var word = 0;
      for (var m = 0; m < _bands - 1; m++) {
        final d = (cur[m] - cur[m + 1]) - (prev[m] - prev[m + 1]);
        if (d > 0) word |= 1 << m;
      }
      out[f - 1] = word;
    }
    final t = prev;
    prev = cur;
    cur = t;
  }
  return out;
}

/// In-place iterative radix-2 FFT; length must be a power of two.
void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; j & bit != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * pi / len;
    final wr = cos(ang), wi = sin(ang);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var k = 0; k < len ~/ 2; k++) {
        final a = i + k, b = a + len ~/ 2;
        final xr = re[b] * cr - im[b] * ci;
        final xi = re[b] * ci + im[b] * cr;
        re[b] = re[a] - xr;
        im[b] = im[a] - xi;
        re[a] += xr;
        im[a] += xi;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}

final Uint8List _popcount = () {
  final t = Uint8List(1 << 16);
  for (var i = 1; i < t.length; i++) {
    t[i] = t[i >> 1] + (i & 1);
  }
  return t;
}();

class ClipMatch {
  const ClipMatch(this.offset, this.bitErrorRate);

  /// Where the clip starts, relative to the start of the searched audio.
  final Duration offset;
  final double bitErrorRate;
}

/// Finds where the audio fingerprinted as [clip] occurs inside [target].
/// Returns null when it doesn't (best bit error rate above
/// [kMaxBitErrorRate]) or the clip is too short (< 1 s) to match reliably.
ClipMatch? findClip(Uint16List clip, Uint16List target) {
  final r = clip.length;
  final t = target.length;
  if (r < 40 || t < r) return null;

  // Coarse pass: every offset, but only every [step]-th clip frame.
  const step = 8;
  const keep = 8;
  final bestOffsets = <int>[];
  final bestErrors = <int>[];
  for (var o = 0; o <= t - r; o++) {
    var err = 0;
    for (var k = 0; k < r; k += step) {
      err += _popcount[clip[k] ^ target[o + k]];
    }
    if (bestErrors.length < keep || err < bestErrors.last) {
      var i = bestErrors.length;
      while (i > 0 && bestErrors[i - 1] > err) {
        i--;
      }
      bestErrors.insert(i, err);
      bestOffsets.insert(i, o);
      if (bestErrors.length > keep) {
        bestErrors.removeLast();
        bestOffsets.removeLast();
      }
    }
  }

  // Fine pass: full comparison around each candidate.
  var bestO = -1;
  var bestErr = 1 << 62;
  for (final c in bestOffsets) {
    for (var o = max(0, c - step); o <= min(t - r, c + step); o++) {
      var err = 0;
      for (var k = 0; k < r; k++) {
        err += _popcount[clip[k] ^ target[o + k]];
      }
      if (err < bestErr) {
        bestErr = err;
        bestO = o;
      }
    }
  }
  final ber = bestErr / (r * 16);
  if (bestO < 0 || ber > kMaxBitErrorRate) return null;
  return ClipMatch(_framesToDuration(bestO), ber);
}

/// Duration of one fingerprint frame (the time resolution of a match).
const Duration kFingerprintFrame =
    Duration(microseconds: _hop * 1000000 ~/ kFingerprintSampleRate);

class CommonRun {
  const CommonRun(this.aStart, this.bStart, this.length,
      [this.bitErrorRate = 0, Duration? bLength])
      : bLength = bLength ?? length;

  /// Where the shared audio starts in each input, and how long it lasts in
  /// each ([length] in a, [bLength] in b). The two lengths differ when one
  /// copy has a small cut or insert, e.g. a different release of the show.
  final Duration aStart;
  final Duration bStart;
  final Duration length;
  final Duration bLength;

  /// Fraction of differing fingerprint bits over the run (~0.5 = unrelated).
  final double bitErrorRate;
}

/// Finds the longest stretch of audio that occurs in both [a] and [b]
/// without knowing in advance what it is, e.g. the OP song shared by two
/// episodes of a show, even when it sits at different times in each.
/// Returns null when nothing shared lasts at least [minLength].
CommonRun? findCommonRun(
  Uint16List a,
  Uint16List b, {
  Duration minLength = const Duration(seconds: 20),
}) {
  final frameUs = kFingerprintFrame.inMicroseconds;
  final minFrames = minLength.inMicroseconds ~/ frameUs;
  final la = a.length, lb = b.length;
  if (la < minFrames || lb < minFrames || minFrames < 1) return null;

  // 1) Vote: every word of b that appears in a (exactly or with one bit
  // flipped, to survive re-encoding) at positions i and j votes for the
  // alignment j - i. Shared audio piles its votes onto one alignment; chance
  // collisions spread thinly. Words that repeat a lot (silence, steady
  // tones) carry no position information and are skipped.
  const maxRepeats = 20;
  final positions = <int, List<int>>{};
  for (var i = 0; i < la; i++) {
    (positions[a[i]] ??= <int>[]).add(i);
  }
  final votes = Int32List(la + lb);
  for (var j = 0; j < lb; j++) {
    for (var m = -1; m < 16; m++) {
      final w = m < 0 ? b[j] : b[j] ^ (1 << m);
      final ps = positions[w];
      if (ps == null || ps.length > maxRepeats) continue;
      for (final i in ps) {
        votes[j - i + la - 1]++;
      }
    }
  }

  // Strongest alignments, scoring each with its neighbours (re-encoding can
  // smear a match over adjacent shifts).
  const candidates = 10;
  const separation = 8; // 200 ms: peaks closer than this are one peak
  final top = <int>[];
  final topScore = <int>[];
  for (var k = 0; k < votes.length; k++) {
    final score = votes[k] +
        (k > 0 ? votes[k - 1] : 0) +
        (k + 1 < votes.length ? votes[k + 1] : 0);
    if (score < 3) continue;
    if (topScore.length == candidates && score <= topScore.last) continue;
    // Keep candidates at least a few frames apart.
    final near = top.indexWhere((t) => (t - k).abs() <= separation);
    if (near >= 0) {
      if (score > topScore[near]) {
        top.removeAt(near);
        topScore.removeAt(near);
      } else {
        continue;
      }
    }
    var p = topScore.length;
    while (p > 0 && topScore[p - 1] < score) {
      p--;
    }
    top.insert(p, k);
    topScore.insert(p, score);
    if (top.length > candidates) {
      top.removeLast();
      topScore.removeLast();
    }
  }

  // 2) Extent: along each candidate alignment, mark 2 s windows whose bit
  // error rate stays well below chance (~50 %; re-encoded copies of the same
  // audio measure ~10-30 %), join stretches separated by short gaps (quiet
  // or sustained passages fingerprint poorly), then locate each end
  // precisely as the point where the errors switch between "unrelated" and
  // "shared".
  const window = 80; // 2 s
  const maxWindowErrors = window * 16 * 35 ~/ 100;
  const maxGap = 120; // 3 s
  const edgeSpan = 40; // 1 s on each side of a boundary
  // Shorter stretches are too likely to be coincidence to pick or chain.
  const minPiece = 200; // 5 s
  // Shared regions at one alignment: (start in a, length, mean errors).
  List<(int, int, double)> regionsAt(int shift) {
    // b index = a index + shift
    final i0 = max(0, -shift);
    final i1 = min(la, lb - shift);
    final n = i1 - i0;
    if (n < window) return const [];
    // Silence fingerprints as all-zero words, which "match" at any
    // alignment; score such frames as chance (8 of 16 bits) instead.
    final prefix = Int32List(n + 1);
    for (var k = 0; k < n; k++) {
      final wa = a[i0 + k], wb = b[i0 + k + shift];
      prefix[k + 1] =
          prefix[k] + (wa == 0 || wb == 0 ? 8 : _popcount[wa ^ wb]);
    }
    int errs(int from, int to) =>
        prefix[min(n, max(0, to))] - prefix[min(n, max(0, from))];

    // Covered ranges [start, end) of consecutive good windows, with short
    // gaps bridged.
    final ranges = <List<int>>[];
    for (var k = 0; k + window <= n; k++) {
      if (errs(k, k + window) > maxWindowErrors) continue;
      if (ranges.isNotEmpty && k <= ranges.last[1] + maxGap) {
        ranges.last[1] = k + window;
      } else {
        ranges.add([k, k + window]);
      }
    }

    final out = <(int, int, double)>[];
    for (final r in ranges) {
      final coarseStart = r[0], coarseEnd = r[1];
      // Error level inside the shared part vs. chance (8 of 16 bits).
      final innerLen = coarseEnd - coarseStart - 2 * window;
      final shared = innerLen > 0
          ? errs(coarseStart + window, coarseEnd - window) / innerLen
          : errs(coarseStart, coarseEnd) / (coarseEnd - coarseStart);
      final cut = (8 + shared) / 2;

      // Change point: unrelated before p, shared from p on.
      var s = coarseStart;
      var bestScore = double.negativeInfinity;
      for (var p = max(0, coarseStart - window);
          p <= min(coarseEnd, coarseStart + window);
          p++) {
        final before = min(edgeSpan, p);
        final after = min(edgeSpan, n - p);
        final score = (errs(p - before, p) - cut * before) +
            (cut * after - errs(p, p + after));
        if (score > bestScore) {
          bestScore = score;
          s = p;
        }
      }
      // Change point: shared before q, unrelated from q on.
      var e = coarseEnd;
      bestScore = double.negativeInfinity;
      for (var q = max(s, coarseEnd - window);
          q <= min(n, coarseEnd + window);
          q++) {
        final before = min(edgeSpan, q - s);
        final after = min(edgeSpan, n - q);
        final score = (cut * before - errs(q - before, q)) +
            (errs(q, q + after) - cut * after);
        if (score > bestScore) {
          bestScore = score;
          e = q;
        }
      }
      if (e - s >= minPiece) out.add((i0 + s, e - s, errs(s, e) / (e - s)));
    }
    return out;
  }

  // Neighbouring alignments match almost as well (fingerprint frames
  // overlap), so around each candidate keep the alignment whose longest
  // region has the lowest error rate, with all of its regions.
  const shiftSearch = 6;
  final pieces = <_Piece>[];
  for (final cand in top) {
    List<(int, int, double)>? pick;
    var pickErr = double.infinity;
    var pickShift = 0;
    for (var shift = cand - la + 1 - shiftSearch;
        shift <= cand - la + 1 + shiftSearch;
        shift++) {
      final rs = regionsAt(shift);
      if (rs.isEmpty) continue;
      final longest = rs.reduce((x, y) => y.$2 > x.$2 ? y : x);
      if (longest.$3 < pickErr) {
        pickErr = longest.$3;
        pick = rs;
        pickShift = shift;
      }
    }
    for (final r in pick ?? const <(int, int, double)>[]) {
      if (!pieces.any((p) => p.a == r.$1 && p.shift == pickShift)) {
        pieces.add(_Piece(r.$1, r.$2, pickShift, r.$3));
      }
    }
  }
  if (pieces.isEmpty) return null;

  // 3) Chain: the same song can come out as several pieces at slightly
  // different alignments when one copy has a small cut or insert (another
  // release, a dropped frame). Pieces that follow each other in both a and
  // b, a few seconds apart at most, are one shared stretch; keep the chain
  // covering the most of a.
  // Up to 10 s apart: an OP may carry a few seconds that differ per episode
  // (an episode title card), and a cut between releases blurs nearby audio.
  const maxJoin = 400;
  const maxOverlap = 80; // 2 s, boundaries are fuzzy
  const maxSilentJoin = 1200; // 30 s

  // Whether a[from..to) and the aligned b frames are (almost) all silence.
  bool silentAt(int k, int shift) =>
      k >= 0 && k < la && k + shift >= 0 && k + shift < lb &&
      a[k] == 0 && b[k + shift] == 0;
  bool silentRun(int from, int to, int shift) {
    var silent = 0;
    for (var k = from; k < to; k++) {
      if (silentAt(k, shift)) silent++;
    }
    return to > from && silent >= (to - from) * 0.9;
  }
  pieces.sort((x, y) => x.a.compareTo(y.a));
  final cover = List<int>.filled(pieces.length, 0);
  final prev = List<int>.filled(pieces.length, -1);
  var bestEnd = -1;
  for (var j = 0; j < pieces.length; j++) {
    final pj = pieces[j];
    cover[j] = pj.len;
    for (var i = 0; i < j; i++) {
      final pi = pieces[i];
      final gapA = pj.a - pi.aEnd;
      final gapB = pj.b - pi.bEnd;
      if (gapA < -maxOverlap || gapB < -maxOverlap) continue;
      final near = gapA <= maxJoin && gapB <= maxJoin;
      // A longer gap still joins when it is silence in both (e.g. a pause
      // between a studio logo and the OP).
      final silentGap = pi.shift == pj.shift &&
          gapA <= maxSilentJoin &&
          silentRun(pi.aEnd, pj.a, pi.shift);
      if (!near && !silentGap) continue;
      final c = cover[i] + (pj.aEnd - pi.aEnd);
      if (c > cover[j]) {
        cover[j] = c;
        prev[j] = i;
      }
    }
    if (bestEnd < 0 || cover[j] > cover[bestEnd]) bestEnd = j;
  }
  var first = bestEnd;
  var errSum = 0.0, lenSum = 0;
  for (var k = bestEnd; k >= 0; k = prev[k]) {
    first = k;
    errSum += pieces[k].err * pieces[k].len;
    lenSum += pieces[k].len;
  }
  final head = pieces[first], tail = pieces[bestEnd];
  if (tail.aEnd - head.a < minFrames) return null;

  // Silence right before or after the shared audio in both (black screen
  // around an OP, silence after an ED until the end) is skipped with it.
  // Walk out in 200 ms blocks that are (almost) all silent in both.
  var startA = head.a, endA = tail.aEnd;
  const block = 8;
  while (silentRun(startA - block, startA, head.shift)) {
    startA -= block;
  }
  while (silentRun(endA, endA + block, tail.shift)) {
    endA += block;
  }

  // Word k compares analysis frames k and k+1; take the middle of frame
  // k+1's window as its time. The first/last "shared" words found above are
  // those whose windows are partly in the shared audio, so this lands near
  // the true boundaries; [boundaryInset] then pulls both ends inward.
  int wordUs(int word) =>
      ((word + 1) * _hop + _window ~/ 2) * 1000000 ~/ kFingerprintSampleRate;
  final inset = boundaryInset.inMicroseconds;
  final aStartUs = wordUs(startA) + inset;
  final aEndUs = wordUs(endA - 1) - inset;
  final bStartUs = wordUs(startA + head.shift) + inset;
  final bEndUs = wordUs(endA + tail.shift - 1) - inset;
  return CommonRun(
    Duration(microseconds: aStartUs),
    Duration(microseconds: bStartUs),
    Duration(microseconds: aEndUs - aStartUs),
    errSum / lenSum / 16,
    Duration(microseconds: bEndUs - bStartUs),
  );
}

/// One stretch of shared audio at a single alignment (b = a + shift).
class _Piece {
  const _Piece(this.a, this.len, this.shift, this.err);
  final int a;
  final int len;
  final int shift;
  final double err;
  int get aEnd => a + len;
  int get b => a + shift;
  int get bEnd => aEnd + shift;
}

/// How far [findCommonRun] pulls detected boundaries into the shared audio.
/// Fingerprint frames are 128 ms wide, so frames straddling a boundary are
/// ambiguous; erring inward means a skip may leave a sliver of the OP/ED
/// audible but never cuts into the episode itself.
/// Measured on real re-encoded episodes, raw boundaries land within about
/// ±90 ms (starts up to ~40 ms early), so 50 ms keeps them inside.
const Duration boundaryInset = Duration(milliseconds: 50);
