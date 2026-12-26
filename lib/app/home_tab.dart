import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Index of the selected bottom navigation tab (0 dashboard, 1 files, 2 logs, 3 settings).
class HomeTabController extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final homeTabProvider = NotifierProvider<HomeTabController, int>(
  HomeTabController.new,
);
