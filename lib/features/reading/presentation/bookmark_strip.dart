import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/bible_book.dart';
import '../../../core/models/bible_bookmark.dart';
import '../../../core/providers/bookmarks_provider.dart';
import 'bookmark_painter.dart';

const double _kRampDistance = 5000.0;
const double _kMarkerH = 45.0;
const double _kMarkerGap = 4.0;

/// 15px-wide strip on the right edge of PassageScreen.
///
/// The entire strip is a single tap target — tapping anywhere opens the
/// bookmark overlay in the parent. Markers are purely visual indicators of
/// each bookmark's Bible position relative to the current reading point.
class BookmarkStrip extends ConsumerWidget {
  final String visibleBook;
  final int visibleChapter;
  final int visibleVerse;

  /// Called when the user taps anywhere on the strip.
  final VoidCallback onStripTap;

  const BookmarkStrip({
    super.key,
    required this.visibleBook,
    required this.visibleChapter,
    required this.visibleVerse,
    required this.onStripTap,
  });

  static int _absPos(String book, int chapter, int verse) {
    final idx = kBibleBooks.indexWhere((b) => b.name == book);
    return idx * 100000 + chapter * 1000 + verse;
  }

  double _fraction(BibleBookmark bm) {
    final bmBook = kBibleBooks[bm.absoluteBookIndex].name;
    final diff =
        _absPos(bmBook, bm.chapter, bm.verse) -
        _absPos(visibleBook, visibleChapter, visibleVerse);
    return (diff / _kRampDistance).clamp(-1.0, 1.0);
  }

  bool _isHere(BibleBookmark bm) {
    final bmBook = kBibleBooks[bm.absoluteBookIndex].name;
    return bmBook == visibleBook &&
        bm.chapter == visibleChapter &&
        (bm.verse - visibleVerse).abs() <= 5;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks = ref.watch(bookmarksProvider);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onStripTap();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          const edge = 8.0;
          final h = constraints.maxHeight;
          final minTop = edge;
          final maxTop = h * 0.95 - edge - _kMarkerH;
          final centerTop = h / 2 - _kMarkerH / 2;

          // ── Raw positions ─────────────────────────────────────────────────
          final items = <({int slot, double top, bool isHere})>[];
          for (var i = 0; i < bookmarks.length; i++) {
            final bm = bookmarks[i];
            if (bm == null) continue;
            final t = _fraction(bm);
            final rawTop = t <= 0
                ? centerTop + t * (centerTop - minTop)
                : centerTop + t * (maxTop - centerTop);
            items.add((slot: i, top: rawTop, isHere: _isHere(bm)));
          }

          if (items.isEmpty) return SizedBox(width: 15, height: h);

          // ── Sort by position ──────────────────────────────────────────────
          items.sort((a, b) => a.top.compareTo(b.top));

          // ── Forward pass — push overlapping markers down ──────────────────
          final tops = items.map((e) => e.top).toList();
          const minSpacing = _kMarkerH + _kMarkerGap;
          for (var i = 1; i < tops.length; i++) {
            if (tops[i] < tops[i - 1] + minSpacing) {
              tops[i] = tops[i - 1] + minSpacing;
            }
          }

          // ── Backward pass — pull group up if it overflows bottom ──────────
          if (tops.last > maxTop) {
            tops[tops.length - 1] = maxTop;
            for (var i = tops.length - 2; i >= 0; i--) {
              if (tops[i] > tops[i + 1] - minSpacing) {
                tops[i] = tops[i + 1] - minSpacing;
              }
            }
          }

          // ── Render ────────────────────────────────────────────────────────
          final markers = <Widget>[];
          for (var i = 0; i < items.length; i++) {
            final color = bookmarkColors[items[i].slot];
            markers.add(
              Positioned(
                top: tops[i].clamp(minTop, maxTop),
                left: 0,
                right: 0,
                child: Container(
                  width: 15,
                  height: _kMarkerH,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: items[i].isHere
                        ? [
                            BoxShadow(
                              color: color.withValues(alpha: 0.9),
                              blurRadius: 10,
                              spreadRadius: 2,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            );
          }

          return SizedBox(
            width: 15,
            height: h,
            child: Stack(children: markers),
          );
        },
      ),
    );
  }
}
