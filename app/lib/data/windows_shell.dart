import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// Opens a file, a folder or a web address on Windows the way a double click
/// does. It calls `ShellExecuteW` directly: going through `cmd /c start`
/// would let `&`, `|` or `%` in a file name run as commands.
bool windowsShellOpen(String target) {
  final shell32 = DynamicLibrary.open('shell32.dll');
  final execute = shell32.lookupFunction<
    IntPtr Function(
      IntPtr,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Int32,
    ),
    int Function(
      int,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      int,
    )
  >('ShellExecuteW');
  final verb = 'open'.toNativeUtf16();
  final file = target.toNativeUtf16();
  try {
    // SW_SHOWNORMAL; a result of 32 or less is an error code.
    return execute(0, verb, file, nullptr, nullptr, 1) > 32;
  } finally {
    calloc.free(verb);
    calloc.free(file);
  }
}
