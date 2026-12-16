import 'package:afterword/wallhaven.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('search cannot override purity or add credentials', () {
    final uri = WallApi.search('forest&purity=111', 'hot', 'portrait', 2);
    expect(uri.queryParameters, {
      'q': 'forest&purity=111',
      'sorting': 'hot',
      'ratios': 'portrait',
      'page': '2',
      'purity': '100',
    });
  });
  test('only accept SFW originals and thumbnails on the expected hosts', () {
    final item = {
      'id': 'rqwpmj',
      'purity': 'sfw',
      'path': 'https://w.wallhaven.cc/full/rq/wallhaven-rqwpmj.png',
      'thumbs': {'large': 'https://th.wallhaven.cc/lg/rq/rqwpmj.jpg'},
    };
    expect(WallApi.valid(item), true);
    expect(WallApi.valid({...item, 'purity': 'nsfw'}), false);
    expect(
      WallApi.valid({
        ...item,
        'path': 'https://example.org/wallhaven-rqwpmj.png',
      }),
      false,
    );
  });
  test('reject off-site credential request before connecting', () async {
    await expectLater(
      WallApi.get(Uri.parse('https://example.org/api/v1/settings'), 'dummy'),
      throwsFormatException,
    );
  });
}
