import '../sync/cloud.dart';
import 'database.dart';

/// Where RxPos Pro's releases are published: the newest one, as GitHub gives it.
final latestReleaseUrl = Uri.parse('https://api.github.com/repos/DeeJayKyle/rxpos-pro/releases/latest');

/// Compares two versions such as 1.2.0 and 1.10.1 part by part (a leading "v" and anything after a "-" or "+" are left
/// out). Negative when [a] is older, 0 when the same, positive when newer.
int compareVersions(String a, String b) {
  List<int> parts(String v) =>
      [for (final p in v.trim().replaceFirst(RegExp('^[vV]'), '').split(RegExp('[-+]')).first.split('.')) int.tryParse(p) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// A published release: its version, its page, what it says, and its files by name.
class Release {
  const Release({required this.version, required this.page, required this.notes, required this.files});
  final String version;
  final String page;
  final String notes;
  final Map<String, String> files;

  static Release? fromJson(Map<String, Object?> j) {
    final tag = '${j['tag_name'] ?? ''}';
    if (!RegExp(r'^[vV]?\d+\.\d+').hasMatch(tag) || j['draft'] == true || j['prerelease'] == true) return null;
    return Release(
      version: tag.replaceFirst(RegExp('^[vV]'), ''),
      page: '${j['html_url'] ?? ''}',
      notes: '${j['body'] ?? ''}',
      files: {
        for (final a in (j['assets'] is List ? j['assets']! as List : const []).whereType<Map<Object?, Object?>>())
          if (a['name'] is String && a['browser_download_url'] is String) a['name']! as String: a['browser_download_url']! as String,
      },
    );
  }

  /// The file for this computer: the APK on Android; on Windows the installer, else the portable zip. Else the page.
  String downloadFor({required bool android}) {
    String? ending(String end) => files.entries.where((e) => e.key.toLowerCase().endsWith(end)).firstOrNull?.value;
    return (android ? ending('.apk') : ending('.exe') ?? ending('.zip')) ?? page;
  }

  /// The first few points of its notes ("- " lines), for the pop-up.
  List<String> highlights({int most = 5}) => [
        for (final l in notes.split('\n'))
          if (l.trimLeft().startsWith('- ')) l.trimLeft().substring(2).trim(),
      ].take(most).toList();
}

enum UpdateStatus { unknown, checking, current, newer, offline }

/// What the last look for a new version found.
class UpdateCheck {
  const UpdateCheck(this.status, {this.latest, this.problem, this.at});
  final UpdateStatus status;
  final Release? latest;
  final String? problem;
  final DateTime? at;
}

/// Asks where releases are published whether a version newer than [current] is out. Never throws: no internet is
/// "offline". Nothing is downloaded or installed by itself; the person chooses.
Future<UpdateCheck> checkForUpdate(CloudTransport transport, {required String current, DateTime? now}) async {
  final at = now ?? DateTime.now();
  try {
    final reply = await transport.send('GET', latestReleaseUrl,
        headers: {'accept': 'application/vnd.github+json', 'user-agent': 'RxPos-Pro'});
    if (!reply.ok) return UpdateCheck(UpdateStatus.offline, problem: 'The releases page answered ${reply.status}', at: at);
    final r = Release.fromJson(reply.json);
    if (r == null) return UpdateCheck(UpdateStatus.current, at: at);
    return UpdateCheck(compareVersions(r.version, current) > 0 ? UpdateStatus.newer : UpdateStatus.current, latest: r, at: at);
  } on Object catch (e) {
    return UpdateCheck(UpdateStatus.offline, problem: e is CloudOffline ? e.message : 'No internet', at: at);
  }
}

/// The highlights of this version, shown once on each computer after an update (RxPOS's "What's new"). When a release
/// is written up (docs/releases), its highlights go here too.
const whatsNewVersion = '1.3.0';
const whatsNewItems = <(String, String)>[
  ('Tells you when a newer version of RxPos Pro is out, with the right download for this computer', 'settings.tills'),
  ('Check a delivery by scanning each pack: what is short, over or not on the invoice', 'stock.receive'),
  ('A medicine picked from the standard list comes with its prices, cost and barcode, the same at every till', 'stock.medicines'),
  ('Medicines grouped by drug class, therapeutic area, form or shelf', 'stock.medicines'),
  ('Each report opens with a plain line saying what it shows', 'reports.sales'),
  ('Read a supplier\'s invoice from a photo or PDF into Add Stock, every line to check', 'stock.receive'),
  ('Scan barcodes with the camera of a phone, tablet or webcam', 'stock.receive'),
  ('Encrypt the records on this computer (owner, Cloud & Backups)', 'settings.cloud'),
  ('Pin the pages you use most, and print any page', 'stock.medicines'),
];

/// Whether to show What's new here: this computer has not seen this version's, and it was in use before today (a new
/// pharmacy has nothing "new" to be told).
bool whatsNewDue(AppDatabase db, String today) {
  if (db.setting('till.whats_new_seen') == whatsNewVersion) return false;
  return db.select('SELECT 1 FROM sale WHERE day < ? LIMIT 1', [today]).isNotEmpty;
}

void whatsNewSeen(AppDatabase db) => db.setSetting('till.whats_new_seen', whatsNewVersion);
