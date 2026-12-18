import 'package:flutter/material.dart';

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
    child: builder(dialog),
  ),
);
