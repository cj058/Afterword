import 'package:afterword/wallhaven.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('downloaded detail defaults to native pixels and supports zoom', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: WallDetail({
            'local': 'android/app/src/main/res/mipmap-hdpi/ic_launcher.png',
            'id': 'abcdef',
            'resolution': '72x72',
            'file_size': 1024,
          }),
        ),
      ),
    );
    ImageProvider provider() => tester.widget<Image>(find.byType(Image)).image;
    expect(provider(), isA<FileImage>());
    await tester.tap(find.text('省流'));
    await tester.pumpAndSettle();
    expect(provider(), isA<ResizeImage>());
    await tester.tap(find.text('原图'));
    await tester.pumpAndSettle();
    expect(provider(), isA<FileImage>());
    await tester.tap(find.byTooltip('全屏查看'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(provider(), isA<FileImage>());
  });
  test(
    'Toplist keeps filters and range on later pages, other sorts omit range',
    () {
      expect(
        WallApi.search('', 'toplist', '', 1).queryParameters['topRange'],
        '1M',
      );
      expect(
        WallApi.search(
          'sky',
          'toplist',
          'portrait',
          2,
          categories: 2,
          purity: 6,
          topRange: '1w',
        ).queryParameters,
        {
          'sorting': 'toplist',
          'topRange': '1w',
          'page': '2',
          'q': 'sky',
          'ratios': 'portrait',
          'categories': '010',
          'purity': '110',
        },
      );
      for (final sort in ['hot', 'date_added']) {
        expect(
          WallApi.search(
            '',
            sort,
            '',
            1,
            topRange: '1w',
          ).queryParameters.containsKey('topRange'),
          isFalse,
        );
      }
    },
  );
  test('search cannot override purity or add credentials', () {
    final uri = WallApi.search('forest&purity=111', 'hot', 'portrait', 2);
    expect(uri.queryParameters, {
      'categories': '111',
      'q': 'forest&purity=111',
      'sorting': 'hot',
      'ratios': 'portrait',
      'page': '2',
      'purity': '100',
    });
  });
  test('category filters persist when paging with search and ratio', () {
    for (final entry in {
      4: '100',
      2: '010',
      1: '001',
      5: '101',
      3: '011',
      6: '110',
    }.entries) {
      final params = WallApi.search(
        'sky',
        'hot',
        'portrait',
        3,
        categories: entry.key,
      ).queryParameters;
      expect(params['categories'], entry.value);
      expect(params['page'], '3');
      expect(params['q'], 'sky');
      expect(params['ratios'], 'portrait');
    }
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
    for (var mask = 1; mask <= 7; mask++) {
      final uri = WallApi.search('', 'hot', '', 1, purity: mask);
      expect(
        uri.queryParameters['purity'],
        mask.toRadixString(2).padLeft(3, '0'),
      );
      for (final (name, bit) in const [
        ('sfw', 4),
        ('sketchy', 2),
        ('nsfw', 1),
        ('unknown', 0),
      ]) {
        expect(
          WallApi.valid({...item, 'purity': name}, purity: mask),
          (mask & bit) != 0,
        );
      }
    }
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
