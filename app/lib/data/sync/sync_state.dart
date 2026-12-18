import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';

import '../../ui/kit/props.dart';
import '../auth/auth_client.dart';
import 'upload_problems.dart';

/// The facts that make the sync label.
class SyncInputs {
  const SyncInputs({
    required this.connected,
    required this.uploading,
    required this.downloading,
    required this.lastSyncedAt,
    required this.pending,
    required this.problems,
    required this.authFailed,
    required this.updateRequired,
  });

  final bool connected;
  final bool uploading;
  final bool downloading;
  final DateTime? lastSyncedAt;
  final int pending;
  final int problems;
  final bool authFailed;
  final bool updateRequired;
}

class SyncState {
  const SyncState(this.label, this.kind, {this.pending = 0});

  final String label;
  final TgSyncKind kind;

  /// The local changes that the server does not have yet.
  final int pending;

  @override
  bool operator ==(Object other) =>
      other is SyncState &&
      other.label == label &&
      other.kind == kind &&
      other.pending == pending;

  @override
  int get hashCode => Object.hash(label, kind, pending);
}

/// "just now", "5m ago", "2h ago" or "3d ago".
String timeAgo(Duration d) {
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  return '${d.inDays}d ago';
}

/// The sync label, ported from money-tracker `syncState.ts`. The first rule
/// that matches wins.
SyncState deriveSyncState(SyncInputs s, DateTime now) {
  final state = _label(s, now);
  return SyncState(state.label, state.kind, pending: s.pending);
}

SyncState _label(SyncInputs s, DateTime now) {
  if (s.updateRequired) {
    return const SyncState('Update required', TgSyncKind.error);
  }
  if (s.authFailed) return const SyncState('Log in again', TgSyncKind.error);
  if (s.problems > 0) {
    return SyncState(
      'Needs attention · ${s.problems} ${s.problems == 1 ? 'problem' : 'problems'}',
      TgSyncKind.attention,
    );
  }
  if (!s.connected) {
    return SyncState('Offline · ${s.pending} pending', TgSyncKind.offline);
  }
  if (s.uploading || s.downloading) {
    return SyncState('Syncing · ${s.pending} pending', TgSyncKind.syncing);
  }
  final last = s.lastSyncedAt;
  if (last != null) {
    return SyncState(
      'Synced ${timeAgo(now.difference(last))} · ${s.pending} pending',
      TgSyncKind.synced,
    );
  }
  return const SyncState('Not synced yet', TgSyncKind.notSynced);
}

/// Watches the database, the upload problems and the auth state, and keeps
/// the sync label up to date.
class SyncStateService {
  SyncStateService({
    required this.db,
    required this.problems,
    required this.auth,
    required this.updateRequired,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _subs.add(db.statusStream.listen((_) => _refresh()));
    _subs.add(
      problems.watchCount().listen((n) {
        _problems = n;
        _refresh();
      }),
    );
    auth.status.addListener(_refresh);
    updateRequired.addListener(_refresh);
    // The pending count and the "ago" text change without a status event.
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    _refresh();
  }

  final PowerSyncDatabase db;
  final UploadProblems problems;
  final AuthClient auth;
  final ValueNotifier<bool> updateRequired;
  final DateTime Function() _now;
  final _subs = <StreamSubscription<Object?>>[];
  late final Timer _timer;
  int _problems = 0;

  final state = ValueNotifier(
    const SyncState('Not synced yet', TgSyncKind.notSynced),
  );

  Future<void> _refresh() async {
    final status = db.currentStatus;
    final stats = await db.getUploadQueueStats();
    state.value = deriveSyncState(
      SyncInputs(
        connected: status.connected,
        uploading: status.uploading,
        downloading: status.downloading,
        lastSyncedAt: status.lastSyncedAt,
        pending: stats.count,
        problems: _problems,
        authFailed: auth.status.value == AuthStatus.failed,
        updateRequired: updateRequired.value,
      ),
      _now(),
    );
  }

  void dispose() {
    _timer.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    auth.status.removeListener(_refresh);
    updateRequired.removeListener(_refresh);
  }
}
