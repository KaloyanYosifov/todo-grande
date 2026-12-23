import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

/// Marks the inside of a sheet, where groups are boxes and rows have icons.
class PaperSheetScope extends InheritedWidget {
  const PaperSheetScope({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PaperSheetScope>() != null;

  @override
  bool updateShouldNotify(PaperSheetScope oldWidget) => false;
}

/// The small square of an icon in a row of a sheet.
Widget paperIconTile(KColors c, IconData icon) => Container(
  width: 30,
  height: 30,
  decoration: BoxDecoration(
    color: c.fill,
    borderRadius: BorderRadius.circular(KRadius.md),
  ),
  child: Icon(icon, size: 18, color: c.primary),
);

/// The buttons of a sheet are taller and rounder than those of a page.
Widget paperSheetTheme(BuildContext context, Widget child) {
  final theme = Theme.of(context);
  final c = KColors.of(context);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(KRadius.button),
  );
  const size = Size(0, 44);
  final text = theme.textTheme.labelLarge?.copyWith(
    fontSize: KTextSize.md,
    fontWeight: KWeight.bold,
    letterSpacing: 0,
  );
  return Theme(
    data: theme.copyWith(
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: size,
          shape: shape,
          textStyle: text,
          visualDensity: VisualDensity.standard,
        ).merge(theme.filledButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: size,
          shape: shape,
          textStyle: text,
          visualDensity: VisualDensity.standard,
        ).merge(theme.outlinedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.textMuted,
          minimumSize: size,
          shape: shape,
          textStyle: text,
          visualDensity: VisualDensity.standard,
        ).merge(theme.textButtonTheme.style),
      ),
    ),
    child: PaperSheetScope(child: child),
  );
}

Widget paperSheet(BuildContext context, TgSheetProps p) {
  final c = KColors.of(context);
  // On a phone the sheet stands on the bottom edge.
  final bottom = ModalRoute.of(context) is ModalBottomSheetRoute;
  const radius = Radius.circular(KRadius.lg);
  final leading = p.leading;
  final start = p.startAction;
  final header = Padding(
    // The tap area of a checkbox is larger than its circle.
    padding: EdgeInsets.fromLTRB(
      leading == null ? KSpace.s5 : KSpace.s2,
      KSpace.s4,
      KSpace.s4,
      KSpace.s2,
    ),
    child: Row(
      children: [
        if (leading != null) ...[leading, const SizedBox(width: KSpace.s1)],
        Expanded(
          child:
              p.titleField ??
              Semantics(
                header: true,
                child: Text(
                  p.title,
                  style: TextStyle(
                    fontSize: KTextSize.lg,
                    fontWeight: KWeight.bold,
                    color: c.text,
                  ),
                ),
              ),
        ),
        if (p.onClose != null)
          Semantics(
            container: true,
            button: true,
            label: p.closeLabel,
            excludeSemantics: true,
            onTap: p.onClose,
            child: IconButton(
              onPressed: p.onClose,
              style: IconButton.styleFrom(
                backgroundColor: c.fill,
                minimumSize: const Size.square(34),
                padding: EdgeInsets.zero,
              ),
              icon: Icon(Icons.close, size: 18, color: c.textMuted),
            ),
          )
        else
          const SizedBox(height: 40),
      ],
    ),
  );
  final footer = bottom
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: KSpace.s2,
          children: [...p.actions.reversed, ?start],
        )
      : OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.end,
          children: [
            start ?? const SizedBox.shrink(),
            Wrap(spacing: KSpace.s2, children: p.actions),
          ],
        );
  return Semantics(
    container: true,
    explicitChildNodes: true,
    label: p.titleField == null ? null : p.title,
    child: Container(
      constraints: BoxConstraints(
        maxWidth: bottom ? double.infinity : KLayout.sheetMaxWidth,
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: bottom
            ? const BorderRadius.vertical(top: radius)
            : const BorderRadius.all(radius),
        boxShadow: KShadow.panel,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: paperSheetTheme(
          context,
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (bottom)
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: KSpace.s2),
                    decoration: BoxDecoration(
                      color: c.control,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              header,
              if (p.tags.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    leading == null ? KSpace.s5 : 60,
                    0,
                    KSpace.s5,
                    KSpace.s4,
                  ),
                  child: Wrap(
                    spacing: KSpace.s2,
                    runSpacing: KSpace.s2,
                    children: p.tags,
                  ),
                ),
              Flexible(child: SingleChildScrollView(child: p.child)),
              if (p.actions.isNotEmpty || start != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    KSpace.s5,
                    KSpace.s2,
                    KSpace.s5,
                    KSpace.s5 +
                        (bottom ? MediaQuery.paddingOf(context).bottom : 0),
                  ),
                  child: footer,
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
