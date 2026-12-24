import 'dart:io';
import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo_grande/app/app_scope.dart';
import 'package:todo_grande/app/config.dart';
import 'package:todo_grande/app/router.dart';
import 'package:todo_grande/data/api/apple_api.dart';
import 'package:todo_grande/data/api/google_api.dart';
import 'package:todo_grande/data/api/lists_api.dart';
import 'package:todo_grande/data/api/notes_api.dart';
import 'package:todo_grande/data/auth/auth_client.dart';
import 'package:todo_grande/data/auth/session.dart';
import 'package:todo_grande/data/db/app_database.dart';
import 'package:todo_grande/data/repos/calendar_repo.dart';
import 'package:todo_grande/data/repos/lists_repo.dart';
import 'package:todo_grande/data/repos/notes_repo.dart';
import 'package:todo_grande/data/repos/repeats_repo.dart';
import 'package:todo_grande/data/repos/settings_repo.dart';
import 'package:todo_grande/data/repos/tasks_repo.dart';
import 'package:todo_grande/data/sync/sync_state.dart';
import 'package:todo_grande/data/sync/upload_problems.dart';
import 'package:todo_grande/data/voice_input.dart';
import 'package:todo_grande/domain/quick_add.dart' show formatDate;
import 'package:todo_grande/main.dart';
import 'package:todo_grande/ui/kit/props.dart';

import '../data/auth/fakes.dart';

const me = 'u1';
const partner = 'u2';

/// Sunday 2026-12-06 10:00.
final testNow = DateTime(2026, 12, 6, 10);

/// A stream of [read] now and after each change.
class _Changes {
  final _c = StreamController<void>.broadcast();

  void changed() => _c.add(null);

  Stream<T> watch<T>(T Function() read) async* {
    yield read();
    await for (final _ in _c.stream) {
      yield read();
    }
  }
}

TaskRow task(
  String id,
  String title, {
  String list = 'inbox',
  String? date,
  String? time,
  String? doneAt,
  String? noteId,
  String? assignee,
  int? reminderMin,
  String? repeatId,
  String? repeatDate,
}) => TaskRow(
  id: id,
  listId: list,
  title: title,
  date: date,
  time: time,
  doneAt: doneAt,
  createdBy: me,
  noteId: noteId,
  assigneeId: assignee,
  reminderMin: reminderMin,
  repeatId: repeatId,
  repeatDate: repeatDate,
);

/// A repeat row. The default is every Saturday from Saturday 2026-12-05.
RepeatRow repeat(
  String id, {
  String list = 'inbox',
  String mode = 'fixed',
  String unit = 'week',
  int every = 1,
  int? weekdays = 32,
  int? monthDay,
  String startDate = '2026-12-05',
  String? endDate,
  String title = 'Take out the bins',
  String? time,
  int? reminderMin,
  String? assignee,
  String? turnWith,
  String? error,
  String? deletedAt,
}) => RepeatRow(
  id: id,
  listId: list,
  mode: mode,
  unit: unit,
  every: every,
  weekdays: weekdays,
  monthDay: monthDay,
  startDate: startDate,
  endDate: endDate,
  title: title,
  time: time,
  reminderMin: reminderMin,
  assigneeId: assignee,
  turnWithId: turnWith,
  error: error,
  createdBy: me,
  deletedAt: deletedAt,
);

class FakeTasksRepo extends Fake implements TasksRepo {
  final rows = <TaskRow>[];

  /// The repeats of [FakeRepeatsRepo], for Today.
  final repeats = <RepeatRow>[];
  final events = <TaskEventRow>[];
  final appleEvents = <AppleTaskEventRow>[];
  final created = <TaskDraft>[];
  final updates = <(String, TasksTableCompanion)>[];
  final deleted = <String>[];
  final _changes = _Changes();
  var _next = 0;

  void changed() => _changes.changed();

  @override
  Stream<TodayTasks> watchToday({DateTime? day}) => _changes.watch(
    () => splitToday(
      rows,
      day ?? testNow,
      repeats: repeats,
      current: day == null || formatDate(day) == formatDate(testNow),
    ),
  );

  @override
  Stream<TaskRow?> watchTask(String id) =>
      _changes.watch(() => rows.where((r) => r.id == id).firstOrNull);

  @override
  Stream<List<TaskRow>> watchByNote(String noteId) => _changes.watch(
    () => [
      for (final r in rows)
        if (r.noteId == noteId) r,
    ],
  );

  @override
  Future<List<TaskRow>> byNote(String noteId) async => [
    for (final r in rows)
      if (r.noteId == noteId) r,
  ];

  @override
  Stream<List<TaskEventRow>> watchEvents(String taskId) => _changes.watch(
    () => [
      for (final e in events)
        if (e.taskId == taskId) e,
    ],
  );

  @override
  Stream<List<AppleTaskEventRow>> watchAppleEvents(String taskId) =>
      _changes.watch(
        () => [
          for (final e in appleEvents)
            if (e.taskId == taskId) e,
        ],
      );

  @override
  Future<String> create(TaskDraft d, {String? id}) async {
    created.add(d);
    final newId = id ?? 'new${_next++}';
    rows.add(
      TaskRow(
        id: newId,
        listId: d.listId,
        title: d.title,
        date: d.date,
        time: d.time,
        durationMin: d.durationMin,
        reminderMin: d.reminderMin,
        assigneeId: d.assigneeId,
        noteId: d.noteId,
        bodyMd: d.bodyMd,
        createdBy: me,
      ),
    );
    changed();
    return newId;
  }

  @override
  Future<void> update(String id, TasksTableCompanion changes) async {
    updates.add((id, changes));
    final i = rows.indexWhere((r) => r.id == id);
    if (i >= 0) {
      final r = rows[i];
      rows[i] = r.copyWithCompanion(changes);
    }
    changed();
  }

  @override
  Future<void> setDone(String id, bool done) => update(
    id,
    TasksTableCompanion(doneAt: Value(done ? nowIso(testNow) : null)),
  );

  @override
  Future<void> toggleDone(String id) =>
      setDone(id, rows.firstWhere((r) => r.id == id).doneAt == null);

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    rows.removeWhere((r) => r.id == id);
    changed();
  }
}

/// Records its calls. Its rows are [FakeTasksRepo.repeats].
class FakeRepeatsRepo extends Fake implements RepeatsRepo {
  FakeRepeatsRepo(this.tasks);

  final FakeTasksRepo tasks;
  final stopped = <String>[];
  final changes = <(String, TaskDraft)>[];

  /// The start argument of the last [change].
  String? start;
  var _next = 0;

  List<RepeatRow> get rows => tasks.repeats;

  @override
  Stream<RepeatRow?> watchRepeat(String id) => tasks._changes.watch(
    () => rows.where((r) => r.id == id && r.deletedAt == null).firstOrNull,
  );

  @override
  Future<void> stop(String id) async {
    stopped.add(id);
    final i = rows.indexWhere((r) => r.id == id);
    if (i >= 0) rows[i] = rows[i].copyWith(deletedAt: Value(nowIso(testNow)));
    tasks.changed();
  }

  @override
  Future<String> change(TaskRow task, TaskDraft d, {String? start}) async {
    changes.add((task.id, d));
    this.start = start;
    return 'repeat${_next++}';
  }
}

class FakeListsRepo extends Fake implements ListsRepo {
  final lists = <ListRow>[
    const ListRow(id: 'inbox', ownerId: me, name: 'Inbox', isInbox: true),
    const ListRow(id: 'us', ownerId: me, name: 'Us', isInbox: false),
  ];
  final members = <String, List<Member>>{
    'inbox': const [Member(userId: me, role: 'owner', name: 'Kaloyan')],
    'us': const [
      Member(userId: me, role: 'owner', name: 'Kaloyan'),
      Member(userId: partner, role: 'member', name: 'Maria'),
    ],
  };
  final _changes = _Changes();

  void changed() => _changes.changed();

  @override
  Stream<List<ListRow>> watchLists() => _changes.watch(() => List.of(lists));

  @override
  Stream<List<Member>> watchMembers(String listId) =>
      _changes.watch(() => members[listId] ?? const []);

  @override
  Future<String> create(String name) async {
    final id = 'list${lists.length}';
    lists.add(ListRow(id: id, ownerId: me, name: name, isInbox: false));
    members[id] = const [Member(userId: me, role: 'owner', name: 'Kaloyan')];
    changed();
    return id;
  }

  @override
  Future<void> rename(String id, String name) async {
    final i = lists.indexWhere((l) => l.id == id);
    lists[i] = lists[i].copyWith(name: name);
    changed();
  }

  @override
  Future<void> delete(String id) async {
    lists.removeWhere((l) => l.id == id);
    changed();
  }
}

class FakeNotesRepo extends Fake implements NotesRepo {
  final notes = <NoteRow>[];
  final conflicts = <NoteConflictRow>[];
  final links = <NoteLinkRow>[];
  final tags = <NoteTagRow>[];
  final saves = <({String id, String body, int? baseVersion})>[];
  final _changes = _Changes();

  void changed() => _changes.changed();

  @override
  Stream<List<NoteRow>> watchNotes() => _changes.watch(() => List.of(notes));

  @override
  Stream<NoteRow?> watchNote(String id) =>
      _changes.watch(() => notes.where((n) => n.id == id).firstOrNull);

  @override
  Future<NoteRow?> byTitle(String title, {required String listId}) async =>
      notes.where((n) => n.title == title && n.listId == listId).firstOrNull;

  @override
  Stream<List<NoteRow>> watchTag(String tag) => _changes.watch(() {
    final ids = {
      for (final t in tags)
        if (t.tag == tag) t.noteId,
    };
    return [
      for (final n in notes)
        if (ids.contains(n.id)) n,
    ];
  });

  @override
  Stream<List<NoteConflictRow>> watchConflicts(String noteId) => _changes.watch(
    () => [
      for (final c in conflicts)
        if (c.noteId == noteId) c,
    ],
  );

  @override
  Stream<List<Backlink>> watchBacklinks(NoteRow note) => _changes.watch(() {
    final from = {
      for (final l in links)
        if ((l.toNoteId == note.id || l.toTitle == note.title) &&
            l.listId == note.listId)
          l.noteId,
    };
    return [
      for (final n in notes)
        if (from.contains(n.id) && n.id != note.id)
          Backlink(
            noteId: n.id,
            title: n.title,
            quote: n.bodyMd
                .split('\n')
                .firstWhere(
                  (l) => l.contains('[[${note.title}]]'),
                  orElse: () => '',
                )
                .trim(),
          ),
    ];
  });

  @override
  Future<String> create({
    required String listId,
    required String title,
    String body = '',
    String? dailyDate,
  }) async {
    final id = 'note${notes.length}';
    notes.add(
      NoteRow(
        id: id,
        listId: listId,
        title: title,
        bodyMd: body,
        version: 1,
        dailyDate: dailyDate,
      ),
    );
    changed();
    return id;
  }

  @override
  Future<void> save(
    String id, {
    required String body,
    required int? baseVersion,
    String? title,
  }) async {
    saves.add((id: id, body: body, baseVersion: baseVersion));
    final i = notes.indexWhere((n) => n.id == id);
    notes[i] = notes[i].copyWith(
      bodyMd: body,
      title: title ?? notes[i].title,
      version: Value((notes[i].version ?? 0) + 1),
    );
    changed();
  }

  @override
  Future<String> dailyNote(String date, String inboxId) async {
    final existing = notes.where((n) => n.dailyDate == date).firstOrNull;
    return existing?.id ??
        create(listId: inboxId, title: 'Daily: $date', dailyDate: date);
  }
}

class FakeCalendarRepo extends Fake implements CalendarRepo {
  final calendars = <CalendarRow>[];
  final items = <CalendarItem>[];
  final shown = <(String, bool)>[];
  final _changes = _Changes();

  void changed() => _changes.changed();

  @override
  Stream<List<CalendarRow>> watchCalendars() =>
      _changes.watch(() => List.of(calendars));

  @override
  Future<void> setShown(String id, bool value) async {
    shown.add((id, value));
    final i = calendars.indexWhere((c) => c.id == id);
    calendars[i] = calendars[i].copyWith(shown: value);
    changed();
  }

  @override
  Stream<CalendarRange> watchRange(DateTime start, DateTime end) =>
      _changes.watch(() {
        final hidden = {
          for (final c in calendars)
            if (!c.shown) c.name,
        };
        final inRange = [
          for (final i in items)
            if (i.end.isAfter(start) &&
                i.start.isBefore(end) &&
                !hidden.contains(i.calendarName))
              i,
        ]..sort((a, b) => a.start.compareTo(b.start));
        return CalendarRange(
          allDay: [
            for (final i in inRange)
              if (i.allDay) i,
          ],
          timed: [
            for (final i in inRange)
              if (!i.allDay) i,
          ],
        );
      });
}

class FakeSettingsRepo extends Fake implements SettingsRepo {
  UserSettingsRow? settingsRow = const UserSettingsRow(
    id: 's1',
    userId: me,
    timeZone: 'UTC',
    weekStart: 1,
  );
  GoogleStatusRow? google;
  AppleStatusRow? apple;
  final zones = <String>[];
  final _changes = _Changes();

  void changed() => _changes.changed();

  @override
  Stream<UserSettingsRow?> watchSettings() => _changes.watch(() => settingsRow);

  @override
  Future<UserSettingsRow?> settings() async => settingsRow;

  @override
  Stream<GoogleStatusRow?> watchGoogleStatus() => _changes.watch(() => google);

  @override
  Stream<AppleStatusRow?> watchAppleStatus() => _changes.watch(() => apple);

  @override
  Future<void> setTimeZone(String zone) async {
    zones.add(zone);
    settingsRow = settingsRow?.copyWith(timeZone: zone);
    changed();
  }
}

class FakeGoogleApi extends Fake implements GoogleApi {
  final retried = <String>[];
  final calls = <String>[];
  bool offline = false;
  Uri connectUrl = Uri.parse(
    'https://accounts.google.test/o/oauth2/v2/auth?state=s1',
  );

  @override
  Future<void> retryTask(String taskId) async {
    if (offline) throw const SocketException('offline');
    retried.add(taskId);
  }

  @override
  Future<Uri> connect() async {
    calls.add('connect');
    return connectUrl;
  }

  @override
  Future<void> disconnect() async => calls.add('disconnect');

  @override
  Future<void> syncNow() async => calls.add('sync-now');
}

class FakeAppleApi extends Fake implements AppleApi {
  final calls = <String>[];

  /// The next calls throw this error.
  Object? error;

  Future<void> _call(String call) async {
    calls.add(call);
    if (error case final e?) throw e;
  }

  @override
  Future<void> connect({required String appleId, required String password}) =>
      _call('connect $appleId $password');

  @override
  Future<void> disconnect() => _call('disconnect');

  @override
  Future<void> syncNow() => _call('sync-now');
}

class FakeListsApi extends Fake implements ListsApi {
  final calls = <String>[];
  String? joinError;

  /// The first n invite calls get not_found, like a list that is not uploaded yet.
  int inviteNotFound = 0;

  @override
  Future<Invite> createInvite(String listId) async {
    calls.add('invite $listId');
    if (inviteNotFound-- > 0) throw const ApiException('not_found', 404);
    return Invite(code: 'ABCD-1234', expiresAt: DateTime(2026, 12, 13));
  }

  @override
  Future<String> join(String code) async {
    calls.add('join $code');
    final error = joinError;
    if (error != null) throw ApiException(error, 410);
    return 'us';
  }

  @override
  Future<void> removeMember(String listId, String userId) async =>
      calls.add('remove $listId $userId');
}

class FakeProblems extends Fake implements ProblemStore {
  final problems = <UploadProblem>[];
  final _changes = _Changes();

  @override
  Stream<List<UploadProblem>> watch() =>
      _changes.watch(() => List.of(problems));

  @override
  Future<void> remove(String id) async {
    problems.removeWhere((p) => p.id == id);
    _changes.changed();
  }
}

class FakeNotesApi extends Fake implements NotesApi {
  final resolved = <(String, String, bool)>[];

  @override
  Future<void> resolveConflict(
    String noteId,
    String conflictId, {
    required bool keepMine,
  }) async => resolved.add((noteId, conflictId, keepMine));
}

/// Gives the words and the problems that a test calls.
class FakeVoiceInput implements VoiceInput {
  final calls = <String>[];
  ValueChanged<String>? words;
  ValueChanged<VoiceProblem>? problem;

  @override
  final ValueNotifier<VoiceState> state = ValueNotifier(VoiceState.off);

  @override
  Future<void> start({
    required ValueChanged<String> onWords,
    required ValueChanged<VoiceProblem> onProblem,
  }) async {
    calls.add('start');
    words = onWords;
    problem = onProblem;
    state.value = VoiceState.listening;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    state.value = VoiceState.off;
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    state.value = VoiceState.off;
  }
}

/// The app with fake repositories, a fake sync state and a fixed clock.
class Harness {
  Harness._(
    this.services,
    this.tasks,
    this.lists,
    this.notes,
    this.calendar,
    this.settings,
    this.google,
    this.notesApi,
    this.sync,
    this.requests,
  );

  static Future<Harness> create({
    bool loggedIn = true,
    Future<http.Response> Function(http.Request)? api,
    DateTime Function()? now,
  }) async {
    final store = MemoryStore();
    final session = Session(store);
    if (loggedIn) await session.save(userId: me, refreshToken: 'rt1');
    await session.load();
    final requests = <http.Request>[];
    final auth = AuthClient(
      client: MockClient((r) async {
        requests.add(r);
        if (r.url.path == '/oauth/token') return reply(tokens(refresh: 'rt2'));
        return api == null ? reply({}) : api(r);
      }),
      config: const AppConfig(
        apiUrl: 'http://api.test',
        powersyncUrl: 'http://ps.test',
        authUrl: 'http://auth.test',
      ),
      session: session,
      oidc: FakeOidcFlow(),
      isWeb: false,
      now: () => testNow,
    );
    final tasks = FakeTasksRepo();
    final repeats = FakeRepeatsRepo(tasks);
    final lists = FakeListsRepo();
    final notes = FakeNotesRepo();
    final calendar = FakeCalendarRepo();
    final settings = FakeSettingsRepo();
    final google = FakeGoogleApi();
    final apple = FakeAppleApi();
    final notesApi = FakeNotesApi();
    final listsApi = FakeListsApi();
    final problems = FakeProblems();
    final voice = FakeVoiceInput();
    final opened = <Uri>[];
    final sync = ValueNotifier(
      const SyncState('Synced just now · 0 pending', TgSyncKind.synced),
    );
    final services = AppServices(
      config: auth.config,
      auth: auth,
      tasks: tasks,
      lists: lists,
      notes: notes,
      repeats: repeats,
      calendar: calendar,
      settings: settings,
      syncState: sync,
      google: google,
      apple: apple,
      notesApi: notesApi,
      listsApi: listsApi,
      problems: problems,
      voice: voice,
      openUrl: (u) async => opened.add(u),
      userId: () => session.userId,
      now: now ?? () => testNow,
    );
    return Harness._(
        services,
        tasks,
        lists,
        notes,
        calendar,
        settings,
        google,
        notesApi,
        sync,
        requests,
      )
      ..apple = apple
      ..repeats = repeats
      ..listsApi = listsApi
      ..problems = problems
      ..voice = voice
      ..opened = opened;
  }

  final AppServices services;
  final FakeTasksRepo tasks;
  final FakeListsRepo lists;
  final FakeNotesRepo notes;
  final FakeCalendarRepo calendar;
  final FakeSettingsRepo settings;
  final FakeGoogleApi google;
  final FakeNotesApi notesApi;
  late final FakeAppleApi apple;
  late final FakeRepeatsRepo repeats;
  late final FakeListsApi listsApi;
  late final FakeProblems problems;
  late final FakeVoiceInput voice;
  late final List<Uri> opened;
  final ValueNotifier<SyncState> sync;
  final List<http.Request> requests;

  Future<void> pump(
    WidgetTester tester, {
    double width = 1280,
    double height = 900,
    String location = Routes.today,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      appRoot(services, buildRouter(services, initialLocation: location)),
    );
    await tester.pumpAndSettle();
  }
}
