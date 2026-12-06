import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Index of the selected bottom-navigation tab (0 Home, 1 Videos, 2 Music, 3 Browser, 4 Downloads).
final tabIndexProvider = StateProvider<int>((ref) => 0);

/// Set a URL to ask the browser tab to open it.
final browserUrlProvider = StateProvider<String?>((ref) => null);

void openInBrowser(WidgetRef ref, String url) {
  ref.read(browserUrlProvider.notifier).state = url;
  ref.read(tabIndexProvider.notifier).state = 3;
}
