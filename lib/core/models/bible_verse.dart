/// A single verse of Scripture returned from a local Bible database.
///
/// [book] uses kBibleBooks-format names (e.g. "1 Samuel", "Psalm", "Revelation"),
/// not the SQLite DB names ("I Samuel", "Psalms", "Revelation of John").
class BibleVerse {
  final String book;
  final int chapter;
  final int verse;
  final String text;

  const BibleVerse({
    required this.book,
    required this.chapter,
    required this.verse,
    required this.text,
  });
}
