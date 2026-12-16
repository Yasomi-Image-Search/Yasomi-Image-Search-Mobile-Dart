import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'engine.dart';
import 'decode_budget.dart';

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
final decodeBudget = DecodeBudget();
final previewPlaybackBudget = PreviewPlaybackBudget();
typedef PreviewSample = (int, int, Uint8List);
Future<T> _withDecodeSlot<T>(
  Future<T> Function() decode, {
  DecodeRequest? request,
}) => decodeBudget.run(decode, request: request);

/// A finite loading reveal avoids keeping offscreen animation tickers alive.
class MediaSkeleton extends StatelessWidget {
  const MediaSkeleton({super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading image preview',
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.35, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 650),
      builder: (context, value, _) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: 160,
            height: 80,
            child: FractionallySizedBox(
              widthFactor: 0.72,
              child: Opacity(
                opacity: value,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.image_outlined,
                      size: 40,
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                    const SizedBox(height: 12),
                    for (final width in [1.0, 0.65])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: FractionallySizedBox(
                          widthFactor: width,
                          child: Container(
                            height: 8,
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class NativeMediaImage extends ConsumerWidget {
  const NativeMediaImage({
    super.key,
    required this.url,
    required this.size,
    required this.fit,
    required this.provider,
    this.showPlaybackControls = false,
    this.animatePreview = false,
    this.onPreviewSample,
  });
  final String url;
  final int size;
  final BoxFit fit;
  final String provider;
  final bool showPlaybackControls;
  final bool animatePreview;
  final ValueChanged<PreviewSample>? onPreviewSample;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(mediaProvider((provider, url)))
      .when(
        loading: () => const MediaSkeleton(),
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
          animatePreview: animatePreview,
          onPreviewSample: onPreviewSample,
        ),
      );
}

/// Keeps one presented frame; optional grid animation has two visible players.
class BoundedMedia extends StatefulWidget {
  const BoundedMedia({
    super.key,
    required this.bytes,
    required this.size,
    required this.fit,
    this.showPlaybackControls = false,
    this.animatePreview = false,
    this.onPreviewSample,
  });
  final Uint8List bytes;
  final int size;
  final BoxFit fit;
  final bool showPlaybackControls;
  final bool animatePreview;
  final ValueChanged<PreviewSample>? onPreviewSample;
  @override
  State<BoundedMedia> createState() => _BoundedMediaState();
}

class _BoundedMediaState extends State<BoundedMedia>
    with WidgetsBindingObserver {
  ui.Codec? codec;
  ui.Image? image;
  final _decodingCodecs = <ui.Codec>{};
  final _retiredCodecs = <ui.Codec>{};
  Timer? timer;
  bool playing = false;
  bool failed = false;
  bool visible = true;
  bool inViewport = true;
  bool foreground = true;
  bool limited = false;
  bool decoding = false;
  bool busy = false;
  DecodeRequest? decodeRequest;
  DecodeRequest? frameRequest;
  DecodeRequest? sampleRequest;
  bool memoryPaused = false;
  bool visibilitySuspended = false;
  int decodedFrames = 0;
  final _scrollPositions = <ScrollPosition>{};
  final _viewports = <ScrollableState>{};
  bool _visibilityScheduled = false;
  int frames = 1;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    decodeBudget.addCapacityListener(retryBusyPreview);
    previewPlaybackBudget.addListener(syncPreviewPlayback);
    load();
  }

  void retryBusyPreview() {
    if (mounted &&
        busy &&
        inViewport &&
        foreground &&
        !memoryPaused &&
        decodeBudget.waiting < 8) {
      unawaited(load());
    }
  }

  void syncPreviewPlayback() {
    if (!mounted || !widget.animatePreview) return;
    final next =
        visible &&
        foreground &&
        !memoryPaused &&
        !limited &&
        frames > 1 &&
        codec != null &&
        previewPlaybackBudget.acquire(this);
    if (!next) previewPlaybackBudget.release(this);
    if (playing != next) {
      setState(() => playing = next);
      schedule();
    }
  }

  @override
  void didUpdateWidget(covariant BoundedMedia old) {
    super.didUpdateWidget(old);
    if (widget.onPreviewSample == null) {
      sampleRequest?.cancel();
    } else if (old.onPreviewSample == null) {
      unawaited(samplePreview());
    }
    if (!identical(old.bytes, widget.bytes) || old.size != widget.size) load();
    if (old.animatePreview != widget.animatePreview) {
      previewPlaybackBudget.release(this);
      playing = false;
      if (widget.animatePreview && memoryPaused) {
        unawaited(load());
        return;
      }
      syncPreviewPlayback();
      schedule();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Scrollable.maybeOf(context);
    for (final position in _scrollPositions) {
      position.removeListener(checkVisibilityLater);
    }
    _scrollPositions.clear();
    _viewports.clear();
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final scrollable = element.state as ScrollableState;
        _scrollPositions.add(scrollable.position);
        _viewports.add(scrollable);
      }
      return true;
    });
    for (final position in _scrollPositions) {
      position.addListener(checkVisibilityLater);
    }
    checkVisibilityLater();
  }

  void checkVisibilityLater() {
    if (!mounted || _visibilityScheduled) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (mounted) {
        refreshVisibility();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void refreshVisibility() {
    final render = context.findRenderObject();
    var viewport = Offset.zero & MediaQuery.sizeOf(context);
    for (final scrollable in _viewports) {
      final box = scrollable.mounted
          ? scrollable.context.findRenderObject()
          : null;
      if (box is RenderBox && box.attached && box.hasSize) {
        viewport = viewport.intersect(
          box.localToGlobal(Offset.zero) & box.size,
        );
      }
    }
    final nextViewport =
        render is RenderBox &&
        render.attached &&
        render.hasSize &&
        (render.localToGlobal(Offset.zero) & render.size).overlaps(viewport) &&
        TickerMode.valuesOf(context).enabled;
    final nextVisible =
        nextViewport && !MediaQuery.disableAnimationsOf(context);
    final returning = !inViewport && nextViewport;
    final changed = inViewport != nextViewport || visible != nextVisible;
    inViewport = nextViewport;
    visible = nextVisible;
    if (!inViewport) {
      decodeRequest?.cancel();
      frameRequest?.cancel();
      sampleRequest?.cancel();
      if (widget.animatePreview && codec != null) {
        generation++;
        final retained = image;
        image = null;
        release();
        image = retained;
        visibilitySuspended = true;
      }
    }
    if (returning && memoryPaused && image == null) {
      memoryPaused = false;
    }
    if (changed) {
      setState(() {});
      syncPreviewPlayback();
      schedule();
    }
    if (returning && visibilitySuspended && !memoryPaused) {
      unawaited(load());
      return;
    }
    if (returning) unawaited(samplePreview());
    retryBusyPreview();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground && memoryPaused && image == null) {
      memoryPaused = false;
    }
    if (!foreground) {
      decodeRequest?.cancel();
      frameRequest?.cancel();
      sampleRequest?.cancel();
    }
    checkVisibilityLater();
    syncPreviewPlayback();
    schedule();
  }

  @override
  void didHaveMemoryPressure() {
    generation++;
    final retained = inViewport && foreground ? image : null;
    if (retained != null) {
      image = null;
    }
    release();
    decodeBudget.cancelQueued();
    if (mounted) {
      setState(() {
        image = retained;
        playing = false;
        memoryPaused = true;
        busy = image == null;
        failed = false;
      });
    }
  }

  void release() {
    previewPlaybackBudget.release(this);
    decoding = false;
    decodeRequest?.cancel();
    frameRequest?.cancel();
    sampleRequest?.cancel();
    decodeRequest = null;
    frameRequest = null;
    sampleRequest = null;
    timer?.cancel();
    timer = null;
    final oldCodec = codec;
    codec = null;
    if (oldCodec != null) {
      // Disposing during getNextFrame can prevent its callback and strand a slot.
      if (_decodingCodecs.contains(oldCodec)) {
        _retiredCodecs.add(oldCodec);
      } else {
        oldCodec.dispose();
      }
    }
    image?.dispose();
    image = null;
  }

  Future<void> load() async {
    final id = ++generation;
    release();
    playing = false;
    failed = false;
    busy = false;
    memoryPaused = false;
    visibilitySuspended = false;
    frames = 1;
    limited = false;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? own;
    try {
      if (widget.bytes.isEmpty || widget.bytes.length > 12 * 1024 * 1024) {
        throw StateError('Media exceeds byte budget');
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || id != generation) return;
      refreshVisibility();
      if (!inViewport || !foreground) {
        setState(() => busy = true);
        return;
      }
      final request = DecodeRequest();
      decodeRequest = request;
      await _withDecodeSlot(() async {
        if (!mounted || id != generation) return;
        buffer = await ui.ImmutableBuffer.fromUint8List(widget.bytes);
        if (!mounted || id != generation) return;
        descriptor = await ui.ImageDescriptor.encoded(buffer!);
        if (!mounted || id != generation) return;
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
        if (frames == 1 || limited) {
          own!.dispose();
          codec = null;
        } else {
          codec = own;
        }
        own = null;
        setState(() {
          image = first.image;
          decodedFrames++;
        });
        syncPreviewPlayback();
        schedule(
          Duration(
            milliseconds: first.duration.inMilliseconds.clamp(20, 10000),
          ),
        );
      }, request: request);
      if (id == generation) unawaited(samplePreview());
    } catch (error) {
      own?.dispose();
      if (mounted && id == generation) {
        setState(() {
          busy = error is DecodeBusy || error is DecodeCancelled;
          failed = !busy;
        });
      }
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  Future<void> samplePreview() async {
    final callback = widget.onPreviewSample;
    if (callback == null ||
        sampleRequest != null ||
        frames != 1 ||
        image == null ||
        !inViewport ||
        !foreground ||
        memoryPaused) {
      return;
    }
    final id = generation;
    final request = DecodeRequest();
    sampleRequest = request;
    try {
      final sample = await decodeBudget.run<PreviewSample?>(() async {
        final current = image;
        if (!mounted ||
            id != generation ||
            current == null ||
            current.width > 520 ||
            current.height > 520) {
          return null;
        }
        final frame = current.clone();
        try {
          final bytes = await frame.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          if (bytes == null) return null;
          final pixels = Uint8List(288);
          for (var y = 0; y < 8; y++) {
            for (var x = 0; x < 9; x++) {
              final offset =
                  (((2 * y + 1) * frame.height ~/ 16) * frame.width +
                      (2 * x + 1) * frame.width ~/ 18) *
                  4;
              final target = (y * 9 + x) * 4;
              for (var channel = 0; channel < 4; channel++) {
                pixels[target + channel] = bytes.getUint8(offset + channel);
              }
            }
          }
          return (frame.width, frame.height, pixels);
        } finally {
          frame.dispose();
        }
      }, request: request);
      if (mounted &&
          id == generation &&
          inViewport &&
          foreground &&
          widget.onPreviewSample != null &&
          sample != null) {
        callback(sample);
      }
    } catch (_) {
      // Preview sampling is optional and shares the normal bounded codec queue.
    } finally {
      if (identical(sampleRequest, request)) sampleRequest = null;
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
        !(widget.showPlaybackControls || widget.animatePreview) ||
        codec == null) {
      if (!playing || !visible || !foreground) frameRequest?.cancel();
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
      final request = DecodeRequest();
      frameRequest = request;
      final next = await _withDecodeSlot(() async {
        if (!mounted || id != generation) throw StateError('Stale decoder');
        _decodingCodecs.add(own);
        try {
          return await own.getNextFrame();
        } finally {
          _decodingCodecs.remove(own);
          if (_retiredCodecs.remove(own)) {
            own.dispose();
          }
        }
      }, request: request);
      if (!mounted || id != generation || !playing || !visible || !foreground) {
        next.image.dispose();
        return;
      }
      final previous = image;
      setState(() {
        image = next.image;
        decodedFrames++;
      });
      previous?.dispose();
      delay = Duration(
        milliseconds: next.duration.inMilliseconds.clamp(20, 10000),
      );
    } catch (error) {
      if (error is DecodeBusy) {
        delay = const Duration(milliseconds: 250);
      } else if (error is! DecodeCancelled && mounted && id == generation) {
        setState(() => playing = false);
      }
    } finally {
      if (id == generation) {
        decoding = false;
        if (mounted) schedule(delay);
      }
    }
  }

  @override
  void dispose() {
    generation++;
    WidgetsBinding.instance.removeObserver(this);
    decodeBudget.removeCapacityListener(retryBusyPreview);
    previewPlaybackBudget.removeListener(syncPreviewPlayback);
    for (final position in _scrollPositions) {
      position.removeListener(checkVisibilityLater);
    }
    release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    checkVisibilityLater();
    if (busy) {
      return Center(
        child: TextButton(onPressed: load, child: const Text('Load preview')),
      );
    }
    if (failed) {
      return const Center(
        child: Tooltip(
          message: 'Media rejected by decoding limits',
          child: Icon(Icons.broken_image_outlined),
        ),
      );
    }
    if (image == null) return const MediaSkeleton();
    return Stack(
      fit: StackFit.passthrough,
      alignment: Alignment.center,
      children: [
        RawImage(image: image, fit: widget.fit),
        if (widget.animatePreview &&
            memoryPaused &&
            !widget.showPlaybackControls)
          Positioned(
            bottom: 4,
            right: 4,
            child: IconButton.filledTonal(
              tooltip: 'Reload preview after memory pressure',
              onPressed: load,
              icon: const Icon(Icons.refresh),
            ),
          ),
        if (widget.showPlaybackControls && memoryPaused)
          Positioned(
            bottom: 12,
            child: FilledButton.tonal(
              onPressed: load,
              child: const Text('Reload animation'),
            ),
          ),
        if (widget.showPlaybackControls && frames > 1 && !memoryPaused)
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
