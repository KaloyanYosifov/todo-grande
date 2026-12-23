import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/sync/upload_problems.dart';
import '../components/components.dart';
import '../shell.dart';
import '../widgets/watch.dart';
import 'task_sheet.dart';

String problemText(UploadProblem p) => switch (p.code) {
  'forbidden' => 'You are not a member of this list.',
  'invalid_assignee' => 'The assignee is not a member of the list.',
  'inbox_protected' => 'The Inbox list cannot be deleted.',
  'forbidden_field' => 'This change is not allowed.',
  'unknown_table' => 'This change is not allowed.',
  'invalid_request' || 'too_large' => 'The server did not accept this change.',
  _ => p.message.isEmpty ? 'The server did not accept this change.' : p.message,
};

String _tableName(String table) => switch (table) {
  'tasks' => 'Task',
  'notes' => 'Note',
  'lists' => 'List',
  'calendars' => 'Calendar',
  'repeats' => 'Repeat',
  _ => table,
};

String _rowTitle(UploadProblem p) {
  try {
    final data = jsonDecode(p.data) as Map<String, dynamic>;
    return (data['title'] ?? data['name'] ?? p.rowId) as String;
  } on Object {
    return p.rowId;
  }
}

/// The writes that the server did not accept. After a reject, the next write
/// checkpoint puts back the server row, so Discard only removes the problem.
class SyncProblemsScreen extends StatelessWidget {
  const SyncProblemsScreen({super.key});

  Future<void> _retry(BuildContext context, UploadProblem p) async {
    final s = AppScope.of(context);
    switch (p.tableName) {
      case 'tasks':
        if (await showTaskSheet(context, taskId: p.rowId)) {
          await s.problems.remove(p.id);
        }
      case 'notes':
        await s.problems.remove(p.id);
        if (context.mounted) context.go('${Routes.note(p.rowId)}?edit=1');
      case 'repeats':
        await s.problems.remove(p.id);
        if (context.mounted) context.go(Routes.today);
      default:
        await s.problems.remove(p.id);
        if (context.mounted) context.go(Routes.lists);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return TgPage(
      TgPageProps(
        title: 'Sync problems',
        header: const PhoneSyncLabel(),
        maxWidth: pageWidth(context),
        body: Watch<List<UploadProblem>>(
          stream: () => s.problems.watch(),
          builder: (context, snap) {
            final problems = snap.data ?? const <UploadProblem>[];
            if (problems.isEmpty) {
              return const TgEmpty(TgEmptyProps(message: 'No sync problems'));
            }
            return pageBody(
              context,
              ListView(
                children: [
                  for (final p in problems)
                    TgItemRow(
                      TgItemRowProps(
                        title: _rowTitle(p),
                        subtitle:
                            '${_tableName(p.tableName)} · ${problemText(p)}',
                        actions: [
                          TgButton(
                            TgButtonProps(
                              label: 'Edit and retry',
                              semanticsLabel: 'Edit and retry ${_rowTitle(p)}',
                              variant: TgButtonVariant.secondary,
                              onPressed: () => _retry(context, p),
                            ),
                          ),
                          TgButton(
                            TgButtonProps(
                              label: 'Discard',
                              semanticsLabel: 'Discard ${_rowTitle(p)}',
                              variant: TgButtonVariant.text,
                              onPressed: () => s.problems.remove(p.id),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
