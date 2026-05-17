import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import '../models/bible_book.dart';
import '../models/bible_translation.dart';
import '../models/bible_verse.dart';

/// Provides access to bundled Bible translation SQLite databases.
///
/// Each translation's DB is opened lazily on first access and kept open
/// for the lifetime of the service. On first run, the asset is copied to
/// the app's documents directory (SQLite requires a writable path).
class BibleDatabaseService {
  final Map<BibleTranslation, Database> _dbs = {};

  static const Map<BibleTranslation, String> _assetPaths = {
    BibleTranslation.kjv: 'assets/data/KJV.db',
    BibleTranslation.bsb: 'assets/data/BSB.db',
  };

  static const Map<BibleTranslation, String> _tablePrefix = {
    BibleTranslation.kjv: 'KJV',
    BibleTranslation.bsb: 'BSB',
  };

  /// kBibleBooks name → DB name (e.g. "1 Samuel" → "I Samuel").
  static const Map<String, String> _bookNameMap = {
    '1 Samuel': 'I Samuel',
    '2 Samuel': 'II Samuel',
    '1 Kings': 'I Kings',
    '2 Kings': 'II Kings',
    '1 Chronicles': 'I Chronicles',
    '2 Chronicles': 'II Chronicles',
    '1 Corinthians': 'I Corinthians',
    '2 Corinthians': 'II Corinthians',
    '1 Thessalonians': 'I Thessalonians',
    '2 Thessalonians': 'II Thessalonians',
    '1 Timothy': 'I Timothy',
    '2 Timothy': 'II Timothy',
    '1 Peter': 'I Peter',
    '2 Peter': 'II Peter',
    '1 John': 'I John',
    '2 John': 'II John',
    '3 John': 'III John',
    'Psalm': 'Psalms',
    'Revelation': 'Revelation of John',
  };

  String _toDbName(String kName) => _bookNameMap[kName] ?? kName;

  // ── Single-book range query ────────────────────────────────────────────────

  /// Returns all verses for [book] chapter [chapter] through [chapterEnd].
  /// [book] uses kBibleBooks format ("1 Samuel", "Psalm", "Revelation").
  /// If [chapterEnd] is null, returns a single chapter.
  Future<List<BibleVerse>> getChapter(
    BibleTranslation translation,
    String book,
    int chapter, {
    int? chapterEnd,
  }) async {
    final db = await _openDb(translation);
    final prefix = _tablePrefix[translation]!;
    final dbBook = _toDbName(book);
    final end = chapterEnd ?? chapter;

    final rows = await db.rawQuery(
      'SELECT b.name as book_name, v.chapter, v.verse, v.text '
      'FROM ${prefix}_verses v '
      'JOIN ${prefix}_books b ON v.book_id = b.id '
      'WHERE b.name = ? AND v.chapter BETWEEN ? AND ? '
      'ORDER BY v.chapter, v.verse',
      [dbBook, chapter, end],
    );

    return rows.map((r) => BibleVerse(
          book: book, // use kBibleBooks name, not DB name
          chapter: r['chapter'] as int,
          verse: r['verse'] as int,
          text: r['text'] as String,
        )).toList();
  }

  // ── Cross-book range query ─────────────────────────────────────────────────

  /// Loads a buffer of chapters centred on [book]/[chapter], crossing book
  /// boundaries as needed. Returns verses in canonical order.
  ///
  /// [before] and [after] are chapter counts to load on each side.
  Future<List<BibleVerse>> getChapterRange(
    BibleTranslation translation,
    String book,
    int chapter, {
    int before = 3,
    int after = 3,
  }) async {
    final segments = _buildSegments(book, chapter, before: before, after: after);
    final results = <BibleVerse>[];
    for (final seg in segments) {
      final verses = await getChapter(
        translation,
        seg.book,
        seg.startChapter,
        chapterEnd: seg.endChapter,
      );
      results.addAll(verses);
    }
    return results;
  }

  /// Loads exactly one chapter before [book]/[chapter], crossing book
  /// boundaries. Returns empty list if already at Genesis 1.
  Future<List<BibleVerse>> getPrevChapter(
    BibleTranslation translation,
    String book,
    int chapter,
  ) async {
    final prev = prevChapter(book, chapter);
    if (prev == null) return [];
    return getChapter(translation, prev.book, prev.chapter);
  }

  /// Loads exactly one chapter after [book]/[chapter], crossing book
  /// boundaries. Returns empty list if already at Revelation 22.
  Future<List<BibleVerse>> getNextChapter(
    BibleTranslation translation,
    String book,
    int chapter,
  ) async {
    final next = nextChapter(book, chapter);
    if (next == null) return [];
    return getChapter(translation, next.book, next.chapter);
  }

  // ── Navigation helpers (public so PassageScreen can use them) ─────────────

  /// Returns the chapter after [book]/[chapter], or null at the end of Revelation.
  static ({String book, int chapter})? nextChapter(String book, int chapter) {
    final idx = kBibleBooks.indexWhere((b) => b.name == book);
    if (idx < 0) return null;
    final bookObj = kBibleBooks[idx];
    if (chapter < bookObj.chapters) return (book: book, chapter: chapter + 1);
    if (idx >= kBibleBooks.length - 1) return null;
    return (book: kBibleBooks[idx + 1].name, chapter: 1);
  }

  /// Returns the chapter before [book]/[chapter], or null at the start of Genesis.
  static ({String book, int chapter})? prevChapter(String book, int chapter) {
    if (chapter > 1) return (book: book, chapter: chapter - 1);
    final idx = kBibleBooks.indexWhere((b) => b.name == book);
    if (idx <= 0) return null;
    final prevBook = kBibleBooks[idx - 1];
    return (book: prevBook.name, chapter: prevBook.chapters);
  }

  // ── Internals ──────────────────────────────────────────────────────────────

  /// Builds a minimal list of per-book chapter ranges covering the requested buffer.
  List<_ChapterSegment> _buildSegments(
    String anchorBook,
    int anchorChapter, {
    required int before,
    required int after,
  }) {
    final segments = <_ChapterSegment>[];

    // Walk backwards to collect head chapters
    final headChapters = <({String book, int chapter})>[];
    var cur = (book: anchorBook, chapter: anchorChapter);
    for (var i = 0; i < before; i++) {
      final prev = prevChapter(cur.book, cur.chapter);
      if (prev == null) break;
      headChapters.add(prev);
      cur = prev;
    }

    // Walk forwards to collect tail chapters (include anchor)
    final tailChapters = <({String book, int chapter})>[];
    cur = (book: anchorBook, chapter: anchorChapter);
    for (var i = 0; i <= after; i++) {
      tailChapters.add(cur);
      final next = nextChapter(cur.book, cur.chapter);
      if (next == null) break;
      cur = next;
    }

    // Combine in order
    final all = [...headChapters.reversed, ...tailChapters];

    // Group consecutive chapters within the same book into single range queries
    String? lastBook;
    int? startCh;
    int? endCh;
    for (final ch in all) {
      if (lastBook == null || ch.book != lastBook) {
        if (lastBook != null) {
          segments.add(_ChapterSegment(lastBook, startCh!, endCh!));
        }
        lastBook = ch.book;
        startCh = ch.chapter;
        endCh = ch.chapter;
      } else {
        endCh = ch.chapter;
      }
    }
    if (lastBook != null) {
      segments.add(_ChapterSegment(lastBook, startCh!, endCh!));
    }
    return segments;
  }

  Future<Database> _openDb(BibleTranslation translation) async {
    if (_dbs.containsKey(translation)) return _dbs[translation]!;

    final assetPath = _assetPaths[translation]!;
    final fileName = assetPath.split('/').last;
    final docsDir = await getApplicationDocumentsDirectory();
    final dbPath = p.join(docsDir.path, fileName);

    if (!File(dbPath).existsSync()) {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List();
      await File(dbPath).writeAsBytes(bytes, flush: true);
    }

    final db = await openDatabase(dbPath, readOnly: true);
    _dbs[translation] = db;
    return db;
  }
}

class _ChapterSegment {
  final String book;
  final int startChapter;
  final int endChapter;
  const _ChapterSegment(this.book, this.startChapter, this.endChapter);
}
