import 'package:flutter_test/flutter_test.dart';
import 'package:todo_grande/data/sync/sync_state.dart';
import 'package:todo_grande/ui/kit/props.dart';

void main() {
  final now = DateTime.utc(2026, 12, 6, 10);
  SyncInputs base({
    bool connected = true,
    bool uploading = false,
    bool downloading = false,
    DateTime? lastSyncedAt,
    int pending = 0,
    int problems = 0,
    bool authFailed = false,
    bool updateRequired = false,
  }) => SyncInputs(
    connected: connected,
    uploading: uploading,
    downloading: downloading,
    lastSyncedAt: lastSyncedAt,
    pending: pending,
    problems: problems,
    authFailed: authFailed,
    updateRequired: updateRequired,
  );

  final cases = <(String, SyncInputs, String, TgSyncKind)>[
    (
      'update first',
      base(updateRequired: true, authFailed: true, problems: 2),
      'Update required',
      TgSyncKind.error,
    ),
    (
      'auth next',
      base(authFailed: true, problems: 2, connected: false),
      'Log in again',
      TgSyncKind.error,
    ),
    (
      'problems',
      base(problems: 2, connected: false),
      'Needs attention · 2 problems',
      TgSyncKind.attention,
    ),
    (
      'one problem',
      base(problems: 1),
      'Needs attention · 1 problem',
      TgSyncKind.attention,
    ),
    (
      'offline',
      base(connected: false, pending: 1, uploading: true),
      'Offline · 1 pending',
      TgSyncKind.offline,
    ),
    (
      'uploading',
      base(uploading: true, pending: 3),
      'Syncing · 3 pending',
      TgSyncKind.syncing,
    ),
    (
      'downloading',
      base(downloading: true, lastSyncedAt: now),
      'Syncing · 0 pending',
      TgSyncKind.syncing,
    ),
    (
      'synced',
      base(lastSyncedAt: now.subtract(const Duration(minutes: 5)), pending: 0),
      'Synced 5m ago · 0 pending',
      TgSyncKind.synced,
    ),
    (
      'synced now',
      base(lastSyncedAt: now.subtract(const Duration(seconds: 10))),
      'Synced just now · 0 pending',
      TgSyncKind.synced,
    ),
    ('never synced', base(), 'Not synced yet', TgSyncKind.notSynced),
  ];

  for (final (name, inputs, label, kind) in cases) {
    test(name, () {
      final state = deriveSyncState(inputs, now);
      expect(state.label, label);
      expect(state.kind, kind);
    });
  }
}
