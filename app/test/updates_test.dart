import 'dart:convert';

import 'package:datovka/data/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('picks the GitHub release package by its published name', () {
    const names = [
      'DatovkaNG-macos.zip',
      'DatovkaNG-linux-amd64.deb',
      'DatovkaNG-windows-amd64.zip',
      'poznamky.txt',
    ];
    expect(releaseAssetName(names, platform: 'macos'), 'DatovkaNG-macos.zip');
    expect(
      releaseAssetName(names, platform: 'linux'),
      'DatovkaNG-linux-amd64.deb',
    );
    expect(
      releaseAssetName(names, platform: 'windows'),
      'DatovkaNG-windows-amd64.zip',
    );
    expect(releaseAssetName(names, platform: 'ios'), isNull);
    final both = [...names, 'DatovkaNG-linux-arm64.deb'];
    expect(
      releaseAssetName(both, platform: 'linux-arm64'),
      'DatovkaNG-linux-arm64.deb',
    );
    expect(releaseAssetName(both, platform: 'linux'), 'DatovkaNG-linux-amd64.deb');
    expect(releaseAssetName(names, platform: 'linux-arm64'), isNull);
  });

  test('only the exact package names of our releases are taken', () {
    const odd = ['Neco-mac.zip', 'neco-win.zip', 'jiny.deb', 'jiny.apk'];
    for (final p in ['macos', 'windows', 'linux', 'android']) {
      expect(releaseAssetName(odd, platform: p), isNull);
    }
  });

  test('a release is installed only with the signature of the release key', () {
    // Made with: openssl dgst -sha256 -sign key.pem -out SHA256SUMS.sig SHA256SUMS
    const modulus =
        'c1d0755527532226fc9a67bfb2d95546cbaf87040d262bf664b5678e6604176849b7eb8b6486d321ee2179bce20f0a80de49c5b6ac61593b619810c739dff070ea66395c45ec838ec696bb874613e0b662c82fc2e96965c5d82c32427308ef29130a8736f8ba1553a828c375cb2519f66bf3955a22b04300b6790abca93ff01e65b6d7fa183aac824f6460c2dac03a2074c99cf66bd96ff2bebe9f0997d2bf351dad1e870897e149a4bcaded424e9206b7f9ce7b9ebf2ad9ba031054ef6255877ae038d2135c2a04b87688b7e8b9e4e09af39aa9ae4f77562997b4f53c01004dbc1c28d2d7512c206b8ba33bf36df30d506b7ef3f8e5ccf04d73f663c9b1e5b4bd210ffe71a5a0309426d4f6e6027c34b879c6ff0926ab355ea5f6b6f18f338a104cb7da89f436ab4b0ad14f229388af5426209feeddb128509a081a0685b7eab4d579b37cca7b298241bcd6ebc8da4a6e4cd91cbc546115f1936de0d842f1af9677d9722113404440895f1c819adf8eeb34bb65c6091d271ac0fe4258d51d61';
    final signature = base64Decode(
      'Ks3JGNVCEUAq4/IKfke5XXyDWRgHn4ifjIW8COnPVm63A97lw7P9mWxrw6qP5MmB/kk2bm6E+9c57dcJN1y5L9PzJNJJpbFhoszz5E/1ocoTGz8eVkURBd4lHJ/uuvxJEM92aC6WgMZOAkWlgBh4MD62tvFRAZAtkr+ZRFBlBnOnLEIueF5JdvpaXzXKm8D59J2hz+gbGqRIKE5CWSXTP2IF0dgL3nceVA/lUjDQLakvhlDyQWjIzBOXQdwGhNpMXGGpIIbdg4ud+XKX95jyLANCrX32VSJHGCwe9bIc7fB/npExrnMa5SuRRlmG8fT0R+r7M4LGr6BfczYxKuiZILOW9Yf15LBCw7m8Xv+bP479flUmODkqtFVHD7jQc1lzCCQOpWXf87ye2H/+XNyZzJM1mwXHpWw2Dj5xHNsocf8JI7IUZ3h9WoziG7FUAJdH1JoRB3sXZUSzmUobZ8FkN8uUw8oc2oqtRTkNp75dSykyVwvfW15VZPMrjSzT5A0d',
    );
    const sums = "# Datovka NG v9.9.9\naaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  DatovkaNG-macos.zip\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb  DatovkaNG-linux-amd64.deb\n";
    final data = utf8.encode(sums);
    expect(releaseSignatureValid(data, signature, modulus: modulus), isTrue);
    expect(
      releaseSignatureValid(utf8.encode('${sums}x'), signature, modulus: modulus),
      isFalse,
    );
    final other = [...signature]..[40] ^= 1;
    expect(releaseSignatureValid(data, other, modulus: modulus), isFalse);
    expect(releaseSignatureValid(data, signature), isFalse, reason: 'another key');
    expect(releaseSignatureValid(data, const [1, 2, 3], modulus: modulus), isFalse);

    expect(
      releaseDigest(sums, version: '9.9.9', asset: 'DatovkaNG-macos.zip'),
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    );
    // A signed list of an older version cannot bring its packages back.
    expect(
      releaseDigest(sums, version: '9.9.10', asset: 'DatovkaNG-macos.zip'),
      isNull,
    );
    expect(
      releaseDigest(sums, version: '9.9.9', asset: 'DatovkaNG-android.apk'),
      isNull,
    );
  });

  test('a newer tag is newer, the same tag is not', () {
    expect(isNewerVersion('v1.2.0', '1.0.0'), isTrue);
    expect(isNewerVersion('1.0.0', '1.0.0'), isFalse);
    expect(isNewerVersion('v1.0.0', '1.0.1'), isFalse);
    expect(isNewerVersion('v2', '1.9.9'), isTrue);
  });

  test('the app shows only what is new, not the install table', () {
    const notes = '''## Co je nového

- **Telefon**: schránky jsou podle abecedy
  a nedají se přetahovat.
- **Verze ve stavovém řádku** dole.

## Instalace

Ručně ji stáhnete z tabulky níže.

| Systém | Soubor |
|---|---|
| macOS | `DatovkaNG-macos.zip` |
''';
    expect(releaseNews(notes), [
      '**Telefon**: schránky jsou podle abecedy a nedají se přetahovat.',
      '**Verze ve stavovém řádku** dole.',
    ]);
    expect(releaseNews('Opravy chyb.'), ['Opravy chyb.']);
    expect(releaseNews(''), isEmpty);
  });

  test('the Windows install script runs despite the default script policy', () {
    final args = windowsInstallerArgs(r'C:\Temp\datovka-ng-instaluj.ps1');
    final i = args.indexOf('-ExecutionPolicy');
    expect(i, isNot(-1));
    expect(args[i + 1], 'Bypass');
    expect(args.indexOf('-File'), lessThan(args.length - 1));
    expect(args.last, r'C:\Temp\datovka-ng-instaluj.ps1');
    expect(i, lessThan(args.indexOf('-File')));
  });

  test('Android takes the APK, an AppImage its own processor, .deb stays', () {
    const names = [
      'DatovkaNG-macos.zip',
      'DatovkaNG-linux-amd64.deb',
      'DatovkaNG-linux-arm64.deb',
      'DatovkaNG-linux-x86_64.AppImage',
      'DatovkaNG-linux-aarch64.AppImage',
      'DatovkaNG-windows-amd64.zip',
      'DatovkaNG-android.apk',
    ];
    expect(releaseAssetName(names, platform: 'android'), 'DatovkaNG-android.apk');
    expect(
      releaseAssetName(names, platform: 'appimage-x86_64'),
      'DatovkaNG-linux-x86_64.AppImage',
    );
    expect(
      releaseAssetName(names, platform: 'appimage-aarch64'),
      'DatovkaNG-linux-aarch64.AppImage',
    );
    expect(releaseAssetName(names, platform: 'linux'), 'DatovkaNG-linux-amd64.deb');
    expect(
      releaseAssetName(names, platform: 'linux-arm64'),
      'DatovkaNG-linux-arm64.deb',
    );
    // An older release without an AppImage offers nothing to replace it with.
    expect(
      releaseAssetName(['DatovkaNG-linux-amd64.deb'], platform: 'appimage-x86_64'),
      isNull,
    );
    expect(releaseAssetName(['x.zip'], platform: 'android'), isNull);
  });
}
