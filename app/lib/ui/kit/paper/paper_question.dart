import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_sheet.dart';
import 'paper_tokens.dart';

Widget paperQuestion(BuildContext context, TgQuestionProps p) {
  final c = KColors.of(context);
  final danger = p.tone == TgTone.danger;
  return Container(
    constraints: const BoxConstraints(maxWidth: KLayout.questionMaxWidth),
    decoration: BoxDecoration(
      color: c.surfaceRaised,
      borderRadius: BorderRadius.circular(KRadius.lg),
      boxShadow: KShadow.panel,
    ),
    child: paperSheetTheme(
      context,
      SingleChildScrollView(
        padding: const EdgeInsets.all(KSpace.s5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 48,
                height: 48,
                margin: const EdgeInsets.only(
                  top: KSpace.s1,
                  bottom: KSpace.s3,
                ),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: danger ? c.danger.withValues(alpha: 0.12) : c.fill,
                ),
                child: Icon(
                  p.icon,
                  size: 24,
                  color: danger ? c.danger : c.primary,
                ),
              ),
            ),
            Semantics(
              container: true,
              header: true,
              child: Text(
                p.question,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: KTextSize.lg,
                  fontWeight: KWeight.bold,
                  color: c.text,
                ),
              ),
            ),
            if (p.text != null) ...[
              const SizedBox(height: KSpace.s2),
              Semantics(
                container: true,
                child: Text(
                  p.text!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: KTextSize.md, color: c.textMuted),
                ),
              ),
            ],
            const SizedBox(height: KSpace.s5),
            for (final (i, a) in p.actions.indexed) ...[
              if (i > 0) const SizedBox(height: KSpace.s2),
              a,
            ],
          ],
        ),
      ),
    ),
  );
}
