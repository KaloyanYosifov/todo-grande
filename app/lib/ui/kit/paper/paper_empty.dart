import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperEmpty(BuildContext context, TgEmptyProps p) {
  final c = KColors.of(context);
  return Padding(
    padding: const EdgeInsets.all(KSpace.s7),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            p.message,
            textAlign: TextAlign.center,
            style: TextStyle(color: c.textMuted, fontSize: KTextSize.md),
          ),
          if (p.action != null) ...[
            const SizedBox(height: KSpace.s3),
            p.action!,
          ],
        ],
      ),
    ),
  );
}
