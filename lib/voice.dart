import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'chat_store.dart';
import 'models.dart';

enum VoicePhase { idle, recording, transcribing, recoverable, done }

abstract interface class VoiceRecorder {
  Future<bool> hasPermission();
  Future<void> start(String path);
  Future<String?> stop();
  Future<void> cancel();
  Future<void> dispose();
  Stream<RecordState> get states;
}

class DeviceVoiceRecorder implements VoiceRecorder {
  final recorder = AudioRecorder();
  @override
  Future<bool> hasPermission() => recorder.hasPermission();
  @override
  Future<void> start(String path) => recorder.start(
    const RecordConfig(
      encoder: AudioEncoder.wav,
      sampleRate: 16000,
      numChannels: 1,
    ),
    path: path,
  );
  @override
  Future<String?> stop() => recorder.stop();
  @override
  Future<void> cancel() => recorder.cancel();
  @override
  Future<void> dispose() => recorder.dispose();
  @override
  Stream<RecordState> get states => recorder.onStateChanged();
}

class VoiceCapture extends ChangeNotifier with WidgetsBindingObserver {
  final ChatStore store;
  final Conversation conversation;
  final VoiceRecorder recorder;
  final Future<Directory> Function() directory;
  final Duration limit;
  late final String scope = store.settings!.scope;
  String get key => 'voice.$scope.${conversation.id}';
  VoicePhase phase = VoicePhase.idle;
  String? path;
  String? error;
  int seconds = 0;
  bool busy = false;
  bool _disposed = false;
  bool _foreground = true;
  int _epoch = 0;
  Timer? _timer;
  StreamSubscription<RecordState>? _states;
  Future<void> _writes = Future.value();
  VoiceCapture({
    required this.store,
    required this.conversation,
    VoiceRecorder? recorder,
    Future<Directory> Function()? directory,
    this.limit = const Duration(minutes: 2),
  }) : recorder = recorder ?? DeviceVoiceRecorder(),
       directory = directory ?? getApplicationSupportDirectory {
    WidgetsBinding.instance.addObserver(this);
    _states = this.recorder.states.listen((state) {
      if ((state == RecordState.pause || state == RecordState.stop) &&
          phase == VoicePhase.recording) {
        unawaited(stop(upload: false));
      }
    });
  }
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _persist() {
    final saved = jsonEncode({'path': path});
    return _writes = _writes.then((_) async {
      await store.prefs.setString(key, saved);
    });
  }

  Future<void> start() async {
    if (busy || phase != VoicePhase.idle) return;
    busy = true;
    _changed();
    final epoch = _epoch;
    try {
      final saved = store.prefs.getString(key);
      if (saved != null) {
        try {
          path = object(jsonDecode(saved))['path'];
        } on FormatException {
          path = null;
        }
        if (path != null && await File(path!).exists()) {
          phase = VoicePhase.recoverable;
          error = 'Gravação preservada. Ouça, tente transcrever novamente ou descarte.';
          return;
        }
      }
      if (!await recorder.hasPermission()) {
        throw StateError('Permita o microfone nas configurações do aparelho.');
      }
      if (_disposed || epoch != _epoch) return;
      path =
          '${(await directory()).path}/hermes-voice-${DateTime.now().microsecondsSinceEpoch}.wav';
      if (_disposed || epoch != _epoch) return;
      if (!_foreground) throw StateError('App interrupted');
      await recorder.start(path!);
      if (_disposed || epoch != _epoch) {
        await recorder.cancel();
        return;
      }
      phase = VoicePhase.recording;
      await _persist();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        seconds++;
        _changed();
        if (Duration(seconds: seconds) >= limit) unawaited(stop(upload: false));
      });
    } catch (_) {
      error = 'Não foi possível iniciar. Confira a permissão do microfone.';
    } finally {
      busy = false;
      _changed();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && phase == VoicePhase.recording) {
      unawaited(stop(upload: false));
    }
  }

  Future<void> stop({bool upload = true}) async {
    if (busy || phase != VoicePhase.recording) return;
    busy = true;
    _timer?.cancel();
    // Move state before awaiting the recorder, so interruptions cannot stop twice.
    phase = VoicePhase.recoverable;
    _changed();
    try {
      path = await recorder.stop() ?? path;
      await _persist();
      error = upload ? null : 'Gravação interrompida ou limite atingido. O áudio foi salvo e não foi enviado.';
    } catch (_) {
      error = 'Não foi possível finalizar. Tente recuperar a gravação.';
    } finally {
      busy = false;
      _changed();
    }
    if (upload && error == null && !_disposed) await transcribe();
  }

  Future<void> transcribe() async {
    if (busy || phase != VoicePhase.recoverable || path == null) return;
    busy = true;
    phase = VoicePhase.transcribing;
    error = null;
    _changed();
    final epoch = _epoch;
    final gateway = store.gateway;
    try {
      if (!store.connected ||
          gateway == null ||
          store.settings?.scope != scope) {
        throw StateError('offline');
      }
      if (await File(path!).length() <= 44) throw StateError('empty');
      final text = await gateway.transcribe(path!);
      if (_disposed || epoch != _epoch) return;
      if (text.trim().isEmpty) throw StateError('empty transcript');
      if (store.settings?.scope != scope ||
          store.gateway != gateway ||
          !store.conversations.contains(conversation) &&
              store.active != conversation) {
        throw StateError('changed account');
      }
      store.appendDraft(conversation, text.trim());
      await store.save();
      await _delete();
      phase = VoicePhase.done;
    } catch (_) {
      phase = VoicePhase.recoverable;
      error = 'Não foi possível transcrever. O áudio e seu rascunho foram preservados; ouça, tente novamente ou descarte.';
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> _delete() async {
    final file = path == null ? null : File(path!);
    if (file != null && await file.exists()) await file.delete();
    path = null;
    await _writes;
    await store.prefs.remove(key);
  }

  Future<void> cancel() async {
    if (busy && phase != VoicePhase.idle) return;
    _epoch++;
    _timer?.cancel();
    busy = true;
    try {
      await recorder.cancel();
      await _delete();
      phase = VoicePhase.done;
    } catch (_) {
      error = 'Não foi possível descartar a gravação. Tente novamente.';
    } finally {
      busy = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_states?.cancel());
    unawaited(recorder.dispose());
    super.dispose();
  }
}

class VoiceBar extends StatefulWidget {
  final VoiceCapture capture;
  final VoidCallback close;
  const VoiceBar({super.key, required this.capture, required this.close});
  @override
  State<VoiceBar> createState() => _VoiceBarState();
}

class _VoiceBarState extends State<VoiceBar> {
  AudioPlayer? player;
  @override
  void dispose() {
    unawaited(player?.dispose());
    super.dispose();
  }

  Future<void> _play() async {
    try {
      player ??= AudioPlayer();
      await player!.setFilePath(widget.capture.path!);
      unawaited(
        player!.play().catchError((Object _) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Não foi possível reproduzir o áudio.'),
              ),
            );
          }
        }),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível reproduzir o áudio.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.capture,
    builder: (context, _) {
      final c = widget.capture;
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (c.store.settings?.unencrypted == true)
              const Text(
                'Conexão sem criptografia',
                style: TextStyle(fontSize: 12),
              ),
            const Text(
              'Parar envia o áudio ao Hermes para transcrição. Revise o texto antes de enviar a mensagem.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Cancelar gravação',
                    onPressed: c.busy
                        ? null
                        : () async {
                            await player?.stop();
                            await c.cancel();
                            if (c.phase == VoicePhase.done) widget.close();
                          },
                    icon: const Icon(Icons.close),
                  ),
                  Expanded(
                    child: Text(
                      c.phase == VoicePhase.transcribing
                          ? 'Transcrevendo…'
                          : c.phase == VoicePhase.recording
                          ? 'Gravando · ${c.seconds ~/ 60}:${(c.seconds % 60).toString().padLeft(2, '0')}'
                          : 'Áudio salvo',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (c.phase == VoicePhase.recording)
                    IconButton(
                      key: const Key('voice_stop'),
                      tooltip: 'Parar e transcrever',
                      onPressed: c.busy ? null : c.stop,
                      icon: const Icon(Icons.stop_rounded),
                    ),
                  const IconButton(
                    tooltip: 'Envio disponível após revisar a transcrição',
                    onPressed: null,
                    icon: Icon(Icons.arrow_upward_rounded),
                  ),
                ],
              ),
            ),
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  c.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (c.phase == VoicePhase.recoverable)
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: c.busy || c.path == null ? null : _play,
                    child: const Text('Ouvir'),
                  ),
                  FilledButton(
                    onPressed: c.busy
                        ? null
                        : () async {
                            await player?.stop();
                            await c.transcribe();
                          },
                    child: const Text('Tentar transcrição'),
                  ),
                ],
              ),
            if (c.phase == VoicePhase.idle && !c.busy)
              TextButton(
                onPressed: c.start,
                child: const Text('Tentar gravar novamente'),
              ),
          ],
        ),
      );
    },
  );
}
