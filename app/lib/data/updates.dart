import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../ui/release_notes.dart';
import 'core_bridge.dart';
import 'user_error.dart';
import 'windows_shell.dart';

/// Version shown to people and compared with GitHub releases.
/// Keep it the same as `version:` in pubspec.yaml (the part before +).
const appVersion = '1.0.9';

/// Tests turn this off so a run never calls GitHub.
bool checkUpdatesOnStart = true;

const _repoKey = 'releaseRepo';
const _channel = MethodChannel('cz.datovka/folder');
const _android = MethodChannel('cz.datovka/android');

/// `vlastník/název` repozitáře, ze kterého se berou balíčky.
/// Stejný strom je na GitHubu a v Gitea. Kontrola vydání jde na GitHub.
class ReleaseSource {
  static const fallback = 'intiocz/datovka-ng';
  static const fromBuild = String.fromEnvironment('DATOVKA_REPO');

  static Future<String> repo() async {
    final saved = (await SharedPreferences.getInstance()).getString(_repoKey);
    if (saved != null && saved.trim().isNotEmpty) return saved.trim();
    if (fromBuild.trim().isNotEmpty) return fromBuild.trim();
    return fallback;
  }

  static Future<void> save(String repo) async {
    final p = await SharedPreferences.getInstance();
    final v = repo.trim();
    if (v.isEmpty) {
      await p.remove(_repoKey);
    } else {
      await p.setString(_repoKey, v);
    }
  }
}

class ReleaseInfo {
  final String version;
  final String notes;
  final String page;
  final String? assetUrl;
  final String? assetName;

  /// The list of package hashes and its signature (see [releaseSums]).
  final String? sumsUrl;
  final String? signatureUrl;

  const ReleaseInfo({
    required this.version,
    required this.notes,
    required this.page,
    this.assetUrl,
    this.assetName,
    this.sumsUrl,
    this.signatureUrl,
  });
}

/// The "what's new" part of release notes as separate points: the text up
/// to the second heading (the install table is for the web page), each
/// bullet or paragraph joined into one line. `**bold**` stays for the view.
List<String> releaseNews(String notes) {
  final points = <String>[];
  var headings = 0;
  String? current;
  void flush() {
    if (current != null && current!.trim().isNotEmpty) points.add(current!.trim());
    current = null;
  }

  for (final raw in notes.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.startsWith('#')) {
      flush();
      if (++headings > 1 && points.isNotEmpty) break;
      continue;
    }
    if (line.isEmpty || line.startsWith('|')) {
      flush();
      continue;
    }
    final bullet = RegExp(r'^[-*] +').firstMatch(line);
    if (bullet != null) {
      flush();
      current = line.substring(bullet.end);
    } else {
      current = current == null ? line : '$current $line';
    }
  }
  flush();
  return points;
}

/// `true` when [latest] (a tag like `v1.2.0`) is newer than [current].
bool isNewerVersion(String latest, String current) {
  List<int> parts(String v) {
    final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final main = clean.split('+').first.split('-').first;
    return [for (final p in main.split('.')) int.tryParse(p) ?? 0];
  }

  final a = parts(latest);
  final b = parts(current);
  final n = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Link to NENDE.cz that tells the server log where the visit came from
/// (UTM parameters only; the site uses no cookies or trackers for this).
/// [place] is where in the app the link is, e.g. `status-bar` or `help`.
String nendeLink(String place) {
  final platform = Platform.isMacOS
      ? 'macos'
      : Platform.isIOS
      ? 'ios'
      : Platform.isWindows
      ? 'windows'
      : Platform.isAndroid
      ? 'android'
      : Platform.isLinux
      ? (Abi.current() == Abi.linuxArm64 ? 'linux-arm64' : 'linux')
      : 'jine';
  return Uri.https('nende.cz', '/', {
    'utm_source': 'datovka-ng',
    'utm_medium': 'app',
    'utm_campaign': place,
    'utm_content': '$platform-$appVersion',
  }).toString();
}

Future<void> openLink(String url) async {
  // Only web pages; the address of a release comes from the network.
  if (!url.startsWith('https://')) return;
  if (Platform.isIOS) {
    try {
      await _channel.invokeMethod('open', url);
    } on Object {
      return;
    }
    return;
  }
  if (Platform.isWindows) {
    windowsShellOpen(url);
    return;
  }
  final cmd = Platform.isMacOS ? ['open', url] : ['xdg-open', url];
  await Process.run(cmd.first, cmd.skip(1).toList());
}

/// Soubory přiložené k vydání na GitHubu.
const macReleaseAsset = 'DatovkaNG-macos.zip';
const linuxReleaseAsset = 'DatovkaNG-linux-amd64.deb';
const linuxArmReleaseAsset = 'DatovkaNG-linux-arm64.deb';
const windowsReleaseAsset = 'DatovkaNG-windows-amd64.zip';
const androidReleaseAsset = 'DatovkaNG-android.apk';

/// AppImage for this processor (`x86_64` or `aarch64`).
String appImageAsset(String arch) => 'DatovkaNG-linux-$arch.AppImage';

/// SHA-256 of every package of a release, one `<hash>  <name>` per line
/// under a first line `# Datovka NG v<version>`, and its signature made
/// with the release key (RSA, PKCS#1 v1.5, SHA-256).
const releaseSums = 'SHA256SUMS';
const releaseSignature = 'SHA256SUMS.sig';

/// Public part of the release key (modulus, hex; exponent 65537). The
/// private part signs [releaseSums] when a release is published. A package
/// without a valid signature is never installed, whichever repository the
/// update came from.
const releaseKeyModulus =
    '91de8e4e7ebf108bc15651a4e43944fb2f4e8131d06f75d85a6518c935cede4e'
    '365834abbdfca19c99ca99bc50248e217cd8c11088e12bb4b5919481fa8cd0d7'
    '886dd396600b6dfcab24923304f8e05a3b0c94d7f1099c2e0dba49ef87d36d74'
    '0f6f816e7eed8f6a2796022105841b856c294d28c77ebe8bafb66af5de09adc3'
    '5e165bf4f291f70a4c318092c3d159f223006b78400c12884c68b2ffd3981b2e'
    'f3c118398e88c4369c8488d2e147f4db37864b3f9113ea351c2ab65a6c892537'
    'f99c60cbdf74f48a78f4963a0a8faf4df9fb206a74af25938440fecd78f4fd70'
    '2f6661e1fe44f0da9f9dd081f06425e110ded793fa2d79c2fe029fcce14b5dc2'
    '3d828ab9792ca4f9a1e9c0d9526829643eb892b236d852676bafbe422fed188c'
    '8389d3fcfb6a8ed213b3187f7f860d2f2a6d28cd7cbd8615cc478b9c67a491f5'
    '61dd418b650806ef1fda6994368f70f316651f826bf07610c094c0bb3e9f2d67'
    '02409afc715b8302c4fec4d191189e254b6607f51e51b672150d98f1e4475723';

/// Whether [signature] is the release key's signature of [data].
bool releaseSignatureValid(
  List<int> data,
  List<int> signature, {
  String modulus = releaseKeyModulus,
}) {
  final n = BigInt.parse(modulus, radix: 16);
  final size = (n.bitLength + 7) ~/ 8;
  if (signature.length != size) return false;
  var s = BigInt.zero;
  for (final b in signature) {
    s = (s << 8) | BigInt.from(b);
  }
  if (s >= n) return false;
  var m = s.modPow(BigInt.from(65537), n);
  final got = List<int>.filled(size, 0);
  for (var i = size - 1; i >= 0; i--) {
    got[i] = (m & BigInt.from(0xff)).toInt();
    m >>= 8;
  }
  // The whole padded block is built and compared, never parsed.
  const sha256Info = [
    0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, //
    0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
  ];
  final hash = sha256.convert(data).bytes;
  final want = [
    0x00,
    0x01,
    ...List.filled(size - 3 - sha256Info.length - hash.length, 0xff),
    0x00,
    ...sha256Info,
    ...hash,
  ];
  var diff = 0;
  for (var i = 0; i < size; i++) {
    diff |= got[i] ^ want[i];
  }
  return diff == 0;
}

/// SHA-256 (hex) of [asset] from the text of [releaseSums], null when the
/// list is for another version or does not name the package.
String? releaseDigest(
  String sums, {
  required String version,
  required String asset,
}) {
  final lines = sums.split(RegExp(r'\r?\n'));
  final head = RegExp(r'^# Datovka NG [vV]?(\S+)$').firstMatch(lines.first.trim());
  if (head == null || head[1] != version) return null;
  for (final line in lines.skip(1)) {
    final m = RegExp(r'^([0-9a-fA-F]{64}) [ *](.+)$').firstMatch(line.trim());
    if (m != null && m[2] == asset) return m[1]!.toLowerCase();
  }
  return null;
}

/// Název balíčku z vydání pro tento systém; jen přesný název z našich vydání.
String? releaseAssetName(Iterable<String> names, {required String platform}) {
  final list = names.toList();
  if (platform == 'macos') {
    if (list.contains(macReleaseAsset)) return macReleaseAsset;
  }
  if (platform == 'linux') {
    if (list.contains(linuxReleaseAsset)) return linuxReleaseAsset;
  }
  // An ARM computer never gets the Intel package.
  if (platform == 'linux-arm64') {
    if (list.contains(linuxArmReleaseAsset)) return linuxArmReleaseAsset;
  }
  // Run from an AppImage, the update is an AppImage of the same processor.
  if (platform.startsWith('appimage-')) {
    final name = appImageAsset(platform.substring('appimage-'.length));
    if (list.contains(name)) return name;
  }
  if (platform == 'android') {
    if (list.contains(androidReleaseAsset)) return androidReleaseAsset;
  }
  if (platform == 'windows') {
    if (list.contains(windowsReleaseAsset)) return windowsReleaseAsset;
  }
  return null;
}

/// Path of the AppImage this app runs from, null for other installs.
String? get _appImage {
  final p = Platform.environment['APPIMAGE'];
  return p != null && p.isNotEmpty ? p : null;
}

String? _wantedAsset(List assets) {
  final names = [
    for (final a in assets)
      if (a is Map && a['name'] is String) a['name'] as String,
  ];
  final arm = Abi.current() == Abi.linuxArm64;
  final platform = Platform.isMacOS
      ? 'macos'
      : Platform.isLinux && _appImage != null
      ? (arm ? 'appimage-aarch64' : 'appimage-x86_64')
      : Platform.isLinux
      ? (arm ? 'linux-arm64' : 'linux')
      : Platform.isWindows
      ? 'windows'
      : Platform.isAndroid
      ? 'android'
      : '';
  if (platform.isEmpty) return null;
  return releaseAssetName(names, platform: platform);
}

/// Newest GitHub release newer than this build, null when this build is
/// the newest. Throws [UserError] when there is nothing to ask or GitHub
/// cannot be reached, so that is never mistaken for "up to date".
Future<ReleaseInfo?> newerRelease() async {
  removeUpdateLeftovers();
  final repo = await ReleaseSource.repo();
  if (!repo.contains('/')) {
    throw UserError('Aktualizace nejsou zapnuté. Níže uveďte repozitář na GitHubu.');
  }
  final client = HttpClient();
  try {
    final req = await client.getUrl(
      Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
    );
    req.headers.set(HttpHeaders.userAgentHeader, 'DatovkaNG/$appVersion');
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode == 404) {
      throw UserError('V repozitáři $repo zatím není žádné vydání.');
    }
    if (res.statusCode != 200) {
      throw UserError('GitHub odpověděl chybou ${res.statusCode}. Zkuste to později.');
    }
    final body = jsonDecode(await res.transform(utf8.decoder).join());
    if (body is! Map) throw UserError('GitHub poslal nečitelnou odpověď.');
    final tag = '${body['tag_name'] ?? ''}';
    if (!isNewerVersion(tag, appVersion)) return null;
    final assets = body['assets'];
    final list = assets is List ? assets : const [];
    final name = _wantedAsset(list);
    String? link(String? wanted) {
      if (wanted == null) return null;
      for (final a in list) {
        if (a is Map && a['name'] == wanted) {
          final u = a['browser_download_url'];
          if (u is String && u.startsWith('https://')) return u;
        }
      }
      return null;
    }

    return ReleaseInfo(
      version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
      notes: '${body['body'] ?? ''}'.trim(),
      page: '${body['html_url'] ?? 'https://github.com/$repo/releases'}',
      assetUrl: link(name),
      assetName: name,
      sumsUrl: link(releaseSums),
      signatureUrl: link(releaseSignature),
    );
  } on UserError {
    rethrow;
  } on Object {
    throw UserError('GitHub není dostupný. Zkontrolujte připojení k internetu.');
  } finally {
    client.close(force: true);
  }
}

/// Whether this app can replace itself with [info]; an iPhone cannot, and
/// neither can a release without the signed list of hashes.
bool canInstall(ReleaseInfo info) =>
    info.assetUrl != null &&
    info.sumsUrl != null &&
    info.signatureUrl != null &&
    !Platform.isIOS;

/// At launch: offers a newer package in a dialog, and says nothing when
/// there is none or GitHub is not reachable.
Future<void> offerUpdate(BuildContext context) async {
  final ReleaseInfo? info;
  try {
    info = await newerRelease();
  } on Object {
    return;
  }
  if (info == null || !context.mounted) return;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Nová verze ${info!.version}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: releaseNews(info.notes).isEmpty
              ? const Text('Na GitHubu je novější balíček Datovky NG.')
              : ReleaseNotes(info.notes),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Později'),
        ),
        if (!canInstall(info))
          FilledButton(
            onPressed: () async {
              await openLink(info!.page);
              if (ctx.mounted) Navigator.pop(ctx, false);
            },
            child: const Text('Otevřít vydání'),
          )
        else
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Aktualizovat'),
          ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Stahuji novou verzi…')));
  try {
    await installRelease(info);
  } on Object catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
  }
}

/// Downloads and installs [info]. On a Mac, Windows and from an AppImage the
/// app quits and starts again as the new version; on Android the system asks
/// to confirm the installation. Errors are thrown as [UserError].
Future<void> installRelease(ReleaseInfo info) async {
  if (!canInstall(info)) {
    throw UserError(
      'Vydání nemá podepsaný seznam balíčků, proto se samo nenainstaluje. '
      'Stáhněte ho ručně ze stránky vydání.',
    );
  }
  // A folder of its own with a random name, open to this user only; a fixed
  // name in a shared /tmp could be prepared or swapped by another user.
  // Android keeps the package where its installer may read it.
  final dir = Platform.isAndroid
      ? await Directory(CoreBridge.androidShareDir).create(recursive: true)
      : await Directory.systemTemp.createTemp('datovka-ng-');
  final file = File('${dir.path}${Platform.pathSeparator}${info.assetName}');
  void tidy() {
    try {
      if (Platform.isAndroid) {
        if (file.existsSync()) file.deleteSync();
      } else if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } on Object {
      // Only tidying up.
    }
  }

  final client = HttpClient();
  try {
    final sums = await _download(client, info.sumsUrl!);
    final signature = await _download(client, info.signatureUrl!);
    final wanted = releaseSignatureValid(sums, signature)
        ? releaseDigest(
            utf8.decode(sums, allowMalformed: true),
            version: info.version,
            asset: info.assetName!,
          )
        : null;
    if (wanted == null) {
      throw UserError(
        'Vydání nemá platný podpis vydavatele Datovky NG, instalace se zrušila.',
      );
    }
    final req = await client.getUrl(Uri.parse(info.assetUrl!));
    req.headers.set(HttpHeaders.userAgentHeader, 'DatovkaNG/$appVersion');
    final res = await req.close();
    if (res.statusCode != 200) {
      throw UserError('Stažení skončilo chybou ${res.statusCode}.');
    }
    if (file.existsSync()) file.deleteSync();
    file.createSync(exclusive: true);
    await res.pipe(file.openWrite());
    final got = (await sha256.bind(file.openRead()).first).toString();
    if (got != wanted) {
      throw UserError(
        'Stažený balíček neodpovídá podepsanému otisku, instalace se zrušila.',
      );
    }
    if (Platform.isAndroid && file.path.endsWith('.apk')) {
      await _installApk(file);
    } else if (Platform.isLinux &&
        file.path.endsWith('.AppImage') &&
        _appImage != null) {
      await _installAppImage(file, _appImage!);
    } else if (Platform.isMacOS) {
      await _installMac(file);
    } else if (Platform.isWindows &&
        file.path.toLowerCase().endsWith('.zip')) {
      await _installWindows(file);
    } else if (Platform.isLinux && file.path.endsWith('.deb')) {
      await _installDeb(file);
    }
    if (!Platform.isAndroid) tidy();
  } on Object {
    tidy();
    rethrow;
  } finally {
    client.close(force: true);
  }
}

/// A small file of a release (the list of hashes, its signature).
Future<List<int>> _download(HttpClient client, String url) async {
  final req = await client.getUrl(Uri.parse(url));
  req.headers.set(HttpHeaders.userAgentHeader, 'DatovkaNG/$appVersion');
  final res = await req.close().timeout(const Duration(seconds: 30));
  if (res.statusCode != 200) {
    throw UserError('Stažení skončilo chybou ${res.statusCode}.');
  }
  final out = <int>[];
  await for (final chunk in res) {
    out.addAll(chunk);
    if (out.length > 1 << 20) {
      throw UserError('Seznam balíčků vydání je nečekaně velký.');
    }
  }
  return out;
}

String _sh(String s) => "'${s.replaceAll("'", "'\\''")}'";

/// Replaces this .app after the process exits and deletes the download.
Future<void> _installMac(File zip) async {
  final exe = Platform.resolvedExecutable;
  const mark = '/Contents/MacOS/';
  if (!exe.contains(mark)) {
    throw UserError(
      'Tohle není nainstalovaná aplikace. Balíček zůstává v ${zip.path}.',
    );
  }
  final bundle = exe.split(mark).first;
  final stage = await Directory.systemTemp.createTemp('datovka-ng-');
  final unpack = await Process.run('ditto', ['-x', '-k', zip.path, stage.path]);
  if (unpack.exitCode != 0) {
    throw UserError('Balíček se nepodařilo rozbalit.');
  }
  String? app;
  await for (final e in stage.list(recursive: true)) {
    if (e is Directory && e.path.endsWith('.app')) {
      app = e.path;
      break;
    }
  }
  if (app == null) throw UserError('V balíčku není aplikace.');
  final script = File('${stage.path}/instaluj.sh');
  await script.writeAsString('''
#!/bin/sh
sleep 1
rm -rf ${_sh(bundle)}
ditto ${_sh(app)} ${_sh(bundle)}
rm -rf ${_sh(stage.path)} ${_sh(zip.parent.path)}
open ${_sh(bundle)}
''');
  await Process.start('/bin/sh', [
    script.path,
  ], mode: ProcessStartMode.detached);
  exit(0);
}

/// Replaces the running folder after this process exits and deletes the zip.
Future<void> _installWindows(File zip) async {
  final exe = Platform.resolvedExecutable;
  final dir = File(exe).parent.path;
  final stage = await Directory.systemTemp.createTemp('datovka-ng-');
  final unpack = await Process.run('powershell', [
    '-NoProfile',
    '-Command',
    'Expand-Archive -LiteralPath ${_ps(zip.path)} -DestinationPath ${_ps(stage.path)} -Force',
  ]);
  if (unpack.exitCode != 0) {
    throw UserError('Balíček se nepodařilo rozbalit.');
  }
  final script = File(
    '${Directory.systemTemp.path}\\datovka-ng-instaluj.ps1',
  );
  await script.writeAsString('''
Start-Sleep -Seconds 2
Copy-Item -Path ${_ps('${stage.path}\\*')} -Destination ${_ps(dir)} -Recurse -Force
Remove-Item -LiteralPath ${_ps(stage.path)} -Recurse -Force
Remove-Item -LiteralPath ${_ps(zip.parent.path)} -Recurse -Force -ErrorAction SilentlyContinue
Start-Process -FilePath ${_ps(exe)}
Remove-Item -LiteralPath ${_ps(script.path)} -Force
''');
  await Process.start(
    'powershell',
    windowsInstallerArgs(script.path),
    mode: ProcessStartMode.detached,
  );
  exit(0);
}

/// PowerShell arguments for the install script. Windows refuses to run
/// script files by default, so the policy is lifted for this one run.
List<String> windowsInstallerArgs(String script) => [
  '-NoProfile',
  '-ExecutionPolicy',
  'Bypass',
  '-WindowStyle',
  'Hidden',
  '-File',
  script,
];

String _ps(String s) => "'${s.replaceAll("'", "''")}'";

/// Hands the APK to the Android installer. Android itself refuses a package
/// signed with another key, so only our own build can replace this app.
Future<void> _installApk(File apk) async {
  final r = await _android.invokeMethod<String>('installApk', apk.path);
  switch (r) {
    case 'started':
      return;
    case 'permission':
      throw UserError(
        'Android potřebuje svolení, aby Datovka NG mohla instalovat '
        'aplikace. V otevřeném nastavení ho zapněte a pak klikněte na '
        'Aktualizovat znovu.',
      );
    case 'foreign':
      if (apk.existsSync()) apk.deleteSync();
      throw UserError('Stažený balíček není Datovka NG, instalace se zrušila.');
    default:
      throw UserError('Instalaci se nepodařilo spustit.');
  }
}

/// Puts the new AppImage in place of the running one and starts it.
Future<void> _installAppImage(File download, String target) async {
  // Next to the old file, so the rename stays on one disk and is atomic.
  final next = File('$target.nova');
  try {
    await download.copy(next.path);
    await download.delete();
    final chmod = await Process.run('chmod', ['+x', next.path]);
    if (chmod.exitCode != 0) {
      throw UserError('Nová verze nejde nastavit jako spustitelná.');
    }
    await next.rename(target);
  } on FileSystemException {
    if (next.existsSync()) next.deleteSync();
    throw UserError(
      'Soubor $target nejde přepsat. Stáhněte novou verzi ručně, '
      'nebo AppImage přesuňte do své složky.',
    );
  }
  await Process.start(target, const [], mode: ProcessStartMode.detached);
  exit(0);
}

/// Removes an APK left over from an update; Android installs it while this
/// app is closed, so it cannot clean up right after.
void removeUpdateLeftovers() {
  if (!Platform.isAndroid) return;
  try {
    final f = File('${CoreBridge.androidShareDir}/$androidReleaseAsset');
    if (f.existsSync()) f.deleteSync();
  } on Object {
    // Only tidying up.
  }
}

Future<void> _installDeb(File deb) async {
  final r = await Process.run('pkexec', ['dpkg', '-i', deb.path]);
  if (r.exitCode != 0) {
    throw UserError(
      'Instalace se nepovedla: ${(r.stderr as String).trim()}',
    );
  }
}
