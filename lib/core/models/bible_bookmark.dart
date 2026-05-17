/// A saved reading position — one of 5 colored bookmark slots.
///
/// [absoluteBookIndex] is 0–65 into kBibleBooks, stable across testament switches.
/// [chapter] and [verse] are 1-based.
class BibleBookmark {
  final int absoluteBookIndex;
  final int chapter;
  final int verse;

  const BibleBookmark({
    required this.absoluteBookIndex,
    required this.chapter,
    required this.verse,
  });

  String encode() => '$absoluteBookIndex:$chapter:$verse';

  static BibleBookmark? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    final parts = s.split(':');
    if (parts.length != 3) return null;
    final idx = int.tryParse(parts[0]);
    final ch = int.tryParse(parts[1]);
    final v = int.tryParse(parts[2]);
    if (idx == null || ch == null || v == null) return null;
    return BibleBookmark(absoluteBookIndex: idx, chapter: ch, verse: v);
  }
}
