import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/providers/journal_providers.dart';
import '../../../core/providers/journal_share_provider.dart';
import '../../../core/services/journal_service.dart';

/// Full-screen journal page for a single day.
///
/// Styled as an open notebook — cream background, ruled horizontal lines,
/// left margin rule, Georgia serif. Auto-saves 300 ms after the last keystroke.
///
/// Date navigation (Row 2 of the AppBar) is local to this page and does not
/// affect the global selectedDateProvider or the reading plan.
///
/// Clipped passages (enqueued by PassageScreen via [clipQueueProvider]) are
/// inserted at the cursor when the page opens or while it is already open.
class JournalPage extends ConsumerStatefulWidget {
  const JournalPage({super.key});

  @override
  ConsumerState<JournalPage> createState() => _JournalPageState();
}

class _JournalPageState extends ConsumerState<JournalPage> {
  final _controller = TextEditingController();
  final _undoController = UndoHistoryController();
  Timer? _debounce;
  bool _initialized = false;
  bool _hasContent = false;
  DateTime _journalDate = DateTime.now();

  // Cached so dispose() can save without accessing ref after unmount.
  JournalService? _cachedService;
  String? _cachedDateKey;

  bool get _isToday {
    final now = DateTime.now();
    return _journalDate.year == now.year &&
        _journalDate.month == now.month &&
        _journalDate.day == now.day;
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    if ((_debounce?.isActive ?? false) &&
        _cachedService != null &&
        _cachedDateKey != null) {
      final body = _controller.text;
      final svc = _cachedService!;
      final key = _cachedDateKey!;
      _debounce!.cancel();
      unawaited(svc.upsertDocument(key, body));
    } else {
      _debounce?.cancel();
    }
    _controller.dispose();
    _undoController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _saveNow);
    final hasContent = _controller.text.trim().isNotEmpty;
    if (hasContent != _hasContent) setState(() => _hasContent = hasContent);
  }

  Future<void> _saveNow() async {
    final body = _controller.text;
    try {
      final service = _cachedService ??
          (mounted ? await ref.read(journalServiceProvider.future) : null);
      if (service == null) return;
      final dateKey = _cachedDateKey ?? DateFormat('yyyy-MM-dd').format(_journalDate);
      _cachedService = service;
      _cachedDateKey = dateKey;
      await service.upsertDocument(dateKey, body);
      if (mounted) ref.invalidate(journalDocumentByDateProvider(_journalDate));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Journal save failed: $e')),
        );
      }
    }
  }

  Future<void> _saveCurrentDate() async {
    _debounce?.cancel();
    final service = _cachedService ??
        (mounted ? await ref.read(journalServiceProvider.future) : null);
    if (service == null || !mounted) return;
    final dateKey = DateFormat('yyyy-MM-dd').format(_journalDate);
    await service.upsertDocument(dateKey, _controller.text);
    _cachedService = service;
  }

  Future<void> _goBack() async {
    await _saveCurrentDate();
    if (!mounted) return;
    setState(() {
      _initialized = false;
      _journalDate = _journalDate.subtract(const Duration(days: 1));
      _cachedDateKey = DateFormat('yyyy-MM-dd').format(_journalDate);
    });
  }

  Future<void> _goForward() async {
    if (_isToday) return;
    await _saveCurrentDate();
    if (!mounted) return;
    setState(() {
      _initialized = false;
      _journalDate = _journalDate.add(const Duration(days: 1));
      _cachedDateKey = DateFormat('yyyy-MM-dd').format(_journalDate);
    });
  }

  Future<void> _goToToday() async {
    if (_isToday) return;
    await _saveCurrentDate();
    if (!mounted) return;
    final today = DateTime.now();
    setState(() {
      _initialized = false;
      _journalDate = DateTime(today.year, today.month, today.day);
      _cachedDateKey = DateFormat('yyyy-MM-dd').format(_journalDate);
    });
  }

  void _insertClip(String clipText) {
    final current = _controller.text;
    final sel = _controller.selection;
    final insertAt =
        sel.isValid && sel.baseOffset >= 0 ? sel.baseOffset : current.length;
    final before = current.substring(0, insertAt);
    final after = current.substring(insertAt);
    final prefix =
        (before.isNotEmpty && !before.endsWith('\n\n')) ? '\n\n' : '';
    const suffix = '\n\n';
    final insertion = prefix + clipText + suffix;
    _controller.value = TextEditingValue(
      text: before + insertion + after,
      selection: TextSelection.collapsed(offset: insertAt + insertion.length),
    );
    _saveNow();
  }

  Future<JournalShareDestination?> _pickDestination() async {
    return showDialog<JournalShareDestination>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Where do you send yourself notes?'),
        content: const Text(
          'Your preference will be saved. You can change it in Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () =>
                Navigator.of(ctx).pop(JournalShareDestination.messages),
            child: const Text('Messages'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(ctx).pop(JournalShareDestination.email),
            child: const Text('Email'),
          ),
        ],
      ),
    );
  }

  Future<void> _shareEntry(String dateLabel) async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    var dest = ref.read(journalShareDestinationProvider);
    if (dest == null) {
      dest = await _pickDestination();
      if (dest == null) return;
      await ref.read(journalShareDestinationProvider.notifier).select(dest);
    }
    final Uri uri;
    if (dest == JournalShareDestination.email) {
      final subject = Uri.encodeComponent('Journal — $dateLabel');
      final body = Uri.encodeComponent(text);
      uri = Uri.parse('mailto:?subject=$subject&body=$body');
    } else {
      final body = Uri.encodeComponent(text);
      uri = Uri.parse('sms:?body=$body');
    }
    if (!await launchUrl(uri)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open share destination.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final docAsync = ref.watch(journalDocumentByDateProvider(_journalDate));
    final dateLabel = DateFormat('EEE, MMM d').format(_journalDate);
    final fullDateLabel = DateFormat('EEEE, MMMM d, y').format(_journalDate);

    if (!_initialized) {
      docAsync.whenData((doc) {
        if (_initialized) return;
        _initialized = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _controller.removeListener(_onTextChanged);
          _controller.text = doc?.body ?? '# $dateLabel\n\n';
          _controller.addListener(_onTextChanged);
          setState(() => _hasContent = _controller.text.trim().isNotEmpty);
          final pending = ref.read(clipQueueProvider);
          if (pending != null) {
            _insertClip(pending);
            ref.read(clipQueueProvider.notifier).clear();
          }
        });
      });
    }

    ref.listen<String?>(clipQueueProvider, (_, clip) {
      if (clip != null) {
        _insertClip(clip);
        ref.read(clipQueueProvider.notifier).clear();
      }
    });

    return Scaffold(
      backgroundColor: const Color(0xFFFAF7F0),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAF7F0),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Color(0xFF2C3A2A)),
          onPressed: () async {
            _debounce?.cancel();
            FocusScope.of(context).unfocus();
            final navigator = Navigator.of(context);
            await _saveCurrentDate();
            navigator.pop();
          },
        ),
        title: const Text(
          'Journal',
          style: TextStyle(
            fontFamily: 'Georgia',
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: Color(0xFF2C3A2A),
          ),
        ),
        actions: [
          ValueListenableBuilder<UndoHistoryValue>(
            valueListenable: _undoController,
            builder: (context, value, _) => Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.undo, color: Color(0xFF2C3A2A)),
                  onPressed: value.canUndo ? _undoController.undo : null,
                  tooltip: 'Undo',
                ),
                IconButton(
                  icon: const Icon(Icons.redo, color: Color(0xFF2C3A2A)),
                  onPressed: value.canRedo ? _undoController.redo : null,
                  tooltip: 'Redo',
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(
              Icons.ios_share,
              color: _hasContent ? const Color(0xFF2C3A2A) : Colors.grey[300],
            ),
            onPressed: _hasContent ? () => _shareEntry(dateLabel) : null,
            tooltip: 'Share entry',
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(40),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left,
                      color: Color(0xFF2C3A2A)),
                  onPressed: _goBack,
                  tooltip: 'Previous day',
                ),
                Expanded(
                  child: Text(
                    fullDateLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Georgia',
                      fontSize: 13,
                      color: Color(0xFF2C3A2A),
                    ),
                  ),
                ),
                if (!_isToday) ...[
                  IconButton(
                    icon: const Icon(Icons.chevron_right,
                        color: Color(0xFF2C3A2A)),
                    onPressed: _goForward,
                    tooltip: 'Next day',
                  ),
                  TextButton(
                    onPressed: _goToToday,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFB85840),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontFamily: 'Georgia',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('Today'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _RuledLinePainter()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(64, 14, 24, 120),
              child: TextField(
                controller: _controller,
                undoController: _undoController,
                autofocus: true,
                maxLines: null,
                minLines: 32,
                style: const TextStyle(
                  fontFamily: 'Georgia',
                  fontSize: 17,
                  height: 1.88,
                  color: Color(0xFF2C2C2C),
                ),
                decoration: const InputDecoration(
                  hintText: 'Begin writing…',
                  hintStyle: TextStyle(
                    fontFamily: 'Georgia',
                    fontSize: 17,
                    color: Color(0xFFB8A898),
                    fontStyle: FontStyle.italic,
                  ),
                  border: InputBorder.none,
                  filled: false,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                cursorColor: const Color(0xFFB85840),
                cursorWidth: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Ruled paper painter ───────────────────────────────────────────────────────

/// Draws ruled notebook lines and a left margin rule behind the journal text.
///
/// Line spacing (32 px) matches the text's line height (Georgia 17 × 1.88 ≈ 32).
/// The first line is offset to sit beneath the first line of text.
class _RuledLinePainter extends CustomPainter {
  static const double _lineSpacing = 32.0;
  static const double _firstLineY = 46.0; // aligns with first text baseline
  static const double _marginX = 52.0;

  @override
  void paint(Canvas canvas, Size size) {
    // Horizontal rules
    final rulePaint = Paint()
      ..color = const Color(0xFFD4C5A9)
      ..strokeWidth = 0.6;

    double y = _firstLineY;
    while (y < size.height) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rulePaint);
      y += _lineSpacing;
    }

    // Left margin rule (dusty rose — classic college-ruled feel)
    canvas.drawLine(
      Offset(_marginX, 0),
      Offset(_marginX, size.height),
      Paint()
        ..color = const Color(0xFFDDB0A0)
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(_RuledLinePainter old) => false;
}
