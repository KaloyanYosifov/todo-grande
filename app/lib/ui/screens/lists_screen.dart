import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_scope.dart';
import '../../app/router.dart';
import '../../data/api/google_api.dart' show ApiException;
import '../../data/api/lists_api.dart';
import '../../data/db/app_database.dart';
import '../../data/repos/lists_repo.dart';
import '../components/components.dart';
import '../shell.dart';
import '../widgets/sheet_dialog.dart';
import '../widgets/watch.dart';

String joinErrorText(String code) => switch (code) {
  'invite_used' => 'This code was already used.',
  'invite_expired' => 'This code expired. Ask for a new one.',
  'invite_invalid' => 'This code is not valid.',
  'rate_limited' => 'Too many tries. Wait a minute.',
  _ => 'The code did not work. Try again.',
};

/// The Create and Join buttons have one width, so their fields line up.
const _actionWidth = 96.0;

/// The lists: create, rename, delete, share, join, and the members.
class ListsScreen extends StatefulWidget {
  const ListsScreen({super.key});

  @override
  State<ListsScreen> createState() => _ListsScreenState();
}

class _ListsScreenState extends State<ListsScreen> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  Stream<List<ListRow>>? _lists;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _lists ??= AppScope.of(context).lists.watchLists();
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _api(
    Future<void> Function() action, {
    String Function(String code)? message,
  }) async {
    try {
      await action();
      if (mounted) setState(() => _error = null);
    } on ApiException catch (e) {
      if (mounted) {
        setState(
          () => _error =
              message?.call(e.code) ?? 'The server did not accept this ($e).',
        );
      }
    } on Object {
      if (mounted) {
        setState(() => _error = 'The server cannot be reached. Try again.');
      }
    }
  }

  Future<void> _rename(ListRow list) async {
    final name = await showSheetDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(name: list.name),
    );
    if (name != null && name.isNotEmpty && mounted) {
      await AppScope.of(context).lists.rename(list.id, name);
    }
  }

  /// A new list reaches the server only after its upload, so a share right
  /// after the create gets not_found for a short time.
  static Future<Invite> _createInvite(ListsApi api, String listId) async {
    for (var wait = const Duration(milliseconds: 500); ; wait *= 2) {
      try {
        return await api.createInvite(listId);
      } on ApiException catch (e) {
        if (e.code != 'not_found' || wait > const Duration(seconds: 4)) rethrow;
      }
      await Future<void>.delayed(wait);
    }
  }

  Future<void> _share(ListRow list) => _api(() async {
    final invite = await _createInvite(AppScope.of(context).listsApi, list.id);
    if (!mounted) return;
    await showSheetDialog<void>(
      context: context,
      builder: (dialog) => TgSheet(
        TgSheetProps(
          title: 'Share ${list.name}',
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Give this code to the person who joins. It works once.',
                ),
                const SizedBox(height: 8),
                // SelectableText has no text node in the web semantics tree, so a screen reader needs the label.
                Semantics(
                  label: invite.code,
                  excludeSemantics: true,
                  child: SelectableText(
                    invite.code,
                    style: const TextStyle(
                      fontFamily: 'DroidSansMono',
                      fontSize: 22,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TgButton(
              TgButtonProps(
                label: 'Copy',
                semanticsLabel: 'Copy code',
                variant: TgButtonVariant.secondary,
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: invite.code)),
              ),
            ),
            TgButton(
              TgButtonProps(
                label: 'Done',
                onPressed: () => Navigator.of(dialog).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  });

  Widget _list(AppServices s, ListRow list) => Watch<List<Member>>(
    stream: () => s.lists.watchMembers(list.id),
    inputs: [list.id],
    builder: (context, snap) {
      final members = snap.data ?? const <Member>[];
      final me = s.userId();
      // The member role is the truth. Before the members sync, the owner id decides.
      final iOwn = members.isEmpty
          ? list.ownerId == me
          : members.any((m) => m.userId == me && m.isOwner);
      return TgGroup(
        TgGroupProps(
          title: list.name,
          children: [
            for (final m in members)
              TgItemRow(
                TgItemRowProps(
                  title: m.name,
                  subtitle: m.isOwner ? 'owner' : 'member',
                  actions: [
                    if (iOwn && m.userId != me && !list.isInbox)
                      TgButton(
                        TgButtonProps(
                          label: 'Remove',
                          semanticsLabel: 'Remove ${m.name}',
                          variant: TgButtonVariant.text,
                          onPressed: () async {
                            if (await confirm(
                              context,
                              'Remove ${m.name} from ${list.name}?',
                              text:
                                  'The list goes away for them. Their tasks '
                                  'stay here with no assignee.',
                              action: 'Remove',
                              icon: Icons.person_remove_outlined,
                            )) {
                              await _api(
                                () =>
                                    s.listsApi.removeMember(list.id, m.userId),
                              );
                            }
                          },
                        ),
                      ),
                    if (!iOwn && m.userId == me)
                      TgButton(
                        TgButtonProps(
                          label: 'Leave',
                          semanticsLabel: 'Leave ${list.name}',
                          variant: TgButtonVariant.text,
                          onPressed: () async {
                            if (await confirm(
                              context,
                              'Leave ${list.name}?',
                              text:
                                  'You no longer see its tasks and notes. '
                                  'To come back, you need a new code.',
                              action: 'Leave',
                              icon: Icons.logout,
                            )) {
                              await _api(
                                () =>
                                    s.listsApi.removeMember(list.id, m.userId),
                              );
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Wrap(
                spacing: 8,
                children: [
                  if (iOwn)
                    TgButton(
                      TgButtonProps(
                        label: 'Rename',
                        semanticsLabel: 'Rename ${list.name}',
                        variant: TgButtonVariant.text,
                        onPressed: () => _rename(list),
                      ),
                    ),
                  if (iOwn && !list.isInbox)
                    TgButton(
                      TgButtonProps(
                        label: 'Share',
                        semanticsLabel: 'Share ${list.name}',
                        variant: TgButtonVariant.secondary,
                        onPressed: () => _share(list),
                      ),
                    ),
                  if (iOwn && !list.isInbox)
                    TgButton(
                      TgButtonProps(
                        label: 'Delete',
                        semanticsLabel: 'Delete ${list.name}',
                        variant: TgButtonVariant.text,
                        onPressed: () async {
                          if (await confirm(
                            context,
                            'Delete this list?',
                            text:
                                '"${list.name}" and all its tasks and notes '
                                'go away for all members. You cannot undo '
                                'this.',
                          )) {
                            await s.lists.delete(list.id);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return TgPage(
      TgPageProps(
        title: 'Lists',
        header: const PhoneSyncLabel(),
        // The phone nav has no Settings item, so the Lists screen opens it.
        actions: [
          if (isPhone(context))
            TgButton(
              TgButtonProps(
                label: 'Settings',
                semanticsLabel: 'Settings',
                icon: Icons.settings_outlined,
                variant: TgButtonVariant.text,
                onPressed: () => context.go(Routes.settings),
              ),
            ),
        ],
        maxWidth: pageWidth(context),
        body: StreamBuilder<List<ListRow>>(
          stream: _lists,
          builder: (context, snap) => pageBody(
            context,
            ListView(
              children: [
                if (_error != null)
                  TgAlert(TgAlertProps(message: _error!, tone: TgTone.danger)),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Expanded(
                        child: TgTextField(
                          TgTextFieldProps(
                            label: 'New list',
                            controller: _name,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: _actionWidth,
                        child: TgButton(
                          TgButtonProps(
                            label: 'Create',
                            semanticsLabel: 'Create list',
                            onPressed: () async {
                              final name = _name.text.trim();
                              if (name.isEmpty) return;
                              await s.lists.create(name);
                              _name.clear();
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: TgTextField(
                          TgTextFieldProps(
                            label: 'Invite code',
                            controller: _code,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: _actionWidth,
                        child: TgButton(
                          TgButtonProps(
                            label: 'Join',
                            semanticsLabel: 'Join a list',
                            variant: TgButtonVariant.secondary,
                            onPressed: () => _api(() async {
                              await s.listsApi.join(_code.text.trim());
                              _code.clear();
                            }, message: joinErrorText),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final list in snap.data ?? const <ListRow>[])
                  _list(s, list),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks for a new list name. It owns its controller, so the controller lives
/// until the close animation ends.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name});

  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TgSheet(
    TgSheetProps(
      title: 'Rename list',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
        child: TgTextField(
          TgTextFieldProps(
            label: 'Name',
            controller: _controller,
            autofocus: true,
          ),
        ),
      ),
      actions: [
        TgButton(
          TgButtonProps(
            label: 'Cancel',
            variant: TgButtonVariant.text,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        TgButton(
          TgButtonProps(
            label: 'Save',
            semanticsLabel: 'Save name',
            onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          ),
        ),
      ],
    ),
  );
}
