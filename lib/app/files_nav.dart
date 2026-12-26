import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Directory (relative to the site document root) that the Files tab is
/// currently showing. Each website entry can jump straight to its own folder.
class FilesPathController extends Notifier<String> {
  @override
  String build() => '';

  void open(String path) => state = path;
}

final filesPathProvider = NotifierProvider<FilesPathController, String>(
  FilesPathController.new,
);
