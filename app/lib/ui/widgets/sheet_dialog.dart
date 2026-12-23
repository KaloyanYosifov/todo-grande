import 'package:flutter/material.dart';

import '../components/components.dart';
import '../shell.dart' show isPhone;

/// Shows a sheet from [builder] as a dialog with no frame of its own. The
/// sheet draws the card.
Future<T?> showSheetDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showDialog<T>(
  context: context,
  builder: (dialog) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    child: builder(dialog),
  ),
);

/// Shows a sheet as a dialog on a wide screen. On a phone it comes from the
/// bottom, over the nav bar.
Future<T?> showSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  if (!isPhone(context)) {
    return showSheetDialog<T>(context: context, builder: builder);
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheet) =>
        Padding(padding: MediaQuery.viewInsetsOf(sheet), child: builder(sheet)),
  );
}

/// One answer of a question.
class Answer<T> {
  const Answer(
    this.label,
    this.value, {
    this.variant = TgButtonVariant.primary,
    this.semanticsLabel,
  });

  final String label;
  final T value;
  final TgButtonVariant variant;
  final String? semanticsLabel;
}

/// Asks [question] with the [answers] and Cancel. It returns null for Cancel.
Future<T?> ask<T>(
  BuildContext context, {
  required IconData icon,
  required String question,
  required List<Answer<T>> answers,
  String? text,
  TgTone tone = TgTone.neutral,
}) => showSheetDialog<T>(
  context: context,
  builder: (dialog) => TgQuestion(
    TgQuestionProps(
      icon: icon,
      tone: tone,
      question: question,
      text: text,
      actions: [
        for (final a in answers)
          TgButton(
            TgButtonProps(
              label: a.label,
              semanticsLabel: a.semanticsLabel,
              variant: a.variant,
              onPressed: () => Navigator.of(dialog).pop(a.value),
            ),
          ),
        TgButton(
          TgButtonProps(
            label: 'Cancel',
            variant: TgButtonVariant.text,
            onPressed: () => Navigator.of(dialog).pop(),
          ),
        ),
      ],
    ),
  ),
);

/// Asks before an action that the user cannot undo. It returns true for yes.
Future<bool> confirm(
  BuildContext context,
  String question, {
  String? text,
  String action = 'Delete',
  IconData icon = Icons.delete_outline,
}) async =>
    await ask<bool>(
      context,
      icon: icon,
      tone: TgTone.danger,
      question: question,
      text: text,
      answers: [
        Answer(
          action,
          true,
          variant: TgButtonVariant.danger,
          semanticsLabel: 'Confirm ${action.toLowerCase()}',
        ),
      ],
    ) ??
    false;
