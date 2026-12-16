import 'dart:io';
import 'package:flutter_tts/flutter_tts.dart';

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

  Future<List<String>> englishVoices() async {
    final raw = await _tts.getVoices as List<dynamic>?;
    if (raw == null) return [];
    return raw
        .cast<Map>()
        .where((v) {
          final locale = (v['locale'] as String? ?? '').toLowerCase();
          return locale.startsWith('en');
        })
        .map((v) => v['name'] as String)
        .toList()
      ..sort();
  }

  Future<void> speak(String text) {
    _awaitingStart = true;
    return _tts.speak(text);
  }

  Future<void> pause() => _tts.pause();

  Future<void> stop() => _tts.stop();

  Future<void> setRate(double rate) => _tts.setSpeechRate(rate);

  Future<void> setVoice(String name) =>
      _tts.setVoice({'name': name, 'locale': 'en-US'});
}
