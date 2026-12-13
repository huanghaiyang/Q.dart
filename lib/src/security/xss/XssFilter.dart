/// XSS 过滤器
/// 提供 HTML 转义和 XSS 攻击防护功能
class XssFilter {
  /// HTML 特殊字符转义映射
  static final Map<String, String> _htmlEscapeMap = {
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#x27;',
    '/': '&#x2F;',
  };

  /// 转义 HTML 特殊字符
  static String escapeHtml(String input) {
    if (input == null || input.isEmpty) {
      return input;
    }
    
    return input.replaceAllMapped(
      RegExp('[${_htmlEscapeMap.keys.map(RegExp.escape).join()}]'),
      (match) => _htmlEscapeMap[match.group(0)] ?? match.group(0),
    );
  }

  /// 过滤 JavaScript 事件处理器
  static String filterJavaScriptEvents(String input) {
    if (input == null || input.isEmpty) {
      return input;
    }

    // 移除常见的事件处理器属性
    final eventPattern = RegExp(
      "\\s(?:$_eventHandlerNames)\\s*=\\s*[^>\\s]+",
      caseSensitive: false,
    );
    
    return input.replaceAll(eventPattern, '');
  }

  /// 过滤危险的 HTML 标签
  static String filterDangerousTags(String input) {
    if (input == null || input.isEmpty) {
      return input;
    }

    // 移除危险的标签
    final dangerousTags = [
      'script',
      'iframe',
      'object',
      'embed',
      'form',
      'input',
      'textarea',
    ];

    String result = input;
    for (String tag in dangerousTags) {
      // 移除开始标签
      result = result.replaceAll(
        RegExp('<$tag[^>]*>', caseSensitive: false),
        '',
      );
      // 移除结束标签
      result = result.replaceAll(
        RegExp('</$tag>', caseSensitive: false),
        '',
      );
    }

    return result;
  }

  /// 过滤 JavaScript 伪协议
  ///
  /// 浏览器解析 URL 时会先解码 HTML 实体、再忽略控制字符，
  /// 所以 `javas&#99;ript:`、`javas\tcript:` 都是可执行的。
  /// 这里按字母匹配并允许字母之间夹空白/控制字符，结尾允许实体形式的冒号。
  static String filterJavaScriptProtocol(String input) {
    if (input == null || input.isEmpty) {
      return input;
    }

    return input.replaceAll(_javascriptSchemePattern, 'blocked');
  }

  /// 综合 XSS 过滤
  static String sanitize(String input) {
    if (input == null || input.isEmpty) {
      return input;
    }

    String result = input;
    result = escapeHtml(result);
    result = filterJavaScriptEvents(result);
    result = filterDangerousTags(result);
    result = filterJavaScriptProtocol(result);

    return result;
  }

  /// 检查是否包含 XSS 攻击特征
  ///
  /// 这里是黑名单式的「明显攻击」探测，用于快速拒绝；真正的防护靠
  /// [escapeHtml] / [sanitize] 输出编码，不要只依赖本方法。
  static bool containsXss(String input) {
    if (input == null || input.isEmpty) {
      return false;
    }

    // 先解码 HTML 实体、去掉控制字符，再匹配：
    // `javas&#99;ript:` / `javas\tcript:` 这类变形在浏览器里同样生效。
    String normalized = _normalizeForDetection(input);

    final List<String> xssPatterns = [
      r'<\s*script[^>]*>',
      r'<\s*iframe',
      r'<\s*object',
      r'<\s*embed',
      r'eval\s*\(',
      r'expression\s*\(',
      // 事件处理器必须是已知事件名，不能写成 on\w+：
      // `on\w+\s*=` 会把 "one = 1"、"only = true" 这类正常文本判成攻击。
      '\\b(?:$_eventHandlerNames)\\s*=',
    ];

    for (String pattern in xssPatterns) {
      if (RegExp(pattern, caseSensitive: false).hasMatch(normalized)) {
        return true;
      }
    }

    if (_javascriptSchemePattern.hasMatch(normalized)) {
      return true;
    }

    return false;
  }

  /// 解码常见 HTML 实体并删除控制字符，用于攻击特征匹配
  static String _normalizeForDetection(String input) {
    String decoded = _decodeEntities(input);
    return decoded.replaceAll(RegExp('[\u0000-\u001F\u007F]'), '');
  }

  /// 解码数字实体与少量常见命名实体
  static String _decodeEntities(String input) {
    String result = input.replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);?'), (match) {
      try {
        int code = int.parse(match.group(2), radix: match.group(1).isEmpty ? 10 : 16);
        if (code > 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
      } catch (e) {
        // 非法实体原样保留
      }
      return match.group(0);
    });
    const Map<String, String> named = {
      '&colon;': ':',
      '&Tab;': '\t',
      '&NewLine;': '\n',
      '&sol;': '/',
      '&lpar;': '(',
      '&rpar;': ')',
      '&lt;': '<',
      '&gt;': '>',
    };
    named.forEach((key, value) {
      result = result.replaceAll(RegExp(RegExp.escape(key), caseSensitive: false), value);
    });
    return result;
  }

  /// `javascript:` 伪协议（容忍字母间控制字符、实体冒号）
  ///
  /// 只容忍控制字符，不容忍空格：浏览器会在解析 URL 时删除制表/换行，
  /// 但空格会让 scheme 非法，`java script:` 并不会执行，误判会伤正常文本。
  static final RegExp _javascriptSchemePattern = RegExp(
    'j[\u0000-\u001F\u007F]*a[\u0000-\u001F\u007F]*v[\u0000-\u001F\u007F]*a[\u0000-\u001F\u007F]*s'
    '[\u0000-\u001F\u007F]*c[\u0000-\u001F\u007F]*r[\u0000-\u001F\u007F]*i[\u0000-\u001F\u007F]*p'
    '[\u0000-\u001F\u007F]*t[\u0000-\u001F\u007F]*(?::|&#0*58;?|&#x0*3[aA];?)',
    caseSensitive: false,
  );

  /// 已知的 DOM 事件处理器名（不带 `on` 前缀的完整白名单）。
  ///
  /// 用白名单而不是 `on\w+`：后者会误伤 `one = 1` 这类普通文本，
  /// 既造成请求被 400 拒绝，也会在净化模式下吃掉正常内容。
  static const String _eventHandlerNames =
      'on(?:abort|afterprint|animation(?:end|iteration|start)|beforeprint|beforeunload|blur|canplay|canplaythrough'
      '|change|click|contextmenu|copy|cut|dblclick|drag|dragend|dragenter|dragleave|dragover|dragstart|drop'
      '|durationchange|ended|error|focus|hashchange|input|invalid|keydown|keypress|keyup|load|loadeddata'
      '|loadedmetadata|loadstart|message|mousedown|mouseenter|mouseleave|mousemove|mouseout|mouseover|mouseup'
      '|mousewheel|offline|online|pagehide|pageshow|paste|pause|play|playing|pointerdown|pointerenter'
      '|pointerleave|pointermove|pointerout|pointerover|pointerup|popstate|progress|ratechange|reset|resize'
      '|scroll|search|seeked|seeking|select|show|stalled|storage|submit|suspend|timeupdate|toggle'
      '|touchcancel|touchend|touchmove|touchstart|transitionend|unload|volumechange|waiting|wheel)';
}
