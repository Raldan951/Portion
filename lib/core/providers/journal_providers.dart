import 'dart:io' show Directory, FileSystemEvent, Platform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../models/journal_document.dart';
import '../models/journal_entry.dart';
import '../services/journal_service.dart';
import 'date_provider.dart';

/// A single shared JournalService instance, initialised once on first use.
final journalServiceProvider = FutureProvider<JournalService>((ref) async {
  final service = JournalService();
  await service.init();
  return service;
});

/// Journal entries for the selected date, newest first (v1 — legacy).
/// Invalidate this provider after saving to trigger a refresh.
final todayEntriesProvider = FutureProvider<List<JournalEntry>>((ref) async {
  final selectedDate = ref.watch(selectedDateProvider);
  final service = await ref.watch(journalServiceProvider.future);
  final dateKey = DateFormat('yyyy-MM-dd').format(selectedDate);
  return service.getEntriesForDate(dateKey);
});

// ── v2: Document-based journal ────────────────────────────────────────────────

/// The journal document (single page) for the selected date.
/// Returns null if the user hasn't written anything yet today.
final journalDocumentProvider = FutureProvider<JournalDocument?>((ref) async {
  final selectedDate = ref.watch(selectedDateProvider);
  final service = await ref.watch(journalServiceProvider.future);
  final dateKey = DateFormat('yyyy-MM-dd').format(selectedDate);
  return service.getDocument(dateKey);
});

/// Journal document for an explicit date — used by JournalPage for local
/// date navigation that does not affect the global selectedDateProvider.
final journalDocumentByDateProvider =
    FutureProvider.family<JournalDocument?, DateTime>((ref, date) async {
  final service = await ref.watch(journalServiceProvider.future);
  final dateKey = DateFormat('yyyy-MM-dd').format(date);
  return service.getDocument(dateKey);
});

/// Watches the journal directory for file changes (e.g. iCloud syncing a
/// new or updated .md file). Fires a [FileSystemEvent] for every change to
/// a .md file. Consumers listen and invalidate [journalDocumentProvider] so
/// the UI reflects changes from other devices without a manual refresh.
///
/// iOS does not support [Directory.watch] — returns an empty stream there.
/// Journal saves and loads still work; the watcher is only needed for live
/// iCloud push updates while the journal page is already open.
final journalWatcherProvider = StreamProvider<FileSystemEvent>((ref) async* {
  if (Platform.isIOS) return;
  final service = await ref.watch(journalServiceProvider.future);
  final dir = Directory(service.journalDirPath);
  if (!dir.existsSync()) return;
  yield* dir
      .watch(events: FileSystemEvent.all)
      .where((e) => e.path.endsWith('.md'));
});

/// Holds the text of a clipped passage waiting to be inserted into the journal.
/// PassageScreen enqueues; JournalPage dequeues and clears.
class ClipQueueNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void enqueue(String clipText) => state = clipText;
  void clear() => state = null;
}

final clipQueueProvider = NotifierProvider<ClipQueueNotifier, String?>(
  ClipQueueNotifier.new,
);
