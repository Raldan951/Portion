import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/bible_bookmark.dart';
import '../services/icloud_service.dart';

class BookmarksNotifier extends Notifier<List<BibleBookmark?>> {
  static String _key(int slot) => 'bookmark_$slot';

  @override
  List<BibleBookmark?> build() {
    _load();
    return List.filled(5, null, growable: false);
  }

  void set(int slot, BibleBookmark bookmark) {
    final next = [...state];
    next[slot] = bookmark;
    state = List.unmodifiable(next);
    _persist(slot, bookmark.encode());
  }

  void clear(int slot) {
    final next = [...state];
    next[slot] = null;
    state = List.unmodifiable(next);
    _persist(slot, '');
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final loaded = List<BibleBookmark?>.filled(5, null);
    for (var i = 0; i < 5; i++) {
      final key = _key(i);
      final encoded =
          await ICloudService.kvGet(key) ?? prefs.getString(key);
      loaded[i] = BibleBookmark.decode(encoded);
    }
    state = List.unmodifiable(loaded);
  }

  Future<void> _persist(int slot, String encoded) async {
    final key = _key(slot);
    await ICloudService.kvSet(key, encoded);
    final prefs = await SharedPreferences.getInstance();
    if (encoded.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, encoded);
    }
  }
}

// Where the user last was in Open Bible, so it reopens there after a restart.
// ponytail: this device only; add ICloudService.kvSet if it should sync.
const _kLastBrowseKey = 'open_bible_last';

Future<void> saveLastBrowse(BibleBookmark pos) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_kLastBrowseKey, pos.encode());
}

Future<BibleBookmark?> loadLastBrowse() async {
  final prefs = await SharedPreferences.getInstance();
  return BibleBookmark.decode(prefs.getString(_kLastBrowseKey));
}

final bookmarksProvider =
    NotifierProvider<BookmarksNotifier, List<BibleBookmark?>>(
  BookmarksNotifier.new,
);
