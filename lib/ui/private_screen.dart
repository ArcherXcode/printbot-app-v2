import 'package:flutter/widgets.dart';

import '../features/device/device_model.dart' show deviceChannel;

/// What is private on the screen (an opened legal document, a customer's file, recovery codes) stays out of screenshots,
/// screen recordings and the recent apps' pictures for as long as [child] is shown (Android's FLAG_SECURE).
class PrivateScreen extends StatefulWidget {
  const PrivateScreen({super.key, required this.child});
  final Widget child;

  @override
  State<PrivateScreen> createState() => _PrivateScreenState();
}

class _PrivateScreenState extends State<PrivateScreen> {
  /// More than one can be shown at a time (a sheet over a page).
  static int _shown = 0;

  static void _count(int change) {
    final before = _shown > 0;
    _shown += change;
    if (before != _shown > 0) deviceChannel.invokeMethod<void>('private', _shown > 0).catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    _count(1);
  }

  @override
  void dispose() {
    _count(-1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
