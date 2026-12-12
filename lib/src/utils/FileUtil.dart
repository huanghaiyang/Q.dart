String getPathExtension(String path) {
  return path.substring(path.lastIndexOf(RegExp('\\.')) + 1, path.length);
}

String getFileName(String path) {
  // 同时兼容 / 与 \：Windows 下 Directory.list 返回的路径用反斜杠，
  // 只按 / 切分会把整条路径当成文件名，导致配置/资源文件找不到。
  List<String> segments = path.split(RegExp(r'[\\/]'));
  if (segments.isNotEmpty) {
    String last = segments.last;
    int index = last.lastIndexOf(RegExp('\\.'));
    if (index >= 0) {
      return last.substring(0, index);
    }
    return last;
  }
  return null;
}
