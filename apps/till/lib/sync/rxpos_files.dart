import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/database.dart';
import '../state/app_state.dart';
import '../state/sync_state.dart';
import 'cloud.dart';
import 'rxpos_link.dart';

// Photos, files and voice notes in team chat, as in the RxPOS apps (src/attach.tsx there): the file goes to the
// pharmacy's RxPOS cloud in pieces (/api/files) and the message carries {path, name, type, size} (and voice, duration
// for a voice note), so the RxPOS apps show it and RxPos Pro shows theirs.

/// The largest file RxPOS takes.
const maxChatFile = 15 * 1024 * 1024;
const _piece = 600 * 1024;

/// The file kinds RxPOS shares: photos, PDFs, spreadsheets, documents, video and sound.
const chatFileExtensions = ['jpg', 'jpeg', 'png', 'webp', 'gif', 'pdf', 'csv', 'xls', 'xlsx', 'ods', 'doc', 'docx', 'pptx', 'mp4', 'mp3', 'm4a', 'wav', 'ogg'];
const chatPhotoExtensions = ['jpg', 'jpeg', 'png', 'webp', 'gif'];

const _types = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'gif': 'image/gif',
  'pdf': 'application/pdf', 'csv': 'text/csv', 'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'ods': 'application/vnd.oasis.opendocument.spreadsheet',
  'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'mp4': 'video/mp4', 'mp3': 'audio/mpeg', 'm4a': 'audio/mp4', 'wav': 'audio/wav', 'ogg': 'audio/ogg',
};

/// The kind of file from its name, as RxPOS names kinds.
String chatFileType(String name) {
  final dot = name.lastIndexOf('.');
  return _types[dot < 0 ? '' : name.substring(dot + 1).toLowerCase()] ?? 'application/octet-stream';
}

String fileSizeText(int n) => n > 1048576 ? '${(n / 1048576).toStringAsFixed(1)} MB' : '${max(1, (n / 1024).round())} KB';

class ChatFileRefused implements Exception {
  ChatFileRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Sends a file to the pharmacy's RxPOS cloud in pieces, as the RxPOS apps do (the cloud checks the whole file's
/// SHA-256 with the last piece). Returns the attachment for the message: {path, name, type, size}.
Future<Map<String, Object?>> uploadChatFile(CloudTransport transport, RxposAccount account, String token, List<int> bytes,
    {required String name, String? type, void Function(double done)? onProgress}) async {
  if (!account.ready) throw ChatFileRefused('Sharing files needs this computer linked to the cloud and the internet.');
  if (bytes.isEmpty) throw ChatFileRefused('$name is empty.');
  if (bytes.length > maxChatFile) throw ChatFileRefused('$name is ${fileSizeText(bytes.length)}. Files can be up to 15 MB.');
  final kind = type ?? chatFileType(name);
  final r = Random.secure();
  final id = List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join();
  final chunks = max(1, (bytes.length / _piece).ceil());
  final sha = sha256.convert(bytes).toString();
  var path = '';
  for (var n = 0; n < chunks; n++) {
    final part = bytes.sublist(n * _piece, min(bytes.length, (n + 1) * _piece));
    final reply = await transport.send('POST', account.endpoint('/api/files'),
        headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
        body: utf8.encode(jsonEncode({
          'id': id, 'n': n, 'chunks': chunks, 'size': bytes.length, 'name': name, 'type': kind, 'data': base64Encode(part),
          if (n == chunks - 1) 'sha256': sha,
        })));
    Object? j;
    try {
      j = jsonDecode(utf8.decode(reply.body));
    } on FormatException {
      j = null;
    }
    final m = j is Map ? j : const {};
    if (reply.status < 200 || reply.status >= 300) throw ChatFileRefused('${m['error'] ?? 'The file could not be sent. Try again.'}');
    if (m['path'] is String) path = m['path']! as String;
    onProgress?.call((n + 1) / chunks);
  }
  if (!path.startsWith('/api/files/')) throw ChatFileRefused('The cloud did not keep the file. Try again.');
  return {'path': path, 'name': name, 'type': kind, 'size': bytes.length};
}

/// Where a file shared in chat is, on the pharmacy's own RxPOS cloud only. Null for anything else.
Uri? chatFileUrl(RxposAccount account, Object? path) {
  if (path is! String || !account.ready || !path.startsWith('/api/files/') || path.contains('..')) return null;
  return account.endpoint(path);
}

/// Files shared in chat, fetched once and kept for this run of the app.
class ChatFiles {
  ChatFiles(this.ref);
  final Ref ref;
  final _kept = <String, Future<Uint8List>>{};

  Future<Uint8List> get(String path) => _kept.putIfAbsent(path, () async {
        final account = RxposAccount.read(ref.read(databaseProvider));
        final url = chatFileUrl(account, path);
        if (url == null) throw ChatFileRefused('That file cannot be shown.');
        final r = await ref.read(cloudTransportProvider).send('GET', url);
        if (r.status != 200) throw ChatFileRefused('The file could not be fetched from the cloud.');
        return Uint8List.fromList(r.body);
      }).catchError((Object e) {
        _kept.remove(path);
        throw e;
      });
}

final chatFilesProvider = Provider<ChatFiles>(ChatFiles.new);

/// The pass a file goes with: the person's own RxPOS sign-in, or this computer's link.
String? chatFilePass(AppDatabase db, Map<String, String> passes, String userId) {
  final own = passes[userId];
  if (own != null) return own;
  final a = RxposAccount.read(db);
  return a.ready ? a.token : null;
}

/// Opens a file with the program Windows uses for it (a voice note plays in the media player). Tests record instead.
final openChatFileProvider = Provider<Future<bool> Function(List<int> bytes, String name)>((ref) => (bytes, name) async {
      final dir = await getTemporaryDirectory();
      final safe = name.replaceAll(RegExp(r'[^\w. -]+'), '_');
      final f = File('${dir.path}${Platform.pathSeparator}rxpos-chat-${DateTime.now().millisecondsSinceEpoch}-$safe');
      await f.writeAsBytes(bytes, flush: true);
      return launchUrl(Uri.file(f.path));
    });

/// Records a voice note. Tests put a fake in.
abstract class NoteRecorder {
  /// False when the microphone cannot be used.
  Future<bool> start();

  /// The recording, or null when nothing was recorded.
  Future<Uint8List?> stop();
  Future<void> cancel();
}

final noteRecorderProvider = Provider<NoteRecorder Function()>((ref) => MicNoteRecorder.new);

/// A voice note from the microphone, as AAC in an .m4a file (audio/mp4), which the RxPOS apps play.
class MicNoteRecorder implements NoteRecorder {
  final _rec = AudioRecorder();
  String? _path;

  @override
  Future<bool> start() async {
    try {
      if (!await _rec.hasPermission()) return false;
      final dir = await getTemporaryDirectory();
      _path = '${dir.path}${Platform.pathSeparator}rxpos-voice-${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _rec.start(const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000, sampleRate: 22050, numChannels: 1), path: _path!);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Uint8List?> stop() async {
    try {
      final p = await _rec.stop();
      if (p == null) return null;
      final f = File(p);
      if (!f.existsSync()) return null;
      final bytes = await f.readAsBytes();
      f.deleteSync();
      return bytes;
    } catch (_) {
      return null;
    } finally {
      await _rec.dispose().catchError((_) {});
    }
  }

  @override
  Future<void> cancel() async {
    try {
      await _rec.cancel();
    } catch (_) {
      // nothing was being recorded
    }
    await _rec.dispose().catchError((_) {});
  }
}

/// Asks for a photo or file to share. Tests put a fake in.
final pickChatFileProvider = Provider<Future<({List<int> bytes, String name})?> Function()>((ref) => () async {
      final f = await openFile(acceptedTypeGroups: const [
        XTypeGroup(label: 'Photos', extensions: chatPhotoExtensions),
        XTypeGroup(label: 'Photos and files', extensions: chatFileExtensions),
      ]);
      if (f == null) return null;
      return (bytes: await f.readAsBytes(), name: f.name);
    });
