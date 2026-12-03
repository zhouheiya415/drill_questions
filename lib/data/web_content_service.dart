import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

class WebContentException implements Exception {
  WebContentException(this.message);
  final String message;

  @override
  String toString() => message;
}

class WebSearchResult {
  const WebSearchResult({
    required this.title,
    required this.url,
    required this.snippet,
    required this.site,
  });

  final String title;
  final String url;
  final String snippet;
  final String site;
}

class WebArticle {
  const WebArticle({
    required this.title,
    required this.url,
    required this.site,
    required this.text,
    required this.truncated,
  });

  final String title;
  final String url;
  final String site;
  final String text;
  final bool truncated;

  int get characterCount => text.length;
}

/// Retrieves text for the "web page -> AI-generated questions" flow.
///
/// Search uses Bing's public RSS result format and is only triggered by an
/// explicit user action. Article pages are fetched one at a time and never
/// indexed or redistributed by the app.
class WebContentService {
  WebContentService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const int maxArticleBytes = 8 * 1024 * 1024;
  static const int maxArticleCharacters = 20000;
  static const Set<String> _blockedSearchHosts = {
    'douyin.com',
    'bilibili.com',
    'weibo.com',
    'xiaohongshu.com',
    'kuaishou.com',
  };

  static final RegExp _listingPathPattern = RegExp(
    r'/(tag|tags|category|categories|channel|channels|topic|topics|list|lists|search)(/|$)',
    caseSensitive: false,
  );

  static final RegExp _indexFilePattern = RegExp(
    r'/index.(html?|php|shtml?|aspx?)$',
    caseSensitive: false,
  );

  static const Duration _searchTimeout = Duration(seconds: 30);
  static const Duration _pageTimeout = Duration(seconds: 40);

  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0 Safari/537.36 Liti/1.2';

  Future<List<WebSearchResult>> search(String rawQuery, {int limit = 8}) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      throw WebContentException('请输入要搜索的关键词。');
    }
    if (query.length > 80) {
      throw WebContentException('搜索词过长，请精简到 80 字以内。');
    }
    final uri = Uri.https('www.bing.com', '/search', {
      'q': query,
      'format': 'rss',
      'setlang': 'zh-CN',
      'cc': 'CN',
      'count': '$limit',
    });
    final response = await _get(uri, timeout: _searchTimeout, label: '搜索');
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw WebContentException('搜索失败（HTTP ${response.statusCode}）。');
    }
    final xmlText = utf8.decode(response.bodyBytes, allowMalformed: true);
    return parseBingRss(xmlText, limit: limit);
  }

  List<WebSearchResult> parseBingRss(String xmlText, {int limit = 8}) {
    late final XmlDocument document;
    try {
      document = XmlDocument.parse(xmlText);
    } catch (error) {
      throw WebContentException('搜索结果格式异常：$error');
    }
    final results = <WebSearchResult>[];
    final seen = <String>{};
    for (final item in document.findAllElements('item')) {
      final title = _childText(item, 'title');
      final url = _childText(item, 'link');
      final snippetHtml = _childText(item, 'description');
      if (title.isEmpty || url.isEmpty) continue;
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !uri.hasScheme ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        continue;
      }
      final blocked = _blockedSearchHosts.any(
        (host) => uri.host == host || uri.host.endsWith('.$host'),
      );
      if (blocked) continue;
      if (!seen.add(uri.toString())) continue;
      var snippet = '';
      if (snippetHtml.isNotEmpty) {
        try {
          snippet = (html_parser.parseFragment(snippetHtml).text ?? '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
        } catch (_) {
          snippet = snippetHtml.replaceAll(RegExp(r'<[^>]+>'), ' ');
        }
      }
      if (snippet.length > 180) snippet = '${snippet.substring(0, 180)}…';
      results.add(
        WebSearchResult(
          title: title,
          url: uri.toString(),
          snippet: snippet,
          site: _siteName(uri),
        ),
      );
      if (results.length >= limit) break;
    }
    if (results.isEmpty) {
      throw WebContentException('没有找到可用结果，请换个关键词或直接粘贴网页链接。');
    }
    return results;
  }

  Future<WebArticle> fetchArticle(String rawUrl) async {
    final uri = _validateArticleUri(rawUrl);
    final response = await _get(
      uri,
      timeout: _pageTimeout,
      label: '网页',
      accept: 'text/html,application/xhtml+xml',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw WebContentException(
        '网页读取失败（HTTP ${response.statusCode}），可能需要登录或站点拒绝了访问。',
      );
    }
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    if (contentType.isNotEmpty &&
        !contentType.contains('text/html') &&
        !contentType.contains('application/xhtml')) {
      throw WebContentException('该链接不是 HTML 网页，无法提取文章正文。');
    }
    if (_declaresUnsupportedCharset(contentType)) {
      throw WebContentException(
        '该网页使用 GBK/GB2312 编码，当前版本仅支持 UTF-8 网页。'
        '请换一个页面，或把正文保存为 TXT 后从本地文件上传。',
      );
    }
    if (response.bodyBytes.length > maxArticleBytes) {
      throw WebContentException('网页超过 8 MB，已中止读取。');
    }
    final htmlString = utf8.decode(response.bodyBytes, allowMalformed: true);
    return parseHtmlArticle(htmlString, sourceUri: _finalUri(uri, response));
  }

  WebArticle parseHtmlArticle(String htmlString, {required Uri sourceUri}) {
    if (_looksLikeListingUri(sourceUri)) {
      throw WebContentException(
        '这个链接看起来是站点首页、栏目页或标签页，而不是文章正文。'
        '请选择具体文章详情页，或直接粘贴文章链接。',
      );
    }
    late final dom.Document document;
    try {
      document = html_parser.parse(htmlString);
    } catch (error) {
      throw WebContentException('网页解析失败：$error');
    }
    final title = _extractTitle(document);
    for (final selector in const [
      'script',
      'style',
      'noscript',
      'svg',
      'canvas',
      'iframe',
      'form',
      'nav',
      'header',
      'footer',
      'aside',
      'button',
      '.advertisement',
      '.ads',
      '.ad',
      '.comment',
      '.comments',
      '.sidebar',
      '.related',
      '.share',
      '.breadcrumb',
      '.toolbar',
      '.copyright',
    ]) {
      for (final element in document.querySelectorAll(selector)) {
        element.remove();
      }
    }

    dom.Element? root;
    var rootScore = 0.0;
    for (final selector in const [
      '#mw-content-text',
      'article',
      'main',
      '[role="main"]',
      '.article-content',
      '.article',
      '.post-content',
      '.entry-content',
      '.rich_media_content',
      '.TRS_Editor',
      '.content',
      '#content',
    ]) {
      for (final candidate in document.querySelectorAll(selector)) {
        final length = candidate.text.trim().length;
        final score = length * (1 - _linkDensity(candidate));
        if (score > rootScore) {
          rootScore = score;
          root = candidate;
        }
      }
    }
    root ??= document.body;
    if (root == null) {
      throw WebContentException('网页中没有可读取的正文。');
    }

    final blocks = <String>[];
    final seen = <String>{};
    final candidates = root.querySelectorAll(
      'h1, h2, h3, h4, p, li, blockquote, pre',
    );
    for (final element in candidates) {
      final text = _cleanText(element.text);
      if (text.length < 2) continue;
      if (seen.add(text)) blocks.add(text);
    }
    var text = blocks.join('\n\n');
    if (text.trim().length < 120) {
      text = _cleanText(root.text);
    }
    if (text.length < 120) {
      throw WebContentException(
        '网页正文过少，可能被站点拦截、需要登录，或内容由脚本动态加载。'
        '请换一个公开页面，或复制正文保存为 TXT 后上传。',
      );
    }
    final linkDensity = _linkDensity(root);
    final paragraphCount = root.querySelectorAll('p').length;
    final listItemCount = root.querySelectorAll('li').length;
    final proseBlocks = blocks
        .where(
          (block) => block.length >= 30 && RegExp(r'[。！？!?；;]').hasMatch(block),
        )
        .toList();
    final proseCharacters = proseBlocks.fold<int>(
      0,
      (sum, block) => sum + block.length,
    );
    final looksLikeListPage =
        linkDensity > 0.55 ||
        (listItemCount > 20 && paragraphCount <= 5) ||
        (listItemCount > 10 &&
            listItemCount > paragraphCount * 3 &&
            linkDensity > 0.3);
    if (blocks.isNotEmpty &&
        (looksLikeListPage ||
            proseBlocks.length < 2 ||
            proseCharacters < 60 ||
            proseCharacters / text.length < 0.25)) {
      throw WebContentException(
        '网页看起来像导航页或列表页，而不是文章正文。'
        '请选择百科条目、文章详情页，或直接粘贴具体文章链接。',
      );
    }
    var truncated = false;
    if (text.length > maxArticleCharacters) {
      text = text.substring(0, maxArticleCharacters);
      truncated = true;
    }
    return WebArticle(
      title: title.isEmpty ? _siteName(sourceUri) : title,
      url: sourceUri.toString(),
      site: _siteName(sourceUri),
      text: text,
      truncated: truncated,
    );
  }

  bool _looksLikeListingUri(Uri uri) {
    final path = uri.path;
    if (path.isEmpty || path == '/') return true;
    if (_indexFilePattern.hasMatch(path)) return true;
    if (_listingPathPattern.hasMatch(path)) return true;
    return false;
  }

  Uri _validateArticleUri(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw WebContentException('请输入有效的 http(s) 网页地址。');
    }
    return uri;
  }

  Future<http.Response> _get(
    Uri uri, {
    required Duration timeout,
    required String label,
    String accept = '*/*',
  }) async {
    try {
      final response = await _client
          .get(
            uri,
            headers: {
              'User-Agent': _userAgent,
              'Accept': accept,
              'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.6',
            },
          )
          .timeout(timeout);
      return response;
    } on WebContentException {
      rethrow;
    } catch (error) {
      throw WebContentException('$label请求失败：$error');
    }
  }

  bool _declaresUnsupportedCharset(String contentType) {
    final lower = contentType.toLowerCase();
    if (!lower.contains('charset=')) return false;
    return lower.contains('gbk') ||
        lower.contains('gb2312') ||
        lower.contains('gb18030') ||
        lower.contains('big5');
  }

  Uri _finalUri(Uri original, http.Response response) {
    return response.request?.url ?? original;
  }

  String _extractTitle(dom.Document document) {
    final og = document.querySelector('meta[property="og:title"]');
    final ogContent = og?.attributes['content']?.trim() ?? '';
    if (ogContent.isNotEmpty) return _cleanText(ogContent);
    final h1 = document.querySelector('h1')?.text.trim() ?? '';
    if (h1.isNotEmpty) return _cleanText(h1);
    final title = document.querySelector('title')?.text.trim() ?? '';
    return _cleanText(title);
  }

  String _childText(XmlElement parent, String name) {
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local == name) {
        return child.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
      }
    }
    return '';
  }

  double _linkDensity(dom.Element element) {
    final total = element.text.trim().length;
    if (total == 0) return 1;
    var linked = 0;
    for (final anchor in element.querySelectorAll('a')) {
      linked += anchor.text.trim().length;
    }
    return (linked / total).clamp(0.0, 1.0);
  }

  String _cleanText(String value) {
    return value
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n\s*\n+'), '\n\n')
        .trim();
  }

  String _siteName(Uri uri) {
    return uri.host.replaceFirst(RegExp(r'^www\.'), '');
  }
}
