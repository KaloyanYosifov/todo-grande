import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperBrand(BuildContext context, TgBrandProps p) {
  final c = KColors.of(context);
  final markSize = p.large ? 56.0 : 34.0;
  final mark = Container(
    width: markSize,
    height: markSize,
    decoration: BoxDecoration(
      color: c.chalkBg,
      borderRadius: BorderRadius.circular(p.large ? KRadius.md + 2 : 6),
      image: const DecorationImage(
        image: AssetImage(KAssets.chalk),
        fit: BoxFit.cover,
        opacity: 0.25,
      ),
    ),
    child: Icon(Icons.check, size: markSize * 0.53, color: c.chalkGreen),
  );
  final title = Text(
    p.title,
    style: TextStyle(
      fontSize: p.large ? KTextSize.xxl : KTextSize.lg,
      fontWeight: KWeight.bold,
      color: c.text,
    ),
  );
  final subtitle = p.subtitle == null
      ? null
      : Text(
          p.subtitle!,
          textAlign: p.large ? TextAlign.center : TextAlign.start,
          style: TextStyle(
            fontSize: p.large ? KTextSize.md : KTextSize.xs,
            color: c.textMuted,
          ),
        );
  if (p.large) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(height: KSpace.s4),
        title,
        if (subtitle != null) ...[const SizedBox(height: KSpace.s1), subtitle],
      ],
    );
  }
  return Row(
    children: [
      mark,
      const SizedBox(width: KSpace.s3),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [title, ?subtitle],
        ),
      ),
    ],
  );
}
