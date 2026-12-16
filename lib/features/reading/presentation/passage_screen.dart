import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/bible_book.dart';
import '../../../core/models/bible_bookmark.dart';
import '../../../core/models/bible_verse.dart';
import '../../../core/models/reading_plan.dart';
import '../../../core/models/bible_translation.dart';
import '../../../core/providers/bookmarks_provider.dart';
import '../../../core/providers/journal_providers.dart';
import '../../../core/providers/reading_providers.dart';
import '../../../core/providers/translation_provider.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/providers/tts_provider.dart';
import '../../../core/services/bible_database_service.dart';
import '../../../core/services/tts_service.dart' show TtsVoice;
import 'bookmark_painter.dart';
import 'bookmark_strip.dart';

// ── Passage screen ────────────────────────────────────────────────────────────

class PassageScreen extends ConsumerStatefulWidget {
  final BibleReference reference;
  final BibleTranslation translation;

  /// When false, only the chapters in [reference] are shown — no infinite scroll.
  /// Set to false for reading-plan passages; true (default) for free browsing.
  final bool freeScroll;

  const PassageScreen({
    super.key,
    required this.reference,
    required this.translation,
    this.freeScroll = true,
  });

  @override
  ConsumerState<PassageScreen> createState() => _PassageScreenState();
}

class _PassageScreenState extends ConsumerState<PassageScreen> {
  // Two-sliver buffer driven by CustomScrollView center key.
  //
  // _forwardEntries: anchor chapter onward — normal canonical order.
  // _backwardEntries: chapters before anchor — stored in REVERSE canonical
  //   order so index 0 is the item closest to the center sliver. This matches
  //   Flutter's backward-sliver contract: item 0 is laid out immediately above
  //   the center, higher indices extend further upward. When _loadHead() appends
  //   new (reversed) entries, the content grows upward with zero scroll-offset
  //   correction required.
  List<_ListItem> _forwardEntries = [];
  List<_ListItem> _backwardEntries = [];

  // Flat verse list in canonical Bible order — kept in sync for TTS + clip.
  List<BibleVerse> _verses = [];

  String _headBook = '';
  int _headChapter = 0;
  String _tailBook = '';
  int _tailChapter = 0;

  bool _loadingHead = false;
  bool _loadingTail = false;
  bool _initialLoading = true;
  String? _error;

  // Current visible position — drives AppBar title + BookmarkStrip
  late String _visibleBook;
  late int _visibleChapter;
  int _visibleVerse = 1;

  // Clip selection — null means nothing selected
  ({String book, int chapter, int verse})? _anchor;
  ({String book, int chapter, int verse})? _end;

  // TTS
  bool _readAloudActive = false;
  late TtsNotifier _ttsNotifier;
  List<BibleVerse>? _ttsSnapshot;
  // True once the user drags the page while playback is paused.
  bool _scrolledWhilePaused = false;

  late final ScrollController _scrollController;

  // Center key: the forward SliverPadding is the CustomScrollView center.
  // Slivers before it grow upward; slivers at/after it grow downward.
  final GlobalKey _centerSliverKey = GlobalKey();

  // GlobalKey per chapter heading — used for AppBar title + bookmark jump
  final Map<String, GlobalKey> _chapterHeadingKeys = {};

  // GlobalKey per verse — used to track the topmost visible verse for bookmarks
  final Map<String, GlobalKey> _verseKeys = {};

  @override
  void initState() {
    super.initState();
    _ttsNotifier = ref.read(ttsProvider.notifier);
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
    _visibleBook = widget.reference.book;
    _visibleChapter = widget.reference.chapter;
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialLoad());
  }

  @override
  void dispose() {
    _ttsNotifier.stop();
    _scrollController.dispose();
    super.dispose();
  }

  // ── Buffer management ───────────────────────────────────────────────────────

  Future<void> _initialLoad() async {
    try {
      final service = ref.read(bibleDatabaseServiceProvider);
      final anchorBook = widget.reference.book;
      final anchorChapter = widget.reference.chapter;

      if (!widget.freeScroll) {
        // Bounded mode: load exactly the referenced chapters, nothing beyond.
        final endChapter = widget.reference.chapterEnd ?? anchorChapter;
        final chapterVerses = await Future.wait([
          for (var ch = anchorChapter; ch <= endChapter; ch++)
            service.getChapter(widget.translation, anchorBook, ch),
        ]);
        if (!mounted) return;
        final allVerses = chapterVerses.expand((v) => v).toList();
        setState(() {
          _forwardEntries = _buildEntries(allVerses);
          _backwardEntries = [];
          _verses = allVerses;
          _headBook = anchorBook;
          _headChapter = anchorChapter;
          _tailBook = anchorBook;
          _tailChapter = endChapter;
          _initialLoading = false;
        });
        final targetVerse = widget.reference.verse;
        if (targetVerse != null && targetVerse > 1) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _scrollToVerse(anchorBook, anchorChapter, targetVerse),
          );
        }
        return;
      }

      final prev = BibleDatabaseService.prevChapter(anchorBook, anchorChapter);

      // Fetch anchor + one chapter behind in parallel so backward scrolling
      // has buffer before the 1200px trigger fires.
      final results = await Future.wait([
        service.getChapter(widget.translation, anchorBook, anchorChapter),
        if (prev != null)
          service.getChapter(widget.translation, prev.book, prev.chapter),
      ]);
      if (!mounted) return;

      final anchorVerses = results[0];
      final prevVerses = prev != null ? results[1] : <BibleVerse>[];

      setState(() {
        _forwardEntries = _buildEntries(anchorVerses);
        _backwardEntries = _buildEntries(prevVerses).reversed.toList();
        _verses = [...prevVerses, ...anchorVerses];
        _headBook = prev?.book ?? anchorBook;
        _headChapter = prev?.chapter ?? anchorChapter;
        _tailBook = anchorBook;
        _tailChapter = anchorChapter;
        _initialLoading = false;
      });
      final targetVerse = widget.reference.verse;
      if (targetVerse != null && targetVerse > 1) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollToVerse(anchorBook, anchorChapter, targetVerse),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _initialLoading = false;
      });
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    // userScrollDirection is idle for our own auto-scroll, so only a finger counts.
    if (ref.read(ttsProvider).status == TtsStatus.paused &&
        _scrollController.position.userScrollDirection != ScrollDirection.idle) {
      _scrolledWhilePaused = true;
    }
    if (!widget.freeScroll) {
      _updateVisibleVerse();
      return;
    }
    final pos = _scrollController.position;
    // minScrollExtent is negative (= negative total height of backward sliver).
    // pos.pixels - pos.minScrollExtent is the distance from the backward edge.
    if (pos.pixels - pos.minScrollExtent < 1200 && !_loadingHead) {
      _loadHead();
    }
    if (pos.maxScrollExtent - pos.pixels < 1200 && !_loadingTail) _loadTail();
    _updateVisibleVerse();
  }

  void _updateVisibleVerse() {
    // Measure from the real top of the text area. A chapter heading carries
    // 24px of top padding, so a chapter that has just reached the top counts
    // as current once its heading is within 40px of it. With a tighter line
    // the chapter above was reported instead (saved position one chapter off).
    final viewBox = _scrollViewKey.currentContext?.findRenderObject();
    final contentTop = viewBox is RenderBox && viewBox.attached
        ? viewBox.localToGlobal(Offset.zero).dy + 40
        : MediaQuery.of(context).padding.top + kToolbarHeight + 80.0;

    // Find the chapter heading closest to (but not past) the top of content.
    String? newBook;
    int? newChapter;
    double bestY = double.negativeInfinity;

    for (final kv in _chapterHeadingKeys.entries) {
      final ctx = kv.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      if (y <= contentTop && y > bestY) {
        bestY = y;
        // Key format: "$book.$chapter" — book names never contain '.'
        final dot = kv.key.lastIndexOf('.');
        newBook = kv.key.substring(0, dot);
        newChapter = int.tryParse(kv.key.substring(dot + 1));
      }
    }

    final effectiveBook = newBook ?? _visibleBook;
    final effectiveChapter = newChapter ?? _visibleChapter;

    // Within that chapter, find the verse closest to (but not past) content top.
    int? newVerse;
    double bestVerseY = double.negativeInfinity;
    final prefix = '$effectiveBook.$effectiveChapter.';
    for (final kv in _verseKeys.entries) {
      if (!kv.key.startsWith(prefix)) continue;
      final ctx = kv.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      if (y <= contentTop && y > bestVerseY) {
        bestVerseY = y;
        newVerse = int.tryParse(kv.key.substring(prefix.length));
      }
    }

    final effectiveVerse = newVerse ?? 1;

    if (effectiveBook != _visibleBook ||
        effectiveChapter != _visibleChapter ||
        effectiveVerse != _visibleVerse) {
      setState(() {
        _visibleBook = effectiveBook;
        _visibleChapter = effectiveChapter;
        _visibleVerse = effectiveVerse;
      });
      // Open Bible only (not the daily plan): remember where we are.
      final bookIdx = kBibleBooks.indexWhere((b) => b.name == effectiveBook);
      if (widget.freeScroll && bookIdx >= 0 && effectiveChapter > 0) {
        saveLastBrowse(BibleBookmark(
          absoluteBookIndex: bookIdx,
          chapter: effectiveChapter,
          verse: effectiveVerse,
        ));
      }
    }
  }

  Future<void> _loadHead() async {
    if (_loadingHead) return;
    final prev = BibleDatabaseService.prevChapter(_headBook, _headChapter);
    if (prev == null) return;
    setState(() => _loadingHead = true);
    try {
      final service = ref.read(bibleDatabaseServiceProvider);
      final newVerses =
          await service.getChapter(widget.translation, prev.book, prev.chapter);
      if (!mounted) return;
      // Reversed entries appended to _backwardEntries extend the backward sliver
      // upward. Flutter handles the layout; no scroll-offset correction needed.
      setState(() {
        _backwardEntries = [
          ..._backwardEntries,
          ..._buildEntries(newVerses).reversed,
        ];
        _verses = [...newVerses, ..._verses];
        _headBook = prev.book;
        _headChapter = prev.chapter;
        _loadingHead = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingHead = false);
    }
  }

  Future<void> _loadTail() async {
    if (_loadingTail) return;
    final next = BibleDatabaseService.nextChapter(_tailBook, _tailChapter);
    if (next == null) return;
    setState(() => _loadingTail = true);
    try {
      final service = ref.read(bibleDatabaseServiceProvider);
      final newVerses =
          await service.getChapter(widget.translation, next.book, next.chapter);
      if (!mounted) return;
      setState(() {
        _forwardEntries = [..._forwardEntries, ..._buildEntries(newVerses)];
        _verses = [..._verses, ...newVerses];
        _tailBook = next.book;
        _tailChapter = next.chapter;
        _loadingTail = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingTail = false);
    }
  }

  List<_ListItem> _buildEntries(List<BibleVerse> verses) {
    final entries = <_ListItem>[];
    String? lastBook;
    int? lastChapter;
    for (final v in verses) {
      if (v.book != lastBook || v.chapter != lastChapter) {
        entries.add(_ChapterHeadingItem(
          '${v.book} ${v.chapter}',
          book: v.book,
          chapter: v.chapter,
        ));
        lastBook = v.book;
        lastChapter = v.chapter;
      }
      entries.add(_VerseItem(v));
    }
    return entries;
  }

  // ── Selection ───────────────────────────────────────────────────────────────

  static int _absKey(String book, int chapter, int verse) {
    final idx = kBibleBooks.indexWhere((b) => b.name == book);
    return idx * 100000 + chapter * 1000 + verse;
  }

  bool _isSelected(String book, int chapter, int verse) {
    if (_anchor == null) return false;
    final a = _absKey(_anchor!.book, _anchor!.chapter, _anchor!.verse);
    final e = _end != null
        ? _absKey(_end!.book, _end!.chapter, _end!.verse)
        : a;
    final k = _absKey(book, chapter, verse);
    final lo = a < e ? a : e;
    final hi = a > e ? a : e;
    return k >= lo && k <= hi;
  }

  int get _selectedCount => _anchor == null
      ? 0
      : _verses
          .where((v) => _isSelected(v.book, v.chapter, v.verse))
          .length;

  void _onVerseNumberTap(String book, int chapter, int verse) {
    if (_readAloudActive && ref.read(ttsProvider).status != TtsStatus.idle) {
      _seekToVerse(book, chapter, verse);
      return;
    }
    setState(() {
      if (_anchor == null) {
        _anchor = (book: book, chapter: chapter, verse: verse);
        _end = null;
      } else if (book == _anchor!.book &&
          chapter == _anchor!.chapter &&
          verse == _anchor!.verse) {
        _anchor = null;
        _end = null;
      } else {
        _end = (book: book, chapter: chapter, verse: verse);
      }
    });
  }

  void _seekToVerse(String book, int chapter, int verse) {
    final idx = _verses.indexWhere(
      (v) => v.book == book && v.chapter == chapter && v.verse == verse,
    );
    if (idx < 0) return;
    // Tapping the verse being read pauses it; tapping it again resumes.
    final tts = ref.read(ttsProvider);
    final snap = _ttsSnapshot;
    if (tts.status != TtsStatus.idle &&
        snap != null &&
        tts.currentVerseIndex >= 0 &&
        tts.currentVerseIndex < snap.length) {
      final cur = snap[tts.currentVerseIndex];
      if (cur.book == book && cur.chapter == chapter && cur.verse == verse) {
        if (tts.status == TtsStatus.playing) {
          _scrolledWhilePaused = false;
          _ttsNotifier.pause();
        } else {
          _ttsNotifier.resume();
        }
        return;
      }
    }
    _ttsSnapshot = List<BibleVerse>.from(_verses);
    _ttsNotifier.playVerses(_ttsSnapshot!, startIndex: idx);
    setState(() {
      _anchor = null;
      _end = null;
    });
  }

  void _handleClip() {
    if (_anchor == null) return;
    final selected =
        _verses.where((v) => _isSelected(v.book, v.chapter, v.verse)).toList();
    if (selected.isEmpty) return;

    final combinedText = selected.map((v) => v.text).join(' ');
    final firstV = selected.first;
    final lastV = selected.last;
    final String refStr;
    if (firstV.book == lastV.book && firstV.chapter == lastV.chapter) {
      refStr = firstV.verse == lastV.verse
          ? '${firstV.book} ${firstV.chapter}:${firstV.verse}'
          : '${firstV.book} ${firstV.chapter}:${firstV.verse}–${lastV.verse}';
    } else if (firstV.book == lastV.book) {
      refStr =
          '${firstV.book} ${firstV.chapter}:${firstV.verse}–${lastV.chapter}:${lastV.verse}';
    } else {
      refStr =
          '${firstV.book} ${firstV.chapter}:${firstV.verse}–${lastV.book} ${lastV.chapter}:${lastV.verse}';
    }

    final translation = ref.read(selectedTranslationProvider);
    final clipText =
        '❝ $combinedText ❞\n    — $refStr  ${translation.label}';

    ref.read(clipQueueProvider.notifier).enqueue(clipText);
    setState(() {
      _anchor = null;
      _end = null;
    });

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Clipped to journal'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    }
  }

  // ── Bookmark overlay ──────────────────────────────────────────────────────────

  void _showBookmarkOverlay() {
    final bookmarks = ref.read(bookmarksProvider);
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black54,
      builder: (_) => _BookmarkPickerDialog(
        bookmarks: bookmarks,
        onSelect: (slot) {
          Navigator.of(context).pop();
          _jumpToBookmark(slot);
        },
        onAssign: (slot) {
          Navigator.of(context).pop();
          _setBookmark(slot);
        },
      ),
    );
  }

  void _scrollToVerse(String book, int chapter, int verse,
      [int retries = 3, double alignment = 0.0]) {
    if (!mounted || retries <= 0) return;
    final key = _verseKeys['$book.$chapter.$verse'];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: alignment,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToVerse(book, chapter, verse, retries - 1, alignment),
      );
    }
  }

  /// Called before the page jumps somewhere else (bookmark, new chapter).
  /// Reading stops following the old verse: pause it, and make the next Play
  /// start at whatever is on screen after the jump.
  void _leavePlaybackPlace() {
    final status = ref.read(ttsProvider).status;
    if (status == TtsStatus.idle) return;
    if (status == TtsStatus.playing) _ttsNotifier.pause();
    _scrolledWhilePaused = true;
  }

  void _jumpToBookmark(int slot) {
    final bm = ref.read(bookmarksProvider)[slot];
    if (bm == null) return;
    _leavePlaybackPlace();
    final book = kBibleBooks[bm.absoluteBookIndex].name;

    // Verse key present — scroll directly to the saved verse.
    final verseKey = _verseKeys['$book.${bm.chapter}.${bm.verse}'];
    if (verseKey?.currentContext != null) {
      Scrollable.ensureVisible(
        verseKey!.currentContext!,
        alignment: 0.0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
      return;
    }

    // Chapter in buffer but verse not yet lazily built — scroll to heading,
    // then retry for the verse once layout has run.
    final headingKey = _chapterHeadingKeys['$book.${bm.chapter}'];
    if (headingKey?.currentContext != null) {
      Scrollable.ensureVisible(
        headingKey!.currentContext!,
        alignment: 0.0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
      );
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToVerse(book, bm.chapter, bm.verse),
      );
      return;
    }

    // Chapter not in buffer — reload and scroll to verse after load.
    _loadFromAnchor(book, bm.chapter, targetVerse: bm.verse);
  }

  void _setBookmark(int slot) {
    // Bookmark the verse being read (playing or paused), else a selected verse,
    // else the verse at the top of the screen.
    var book = _visibleBook;
    var chapter = _visibleChapter;
    var verse = _visibleVerse;
    final tts = ref.read(ttsProvider);
    final snap = _ttsSnapshot;
    if (tts.status != TtsStatus.idle &&
        snap != null &&
        tts.currentVerseIndex >= 0 &&
        tts.currentVerseIndex < snap.length) {
      final cur = snap[tts.currentVerseIndex];
      (book, chapter, verse) = (cur.book, cur.chapter, cur.verse);
    } else if (_anchor != null) {
      (book, chapter, verse) = (_anchor!.book, _anchor!.chapter, _anchor!.verse);
    }
    final absoluteIndex = kBibleBooks.indexWhere((b) => b.name == book);
    if (absoluteIndex < 0) return;
    ref.read(bookmarksProvider.notifier).set(
          slot,
          BibleBookmark(
            absoluteBookIndex: absoluteIndex,
            chapter: chapter,
            verse: verse,
          ),
        );
    HapticFeedback.mediumImpact();
  }

  Future<void> _loadFromAnchor(String book, int chapter,
      {int targetVerse = 1}) async {
    _leavePlaybackPlace();
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    setState(() {
      _forwardEntries = [];
      _backwardEntries = [];
      _verses = [];
      _chapterHeadingKeys.clear();
      _verseKeys.clear();
      _headBook = book;
      _headChapter = chapter;
      _tailBook = book;
      _tailChapter = chapter;
      _visibleBook = book;
      _visibleChapter = chapter;
      _visibleVerse = 1;
      _initialLoading = true;
      _error = null;
    });
    try {
      final service = ref.read(bibleDatabaseServiceProvider);
      final verses = await service.getChapter(widget.translation, book, chapter);
      if (!mounted) return;
      setState(() {
        _forwardEntries = _buildEntries(verses);
        _backwardEntries = [];
        _verses = verses;
        _initialLoading = false;
      });
      if (targetVerse > 1) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollToVerse(book, chapter, targetVerse),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _initialLoading = false;
      });
    }
  }

  // ── TTS helpers ─────────────────────────────────────────────────────────────

  final GlobalKey _scrollViewKey = GlobalKey();

  /// Index (in _verses) of the first verse that starts at or below the top of
  /// the text area, i.e. the verse the reader is looking at. A bookmark jump
  /// puts its verse exactly there. (_visibleVerse can't be used: it measures
  /// from a rougher line and picks the verse just above.)
  int _topVisibleVerseIndex() {
    final viewBox = _scrollViewKey.currentContext?.findRenderObject();
    if (viewBox is RenderBox && viewBox.attached) {
      final viewTop = viewBox.localToGlobal(Offset.zero).dy - 4;
      String? bestKey;
      double bestY = double.infinity;
      for (final kv in _verseKeys.entries) {
        final box = kv.value.currentContext?.findRenderObject();
        if (box is! RenderBox || !box.attached) continue;
        final y = box.localToGlobal(Offset.zero).dy;
        if (y >= viewTop && y < bestY) {
          bestY = y;
          bestKey = kv.key;
        }
      }
      if (bestKey != null) {
        final i = _verses.indexWhere(
            (v) => '${v.book}.${v.chapter}.${v.verse}' == bestKey);
        if (i >= 0) return i;
      }
    }
    return _verses.indexWhere((v) =>
        v.book == _visibleBook &&
        v.chapter == _visibleChapter &&
        v.verse == _visibleVerse);
  }

  void _onTtsPlayPause(TtsState tts) {
    final notifier = ref.read(ttsProvider.notifier);
    if (tts.status == TtsStatus.playing) {
      _scrolledWhilePaused = false;
      notifier.pause();
    } else if (tts.status == TtsStatus.paused) {
      if (_scrolledWhilePaused) {
        // User moved elsewhere while paused: start at the verse now at the top.
        _scrolledWhilePaused = false;
        final idx = _topVisibleVerseIndex();
        if (idx >= 0) {
          _ttsSnapshot = List<BibleVerse>.from(_verses);
          notifier.playVerses(_ttsSnapshot!, startIndex: idx);
          return;
        }
      }
      notifier.resume();
    } else {
      // Start at the verse at the top of the screen. _verses also holds the
      // chapter preloaded above it (Luke 24 for John 1), so index 0 is wrong.
      int startIndex = _topVisibleVerseIndex();
      if (startIndex < 0) startIndex = 0;
      if (_anchor != null) {
        final idx = _verses.indexWhere(
          (v) =>
              v.book == _anchor!.book &&
              v.chapter == _anchor!.chapter &&
              v.verse == _anchor!.verse,
        );
        if (idx >= 0) startIndex = idx;
      }
      _ttsSnapshot = List<BibleVerse>.from(_verses);
      notifier.playVerses(_ttsSnapshot!, startIndex: startIndex);
      setState(() {
        _anchor = null;
        _end = null;
      });
    }
  }

  Future<void> _showVoicePicker(TtsState tts) async {
    if (tts.availableVoices.isEmpty) return;
    // Pick up any voice downloaded since the app started.
    await ref.read(ttsProvider.notifier).refreshVoices();
    if (!mounted) return;
    tts = ref.read(ttsProvider);
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _VoicePicker(
        voices: tts.availableVoices,
        selected: tts.selectedVoice,
        onSelect: (voice) {
          ref.read(ttsProvider.notifier).setVoice(voice);
          Navigator.of(context).pop();
        },
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final tts = ref.watch(ttsProvider);
    // Keep the verse being read in view (a quarter down, clear of the bar).
    // ponytail: scrolls on every verse, so a manual scroll mid-playback snaps back.
    ref.listen<TtsState>(ttsProvider, (prev, next) {
      final i = next.currentVerseIndex;
      final snap = _ttsSnapshot;
      if (next.status != TtsStatus.playing ||
          i == prev?.currentVerseIndex ||
          snap == null ||
          i < 0 ||
          i >= snap.length) {
        return;
      }
      final v = snap[i];
      _scrollToVerse(v.book, v.chapter, v.verse, 3, 0.25);
    });
    final showReadAloud = ref.watch(appSettingsProvider).showReadAloud;
    final translation = ref.watch(selectedTranslationProvider);

    final ttsCurrentVerse = (_ttsSnapshot != null &&
            tts.status != TtsStatus.idle &&
            tts.currentVerseIndex >= 0 &&
            tts.currentVerseIndex < _ttsSnapshot!.length)
        ? _ttsSnapshot![tts.currentVerseIndex]
        : null;

    Widget body;
    if (!widget.translation.available) {
      body = _ComingSoon(translation: widget.translation);
    } else if (_initialLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = Center(
        child: Text(
          'Could not load passage.\n$_error',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey),
        ),
      );
    } else {
      body = Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
            child: _buildContent(
                tts, ttsCurrentVerse, showReadAloud, translation),
          ),
          Positioned(
            right: 0,
            // Start just below the Read Aloud pill (8 padding + 42 pill + 6).
            top: showReadAloud ? 56 : 0,
            // End the strip above the Read Aloud bar so its lowest marker
            // is not hidden behind the bar's Voice button.
            bottom: _readAloudActive ? _ttsBarHeight(context) : 0,
            child: BookmarkStrip(
              visibleBook: _visibleBook,
              visibleChapter: _visibleChapter,
              visibleVerse: _visibleVerse,
              onStripTap: _showBookmarkOverlay,
            ),
          ),
        ],
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFFBF8F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFBF8F2),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF2C3A2A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          _visibleChapter > 0
              ? '$_visibleBook $_visibleChapter'
              : widget.reference.display,
          style: const TextStyle(
            color: Color(0xFF2C3A2A),
            fontWeight: FontWeight.w600,
            fontSize: 20,
          ),
        ),
      ),
      body: body,
    );
  }

  Widget _buildContent(TtsState tts, BibleVerse? ttsCurrentVerse,
      bool showReadAloud, BibleTranslation translation) {
    final bottomPad = _readAloudActive ? 200.0 : 32.0;

    Widget buildItem(_ListItem item) {
      if (item is _ChapterHeadingItem) {
        final headingKey = _chapterHeadingKeys.putIfAbsent(
          '${item.book}.${item.chapter}',
          () => GlobalKey(),
        );
        return Padding(
          key: headingKey,
          padding: const EdgeInsets.only(top: 24, bottom: 8),
          child: Text(
            item.text,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF2C3A2A),
              letterSpacing: 0.8,
            ),
          ),
        );
      }
      final verse = (item as _VerseItem).verse;
      final selected = _isSelected(verse.book, verse.chapter, verse.verse);
      final isSpeaking = _readAloudActive &&
          ttsCurrentVerse != null &&
          ttsCurrentVerse.book == verse.book &&
          ttsCurrentVerse.chapter == verse.chapter &&
          ttsCurrentVerse.verse == verse.verse;
      final verseKey = _verseKeys.putIfAbsent(
        '${verse.book}.${verse.chapter}.${verse.verse}',
        () => GlobalKey(),
      );
      return KeyedSubtree(
        key: verseKey,
        child: _VerseRow(
          verse: verse,
          selected: selected,
          isSpeaking: isSpeaking,
          onVerseNumberTap: _onVerseNumberTap,
          onVerseTextTap: _readAloudActive ? _seekToVerse : (_, _, _) {},
        ),
      );
    }

    return Column(
      children: [
        // Translation badge + Read Aloud toggle
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFB85840).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                translation.fullName,
                style: const TextStyle(
                  fontSize: 11,
                  color: Color(0xFFB85840),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (showReadAloud) ...[
              const Spacer(),
              // Large pill toggle: filled when Read Aloud is on.
              Material(
                color: _readAloudActive
                    ? const Color(0xFFB85840)
                    : const Color(0xFFB85840).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(22),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () {
                    final on = !_readAloudActive;
                    setState(() => _readAloudActive = on);
                    if (!on) _ttsNotifier.stop();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 11),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.volume_up_outlined,
                            size: 20,
                            color: _readAloudActive
                                ? Colors.white
                                : const Color(0xFFB85840)),
                        const SizedBox(width: 8),
                        Text(
                          'Read Aloud',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: _readAloudActive
                                ? Colors.white
                                : const Color(0xFFB85840),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),

        Expanded(
          child: Stack(
            children: [
              CustomScrollView(
                key: _scrollViewKey,
                controller: _scrollController,
                center: _centerSliverKey,
                cacheExtent: 2000,
                slivers: [
                  // Backward sliver: chapters before anchor.
                  // Items at index 0 are closest to center; higher indices go
                  // further upward. Appending to this list extends content
                  // upward with no scroll-offset adjustment.
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => buildItem(_backwardEntries[i]),
                      childCount: _backwardEntries.length,
                    ),
                  ),
                  // Forward sliver: anchor chapter onward. This is the center —
                  // scroll offset 0 puts the start of this sliver at the top.
                  SliverPadding(
                    key: _centerSliverKey,
                    padding: EdgeInsets.only(bottom: bottomPad),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => buildItem(_forwardEntries[i]),
                        childCount: _forwardEntries.length,
                      ),
                    ),
                  ),
                ],
              ),

              if (_readAloudActive)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: _TtsBar(
                    tts: tts,
                    onPlayPause: () => _onTtsPlayPause(tts),
                    onRateChange: (v) =>
                        ref.read(ttsProvider.notifier).setRate(v),
                    onVoiceTap: () => _showVoicePicker(tts),
                  ),
                ),

              AnimatedSlide(
                offset: _anchor != null
                    ? Offset.zero
                    : const Offset(0, 0.3),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                child: AnimatedOpacity(
                  opacity: _anchor != null ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: IgnorePointer(
                    ignoring: _anchor == null,
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.only(
                          bottom: _readAloudActive ? 120 : 32,
                        ),
                        child: _ClipPill(
                          verseCount: _selectedCount,
                          onClip: _handleClip,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ── TTS bar ───────────────────────────────────────────────────────────────────

double _ttsBarHeight(BuildContext context) =>
    88 + MediaQuery.of(context).padding.bottom * 0.5;

class _TtsBar extends StatelessWidget {
  final TtsState tts;
  final VoidCallback onPlayPause;
  final ValueChanged<double> onRateChange;
  final VoidCallback onVoiceTap;

  const _TtsBar({
    required this.tts,
    required this.onPlayPause,
    required this.onRateChange,
    required this.onVoiceTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: _ttsBarHeight(context),
      decoration: const BoxDecoration(
        color: Color(0xFFF3EFE6),
        border: Border(top: BorderSide(color: Color(0xFFDDD8CC), width: 1)),
      ),
      padding: EdgeInsets.fromLTRB(
          12, 0, 8, MediaQuery.of(context).padding.bottom * 0.5),
      child: Row(
        children: [
          // Big round button: easy to hit with a thumb.
          IconButton(
            icon: Icon(
              tts.status == TtsStatus.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
              size: 40,
            ),
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xFFB85840),
              foregroundColor: Colors.white,
              fixedSize: const Size(64, 64),
            ),
            tooltip: tts.status == TtsStatus.playing ? 'Pause' : 'Play',
            onPressed: onPlayPause,
          ),
          const SizedBox(width: 8),
          const Text(
            'Speed',
            style: TextStyle(fontSize: 12, color: Color(0xFFB85840)),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                activeTrackColor: const Color(0xFFB85840),
                inactiveTrackColor:
                    const Color(0xFFB85840).withValues(alpha: 0.25),
                thumbColor: const Color(0xFFB85840),
                overlayColor:
                    const Color(0xFFB85840).withValues(alpha: 0.15),
                trackHeight: 2.5,
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Slider(
                value: tts.speechRate,
                min: 0.10,
                max: 0.6,
                onChanged: onRateChange,
              ),
            ),
          ),
          TextButton(
            onPressed: tts.availableVoices.isNotEmpty ? onVoiceTap : null,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFB85840),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.record_voice_over_outlined, size: 17),
                SizedBox(width: 4),
                Text('Voice', style: TextStyle(fontSize: 13)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Voice picker ──────────────────────────────────────────────────────────────

/// Shown when only basic voices are installed: how to get the free better ones.
class _BetterVoicesHint extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final steps = Platform.isMacOS
        ? 'System Settings → Accessibility → Spoken Content → System Voice → '
            'Manage Voices, then download an Enhanced or Premium English voice.'
        : 'Settings → Accessibility → Spoken Content → Voices → English, then '
            'tap a voice marked Enhanced or Premium and download it.';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFB85840).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'Better voices are free and sound far more natural.\n\n$steps\n\n'
        'Then come back here. New voices appear in this list.',
        style: const TextStyle(fontSize: 13, height: 1.35, color: Color(0xFF2C3A2A)),
      ),
    );
  }
}

class _VoicePicker extends StatelessWidget {
  final List<TtsVoice> voices;
  final String? selected;
  final ValueChanged<TtsVoice> onSelect;

  const _VoicePicker({
    required this.voices,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: const Text(
                'Choose Voice',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF2C3A2A),
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          // Quality is only reported on Apple platforms; no hint elsewhere.
          if (voices.any((v) => v.quality.isNotEmpty) &&
              !voices.any((v) => v.isBetter))
            _BetterVoicesHint(),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.45,
            ),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: voices.length,
              itemBuilder: (_, i) {
                final voice = voices[i];
                final isSelected = voice.id == selected;
                return ListTile(
                  title: Text(
                    voice.name,
                    style: TextStyle(
                      fontSize: 15,
                      color: isSelected
                          ? const Color(0xFFB85840)
                          : const Color(0xFF2C3A2A),
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.normal,
                    ),
                  ),
                  subtitle: Text(
                    [
                      if (voice.qualityLabel.isNotEmpty) voice.qualityLabel,
                      voice.locale.replaceAll('_', '-'),
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 12,
                      color: voice.isBetter
                          ? const Color(0xFFB85840)
                          : Colors.grey[600],
                    ),
                  ),
                  trailing: isSelected
                      ? const Icon(Icons.check,
                          color: Color(0xFFB85840), size: 18)
                      : null,
                  onTap: () => onSelect(voice),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

// ── Verse row ─────────────────────────────────────────────────────────────────

class _VerseRow extends StatelessWidget {
  final BibleVerse verse;
  final bool selected;
  final bool isSpeaking;
  final void Function(String book, int chapter, int verse) onVerseNumberTap;
  final void Function(String book, int chapter, int verse) onVerseTextTap;

  const _VerseRow({
    required this.verse,
    required this.selected,
    required this.isSpeaking,
    required this.onVerseNumberTap,
    required this.onVerseTextTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color bg = isSpeaking
        ? const Color(0xFFDCEEFF)
        : selected
            ? const Color(0xFFFFF3C4)
            : Colors.transparent;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      color: bg,
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onVerseNumberTap(verse.book, verse.chapter, verse.verse),
            child: SizedBox(
              width: 24,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${verse.verse}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSpeaking
                        ? const Color(0xFF1A5C9C)
                        : selected
                            ? const Color(0xFF8B6914)
                            : const Color(0xFFB85840),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onVerseTextTap(verse.book, verse.chapter, verse.verse),
              child: Text(
                '${verse.text} ',
                style: const TextStyle(
                  fontSize: 18,
                  color: Color(0xFF2C3A2A),
                  height: 1.8,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Clip pill ─────────────────────────────────────────────────────────────────

class _ClipPill extends StatelessWidget {
  final int verseCount;
  final VoidCallback onClip;

  const _ClipPill({required this.verseCount, required this.onClip});

  @override
  Widget build(BuildContext context) {
    final label = verseCount == 1 ? '1 verse' : '$verseCount verses';
    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(32),
      color: const Color(0xFFB85840),
      child: InkWell(
        onTap: onClip,
        borderRadius: BorderRadius.circular(32),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.content_cut, color: Colors.white, size: 17),
              const SizedBox(width: 10),
              Text(
                '$label  •  Clip to Journal',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── List item types ───────────────────────────────────────────────────────────

sealed class _ListItem {}

class _ChapterHeadingItem extends _ListItem {
  final String text;
  final String book;
  final int chapter;
  _ChapterHeadingItem(this.text, {required this.book, required this.chapter});
}

class _VerseItem extends _ListItem {
  final BibleVerse verse;
  _VerseItem(this.verse);
}

// ── Coming soon ───────────────────────────────────────────────────────────────

class _ComingSoon extends StatelessWidget {
  final BibleTranslation translation;

  const _ComingSoon({required this.translation});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.menu_book_outlined,
            size: 56,
            color: const Color(0xFFB85840).withValues(alpha: 0.4),
          ),
          const SizedBox(height: 28),
          Text(
            '${translation.label} is on its way.',
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w500,
              color: Color(0xFF2C3A2A),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            "We’re building the text library now.\n"
            'Open Logos from the home screen in the meantime.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              height: 1.6,
              color: Colors.grey[600],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Bookmark picker dialog ────────────────────────────────────────────────────

class _BookmarkPickerDialog extends StatelessWidget {
  final List<BibleBookmark?> bookmarks;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onAssign;

  const _BookmarkPickerDialog({
    required this.bookmarks,
    required this.onSelect,
    required this.onAssign,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 36),
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          decoration: BoxDecoration(
            color: const Color(0xFF1E2320),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'BOOKMARKS',
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white54,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Tap to go • Long press to set here',
                style: TextStyle(fontSize: 11, color: Colors.white30),
              ),
              const SizedBox(height: 14),
              ...List.generate(bookmarks.length, (slot) {
                final bm = bookmarks[slot];
                final color = bookmarkColors[slot];
                final isActive = bm != null;
                final label = isActive
                    ? '${kBibleBooks[bm.absoluteBookIndex].name} ${bm.chapter}:${bm.verse}'
                    : '—';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    onTap: isActive
                        ? () { HapticFeedback.selectionClick(); onSelect(slot); }
                        : null,
                    onLongPress: () {
                      HapticFeedback.mediumImpact();
                      onAssign(slot);
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 14),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: isActive ? 0.06 : 0.03),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: color.withValues(alpha: isActive ? 0.45 : 0.2),
                          width: 1.5,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: isActive ? color : color.withValues(alpha: 0.3),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            label,
                            style: TextStyle(
                              fontFamily: 'Georgia',
                              fontSize: 18,
                              color: isActive ? Colors.white : Colors.white38,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}
