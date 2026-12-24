import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:speech_to_text_platform_interface/speech_to_text_platform_interface.dart';
import 'package:todo_grande/data/voice_input.dart';

class FakeSpeech extends SpeechToTextPlatform {
  final calls = <String>[];
  Completer<bool>? permission;
  bool ready = true;
  bool listenThrows = false;
  bool allowed = true;

  /// The error that the web plugin sends before [initialize] returns false.
  String? initError;

  /// False for a platform that waits before it reports "listening".
  bool listensAtOnce = true;
  SpeechListenOptions? options;

  void words(String text, {bool last = false}) => onTextRecognition!(
    jsonEncode(
      SpeechRecognitionResult.init([
        SpeechRecognitionWords(text, null, 0.9),
      ], last ? ResultType.finalResult : ResultType.partial).toJson(),
    ),
  );

  void error(String name) =>
      onError!(jsonEncode(SpeechRecognitionError(name, true).toJson()));

  @override
  Future<bool> initialize({
    debugLogging = false,
    List<SpeechConfigOption>? options,
  }) async {
    if (initError != null) error(initError!);
    return await permission?.future ?? ready;
  }

  @override
  Future<bool> hasPermission() async => allowed;

  @override
  Future<bool> listen({
    String? localeId,
    partialResults = true,
    onDevice = false,
    int listenMode = 0,
    sampleRate = 0,
    SpeechListenOptions? options,
  }) async {
    if (listenThrows) throw StateError('no microphone');
    calls.add('listen');
    this.options = options;
    if (listensAtOnce) onStatus!('listening');
    return true;
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> cancel() async => calls.add('cancel');
}

void main() {
  late FakeSpeech speech;
  late DeviceVoiceInput voice;
  late List<String> words;
  late List<VoiceProblem> problems;

  setUp(() {
    speech = FakeSpeech();
    SpeechToTextPlatform.instance = speech;
    voice = DeviceVoiceInput(SpeechToText.withMethodChannel());
    words = [];
    problems = [];
  });

  Future<void> start() =>
      voice.start(onWords: words.add, onProblem: problems.add);

  testWidgets('it listens in English and gives the words', (tester) async {
    await start();
    expect(voice.state.value, VoiceState.listening);
    expect(speech.options?.localeId, 'en-US');
    speech.words('call');
    speech.words('call  mom ');
    expect(words, ['call', 'call mom']);
    await voice.stop();
    expect(voice.state.value, VoiceState.off);
    expect(speech.calls, ['listen', 'stop']);
    await tester.pump(const Duration(seconds: 3));
    expect(problems, isEmpty);
  });

  testWidgets('it stops 3 seconds after the last word', (tester) async {
    await start();
    speech.words('call');
    await tester.pump(const Duration(seconds: 2));
    speech.words('call mom');
    await tester.pump(const Duration(seconds: 2));
    expect(voice.state.value, VoiceState.listening);
    await tester.pump(const Duration(seconds: 1));
    expect(voice.state.value, VoiceState.off);
    await tester.pump(const Duration(seconds: 3));
    expect(problems, isEmpty);
  });

  testWidgets('8 seconds with no word are a problem', (tester) async {
    await start();
    await tester.pump(const Duration(seconds: 7));
    expect(voice.state.value, VoiceState.listening);
    await tester.pump(const Duration(seconds: 1));
    expect(voice.state.value, VoiceState.off);
    expect(problems, [VoiceProblem.noSpeech]);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('no permission is a problem', (tester) async {
    speech.ready = false;
    await start();
    expect(problems, [VoiceProblem.notAllowed]);
    expect(voice.state.value, VoiceState.off);
    expect(speech.calls, isEmpty);
  });

  testWidgets('a microphone that does not start is a problem', (tester) async {
    speech.listenThrows = true;
    await start();
    await tester.pump(const Duration(seconds: 3));
    expect(problems, [VoiceProblem.failed]);
    expect(voice.state.value, VoiceState.off);
  });

  testWidgets('a cancel during the permission question', (tester) async {
    speech.permission = Completer();
    final started = start();
    expect(voice.state.value, VoiceState.starting);
    await voice.cancel();
    speech.permission!.complete(true);
    await started;
    expect(voice.state.value, VoiceState.off);
    expect(speech.calls, isEmpty);
    expect(problems, isEmpty);
  });

  testWidgets('errors have a kind', (tester) async {
    for (final (name, problem) in [
      ('not-allowed', VoiceProblem.notAllowed),
      ('error_speech_recognizer_disabled', VoiceProblem.dictationOff),
      ('service-not-allowed', VoiceProblem.dictationOff),
      ('error_assets_not_installed', VoiceProblem.dictationOff),
      ('audio-capture', VoiceProblem.noMicrophone),
      ('language-not-supported', VoiceProblem.noService),
      ('no-speech', VoiceProblem.noSpeech),
      ('error_no_match', VoiceProblem.noSpeech),
      ('network', VoiceProblem.noService),
      ('error_retry', VoiceProblem.failed),
    ]) {
      problems.clear();
      await start();
      speech.error(name);
      await tester.pump();
      expect(problems, [problem], reason: name);
      expect(voice.state.value, VoiceState.off, reason: name);
      await tester.pump(const Duration(seconds: 3));
    }
  });

  testWidgets('an error after some words keeps the words', (tester) async {
    await start();
    speech.words('call mom');
    speech.error('network');
    expect(problems, isEmpty);
    expect(voice.state.value, VoiceState.off);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the end of the device session ends the listening', (
    tester,
  ) async {
    await start();
    speech.words('call mom');
    speech.onStatus!('notListening');
    expect(voice.state.value, VoiceState.off);
    await tester.pump(const Duration(seconds: 9));
    expect(problems, isEmpty);
  });

  testWidgets('a cancel drops late words', (tester) async {
    await start();
    speech.words('call');
    await voice.cancel();
    speech.words('call mom');
    expect(words, ['call']);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a browser with no speech API says so', (tester) async {
    speech.initError = 'not supported';
    speech.ready = false;
    await start();
    await tester.pump();
    expect(problems, [VoiceProblem.notSupported]);
  });

  testWidgets('it listens only after the platform says so', (tester) async {
    speech.listensAtOnce = false;
    await start();
    expect(voice.state.value, VoiceState.starting);
    await tester.pump(const Duration(seconds: 20));
    expect(voice.state.value, VoiceState.starting);
    speech.onStatus!('listening');
    expect(voice.state.value, VoiceState.listening);
    await voice.cancel();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a blocked microphone never starts', (tester) async {
    speech.allowed = false;
    await start();
    expect(speech.calls, isEmpty);
    expect(problems, [VoiceProblem.notAllowed]);
    expect(voice.state.value, VoiceState.off);
  });

  testWidgets('a restart waits for the end of the last session', (
    tester,
  ) async {
    await start();
    speech.words('call mom');
    await voice.stop();
    final second = <String>[];
    final restarted = voice.start(onWords: second.add, onProblem: problems.add);
    await tester.pump(const Duration(milliseconds: 100));
    expect(voice.state.value, VoiceState.starting);
    expect(speech.calls, ['listen', 'stop']);

    // The late events of the first session.
    speech.onStatus!('notListening');
    speech.words('Call mom', last: true);
    await tester.pump(const Duration(milliseconds: 300));
    speech.onStatus!('done');
    await tester.pump(const Duration(milliseconds: 300));
    expect(speech.calls, ['listen', 'stop']);
    expect(voice.state.value, VoiceState.starting);

    await tester.pump(const Duration(milliseconds: 100));
    await restarted;
    expect(speech.calls, ['listen', 'stop', 'listen']);
    expect(voice.state.value, VoiceState.listening);
    speech.words('tomorrow');
    expect(second, ['tomorrow']);
    expect(problems, isEmpty);
    await voice.cancel();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a restart does not wait forever', (tester) async {
    await start();
    await voice.stop();
    final restarted = start();
    await tester.pump(const Duration(seconds: 2));
    await restarted;
    expect(speech.calls, ['listen', 'stop', 'listen']);
    await voice.cancel();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('only the last of two quick restarts listens', (tester) async {
    await start();
    await voice.cancel();
    final one = start();
    await voice.cancel();
    final two = start();
    await tester.pump(const Duration(seconds: 2));
    await Future.wait([one, two]);
    expect(speech.calls.where((c) => c == 'listen').length, 2);
    await voice.cancel();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the punctuation at the end goes away', (tester) async {
    await start();
    speech.words('Call mom, then dad tomorrow.');
    speech.words('Call mom at 8 p.m.');
    expect(words, ['Call mom, then dad tomorrow', 'Call mom at 8 p.m.']);
    await voice.cancel();
    await tester.pump(const Duration(seconds: 3));
  });
}
