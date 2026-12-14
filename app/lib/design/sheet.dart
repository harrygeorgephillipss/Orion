import 'package:flutter/material.dart';

/// A bottom sheet that fits any phone. It is as tall as what is in it, but
/// never taller than the screen below the status bar, it stays above the
/// keyboard, and it scrolls when its content doesn't fit (a small phone,
/// large text or a long list of options). A plain sheet stops at 9/16 of the
/// screen and its content overflows past that.
Future<T?> showEpSheet<T>({required BuildContext context, required WidgetBuilder builder}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Over the whole app: a sheet opened inside a tab would otherwise sit
    // under the tab bar and the + button.
    useRootNavigator: true,
    // A calmer slide than the default; drag it down to close.
    sheetAnimationStyle: const AnimationStyle(duration: Duration(milliseconds: 380), reverseDuration: Duration(milliseconds: 240)),
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(child: builder(sheetContext)),
      ),
    ),
  );
}
