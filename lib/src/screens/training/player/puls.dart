import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/puls_theme.dart';

export '../../../theme/puls_theme.dart' show Puls;

class PulsScope extends StatelessWidget {
  const PulsScope({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: eatovaSystemUiOverlayStyle(Puls.theme),
    child: Theme(data: Puls.theme, child: child),
  );
}
