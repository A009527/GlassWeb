import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True while the app is in the foreground. Heavy UI work (stats polling, log
/// flushes, animations) pauses when it is false so returning from recents is smooth.
class AppResumedController extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool value) {
    if (state != value) state = value;
  }
}

final appResumedProvider = NotifierProvider<AppResumedController, bool>(
  AppResumedController.new,
);
