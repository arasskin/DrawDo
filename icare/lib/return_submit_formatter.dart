import 'dart:async';
import 'package:flutter/services.dart';

/// iOS sends the default Return key as a newline edit for multiline fields.
/// Submit that single keystroke while preserving wrapping and multiline paste.
class ReturnSubmitFormatter extends TextInputFormatter {
  ReturnSubmitFormatter(this.onReturn);
  final VoidCallback onReturn;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final selection = oldValue.selection;
    if (selection.isValid &&
        oldValue.composing.isCollapsed &&
        newValue.composing.isCollapsed &&
        newValue.text ==
            oldValue.text.replaceRange(selection.start, selection.end, '\n')) {
      scheduleMicrotask(onReturn);
      return oldValue;
    }
    return newValue;
  }
}
