import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperSheet(BuildContext context, TgSheetProps p) {
  final c = KColors.of(context);
  return Container(
    constraints: const BoxConstraints(maxWidth: KLayout.sheetMaxWidth),
    decoration: BoxDecoration(
      color: c.surfaceRaised,
      borderRadius: BorderRadius.circular(KRadius.md),
      boxShadow: KShadow.panel,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: EdgeInsets.fromLTRB(
            p.onClose == null ? KSpace.s4 : KSpace.s2,
            KSpace.s2,
            KSpace.s2,
            KSpace.s2,
          ),
          constraints: const BoxConstraints(minHeight: 56),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: [
              if (p.onClose != null)
                Semantics(
                  container: true,
                  button: true,
                  label: p.closeLabel,
                  excludeSemantics: true,
                  child: IconButton(
                    onPressed: p.onClose,
                    icon: Icon(Icons.close, color: c.text),
                  ),
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    p.title,
                    style: TextStyle(
                      fontSize: KTextSize.xl - 2,
                      fontWeight: KWeight.medium,
                      color: c.text,
                    ),
                  ),
                ),
              ),
              if (p.headerAction != null)
                TextButtonTheme(
                  data: TextButtonThemeData(
                    style: TextButton.styleFrom(
                      foregroundColor: c.primary,
                      textStyle: const TextStyle(
                        fontWeight: KWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                  child: p.headerAction!,
                ),
            ],
          ),
        ),
        Flexible(child: SingleChildScrollView(child: p.child)),
        if (p.actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(KSpace.s3),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: KSpace.s2,
              runSpacing: KSpace.s2,
              children: p.actions,
            ),
          ),
      ],
    ),
  );
}
