import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

enum VoiceState { off, starting, listening }

enum VoiceProblem {
  notAllowed,
  noMicrophone,
  dictationOff,
  notSupported,
  noService,
  noSpeech,
  failed,
}

/// Turns speech into text.
abstract interface class VoiceInput {
  /// [VoiceState.starting] lasts until the microphone is on. The user answers
  /// the permission question in that time.
  ValueListenable<VoiceState> get state;

  /// [onWords] gets all words of this session at each change. The last call
  /// can come shortly after [state] is off.
  Future<void> start({
    required ValueChanged<String> onWords,
    required ValueChanged<VoiceProblem> onProblem,
  });

  /// Ends the session and keeps its words.
  Future<void> stop();

  /// Ends the session. No callback comes after it.
  Future<void> cancel();
}

/// [VoiceInput] with the speech recognition of the device or the browser.
class DeviceVoiceInput implements VoiceInput {
  DeviceVoiceInput([SpeechToText? speech]) : _speech = speech ?? SpeechToText();

  static const _firstWord = Duration(seconds: 8);
  static const _pause = Duration(seconds: 3);

  // Apple devices send several events after a stop, and the last one also
  // stops a new session. So a restart waits until the events end.
  static const _quiet = Duration(milliseconds: 400);
  static const _maxClose = Duration(seconds: 2);

  final SpeechToText _speech;
  final _state = ValueNotifier(VoiceState.off);
  ValueChanged<String>? _onWords;
  ValueChanged<VoiceProblem>? _onProblem;
  int _session = 0;
  bool _heard = false;
  Timer? _silence;

  /// True from the listen call to the end of the session.
  bool _open = false;

  /// Completes when the last session has ended on the platform.
  Completer<void>? _closing;
  bool _platformEnded = false;
  Timer? _closeTimer;
  Timer? _closeLimit;

  @override
  ValueListenable<VoiceState> get state => _state;

  bool get _off => _state.value == VoiceState.off;

  @override
  Future<void> start({
    required ValueChanged<String> onWords,
    required ValueChanged<VoiceProblem> onProblem,
  }) async {
    if (!_off) return;
    final session = ++_session;
    bool ended() => session != _session || _off;
    _onWords = onWords;
    _onProblem = onProblem;
    _heard = false;
    _state.value = VoiceState.starting;
    try {
      await _closing?.future;
      if (ended()) return;
      // The device asks for the permission here.
      final ready = await _speech.initialize(
        onError: _error,
        onStatus: _status,
        options: [
          if (kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            SpeechToText.webDoNotAggregate,
        ],
      );
      if (ended()) return;
      if (!ready) {
        _fail(kIsWeb ? VoiceProblem.notSupported : VoiceProblem.notAllowed);
        return;
      }
      // initialize can be true with a blocked microphone, and iOS stops an app
      // that starts the audio then.
      final allowed = await _speech.hasPermission;
      if (ended()) return;
      if (!allowed) {
        _fail(VoiceProblem.notAllowed);
        return;
      }
      _open = true;
      await _speech.listen(
        onResult: (r) {
          if (session == _session) _words(r.recognizedWords);
        },
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          localeId: 'en-US',
        ),
      );
    } on Object {
      if (!ended()) _fail(VoiceProblem.failed);
    }
  }

  @override
  Future<void> stop() async {
    _end();
    await _speech.stop();
  }

  @override
  Future<void> cancel() async {
    _onWords = null;
    _onProblem = null;
    _end();
    await _speech.cancel();
  }

  void _end() {
    _silence?.cancel();
    _state.value = VoiceState.off;
    if (!_open) return;
    _open = false;
    _platformEnded = false;
    _closing = Completer();
    _closeLimit = Timer(_maxClose, _closed);
  }

  /// Waits for more events of a session that ends.
  void _waitForQuiet() {
    if (_closing == null || !_platformEnded) return;
    _closeTimer?.cancel();
    _closeTimer = Timer(_quiet, _closed);
  }

  void _closed() {
    _closeTimer?.cancel();
    _closeLimit?.cancel();
    _closing?.complete();
    _closing = null;
  }

  void _fail(VoiceProblem problem) {
    _end();
    if (!_heard) _onProblem?.call(problem);
  }

  void _waitForWords() {
    _silence?.cancel();
    _silence = Timer(_heard ? _pause : _firstWord, () {
      unawaited(stop());
      _fail(VoiceProblem.noSpeech);
    });
  }

  void _words(String words) {
    _waitForQuiet();
    var text = words.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (!RegExp(r'\b[ap]\.m\.$', caseSensitive: false).hasMatch(text)) {
      text = text.replaceFirst(RegExp(r'[.,?!]+$'), '');
    }
    if (text.isEmpty) return;
    _heard = true;
    if (_open) _waitForWords();
    _onWords?.call(text);
  }

  void _status(String status) {
    switch (status) {
      // The browser reports this only after the permission.
      case SpeechToText.listeningStatus:
        if (!_open) return;
        _state.value = VoiceState.listening;
        _waitForWords();
      case SpeechToText.notListeningStatus || SpeechToText.doneStatus:
        if (_open) _end();
        _platformEnded = true;
        _waitForQuiet();
    }
  }

  void _error(SpeechRecognitionError error) {
    _waitForQuiet();
    // A new session waits, so this error is from the last one.
    if (_closing != null && !_off) return;
    _fail(switch (error.errorMsg) {
      'not-allowed' || 'error_speech_recognizer_request_not_authorized' =>
        VoiceProblem.notAllowed,
      'audio-capture' => VoiceProblem.noMicrophone,
      'service-not-allowed' ||
      'error_speech_recognizer_disabled' ||
      'error_assets_not_installed' => VoiceProblem.dictationOff,
      'not supported' || 'speech_not_supported' => VoiceProblem.notSupported,
      // Brave has the browser API with no service behind it.
      'network' || 'language-not-supported' => VoiceProblem.noService,
      'no-speech' || 'error_no_match' => VoiceProblem.noSpeech,
      _ => VoiceProblem.failed,
    });
  }
}
