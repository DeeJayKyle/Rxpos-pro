import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sales.dart' show newId;
import '../data/team_chat.dart';
import '../state/app_state.dart';
import '../state/sync_state.dart';
import '../sync/cloud.dart';
import '../sync/rxpos_link.dart';
import 'voice_link.dart';

// Staff voice calls, as in the RxPOS apps (src/calls.tsx there). The voice goes straight between the two devices; the
// RxPOS cloud only passes the short call set-up messages (/api/rtc), so a call can be between RxPos Pro and an RxPOS
// phone or PC. The cloud knows who calls from their own RxPOS sign-in pass, so a person can call only after signing in
// here with their RxPOS password; the pass is kept in memory for this run of the app, never on disk.

/// RxPOS sign-in passes of the people who signed in on this computer with their password since the app opened.
class CallPasses extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void keep(String userId, String token) => state = {...state, userId: token};
  void drop(String userId) => state = {...state}..remove(userId);
}

final callPassesProvider = NotifierProvider<CallPasses, Map<String, String>>(CallPasses.new);

/// How a call is opened on this computer. Tests put a fake in.
final voiceLinkOpenerProvider = Provider<VoiceLinkOpener>((ref) => openWebrtcLink);

/// Plays the ring ('ring' for an incoming call, 'ringback' while calling). Tests record instead.
final callSoundProvider = Provider<void Function(String kind)>((ref) => (kind) => SystemSound.play(SystemSoundType.alert));

/// One call message from the cloud.
class CallMessage {
  const CallMessage({required this.id, required this.from, required this.fromName, required this.type, required this.callId, this.data, required this.at});
  final int id;
  final String from;
  final String fromName;
  final String type;
  final String callId;
  final Object? data;
  final DateTime at;

  static CallMessage fromJson(Map<String, Object?> j) => CallMessage(
        id: (j['id'] as num?)?.toInt() ?? 0,
        from: '${j['from_uid'] ?? ''}',
        fromName: '${j['from_name'] ?? ''}',
        type: '${j['type'] ?? ''}',
        callId: '${j['call_id'] ?? ''}',
        data: j['data'],
        at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num?)?.toInt() ?? 0),
      );
}

/// The call set-up line to the RxPOS cloud, with one person's pass.
class CallSignal {
  CallSignal(this.transport, this.account, this.token);
  final CloudTransport transport;
  final RxposAccount account;
  final String token;

  Map<String, String> get _headers => {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};

  Future<Map<String, Object?>> _read(CloudReply r) async {
    Object? j;
    try {
      j = jsonDecode(utf8.decode(r.body));
    } on FormatException {
      j = null;
    }
    final m = j is Map ? j.cast<String, Object?>() : <String, Object?>{};
    if (r.status == 401) throw CallRefused('Your sign-in to the pharmacy account has ended. Sign out and in again with your password to make calls.');
    if (r.status < 200 || r.status >= 300) throw CallRefused('${m['error'] ?? 'The call service is not available right now.'}');
    return m;
  }

  Future<Map<String, Object?>> send(String type, String to, String callId, [Object? data]) async => _read(await transport.send(
      'POST', account.endpoint('/api/rtc'),
      headers: _headers, body: utf8.encode(jsonEncode({'type': type, 'to': to, 'callId': callId, 'data': ?data}))));

  /// Messages for this person since [since] (the cloud keeps them two minutes), and the id to ask from next.
  Future<({List<CallMessage> messages, int last})> waiting(int since) async {
    final u = account.endpoint('/api/rtc');
    final j = await _read(await transport.send('GET', u.replace(queryParameters: {'since': '$since'}), headers: _headers));
    final list = (j['messages'] as List?) ?? const [];
    return (
      messages: [for (final m in list) if (m is Map) CallMessage.fromJson(m.cast<String, Object?>())],
      last: (j['last'] as num?)?.toInt() ?? since,
    );
  }

  /// The network helpers for calls, and whether the cloud has a relay (calls on mobile data need one).
  Future<({List<Object?> servers, bool? relay})> config() async {
    final j = await _read(await transport.send('GET', account.endpoint('/api/rtc/config'), headers: _headers));
    final s = j['iceServers'];
    if (s is! List) throw CallRefused('The call service did not answer. Check the internet and try again.');
    return (servers: s, relay: j['relay'] as bool?);
  }
}

class CallRefused implements Exception {
  CallRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

enum CallStatus { calling, ringing, connecting, live, ended, declined, busy, noAnswer, missed, failed }

class CallState {
  const CallState({
    required this.id,
    required this.peerId,
    required this.peerName,
    required this.outgoing,
    required this.status,
    this.muted = false,
    this.weak = false,
    this.startedAt,
    this.offer,
    this.reason,
  });
  final String id;
  final String peerId;
  final String peerName;
  final bool outgoing;
  final CallStatus status;
  final bool muted;
  final bool weak; // the sound path dropped for a moment and a new one is being found
  final DateTime? startedAt;
  final Map<String, Object?>? offer; // the caller's offer, on the callee's side
  final String? reason; // why it failed, shown until closed

  /// Still ringing or talking (a finished call may stay on screen with its reason; that is not "on a call").
  bool get active => const [CallStatus.calling, CallStatus.ringing, CallStatus.connecting, CallStatus.live].contains(status);

  CallState copy({CallStatus? status, bool? muted, bool? weak, DateTime? startedAt, Map<String, Object?>? offer, String? reason}) => CallState(
        id: id,
        peerId: peerId,
        peerName: peerName,
        outgoing: outgoing,
        status: status ?? this.status,
        muted: muted ?? this.muted,
        weak: weak ?? this.weak,
        startedAt: startedAt ?? this.startedAt,
        offer: offer ?? this.offer,
        reason: reason ?? this.reason,
      );

  static String clock(int secs) => '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';

  /// What the call screen says, as in RxPOS.
  String label(DateTime now) {
    final secs = startedAt == null ? 0 : now.difference(startedAt!).inSeconds;
    return switch (status) {
      CallStatus.calling => 'Ringing…',
      CallStatus.ringing => 'Incoming call',
      CallStatus.connecting => 'Connecting…',
      CallStatus.live => weak ? 'Reconnecting…' : clock(secs),
      CallStatus.ended => secs > 0 ? 'Call ended · ${clock(secs)}' : 'Call ended',
      CallStatus.declined => 'Busy right now',
      CallStatus.busy => 'On another call',
      CallStatus.noAnswer => 'No answer',
      CallStatus.missed => 'Missed call',
      CallStatus.failed => 'Call failed',
    };
  }
}

/// Why a call didn't connect, in words staff can act on (RxPOS's own wording).
String callFailReason({bool? relay, required bool started}) {
  if (started) return 'The call dropped: the network went away. Call back, or use WhatsApp or a normal phone call.';
  if (relay == false) {
    return 'The call could not connect. Phones on mobile data (MTN, Airtel) need the call relay, which is not set up on this pharmacy account '
        'cloud yet. Use WhatsApp or a normal phone call for now.';
  }
  return 'The call could not connect on this network. Try again on Wi-Fi, or use WhatsApp or a normal phone call.';
}

/// The call on this computer, if any. The shell keeps [listen] running while the till is open.
class CallController extends Notifier<CallState?> {
  VoiceLink? _link;
  Timer? _ring, _noAnswer, _connect, _drop, _poll, _clear;
  bool _acceptWhenOffer = false;
  bool _restarted = false;
  final _done = <String>{};
  int _since = 0;
  String? _sinceFor;
  bool _fetching = false;
  ({List<Object?> servers, bool? relay, DateTime at})? _ice;

  @override
  CallState? build() {
    ref.onDispose(() {
      for (final t in [_ring, _noAnswer, _connect, _drop, _poll, _clear]) {
        t?.cancel();
      }
      _link?.close();
    });
    return null;
  }

  DateTime _now() => ref.read(clockProvider)();

  /// The set-up line for the person signed in now, or null when they cannot call (not linked, or no pass).
  CallSignal? get _signal {
    final db = ref.read(databaseProvider);
    final account = RxposAccount.read(db);
    if (!account.ready) return null;
    final token = ref.read(callPassesProvider)[ref.read(sessionProvider).userId];
    if (token == null) return null;
    return CallSignal(ref.read(cloudTransportProvider), account, token);
  }

  /// Whether the person signed in now can make and take calls.
  bool get canCall => _signal != null;

  void _set(CallState? s) => state = s;

  Future<List<Object?>> _servers(CallSignal sig) async {
    final i = _ice;
    if (i != null && _now().difference(i.at) < const Duration(hours: 6)) return i.servers;
    final c = await sig.config();
    _ice = (servers: c.servers, relay: c.relay, at: _now());
    return c.servers;
  }

  void _send(CallSignal sig, String type, CallState c, [Object? data]) => sig.send(type, c.peerId, c.id, data).ignore();

  Future<VoiceLink> _open(CallSignal sig, CallState c) async {
    final link = await ref.read(voiceLinkOpenerProvider)(await _servers(sig));
    link.onCandidate = (cand) {
      if (state?.id == c.id) _send(sig, 'ice', c, cand);
    };
    link.onPath = (p) => _onPath(link, c.id, p);
    _link = link;
    return link;
  }

  void _onPath(VoiceLink link, String id, VoicePath p) {
    final c = state;
    if (_link != link || c == null || c.id != id) return;
    switch (p) {
      case VoicePath.connected:
        _drop?.cancel();
        _connect?.cancel();
        _set(c.copy(status: CallStatus.live, startedAt: c.startedAt ?? _now(), weak: false));
      case VoicePath.disconnected:
        // A moment of bad signal is normal: wait, try a fresh route, and only give up after about 15 seconds.
        _set(c.copy(weak: true));
        _drop?.cancel();
        _drop = Timer(const Duration(seconds: 3), () => _restart(id));
      case VoicePath.failed:
        if (!_restarted) {
          _restart(id);
        } else {
          _fail();
        }
      case VoicePath.connecting:
        break;
    }
  }

  /// A new network path without hanging up: the caller makes a fresh offer.
  Future<void> _restart(String id) async {
    final c = state, link = _link, sig = _signal;
    if (c == null || c.id != id || link == null || c.status != CallStatus.live && c.status != CallStatus.connecting) return;
    _restarted = true;
    _drop?.cancel();
    _drop = Timer(const Duration(seconds: 12), () {
      if (state?.id == id && _link == link && (state!.weak || state!.status == CallStatus.connecting)) _fail();
    });
    if (!c.outgoing || sig == null) return;
    try {
      _send(sig, 'reoffer', c, await link.offer(restart: true));
    } catch (_) {
      // the timer above ends it
    }
  }

  /// Rings a colleague. Returns a reason when the call cannot start.
  Future<String?> start(String peerId, String peerName) async {
    final sig = _signal;
    if (sig == null) return 'Calls need the internet and your own sign-in to the pharmacy account: sign out, then in again with your password.';
    if (state?.active ?? false) return 'You are already on a call';
    final me = ref.read(sessionProvider).userId;
    if (peerId == me) return 'You cannot call yourself';
    _reset();
    final c = CallState(id: newId(), peerId: peerId, peerName: peerName, outgoing: true, status: CallStatus.calling);
    _set(c);
    _send(sig, 'ring', c);
    try {
      final link = await _open(sig, c);
      final offer = await link.offer();
      if (state?.id != c.id) return null;
      await sig.send('offer', peerId, c.id, offer);
      final sound = ref.read(callSoundProvider);
      sound('ringback');
      _ring = Timer.periodic(const Duration(seconds: 3), (_) => sound('ringback'));
      _noAnswer = Timer(const Duration(seconds: 45), () {
        final x = state;
        if (x?.id != c.id || x!.status != CallStatus.calling) return;
        _send(sig, 'hangup', x);
        _end(CallStatus.noAnswer);
      });
    } on NoMicrophone catch (e) {
      _end(CallStatus.failed, e.message);
    } on CallRefused catch (e) {
      _end(CallStatus.failed, e.message);
    } on CloudOffline catch (e) {
      _end(CallStatus.failed, '${e.message}. The call could not start.');
    } catch (_) {
      _end(CallStatus.failed, 'The call could not start.');
    }
    return null;
  }

  /// Answers the incoming call.
  Future<void> answer() async {
    final c = state;
    if (c == null || c.status != CallStatus.ringing) return;
    _ring?.cancel();
    _noAnswer?.cancel();
    final next = c.copy(status: CallStatus.connecting);
    _set(next);
    _watchConnect(next.id);
    if (next.offer == null) {
      _acceptWhenOffer = true; // answered before the details arrived: connect as soon as they do
      return;
    }
    await _answer(next);
  }

  Future<void> _answer(CallState c) async {
    final sig = _signal;
    if (sig == null) return _end(CallStatus.failed, 'Calls need your own sign-in to the pharmacy account.');
    try {
      final link = await _open(sig, c);
      final reply = await link.answer(c.offer!);
      await sig.send('answer', c.peerId, c.id, reply);
    } catch (e) {
      _send(sig, 'hangup', c);
      _end(CallStatus.failed, e is NoMicrophone || e is CallRefused ? '$e' : 'The call could not connect.');
    }
  }

  void decline() {
    final c = state, sig = _signal;
    if (c == null) return;
    if (sig != null) _send(sig, 'decline', c);
    _end(CallStatus.declined);
  }

  void hangUp() {
    final c = state, sig = _signal;
    if (c == null || !c.active) return;
    if (sig != null) _send(sig, 'hangup', c);
    _end(CallStatus.ended);
  }

  void toggleMute() {
    final c = state;
    if (c == null) return;
    _link?.mute(!c.muted);
    _set(c.copy(muted: !c.muted));
  }

  /// Closes a finished call's screen.
  void close() {
    if (state?.active ?? false) return;
    _clear?.cancel();
    _set(null);
  }

  void _watchConnect(String id) {
    _connect?.cancel();
    _connect = Timer(const Duration(seconds: 25), () {
      final x = state;
      if (x?.id == id && x!.status == CallStatus.connecting) _fail();
    });
  }

  /// The call could not connect, or dropped: tell the other side, then show why.
  void _fail() {
    final c = state, sig = _signal;
    if (c == null) return;
    if (sig != null) _send(sig, 'hangup', c);
    _end(CallStatus.failed, callFailReason(relay: _ice?.relay, started: c.startedAt != null));
  }

  void _reset() {
    for (final t in [_ring, _noAnswer, _connect, _drop, _clear]) {
      t?.cancel();
    }
    _acceptWhenOffer = false;
    _restarted = false;
  }

  void _end(CallStatus status, [String? reason]) {
    final c = state;
    _reset();
    _link?.close().ignore();
    _link = null;
    if (c == null) return;
    _done.add(c.id);
    _logCall(c, status);
    _set(c.copy(status: status, reason: reason));
    // a failed call stays on screen with its reason until closed; others go by themselves
    if (reason == null) {
      _clear = Timer(const Duration(milliseconds: 1800), () {
        if (state?.id == c.id && state!.status == status) _set(null);
      });
    }
  }

  /// The call line in the private chat ("Missed voice call", "Voice call · 2:31"), written once, by the caller.
  void _logCall(CallState c, CallStatus status) {
    if (!c.outgoing || !const [CallStatus.calling, CallStatus.connecting, CallStatus.live].contains(c.status)) return;
    final secs = c.startedAt == null ? 0 : _now().difference(c.startedAt!).inSeconds;
    final word = switch (status) {
      CallStatus.noAnswer => 'no answer',
      CallStatus.ended => 'ended',
      _ => status.name,
    };
    try {
      TeamChat(ref.read(databaseProvider)).logCall(ref.read(sessionProvider), c.peerId, c.id, secs > 0 ? 'done' : word, secs, now: _now());
      ref.read(dataVersionProvider.notifier).bump();
      if (ref.read(autoSyncProvider)) ref.read(syncProvider.notifier).tick().ignore();
    } catch (_) {
      // the call line is a nicety: never let it stop the call ending
    }
  }

  // ---- incoming messages

  /// Keeps looking for call messages while the till is open: every 1.5 seconds, and every 0.6 seconds during a call.
  void listen() {
    _poll?.cancel();
    Future<void> round() async {
      await check();
      _poll = Timer(state?.active ?? false ? const Duration(milliseconds: 600) : const Duration(milliseconds: 1500), round);
    }

    _poll = Timer(Duration.zero, round);
  }

  /// One look for waiting call messages.
  Future<void> check() async {
    final sig = _signal;
    if (sig == null || _fetching) return;
    final who = ref.read(sessionProvider).userId;
    if (_sinceFor != who) {
      _sinceFor = who;
      _since = 0;
    }
    _fetching = true;
    try {
      final r = await sig.waiting(_since);
      for (final m in r.messages) {
        await onMessage(m);
      }
      _since = r.last;
    } catch (_) {
      // no internet just now: the next round tries again
    } finally {
      _fetching = false;
    }
  }

  Future<void> onMessage(CallMessage m) async {
    final c = state, sig = _signal;
    if (sig == null) return;
    if (m.type == 'ice') {
      if (c != null && c.id == m.callId && m.data is Map) await _link?.addCandidate((m.data! as Map).cast<String, Object?>());
      return;
    }
    if (m.type == 'offer' && c != null && c.id == m.callId && !c.outgoing) {
      // the connection details follow the ring a moment later
      final next = c.copy(offer: (m.data! as Map).cast<String, Object?>());
      _set(next);
      if (_acceptWhenOffer) {
        _acceptWhenOffer = false;
        await _answer(next);
      }
      return;
    }
    if (m.type == 'ring' || m.type == 'offer') {
      if (_done.contains(m.callId)) return;
      if (c != null && c.active) {
        if (c.id != m.callId) sig.send('busy', m.from, m.callId).ignore();
        return;
      }
      if (_now().difference(m.at) > const Duration(seconds: 40)) return;
      _reset();
      final name = m.fromName.isNotEmpty ? m.fromName : _nameOf(m.from);
      final next = CallState(
          id: m.callId,
          peerId: m.from,
          peerName: name,
          outgoing: false,
          status: CallStatus.ringing,
          offer: m.type == 'offer' && m.data is Map ? (m.data! as Map).cast<String, Object?>() : null);
      _set(next);
      final sound = ref.read(callSoundProvider);
      sound('ring');
      _ring = Timer.periodic(const Duration(seconds: 3), (_) => sound('ring'));
      _noAnswer = Timer(const Duration(seconds: 46), () {
        if (state?.id == m.callId && state!.status == CallStatus.ringing) _end(CallStatus.missed);
      });
      return;
    }
    if (c == null || c.id != m.callId) return;
    switch (m.type) {
      case 'answer':
        _ring?.cancel();
        _noAnswer?.cancel();
        _set(c.copy(status: CallStatus.connecting));
        _watchConnect(c.id);
        if (m.data is Map) await _link?.accept((m.data! as Map).cast<String, Object?>()).catchError((_) {});
      case 'reoffer':
        final link = _link;
        if (link != null && m.data is Map) {
          try {
            _send(sig, 'reanswer', c, await link.answer((m.data! as Map).cast<String, Object?>()));
          } catch (_) {}
        }
      case 'reanswer':
        if (m.data is Map) await _link?.accept((m.data! as Map).cast<String, Object?>()).catchError((_) {});
      case 'decline':
        _end(CallStatus.declined);
      case 'busy':
        _end(CallStatus.busy);
      case 'hangup':
        _end(c.status == CallStatus.ringing ? CallStatus.missed : CallStatus.ended);
    }
  }

  String _nameOf(String id) {
    final r = ref.read(databaseProvider).select('SELECT name FROM app_user WHERE id = ?', [id]).firstOrNull;
    return (r?['name'] as String?) ?? 'Colleague';
  }
}

final callProvider = NotifierProvider<CallController, CallState?>(CallController.new);
