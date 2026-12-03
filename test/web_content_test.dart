import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/web_content_service.dart';

void main() {
  test('parses Bing RSS items and filters invalid links', () {
    const rss = '''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0"><channel>
  <title>搜索结果</title>
  <item>
    <title>太阳系 - 科普百科</title>
    <link>https://example.com/solar-system</link>
    <description>太阳系由太阳和围绕它运行的天体组成。</description>
  </item>
  <item>
    <title>无用结果</title>
    <link>javascript:alert(1)</link>
    <description>should be skipped</description>
  </item>
  <item>
    <title>视频结果</title>
    <link>https://www.douyin.com/video/123</link>
    <description>视频站点不参与正文提取</description>
  </item>
</channel></rss>''';
    final results = WebContentService().parseBingRss(rss);
    expect(results.length, 1);
    expect(results.single.title, contains('太阳系'));
    expect(results.single.site, 'example.com');
    expect(results.single.snippet, contains('太阳和'));
  });

  test('extracts readable article text and removes navigation/scripts', () {
    const html = '''
<!doctype html><html><head>
<title>太阳系科普 - 站点</title>
<meta property="og:title" content="太阳系科普">
</head><body>
<nav>首页 登录 导航</nav>
<article>
  <h1>太阳系科普</h1>
  <p>太阳系是由太阳以及受到太阳引力束缚的天体组成的系统。</p>
  <p>太阳占太阳系总质量的绝大部分，是太阳系的中心天体。</p>
  <p>八大行星按照距离太阳由近到远排列，水星是距离太阳最近的行星。</p>
  <p>木星是太阳系中体积最大的行星，拥有众多卫星；土星则以壮观的行星环闻名。</p>
  <script>alert('不该出现')</script>
</article>
<footer>版权信息</footer>
</body></html>''';
    final article = WebContentService().parseHtmlArticle(
      html,
      sourceUri: Uri.parse('https://example.com/science/solar'),
    );
    expect(article.title, '太阳系科普');
    expect(article.site, 'example.com');
    expect(article.text, contains('太阳系是由太阳'));
    expect(article.text, contains('水星'));
    expect(article.text, isNot(contains('首页 登录')));
    expect(article.text, isNot(contains('不该出现')));
  });

  test('rejects listing URLs and navigation-heavy pages', () {
    final service = WebContentService();
    expect(
      () => service.parseHtmlArticle(
        '<html><body><p>这是一段看起来足够长的文章正文，用于触发链接类型检查。</p></body></html>',
        sourceUri: Uri.parse('https://example.com/tag/solar'),
      ),
      throwsA(isA<WebContentException>()),
    );

    final navigationItems = List.generate(
      30,
      (index) => '<li>导航项目 $index 栏目入口</li>',
    ).join();
    final navigationHtml =
        '<html><body><ul>$navigationItems</ul></body></html>';
    expect(
      () => service.parseHtmlArticle(
        navigationHtml,
        sourceUri: Uri.parse('https://example.com/science/article-1'),
      ),
      throwsA(
        isA<WebContentException>().having(
          (error) => error.message,
          'message',
          contains('导航页或列表页'),
        ),
      ),
    );
  });
}
