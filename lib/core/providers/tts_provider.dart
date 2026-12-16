import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/bible_verse.dart';
import '../services/tts_service.dart';

enum TtsStatus { idle, playing, paused }

class TtsState {
  final TtsStatus status;
  final int currentVerseIndex;
  final double speechRate;
  final String? selectedVoice;
  final List<TtsVoice> availableVoices;

  const TtsState({
    this.status = TtsStatus.idle,
    this.currentVerseIndex = -1,
    this.speechRate = 0.3,
    this.selectedVoice,
    this.availableVoices = const [],
  });

  TtsState copyWith({
    TtsStatus? status,
    int? currentVerseIndex,
    double? speechRate,
    String? selectedVoice,
    List<TtsVoice>? availableVoices,
  }) =>
      TtsState(
        status: status ?? this.status,
        currentVerseIndex: currentVerseIndex ?? this.currentVerseIndex,
        speechRate: speechRate ?? this.speechRate,
        selectedVoice: selectedVoice ?? this.selectedVoice,
        availableVoices: availableVoices ?? this.availableVoices,
      );
}

class TtsNotifier extends Notifier<TtsState> {
  late final TtsService _service;
  List<BibleVerse> _verses = [];
  // Bumped by every command. A command that awaited and finds it changed
  // backs out, so overlapping commands can never queue two utterances.
  int _op = 0;
  Timer? _rateTimer;

  @override
  TtsState build() {
    _service = TtsService();
    _service.onComplete = _onVerseComplete;
    _service.onError = _onError;
    _init();
    return const TtsState();
  }

  Future<void> _init() async {
    await _service.init();
    await refreshVoices();
    // First launch: start on the best installed voice instead of the basic one.
    final best = state.availableVoices.firstOrNull;
    if (best != null && best.isBetter && state.selectedVoice == null) {
      await setVoice(best);
    }
  }

  /// Re-read the installed voices (e.g. after the user downloads one).
  Future<void> refreshVoices() async {
    final voices = await _service.englishVoices();
    state = state.copyWith(availableVoices: voices);
  }

  void _onVerseComplete() {
    if (state.status != TtsStatus.playing) return;
    final next = state.currentVerseIndex + 1;
    if (next >= _verses.length) {
      _verses = [];
      state = state.copyWith(status: TtsStatus.idle, currentVerseIndex: -1);
      return;
    }
    state = state.copyWith(currentVerseIndex: next);
    _service.speak(_verses[next].text);
  }

  void _onError() {
    // Stopping speech to pause can raise an error callback on iOS; losing
    // _verses here is what made the next Play start from the top.
    if (state.status == TtsStatus.paused) return;
    _verses = [];
    state = state.copyWith(status: TtsStatus.idle, currentVerseIndex: -1);
  }

  Future<void> playVerses(List<BibleVerse> verses, {int startIndex = 0}) async {
    if (verses.isEmpty) return;
    final op = ++_op;
    await _service.stop();
    if (op != _op) return;
    _verses = verses;
    final idx = startIndex.clamp(0, verses.length - 1);
    state = state.copyWith(status: TtsStatus.playing, currentVerseIndex: idx);
    await _service.speak(verses[idx].text);
  }

  Future<void> pause() async {
    if (state.status != TtsStatus.playing) return;
    _op++;
    state = state.copyWith(status: TtsStatus.paused);
    await _service.stop();
  }

  Future<void> resume() async {
    if (state.status != TtsStatus.paused) return;
    final idx = state.currentVerseIndex;
    if (idx < 0 || idx >= _verses.length) {
      state = state.copyWith(status: TtsStatus.idle, currentVerseIndex: -1);
      return;
    }
    final op = ++_op;
    state = state.copyWith(status: TtsStatus.playing);
    if (op != _op) return;
    await _service.speak(_verses[idx].text);
  }

  Future<void> stop() async {
    _op++;
    _verses = [];
    state = state.copyWith(status: TtsStatus.idle, currentVerseIndex: -1);
    await _service.stop();
  }

  Future<void> setRate(double rate) async {
    state = state.copyWith(speechRate: rate);
    await _service.setRate(rate);
    // Restart the current verse so the new rate applies now. Debounced: the
    // slider fires continuously while dragged, and every restart used to queue
    // another copy of the verse, pushing the highlight ahead of the voice.
    _rateTimer?.cancel();
    _rateTimer = Timer(const Duration(milliseconds: 400), () async {
      if (state.status != TtsStatus.playing) return;
      final idx = state.currentVerseIndex;
      if (idx < 0 || idx >= _verses.length) return;
      final op = ++_op;
      await _service.stop();
      if (op != _op) return;
      await _service.speak(_verses[idx].text);
    });
  }

  Future<void> setVoice(TtsVoice voice) async {
    state = state.copyWith(selectedVoice: voice.id);
    await _service.setVoice(voice);
  }
}

final ttsProvider = NotifierProvider<TtsNotifier, TtsState>(TtsNotifier.new);
