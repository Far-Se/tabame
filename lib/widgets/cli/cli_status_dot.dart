import 'package:flutter/material.dart';

import '../../services/cli_sessions/cli_session_service.dart';

/// A status light for a CLI session: filled green while running, amber while
/// starting or stopping, red after a failure, a grey ring once it ended.
class CliStatusDot extends StatelessWidget {
  const CliStatusDot({super.key, required this.session, this.size = 8});

  final CliSession session;
  final double size;

  static const Color running = Color(0xFF2EA66A);
  static const Color busy = Color(0xFFE59A1A);
  static const Color failed = Color(0xFFE5484D);

  static Color colorOf(CliSession session, Color neutral) => switch (session.status) {
        CliSessionStatus.running => running,
        CliSessionStatus.starting || CliSessionStatus.stopping => busy,
        CliSessionStatus.failed => failed,
        CliSessionStatus.exited => session.stopRequested || session.exitCode == 0 ? neutral : failed,
      };

  @override
  Widget build(BuildContext context) {
    final Color color = colorOf(session, Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.35));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: session.isActive ? color : Colors.transparent,
        border: Border.all(color: color, width: 1.5),
      ),
    );
  }
}
