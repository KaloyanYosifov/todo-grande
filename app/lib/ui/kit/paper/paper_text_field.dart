import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperTextField(BuildContext context, TgTextFieldProps p) {
  // The field itself is the text-field node, with the label as its name. A
  // hidden label stays the name through the hint.
  final multiLine = !p.obscure && p.maxLines != 1;
  final c = KColors.of(context);
  final areaBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(KRadius.md),
    borderSide: BorderSide(color: c.border),
  );
  return TextField(
    controller: p.controller,
    focusNode: p.focusNode,
    obscureText: p.obscure,
    onChanged: p.onChanged,
    onSubmitted: p.onSubmitted,
    keyboardType: p.keyboardType,
    autofocus: p.autofocus,
    maxLines: p.obscure ? 1 : p.maxLines,
    minLines: multiLine && !p.bare ? 6 : null,
    style: p.bare ? TextStyle(fontSize: KTextSize.lg, color: c.text) : null,
    decoration: p.bare
        ? InputDecoration(
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            isDense: true,
            hintText: p.hint ?? p.label,
            errorText: p.errorText,
            contentPadding: const EdgeInsets.symmetric(vertical: KSpace.s2),
          )
        : InputDecoration(
            border: multiLine ? areaBorder : null,
            enabledBorder: multiLine ? areaBorder : null,
            alignLabelWithHint: multiLine,
            labelText: p.showLabel ? p.label : null,
            hintText: p.showLabel ? p.hint : (p.hint ?? p.label),
            errorText: p.errorText,
            isDense: true,
            prefixIcon: p.prefixIcon == null
                ? null
                : Icon(p.prefixIcon, size: KTextSize.lg, color: c.textMuted),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 36,
              minHeight: 0,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: KSpace.s4,
              vertical: KSpace.s3,
            ),
          ),
  );
}
