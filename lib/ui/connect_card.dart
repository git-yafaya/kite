// 连接卡片: 整张可点, 连上后整张变成主色, 配状态副标题、精致双环圆钮与触感反馈.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'soft_card.dart';
import 'theme.dart';

class ConnectCard extends StatelessWidget {
  const ConnectCard({
    super.key,
    required this.status,
    required this.onPressed,
    this.subtitle,
  });

  final VpnStatus status;
  final VoidCallback onPressed;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final started = status == VpnStatus.started;
    final busy = status == VpnStatus.starting || status == VpnStatus.stopping;
    final titleColor = started ? colors.onPrimaryFixed : colors.onSurface;
    final subColor = started
        ? colors.onPrimaryFixed.withValues(alpha: 0.78)
        : colors.onSurfaceVariant;
    final detail =
        subtitle ??
        switch (status) {
          VpnStatus.stopped => '轻触开启安全守护',
          VpnStatus.starting => '正在建立安全隧道…',
          VpnStatus.started => '安全隧道活跃守护中',
          VpnStatus.stopping => '正在释放隧道连接…',
        };
    return SoftCard(
      color: started ? colors.primaryFixed : null,
      onTap: busy
          ? null
          : () {
              HapticFeedback.lightImpact();
              onPressed();
            },
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  switch (status) {
                    VpnStatus.stopped => '未连接',
                    VpnStatus.starting => '正在连接',
                    VpnStatus.started => '已连接',
                    VpnStatus.stopping => '正在断开',
                  },
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 18 / 13,
                    fontWeight: FontWeight.w500,
                    color: subColor,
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
                // 静止时显示精致外环轮廓, 切换途中替换为转动进度环.
                if (busy)
                  // 进度环会读成百分比, 状态文字已经说明在连接.
                  ExcludeSemantics(
                    child: CircularProgressIndicator(
                      value: MediaQuery.disableAnimationsOf(context) ? 1 : null,
                      strokeWidth: 2.5,
                      color: started ? colors.onPrimaryFixed : colors.primary,
                    ),
                  )
                else
                  AnimatedContainer(
                    duration: motionDuration(context),
                    curve: motionCurve,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: 1.5,
                        color: started
                            ? colors.onPrimaryFixed.withValues(alpha: 0.26)
                            : colors.primary.withValues(alpha: 0.18),
                      ),
                    ),
                  ),
                AnimatedContainer(
                  duration: motionDuration(context),
                  curve: motionCurve,
                  margin: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: started
                        ? colors.onPrimaryFixed
                        : colors.primaryContainer,
                  ),
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    size: 28,
                    color: started ? colors.primaryFixed : colors.primary,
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
