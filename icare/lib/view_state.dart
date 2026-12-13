import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';

/// Device-local navigation, separate from shared task and drawing data.
final viewState = ViewState();

class ViewState with WidgetsBindingObserver {
  File? _file;
  Timer? _pending;
  Map<String, dynamic> _data = {};

  void load(String path) {
    close();
    _data = {};
    _file = File(path);
    try {
      final decoded = jsonDecode(_file!.readAsStringSync());
      if (decoded is Map<String, dynamic>) _data = decoded;
    } on FileSystemException {
      // A new installation has no saved view yet.
    } on FormatException {
      // Invalid navigation must never prevent access to the user's data.
    }
    WidgetsBinding.instance.addObserver(this);
  }

  int get page {
    final value = _data['page'];
    return value is int && value >= 0 && value <= 2 ? value : 0;
  }

  int get friendId {
    final value = _data['friend'];
    return value is int && value > 0 ? value : 0;
  }

  String? get calendarDay => _date('calendarDay');
  DateTime? get calendarMonth {
    final value = _date('calendarMonth');
    return value == null ? null : DateTime.parse(value);
  }

  String? _date(String key) {
    final value = _data[key];
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      return null;
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null ||
        parsed.year < 1 ||
        parsed.toIso8601String().substring(0, 10) != value) {
      return null;
    }
    return value;
  }

  double scrollOffset(String context) {
    final offsets = _data['scrolls'];
    final value = offsets is Map ? offsets[context] : null;
    return value is num && value.isFinite && value.abs() <= 1e9
        ? value.toDouble()
        : 0;
  }

  void rememberPage(int value) => _set('page', value.clamp(0, 2));
  void rememberFriend(int value) => _set('friend', value);
  void rememberCalendarDay(String? value) => _set('calendarDay', value);
  void rememberCalendarMonth(DateTime value) => _set(
    'calendarMonth',
    DateTime(value.year, value.month).toIso8601String().substring(0, 10),
  );

  void _set(String key, Object? value) {
    if (_file == null || _data[key] == value) return;
    _data[key] = value;
    flush();
  }

  void rememberScroll(String context, double offset) {
    if (_file == null || !offset.isFinite || scrollOffset(context) == offset) {
      return;
    }
    final previous = _data['scrolls'];
    final offsets = previous is Map<String, dynamic>
        ? previous
        : <String, dynamic>{};
    offsets[context] = offset;
    _data['scrolls'] = offsets;
    _pending?.cancel();
    _pending = Timer(const Duration(milliseconds: 150), flush);
  }

  void flush() {
    _pending?.cancel();
    _pending = null;
    final file = _file;
    if (file == null) return;
    try {
      final temporary = File('${file.path}.tmp');
      temporary.writeAsStringSync(jsonEncode(_data), flush: true);
      temporary.renameSync(file.path);
    } on FileSystemException catch (error) {
      debugPrint('Could not save the last view: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  void close() {
    if (_file != null) {
      flush();
      WidgetsBinding.instance.removeObserver(this);
    }
    _file = null;
    _data = {};
  }
}
