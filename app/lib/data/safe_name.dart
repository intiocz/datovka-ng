import 'dart:io';

/// Names Windows keeps for devices; a file called so cannot be opened.
const _reserved = {
  'CON', 'PRN', 'AUX', 'NUL', //
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

/// A file name chosen by the sender of a message, made safe to join to a
/// folder: no path separators, drive letters, control or text-direction
/// characters, no leading dots (so no "..", no hidden files) and no name
/// Windows reserves. Never empty.
String safeFileName(String name, {String fallback = 'priloha'}) {
  var s = name
      .replaceAll(
        RegExp(
          '[\u0000-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]',
        ),
        '',
      )
      .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
      .replaceFirst(RegExp(r'^[. ]+'), '')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (s.isEmpty) return fallback;
  if (_reserved.contains(s.split('.').first.trim().toUpperCase())) s = '_$s';
  if (s.length > 200) {
    final dot = s.lastIndexOf('.');
    final ext = dot > 0 && s.length - dot <= 12 ? s.substring(dot) : '';
    s = s.substring(0, 200 - ext.length) + ext;
  }
  return s;
}

/// [safeFileName] narrowed to letters, digits, dot, dash, underscore and
/// space, for a temporary file that is handed to other programs: nothing a
/// shell or a command line reads as its own.
String tempFileName(String name) => safeFileName(
  name,
).replaceAll(RegExp(r'[^\p{L}\p{N}._\- ]', unicode: true), '_');

/// Path for [name] in [dir] that is not taken yet: `a.pdf`, `a (2).pdf`, …
/// so saving never overwrites a file that is already there.
String freePath(String dir, String name) {
  final sep = Platform.pathSeparator;
  final base = dir.endsWith(sep) ? dir : '$dir$sep';
  bool taken(String p) =>
      FileSystemEntity.typeSync(p, followLinks: false) !=
      FileSystemEntityType.notFound;
  if (!taken('$base$name')) return '$base$name';
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  for (var i = 2; ; i++) {
    final p = '$base$stem ($i)$ext';
    if (!taken(p)) return p;
  }
}
