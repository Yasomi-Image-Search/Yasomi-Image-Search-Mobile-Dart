import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'engine.dart';

/// A separate provider per URL avoids refetching when visible cards rebuild.
/// Disposing offscreen cards releases the provider's byte buffer.
final mediaProvider = FutureProvider.autoDispose
    .family<Uint8List, (String, String)>((ref, key) async {
      final engine = ref.read(engineProvider);
      final job =
          'preview-${DateTime.now().microsecondsSinceEpoch}-${_mediaJobSequence++}';
      ref.onDispose(() {
        unawaited(engine.cancelMedia(job));
      });
      return engine.mediaBytes(key.$2, provider: key.$1, requestId: job);
    });

int _mediaJobSequence = 0;
int _activeDecodes = 0;
final _decodeWaiters = <Completer<void>>[];
Future<T> _withDecodeSlot<T>(Future<T> Function() decode) async {
  if (_activeDecodes < 2) {
    _activeDecodes++;
  } else {
    final waiter = Completer<void>();
    _decodeWaiters.add(waiter);
    await waiter.future;
  }
  try {
    return await decode();
  } finally {
    if (_decodeWaiters.isEmpty) {
      _activeDecodes--;
    } else {
      _decodeWaiters.removeAt(0).complete();
    }
  }
}

class NativeMediaImage extends ConsumerWidget {
  const NativeMediaImage({
    super.key,
    required this.url,
    required this.size,
    required this.fit,
    required this.provider,
    this.showPlaybackControls = false,
  });
  final String url;
  final int size;
  final BoxFit fit;
  final String provider;
  final bool showPlaybackControls;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(mediaProvider((provider, url)))
      .when(
        loading: () => const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
        error: (e, st) => const Center(
          child: Tooltip(
            message: 'Image unavailable or rejected by media limits',
            child: Icon(Icons.broken_image_outlined),
          ),
        ),
        data: (bytes) => BoundedMedia(
          bytes: bytes,
          size: size,
          fit: fit,
          showPlaybackControls: showPlaybackControls,
        ),
      );
}

/// Keeps one decoded frame. Grid cards stay still; only the visible viewer plays.
class BoundedMedia extends StatefulWidget {
  const BoundedMedia({
    super.key,
    required this.bytes,
    required this.size,
    required this.fit,
    this.showPlaybackControls = false,
  });
  final Uint8List bytes;
  final int size;
  final BoxFit fit;
  final bool showPlaybackControls;
  @override
  State<BoundedMedia> createState() => _BoundedMediaState();
}

class _BoundedMediaState extends State<BoundedMedia>
    with WidgetsBindingObserver {
  ui.Codec? codec;
  ui.Image? image;
  Timer? timer;
  bool playing = false;
  bool failed = false;
  bool visible = true;
  bool foreground = true;
  bool limited = false;
  bool decoding = false;
  int frames = 1;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
  }

  @override
  void didUpdateWidget(covariant BoundedMedia old) {
    super.didUpdateWidget(old);
    if (!identical(old.bytes, widget.bytes) || old.size != widget.size) load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    visible =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    schedule();
  }

  void release() {
    timer?.cancel();
    timer = null;
    codec?.dispose();
    codec = null;
    image?.dispose();
    image = null;
  }

  Future<void> load() async {
    final id = ++generation;
    release();
    playing = false;
    failed = false;
    frames = 1;
    limited = false;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? own;
    try {
      if (widget.bytes.isEmpty || widget.bytes.length > 12 * 1024 * 1024) {
        throw StateError('Media exceeds byte budget');
      }
      await _withDecodeSlot(() async {
        if (!mounted || id != generation) return;
        buffer = await ui.ImmutableBuffer.fromUint8List(widget.bytes);
        descriptor = await ui.ImageDescriptor.encoded(buffer!);
        if (descriptor!.width <= 0 ||
            descriptor!.height <= 0 ||
            descriptor!.width * descriptor!.height > 32 * 1024 * 1024) {
          throw StateError('Media dimensions exceed decode budget');
        }
        final scale =
            (widget.size /
                    ((descriptor!.width > descriptor!.height)
                        ? descriptor!.width
                        : descriptor!.height))
                .clamp(0.0, 1.0);
        own = await descriptor!.instantiateCodec(
          targetWidth: (descriptor!.width * scale).round().clamp(
            1,
            widget.size,
          ),
          targetHeight: (descriptor!.height * scale).round().clamp(
            1,
            widget.size,
          ),
        );
        if (!mounted || id != generation) {
          own!.dispose();
          return;
        }
        frames = own!.frameCount;
        limited =
            frames > 120 ||
            (frames > 1 &&
                (descriptor!.width * descriptor!.height > 4 * 1024 * 1024 ||
                    frames * descriptor!.width * descriptor!.height >
                        16 * 1024 * 1024));
        final first = await own!.getNextFrame();
        if (!mounted || id != generation) {
          first.image.dispose();
          own!.dispose();
          return;
        }
        codec = own;
        own = null;
        setState(() => image = first.image);
      });
    } catch (_) {
      own?.dispose();
      if (mounted && id == generation) setState(() => failed = true);
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  void schedule([Duration delay = const Duration(milliseconds: 40)]) {
    timer?.cancel();
    timer = null;
    if (decoding ||
        !playing ||
        !visible ||
        !foreground ||
        limited ||
        frames < 2 ||
        !widget.showPlaybackControls ||
        codec == null) {
      return;
    }
    timer = Timer(delay, nextFrame);
  }

  Future<void> nextFrame() async {
    final own = codec;
    final id = generation;
    if (own == null || decoding) return;
    decoding = true;
    Duration delay = const Duration(milliseconds: 40);
    try {
      final next = await _withDecodeSlot(() async {
        if (!mounted || id != generation) throw StateError('Stale decoder');
        return own.getNextFrame();
      });
      if (!mounted || id != generation) {
        next.image.dispose();
        return;
      }
      final previous = image;
      setState(() => image = next.image);
      previous?.dispose();
      delay = Duration(
        milliseconds: next.duration.inMilliseconds.clamp(20, 10000),
      );
    } catch (_) {
      if (mounted && id == generation) setState(() => playing = false);
    } finally {
      decoding = false;
      if (mounted && id == generation) schedule(delay);
    }
  }

  @override
  void dispose() {
    generation++;
    WidgetsBinding.instance.removeObserver(this);
    release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return const Center(
        child: Tooltip(
          message: 'Media rejected by decoding limits',
          child: Icon(Icons.broken_image_outlined),
        ),
      );
    }
    if (image == null) return const Center(child: CircularProgressIndicator());
    return Stack(
      fit: StackFit.passthrough,
      alignment: Alignment.center,
      children: [
        RawImage(image: image, fit: widget.fit),
        if (widget.showPlaybackControls && frames > 1)
          Positioned(
            bottom: 12,
            child: limited
                ? const Material(
                    type: MaterialType.transparency,
                    child: Chip(
                      label: Text('Animation exceeds playback limits'),
                    ),
                  )
                : FilledButton.tonalIcon(
                    onPressed: visible
                        ? () {
                            setState(() => playing = !playing);
                            schedule();
                          }
                        : null,
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    label: Text(playing ? 'Pause animation' : 'Play animation'),
                  ),
          ),
      ],
    );
  }
}
