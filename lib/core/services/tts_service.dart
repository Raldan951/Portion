import 'dart:io';
import 'package:flutter_tts/flutter_tts.dart';

/// One installed voice. [quality] is "default", "enhanced" or "premium" on
/// Apple platforms, and empty where the platform doesn't say.
class TtsVoice {
  final String id;
  final String name;
  final String locale;
  final String quality;

  const TtsVoice(this.id, this.name, this.locale, this.quality);

  int get rank => switch (quality) { 'premium' => 2, 'enhanced' => 1, _ => 0 };
  bool get isBetter => rank >= 1;
  String get qualityLabel => switch (quality) {
        'premium' => 'Premium',
        'enhanced' => 'Enhanced',
        _ => '',
      };
}

class TtsService {
  final FlutterTts _tts = FlutterTts();

  void Function()? onComplete;
  void Function()? onError;

  // True from speak() until the engine reports the utterance has started.
  // A "finished" signal that arrives in that window belongs to the previous
  // utterance (e.g. one that ended just as the user tapped a verse).
  bool _awaitingStart = false;

  Future<void> init() async {
    if (Platform.isIOS) {
      await _tts.setSharedInstance(true);
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        [
          IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
          IosTextToSpeechAudioCategoryOptions.allowBluetooth,
        ],
        IosTextToSpeechAudioMode.defaultMode,
      );
    }

    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.3);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);

    _tts.setStartHandler(() => _awaitingStart = false);
    _tts.setCompletionHandler(() {
      if (_awaitingStart) return;
      onComplete?.call();
    });
    _tts.setErrorHandler((_) {
      _awaitingStart = false;
      onError?.call();
    });
  }

  /// English voices, best quality first, then by name.
  Future<List<TtsVoice>> englishVoices() async {
    final raw = await _tts.getVoices as List<dynamic>?;
    if (raw == null) return [];
    final voices = raw
        .cast<Map>()
        .where((v) =>
            (v['locale'] as String? ?? '').toLowerCase().startsWith('en'))
        .map((v) => TtsVoice(
              (v['identifier'] ?? v['name']) as String,
              v['name'] as String,
              v['locale'] as String,
              (v['quality'] as String? ?? '').toLowerCase(),
            ))
        .toList();
    voices.sort((a, b) {
      final q = b.rank.compareTo(a.rank);
      return q != 0 ? q : a.name.compareTo(b.name);
    });
    return voices;
  }

  Future<void> speak(String text) {
    _awaitingStart = true;
    return _tts.speak(text);
  }

  Future<void> pause() => _tts.pause();

  Future<void> stop() => _tts.stop();

  Future<void> setRate(double rate) => _tts.setSpeechRate(rate);

  Future<void> setVoice(TtsVoice v) => _tts.setVoice(
      {'name': v.name, 'locale': v.locale, 'identifier': v.id});
}
