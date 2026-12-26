// 连接卡片: 整张可点, 连上后染上主色, 切换途中圆钮外圈转动.
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'soft_card.dart';
import 'theme.dart';

class ConnectCard extends StatelessWidget {
  const ConnectCard({
    super.key,
    required this.status,
    required this.nodeName,
    required this.onPressed,
  });

  final VpnStatus status;
  final String nodeName;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final started = status == VpnStatus.started;
    final busy = status == VpnStatus.starting || status == VpnStatus.stopping;
    return SoftCard(
      selected: started,
      onTap: busy ? null : onPressed,
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  switch (status) {
                    VpnStatus.stopped => '未连接',
                    VpnStatus.starting => '正在连接',
                    VpnStatus.started => '已连接',
                    VpnStatus.stopping => '正在断开',
                  },
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  nodeName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          SizedBox.square(
            dimension: 68,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (busy)
                  // 进度环会读成百分比, 状态文字已经说明在连接.
                  ExcludeSemantics(
                    child: CircularProgressIndicator(
                      value: MediaQuery.disableAnimationsOf(context) ? 1 : null,
                      strokeWidth: 2.5,
                      color: colors.primary,
                    ),
                  ),
                AnimatedContainer(
                  duration: motionDuration(context),
                  margin: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: started ? colors.primary : colors.primaryContainer,
                  ),
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    size: 28,
                    color: started ? colors.onPrimary : colors.primary,
                    semanticLabel: started ? '断开' : '连接',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
