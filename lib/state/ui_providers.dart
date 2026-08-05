import 'package:hooks_riverpod/hooks_riverpod.dart';

final sidebarVisibleProvider = StateProvider<bool>((ref) => true);

final isMutedProvider = StateProvider<bool>((ref) => false);
