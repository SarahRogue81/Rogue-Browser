import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/routing/view_source.dart';

void main() {
  test('a view-source: address names the web page it shows', () {
    expect(
      viewSourceTarget('view-source:https://sarah-rogue.me/a'),
      'https://sarah-rogue.me/a',
    );
    expect(
      viewSourceTarget('view-source:http://sarah-rogue.me/'),
      'http://sarah-rogue.me/',
    );
    expect(viewSourceTarget('https://sarah-rogue.me/'), isNull);
    expect(viewSourceTarget('view-source:rb://newtab'), isNull);
    expect(viewSourceTarget('view-source:file:///sdcard/a.html'), isNull);
    expect(viewSourceTarget('view-source:https://'), isNull);
  });

  test('a page’s view-source: address', () {
    expect(
      viewSourceUrlFor('https://sarah-rogue.me/'),
      'view-source:https://sarah-rogue.me/',
    );
  });
}
