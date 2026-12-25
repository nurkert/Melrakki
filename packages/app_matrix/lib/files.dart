// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a file is, for whoever chooses one to send or hands one out.
library;

import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'src/media_types.dart';

/// So much of a file has to be given to the functions here.
const fileStartSize = headerSize;

/// How a file that somebody chose can be sent, by its first bytes.
AttachmentKind kindOfFile(Uint8List start) {
  if (typeOf(start, AttachmentKind.picture).type != null) {
    return AttachmentKind.picture;
  }
  final played = typeOf(start, AttachmentKind.video).type;
  return played == null
      ? AttachmentKind.file
      : played.startsWith('video/')
      ? AttachmentKind.video
      : AttachmentKind.sound;
}

/// What a file really is, by its first bytes, if it can be shown or played.
String? typeOfFile(Uint8List start) =>
    typeOf(start, AttachmentKind.picture).type ??
    typeOf(start, AttachmentKind.video).type;

/// The name under which a file leaves the app. A picture, video or sound gets
/// the ending of what its first bytes say, because a program goes by the
/// ending: a web page can begin like a picture. [type] is
/// [AttachmentFile.type], and [fallback] is for a file without a name.
String exportName(String name, String? type, {required String fallback}) {
  final clean = cleanFileName(name);
  final shown = clean.isEmpty ? fallback : clean;
  final endings = _endings[type];
  if (endings == null) return shown;
  if (endings.any((e) => shown.toLowerCase().endsWith('.$e'))) return shown;
  final dot = shown.lastIndexOf('.');
  final start = dot > 0 ? shown.substring(0, dot) : shown;
  return '$start.${endings.first}';
}

const _endings = {
  'image/jpeg': ['jpg', 'jpeg'],
  'image/png': ['png'],
  'image/gif': ['gif'],
  'image/webp': ['webp'],
  'image/heic': ['heic', 'heif'],
  'video/mp4': ['mp4', 'm4v'],
  'video/quicktime': ['mov'],
  'video/webm': ['webm'],
  'video/3gpp': ['3gp'],
  'audio/ogg': ['ogg', 'oga', 'opus'],
  'audio/mpeg': ['mp3'],
  'audio/mp4': ['m4a', 'm4b'],
  'audio/aac': ['aac'],
  'audio/wav': ['wav'],
  'audio/flac': ['flac'],
  'audio/webm': ['weba', 'webm'],
};

/// Whether a file does something on a computer when it is opened, by the name
/// it would get or by its first bytes. Only a warning hangs on it: no list of
/// such endings is ever complete.
bool isProgram(String name, Uint8List start) {
  // Windows leaves out dots and spaces at the end.
  final clean = name.toLowerCase().replaceFirst(RegExp(r'[. ]+$'), '');
  final dot = clean.lastIndexOf('.');
  if (dot >= 0 && _programs.contains(clean.substring(dot + 1))) return true;
  bool begins(List<int> bytes) =>
      start.length >= bytes.length &&
      bytes.indexed.every((b) => start[b.$1] == b.$2);
  return begins([0x4D, 0x5A]) || // Windows
      begins([0x7F, 0x45, 0x4C, 0x46]) || // Linux
      begins([0xCF, 0xFA, 0xED, 0xFE]) || // macOS
      begins([0xCE, 0xFA, 0xED, 0xFE]) ||
      begins([0xCA, 0xFE, 0xBA, 0xBE]) ||
      begins([0x23, 0x21]); // Scripts
}

const _programs = {
  // Windows
  'exe', 'com', 'bat', 'cmd', 'msi', 'msp', 'msix', 'msixbundle', 'appx', //
  'appxbundle', 'appinstaller', 'scr', 'pif', 'cpl', 'dll', 'sys', 'gadget',
  'ps1', 'psm1', 'psd1', 'vbs', 'vbe', 'vb', 'js', 'jse', 'mjs', 'ws', 'wsf',
  'wsh', 'wsc', 'sct', 'hta', 'lnk', 'url', 'reg', 'inf', 'chm', 'hlp', 'msc',
  'application', 'appref-ms', 'settingcontent-ms', 'library-ms', 'search-ms',
  'xll', 'iso', 'img', 'vhd', 'vhdx', 'diagcab', 'diagpkg', 'theme', 'rdp',
  'wsb', 'ps1xml', 'cdxml', 'website', 'searchconnector-ms', 'msu', 'mst',
  'job', 'xbap', 'vsto',
  // Documents with programs in them
  'docm', 'dotm', 'xlsm', 'xltm', 'xlam', 'pptm', 'potm', 'ppam', 'ppsm',
  'sldm', 'slk', 'iqy', 'one', 'accde', 'accdb', 'mdb', 'oxt',
  // Apple
  'app', 'dmg', 'pkg', 'mpkg', 'command', 'tool', 'workflow', 'action', 'scpt',
  'scptd', 'applescript', 'osax', 'terminal', 'webloc', 'inetloc', 'fileloc',
  'afploc', 'ftploc',
  'prefpane', 'kext', 'mobileconfig', 'shortcut',
  // Linux and Android
  'sh', 'bash', 'zsh', 'fish', 'csh', 'ksh', 'run', 'bin', 'elf', 'desktop',
  'appimage', 'deb', 'rpm', 'flatpak', 'flatpakref', 'snap', 'apk', 'apks',
  'xapk', 'aab',
  // Every system
  'jar', 'jnlp', 'py', 'pyw', 'pyz', 'rb', 'pl', 'php', 'lua', 'tcl', 'html',
  'htm', 'xhtml', 'shtml', 'mht', 'mhtml', 'svg', 'swf', 'crx', 'xpi',
};
