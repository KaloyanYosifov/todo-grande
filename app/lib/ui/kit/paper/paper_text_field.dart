import 'package:flutter/material.dart';

import '../props.dart';
import 'paper_tokens.dart';

Widget paperTextField(BuildContext context, TgTextFieldProps p) {
  // The field itself is the text-field node, with the label as its name. A
  // hidden label stays the name through the hint.
  return TextField(
    controller: p.controller,
    focusNode: p.focusNode,
    obscureText: p.obscure,
    onChanged: p.onChanged,
    onSubmitted: p.onSubmitted,
    keyboardType: p.keyboardType,
    autofocus: p.autofocus,
    maxLines: p.obscure ? 1 : p.maxLines,
    decoration: InputDecoration(
      labelText: p.showLabel ? p.label : null,
      hintText: p.showLabel ? p.hint : (p.hint ?? p.label),
      errorText: p.errorText,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: KSpace.s4,
        vertical: KSpace.s3,
      ),
    ),
  );
}
