import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperButton(BuildContext context, TgButtonProps p) {
  final c = KColors.of(context);
  final Widget child = p.shortcut == null
      ? Text(p.label, overflow: TextOverflow.ellipsis)
      : Row(
          children: [
            Expanded(child: Text(p.label, overflow: TextOverflow.ellipsis)),
            Text(p.shortcut!, style: const TextStyle(fontSize: KTextSize.xs)),
          ],
        );
  final icon = p.icon == null ? null : Icon(p.icon, size: KTextSize.lg);
  final Widget button = switch (p.variant) {
    TgButtonVariant.primary =>
      icon == null
          ? FilledButton(onPressed: p.onPressed, child: child)
          : FilledButton.icon(onPressed: p.onPressed, icon: icon, label: child),
    TgButtonVariant.secondary =>
      icon == null
          ? OutlinedButton(onPressed: p.onPressed, child: child)
          : OutlinedButton.icon(
              onPressed: p.onPressed,
              icon: icon,
              label: child,
            ),
    TgButtonVariant.text =>
      icon == null
          ? TextButton(onPressed: p.onPressed, child: child)
          : TextButton.icon(onPressed: p.onPressed, icon: icon, label: child),
    TgButtonVariant.danger => FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: c.danger,
        foregroundColor: c.knob,
      ),
      onPressed: p.onPressed,
      child: child,
    ),
    TgButtonVariant.dangerSoft => FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: c.danger.withValues(alpha: 0.12),
        foregroundColor: c.danger,
      ),
      onPressed: p.onPressed,
      child: child,
    ),
    TgButtonVariant.dangerText => TextButton(
      style: TextButton.styleFrom(
        foregroundColor: c.danger,
        padding: const EdgeInsets.symmetric(horizontal: KSpace.s2),
      ),
      onPressed: p.onPressed,
      child: child,
    ),
    TgButtonVariant.chip => Material(
      color: p.selected ? c.primary : c.fill,
      borderRadius: BorderRadius.circular(KRadius.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: p.onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.s3,
            vertical: KSpace.s2,
          ),
          child: Text(
            p.label,
            style: TextStyle(
              fontSize: KTextSize.sm,
              fontWeight: KWeight.medium,
              color: p.selected ? c.primaryText : c.text,
            ),
          ),
        ),
      ),
    ),
    TgButtonVariant.round => Material(
      color: p.selected ? c.primary : c.surfaceRaised,
      shape: CircleBorder(
        side: BorderSide(color: p.selected ? c.primary : c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: p.onPressed,
        child: SizedBox(
          width: 32,
          height: 32,
          child: Center(
            child: p.icon == null
                ? Text(
                    p.label,
                    style: TextStyle(fontSize: KTextSize.lg, color: c.text),
                  )
                : Icon(
                    p.icon,
                    size: KTextSize.lg,
                    color: p.selected ? c.primaryText : c.text,
                  ),
          ),
        ),
      ),
    ),
  };
  final label = p.semanticsLabel;
  if (label == null) return button;
  return Semantics(
    container: true,
    label: label,
    button: true,
    excludeSemantics: true,
    enabled: p.onPressed != null,
    child: button,
  );
}
