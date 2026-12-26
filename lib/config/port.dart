/// 节点与订阅地址共用相同的端口范围。JSON 的数字类型由各自的入口检查。
bool validPort(int port) => port >= 1 && port <= 65535;

int parsePort(String text) {
  final port = int.tryParse(text);
  if (port == null || !validPort(port)) {
    throw FormatException('端口有误: $text');
  }
  return port;
}
