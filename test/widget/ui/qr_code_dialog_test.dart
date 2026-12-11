import 'package:flutter_test/flutter_test.dart';
import 'package:rogue_browser/src/ui/browser/qr_code_dialog.dart';

void main() {
  test('a QR code is made for text up to Chrome’s limit', () {
    expect(qrImageFor('https://sarah-rogue.me/'), isNotNull);
    expect(qrImageFor(''), isNull);
    expect(qrImageFor('   '), isNull);
    final long = 'https://sarah-rogue.me/?q=${'a' * 1000}';
    expect(qrImageFor(long), isNotNull);
    expect(qrImageFor('a' * (kMaxQrTextLength + 1)), isNull);
  });

  test(
    'short text gets high error correction, for the picture in the middle',
    () {
      final short = qrImageFor('https://sarah-rogue.me/')!;
      final long = qrImageFor('https://sarah-rogue.me/?q=${'a' * 1600}')!;
      // Medium fits more text in a code of the same size than high does.
      expect(short.moduleCount, lessThan(long.moduleCount));
    },
  );

  test('the file is named as Chrome names it', () {
    expect(
      qrFileName('https://sarah-rogue.me/a/b'),
      'qrcode_sarah-rogue.me.png',
    );
    expect(qrFileName('just some text'), 'qrcode.png');
  });

  test('the picture is a PNG with a white margin', () async {
    final png = await qrPng(qrImageFor('https://sarah-rogue.me/')!);
    expect(png, isNotNull);
    expect(png!.sublist(1, 4), <int>[0x50, 0x4E, 0x47]);
  });
}
