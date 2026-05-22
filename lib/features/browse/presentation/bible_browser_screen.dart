import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/bible_book.dart';
import '../../../core/models/bible_bookmark.dart';
import '../../../core/models/bible_translation.dart';
import '../../../core/models/reading_plan.dart';
import '../../../core/providers/bookmarks_provider.dart';
import '../../../core/providers/theme_provider.dart';
import '../../../core/providers/translation_provider.dart';
import '../../reading/presentation/bookmark_painter.dart';
import '../../reading/presentation/passage_screen.dart';

// ---------------------------------------------------------------------------

class BibleBrowserScreen extends ConsumerStatefulWidget {
  const BibleBrowserScreen({super.key});

  @override
  ConsumerState<BibleBrowserScreen> createState() => _BibleBrowserScreenState();
}

class _BibleBrowserScreenState extends ConsumerState<BibleBrowserScreen> {
  BibleTestament _testament = BibleTestament.ot;
  int _bookIndex = 0;
  int _chapterIndex = 0;
  int? _targetVerse;


  List<BibleGroup> get _groups =>
      BibleGroup.values.where((g) => g.testament == _testament).toList();

  List<BibleBook> get _allBooks =>
      kBibleBooks.where((b) => b.group.testament == _testament).toList();

  int get _sectionIndex {
    final currentGroup = _allBooks[_bookIndex].group;
    return _groups.indexOf(currentGroup);
  }

  void _setTestament(BibleTestament t) {
    if (t == _testament) return;
    setState(() {
      _testament = t;
      _bookIndex = 0;
      _chapterIndex = 0;
      _targetVerse = null;
    });
  }

  void _onBookChanged(int i) {
    setState(() {
      _bookIndex = i.clamp(0, _allBooks.length - 1);
      _chapterIndex = 0;
      _targetVerse = null;
    });
  }

  void _onChapterChanged(int i) {
    setState(() {
      _chapterIndex = i.clamp(0, _allBooks[_bookIndex].chapters - 1);
      _targetVerse = null;
    });
  }

  void _onSectionChanged(int i) {
    final targetGroup = _groups[i.clamp(0, _groups.length - 1)];
    final firstBook = _allBooks.indexWhere((b) => b.group == targetGroup);
    if (firstBook != -1 && firstBook != _bookIndex) {
      setState(() {
        _bookIndex = firstBook;
        _chapterIndex = 0;
        _targetVerse = null;
      });
    }
  }

  void _setBookmark(int slot) {
    final absoluteIndex = kBibleBooks.indexOf(_allBooks[_bookIndex]);
    ref.read(bookmarksProvider.notifier).set(
          slot,
          BibleBookmark(
            absoluteBookIndex: absoluteIndex,
            chapter: _chapterIndex + 1,
            verse: 1,
          ),
        );
    HapticFeedback.mediumImpact();
  }

  void _clearBookmark(int slot) {
    ref.read(bookmarksProvider.notifier).clear(slot);
    HapticFeedback.lightImpact();
  }

  Future<void> _confirmClearBookmark(int slot) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear bookmark?'),
        content: const Text('This will remove the saved location.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (confirmed == true) _clearBookmark(slot);
  }

  void _jumpToBookmark(int slot) {
    final bm = ref.read(bookmarksProvider)[slot];
    if (bm == null) return;
    final book = kBibleBooks[bm.absoluteBookIndex];
    final testament = book.group.testament;
    final booksForTestament =
        kBibleBooks.where((b) => b.group.testament == testament).toList();
    setState(() {
      _testament = testament;
      _bookIndex = booksForTestament.indexOf(book);
      _chapterIndex = bm.chapter - 1;
      _targetVerse = bm.verse > 1 ? bm.verse : null;
    });
  }

  void _openPassage() {
    final translation = ref.read(selectedTranslationProvider);
    if (translation.isExternal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select KJV or BSB to browse freely')),
      );
      return;
    }
    final book = _allBooks[_bookIndex];
    final bibleRef = BibleReference(
      book: book.name,
      chapter: _chapterIndex + 1,
      verse: _targetVerse,
      display: '${book.name} ${_chapterIndex + 1}',
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PassageScreen(reference: bibleRef, translation: translation),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(journalThemeProvider);
    final groups = _groups;
    final books = _allBooks;

    return Scaffold(
      backgroundColor: theme.scaffoldFallbackColor,
      appBar: AppBar(
        backgroundColor: const Color(0xFFF0E8D8),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF3D2B1A)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Open Bible',
          style: TextStyle(
            fontFamily: 'Georgia',
            fontSize: 22,
            color: Color(0xFF3D2B1A),
            fontWeight: FontWeight.w500,
          ),
        ),
        centerTitle: true,
      ),
      body: Container(
        decoration: BoxDecoration(
          image: DecorationImage(
            image: AssetImage(theme.bgAsset),
            fit: BoxFit.cover,
          ),
        ),
        child: Container(
          color: const Color(0xFFFAF5EC).withValues(alpha: 0.88),
          child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          children: [
            const SizedBox(height: 8),

            // OT / NT + translation row
            Row(
              children: [
                SegmentedButton<BibleTestament>(
                  segments: const [
                    ButtonSegment(value: BibleTestament.ot, label: Text('OT')),
                    ButtonSegment(value: BibleTestament.nt, label: Text('NT')),
                  ],
                  selected: {_testament},
                  onSelectionChanged: (s) => _setTestament(s.first),
                  style: SegmentedButton.styleFrom(
                    foregroundColor: const Color(0xFF3D2B1A),
                    selectedForegroundColor: Colors.white,
                    selectedBackgroundColor: const Color(0xFFB85840),
                    side: const BorderSide(color: Color(0xFFB85840)),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const Spacer(),
                const _BrowserTranslationSelector(),
              ],
            ),

            const SizedBox(height: 20),

            _PickerRow(
              label: 'BOOK',
              value: books[_bookIndex].name,
              count: books.length,
              index: _bookIndex,
              onChanged: _onBookChanged,
            ),

            const SizedBox(height: 16),

            _PickerRow(
              label: 'CHAPTER',
              value: '${_chapterIndex + 1}',
              count: books[_bookIndex].chapters,
              index: _chapterIndex,
              onChanged: _onChapterChanged,
            ),

            const SizedBox(height: 16),

            _PickerRow(
              label: 'SECTION',
              value: groups[_sectionIndex].displayName,
              count: groups.length,
              index: _sectionIndex,
              onChanged: _onSectionChanged,
            ),

            const SizedBox(height: 20),

            // Bookmarks
            _BookmarkBar(
              bookmarks: ref.watch(bookmarksProvider),
              onTap: _jumpToBookmark,
              onLongPress: (i) => ref.read(bookmarksProvider)[i] == null
                  ? _setBookmark(i)
                  : _confirmClearBookmark(i),
            ),

            const Spacer(),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _openPassage,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFB85840),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: const Text(
                  'Read',
                  style: TextStyle(
                    fontFamily: 'Georgia',
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bookmark bar
// ---------------------------------------------------------------------------

class _BookmarkBar extends StatelessWidget {
  final List<BibleBookmark?> bookmarks;
  final ValueChanged<int> onTap;
  final ValueChanged<int> onLongPress;

  const _BookmarkBar({
    required this.bookmarks,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'BOOKMARKS',
          style: TextStyle(
            fontSize: 11,
            color: Color(0xFF8B7355),
            letterSpacing: 1.4,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: List.generate(5, (i) {
            final isLit = bookmarks[i] != null;
            final color = bookmarkColors[i];
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i < 4 ? 8 : 0),
                child: GestureDetector(
                  onTap: isLit ? () => onTap(i) : null,
                  onLongPress: () => onLongPress(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    height: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: isLit
                          ? [
                              BoxShadow(
                                color: color.withValues(alpha: 0.7),
                                blurRadius: 14,
                                spreadRadius: 1,
                              ),
                              BoxShadow(
                                color: color.withValues(alpha: 0.35),
                                blurRadius: 28,
                                spreadRadius: 3,
                              ),
                            ]
                          : null,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: CustomPaint(
                        painter: LedSlotPainter(color: color, isLit: isLit),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Picker row
// ---------------------------------------------------------------------------

class _PickerRow extends StatefulWidget {
  final String label;
  final String value;
  final int count;
  final int index;
  final ValueChanged<int> onChanged;

  const _PickerRow({
    required this.label,
    required this.value,
    required this.count,
    required this.index,
    required this.onChanged,
  });

  @override
  State<_PickerRow> createState() => _PickerRowState();
}

class _PickerRowState extends State<_PickerRow> {
  double _dragAccum = 0;
  double _ridgeOffset = 0;

  static const double _pxPerStep = 40.0;
  static const double _ridgeSpacing = 14.0;

  void _onDragUpdate(DragUpdateDetails d) {
    final dx = d.delta.dx;
    _dragAccum += dx;

    setState(() {
      _ridgeOffset = (_ridgeOffset + dx) % _ridgeSpacing;
    });

    while (_dragAccum >= _pxPerStep) {
      _dragAccum -= _pxPerStep;
      final next = (widget.index - 1).clamp(0, widget.count - 1);
      if (next != widget.index) {
        HapticFeedback.selectionClick();
        widget.onChanged(next);
      }
    }
    while (_dragAccum <= -_pxPerStep) {
      _dragAccum += _pxPerStep;
      final next = (widget.index + 1).clamp(0, widget.count - 1);
      if (next != widget.index) {
        HapticFeedback.selectionClick();
        widget.onChanged(next);
      }
    }
  }

  void _onDragEnd(DragEndDetails _) {
    setState(() {
      _dragAccum = 0;
      _ridgeOffset = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: const TextStyle(
            fontSize: 11,
            color: Color(0xFF8B7355),
            letterSpacing: 1.4,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),

        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF8B7355).withValues(alpha: 0.25)),
          ),
          child: Text(
            widget.value,
            style: const TextStyle(
              fontFamily: 'Georgia',
              fontSize: 26,
              color: Color(0xFF2C1F14),
              fontWeight: FontWeight.w500,
            ),
          ),
        ),

        const SizedBox(height: 8),

        GestureDetector(
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          child: SizedBox(
            width: double.infinity,
            height: 40,
            child: CustomPaint(
              painter: _KnurledPainter(ridgeOffset: _ridgeOffset),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Knurled roller painter
// ---------------------------------------------------------------------------

class _KnurledPainter extends CustomPainter {
  final double ridgeOffset;

  const _KnurledPainter({required this.ridgeOffset});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rRect = RRect.fromRectAndRadius(rect, const Radius.circular(8));

    canvas.clipRRect(rRect);

    canvas.drawRRect(
      rRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFB85840), Color(0xFF8C3A22), Color(0xFFCB9E35)],
          stops: [0.0, 0.45, 1.0],
        ).createShader(rect),
    );

    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.75)
      ..strokeWidth = 1.5;
    final highlightPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.2)
      ..strokeWidth = 1.0;

    const spacing = 14.0;
    double x = (ridgeOffset % spacing) - spacing;
    while (x < size.width + spacing) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), shadowPaint);
      canvas.drawLine(
          Offset(x + 1.5, 0), Offset(x + 1.5, size.height), highlightPaint);
      x += spacing;
    }

    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height * 0.38),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.22),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );

    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.55, size.width, size.height * 0.45),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: 0.45),
          ],
        ).createShader(rect),
    );

    canvas.drawRRect(
      rRect.deflate(0.5),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.12)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_KnurledPainter old) => old.ridgeOffset != ridgeOffset;
}

/// Compact KJV / BSB picker shown in the Open Bible AppBar.
/// Logos is excluded — Open Bible only supports bundled translations.
class _BrowserTranslationSelector extends ConsumerWidget {
  const _BrowserTranslationSelector();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedTranslationProvider);
    final effective = selected.isExternal ? BibleTranslation.kjv : selected;
    final translations =
        BibleTranslation.values.where((t) => !t.isExternal).toList();

    return SegmentedButton<BibleTranslation>(
      segments: translations
          .map((t) => ButtonSegment<BibleTranslation>(
                value: t,
                label: Text(t.label,
                    style: const TextStyle(fontSize: 12)),
              ))
          .toList(),
      selected: {effective},
      onSelectionChanged: (s) =>
          ref.read(selectedTranslationProvider.notifier).select(s.first),
      style: SegmentedButton.styleFrom(
        foregroundColor: const Color(0xFF3D2B1A),
        selectedForegroundColor: Colors.white,
        selectedBackgroundColor: const Color(0xFFB85840),
        side: const BorderSide(color: Color(0xFFB85840)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
