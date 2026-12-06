import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperGroup(BuildContext context, TgGroupProps p) {
  final c = KColors.of(context);
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        padding: const EdgeInsets.fromLTRB(
          KSpace.s4,
          KSpace.s4,
          KSpace.s4,
          KSpace.s1,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: Semantics(
          header: true,
          child: Text(
            p.title.toUpperCase(),
            style: TextStyle(
              fontSize: KTextSize.xs,
              color: c.textMuted,
              fontWeight: KWeight.bold,
              letterSpacing: 1,
            ),
          ),
        ),
      ),
      ...p.children,
    ],
  );
}
