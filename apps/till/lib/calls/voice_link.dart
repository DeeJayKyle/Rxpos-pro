import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// How the sound path between the two computers stands.
enum VoicePath { connecting, connected, disconnected, failed }

/// One call's sound path (WebRTC: the voice goes straight between the two devices; the RxPOS cloud only passes the
/// short set-up messages). Offers, answers and network candidates go as maps in the browser's own form, so RxPos Pro
/// and the RxPOS apps understand each other. Tests use a fake.
abstract class VoiceLink {
  /// A network candidate to pass to the other side.
  void Function(Map<String, Object?> candidate)? onCandidate;

  /// The sound path changed.
  void Function(VoicePath path)? onPath;

  /// The caller's offer. [restart] looks for a new network route without hanging up.
  Future<Map<String, Object?>> offer({bool restart = false});

  /// The callee takes the caller's offer and gives its answer.
  Future<Map<String, Object?>> answer(Map<String, Object?> offer);

  /// The caller takes the callee's answer.
  Future<void> accept(Map<String, Object?> answer);

  /// A candidate from the other side. Candidates that come before the other side's description wait for it.
  Future<void> addCandidate(Map<String, Object?> candidate);

  void mute(bool on);

  Future<void> close();
}

/// Opens a sound path with the cloud's network helpers (STUN, and a relay when the cloud has one).
typedef VoiceLinkOpener = Future<VoiceLink> Function(List<Object?> iceServers);

/// The microphone could not be opened (refused by Windows, or none plugged in).
class NoMicrophone implements Exception {
  NoMicrophone(this.message);
  final String message;
  @override
  String toString() => message;
}

Future<VoiceLink> openWebrtcLink(List<Object?> iceServers) => WebrtcVoiceLink.open(iceServers);

class WebrtcVoiceLink extends VoiceLink {
  WebrtcVoiceLink._(this._pc, this._mic);

  final RTCPeerConnection _pc;
  final MediaStream _mic;
  final _waiting = <RTCIceCandidate>[];
  bool _haveRemote = false;

  static Future<WebrtcVoiceLink> open(List<Object?> iceServers) async {
    final MediaStream mic;
    try {
      mic = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
        'video': false,
      });
    } catch (e) {
      throw NoMicrophone('The microphone could not be opened. Check that one is plugged in and that Windows lets RxPos Pro use it '
          '(Settings → Privacy → Microphone).');
    }
    final pc = await createPeerConnection({'iceServers': iceServers, 'bundlePolicy': 'max-bundle', 'sdpSemantics': 'unified-plan'});
    for (final t in mic.getAudioTracks()) {
      await pc.addTrack(t, mic);
    }
    final link = WebrtcVoiceLink._(pc, mic);
    pc.onIceCandidate = (c) {
      if (c.candidate != null && c.candidate!.isNotEmpty) link.onCandidate?.call({'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex});
    };
    pc.onConnectionState = (s) {
      final p = switch (s) {
        RTCPeerConnectionState.RTCPeerConnectionStateConnected => VoicePath.connected,
        RTCPeerConnectionState.RTCPeerConnectionStateDisconnected => VoicePath.disconnected,
        RTCPeerConnectionState.RTCPeerConnectionStateFailed => VoicePath.failed,
        _ => null,
      };
      if (p != null) link.onPath?.call(p);
    };
    // The other side's voice plays by itself on desktop: an audio track needs no view.
    return link;
  }

  /// The first candidates go inside the offer or answer; later ones (the relay) follow one by one.
  Future<void> _gathered() async {
    if (_pc.iceGatheringState == RTCIceGatheringState.RTCIceGatheringStateComplete) return;
    final done = Completer<void>();
    final before = _pc.onIceGatheringState;
    _pc.onIceGatheringState = (s) {
      before?.call(s);
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) done.complete();
    };
    await done.future.timeout(const Duration(milliseconds: 700), onTimeout: () {});
  }

  Future<Map<String, Object?>> _local() async {
    final d = await _pc.getLocalDescription();
    return {'type': d?.type, 'sdp': d?.sdp};
  }

  static RTCSessionDescription _desc(Map<String, Object?> m) => RTCSessionDescription(m['sdp'] as String?, m['type'] as String?);

  Future<void> _remote(Map<String, Object?> m) async {
    await _pc.setRemoteDescription(_desc(m));
    _haveRemote = true;
    final list = List.of(_waiting);
    _waiting.clear();
    for (final c in list) {
      await _pc.addCandidate(c).catchError((_) {});
    }
  }

  @override
  Future<Map<String, Object?>> offer({bool restart = false}) async {
    if (restart) await _pc.restartIce();
    await _pc.setLocalDescription(await _pc.createOffer({}));
    await _gathered();
    return _local();
  }

  @override
  Future<Map<String, Object?>> answer(Map<String, Object?> offer) async {
    await _remote(offer);
    await _pc.setLocalDescription(await _pc.createAnswer({}));
    await _gathered();
    return _local();
  }

  @override
  Future<void> accept(Map<String, Object?> answer) => _remote(answer);

  @override
  Future<void> addCandidate(Map<String, Object?> candidate) async {
    final c = RTCIceCandidate(candidate['candidate'] as String?, candidate['sdpMid'] as String?, (candidate['sdpMLineIndex'] as num?)?.toInt());
    if (!_haveRemote) {
      _waiting.add(c);
      return;
    }
    await _pc.addCandidate(c).catchError((_) {});
  }

  @override
  void mute(bool on) {
    for (final t in _mic.getAudioTracks()) {
      t.enabled = !on;
    }
  }

  @override
  Future<void> close() async {
    onCandidate = null;
    onPath = null;
    for (final t in _mic.getTracks()) {
      await t.stop();
    }
    await _mic.dispose();
    await _pc.close();
  }
}
