import 'package:flutter/widgets.dart';

/// Retains a day's viewport while its list is unmounted. Each date owns one
/// controller, so another day cannot overwrite its position through PageStorage.
class DayScrollController extends ScrollController {
  DayScrollController({double initialOffset = 0})
    : _savedOffset = initialOffset,
      super(keepScrollOffset: false);

  double _savedOffset;

  double get retainedOffset => hasClients ? offset : _savedOffset;

  @override
  double get initialScrollOffset => _savedOffset;

  @override
  void detach(ScrollPosition position) {
    if (position.hasPixels) {
      _savedOffset = position.hasContentDimensions
          ? position.pixels.clamp(
              position.minScrollExtent,
              position.maxScrollExtent,
            )
          : position.pixels;
    }
    super.detach(position);
  }
}
