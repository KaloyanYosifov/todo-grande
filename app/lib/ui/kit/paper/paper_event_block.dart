import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperEventBlock(BuildContext context, TgEventBlockProps p) {
  final c = KColors.of(context);
  final color = paperCalendarColor(c, p.colorKey);
  final block = Container(
    clipBehavior: Clip.hardEdge,
    decoration: BoxDecoration(
      color: Color.alphaBlend(color.withValues(alpha: 0.14), c.surfaceRaised),
      borderRadius: BorderRadius.circular(KRadius.sm),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(width: 3, color: color),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KSpace.s1,
              vertical: 2,
            ),
            // A block too short for two lines puts the subtitle after the title.
            child: LayoutBuilder(
              builder: (context, box) {
                final titleStyle = TextStyle(
                  fontSize: KTextSize.xs,
                  color: c.text,
                  fontWeight: KWeight.medium,
                  decoration: p.done ? TextDecoration.lineThrough : null,
                );
                final subtitleStyle = TextStyle(
                  fontSize: KTextSize.xs,
                  color: c.textMuted,
                );
                if (box.maxHeight < 30) {
                  return Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: p.title, style: titleStyle),
                        if (p.subtitle != null)
                          TextSpan(
                            text: '  ${p.subtitle}',
                            style: subtitleStyle,
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Text(
                        p.title,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ),
                    if (p.subtitle != null)
                      Flexible(
                        child: Text(
                          p.subtitle!,
                          overflow: TextOverflow.ellipsis,
                          style: subtitleStyle,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
  final framed = p.dashed
      ? CustomPaint(foregroundPainter: PaperDashedBorder(color), child: block)
      : block;
  return Semantics(
    container: true,
    label: p.subtitle == null ? p.title : '${p.title}, ${p.subtitle}',
    button: p.onTap != null,
    excludeSemantics: true,
    child: GestureDetector(
      onTap: p.onTap,
      child: MouseRegion(
        cursor: p.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: framed,
      ),
    ),
  );
}

/// Paints a dashed rounded border, for a task that Google moved.
class PaperDashedBorder extends CustomPainter {
  const PaperDashedBorder(this.color);

  final Color color;

  static const _dash = 4.0;
  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final rect = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.5),
      const Radius.circular(KRadius.sm),
    );
    for (final metric in (Path()..addRRect(rect)).computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += _dash + _gap) {
        canvas.drawPath(metric.extractPath(d, d + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(PaperDashedBorder old) => old.color != color;
}
