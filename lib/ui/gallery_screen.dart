import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/controller.dart';
import '../app/gallery.dart';
import '../app/platform.dart';
import '../sony/prop.dart';
import 'controls.dart';
import 'strings.dart';
import 'theme.dart';

/// Every photo that reached this device, by day.
class GalleryScreen extends StatelessWidget {
  const GalleryScreen({required this.controller, this.onClose, super.key});

  final AppController controller;

  /// Set when the gallery covers another screen.
  final VoidCallback? onClose;

  /// Opens over the live view, which rests meanwhile and leaves the link to the photos.
  static Future<void> show(BuildContext context, AppController controller) async {
    controller.live?.stop();
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (context, _, _) => Scaffold(
          body: GalleryScreen(controller: controller, onClose: () => Navigator.of(context).pop()),
        ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    controller.live?.start();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    bottom: false,
    child: ListenableBuilder(
      listenable: controller.gallery,
      builder: (context, _) {
        final photos = controller.gallery.photos;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(onClose == null ? 20 : 8, 12, 20, 8),
              child: Row(
                spacing: 8,
                children: [
                  if (onClose case final close?)
                    IconTap(Icons.arrow_back, label: tr('Back'), onTap: close),
                  Expanded(child: Text(tr('Gallery'), style: Type.display)),
                  if (photos.isNotEmpty)
                    Text('${photos.length}', style: Type.reading.copyWith(color: Tone.muted)),
                ],
              ),
            ),
            Expanded(
              child: photos.isEmpty ? _Empty(controller) : _Days(controller.gallery, photos),
            ),
          ],
        );
      },
    ),
  );
}

class _Days extends StatelessWidget {
  const _Days(this.gallery, this.photos);

  final Gallery gallery;
  final List<Photo> photos;

  @override
  Widget build(BuildContext context) {
    final days = <DateTime, List<int>>{};
    for (final (index, photo) in photos.indexed) {
      days.putIfAbsent(DateUtils.dateOnly(photo.time), () => []).add(index);
    }
    return CustomScrollView(
      slivers: [
        for (final MapEntry(key: day, value: indexes) in days.entries) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
            sliver: SliverToBoxAdapter(child: Text(_dayName(day), style: Type.label)),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 190,
                mainAxisSpacing: 3,
                crossAxisSpacing: 3,
              ),
              itemCount: indexes.length,
              itemBuilder: (context, i) {
                final photo = photos[indexes[i]];
                return Pressable(
                  label: photo.name,
                  radius: 0,
                  onTap: () => _PhotoViewer.show(context, gallery, indexes[i]),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PhotoTile(photo),
                      if (photo.isRaw)
                        const Positioned(
                          right: 6,
                          bottom: 5,
                          child: Text(
                            'RAW',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              shadows: [Shadow(blurRadius: 4), Shadow(blurRadius: 8)],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
      ],
    );
  }

  static String _dayName(DateTime day) {
    final today = DateUtils.dateOnly(DateTime.now());
    if (day == today) return tr('Today');
    if (day == DateUtils.addDaysToDate(today, -1)) return tr('Yesterday');
    return formatDay(day);
  }
}

/// A small square version of a photo.
class PhotoTile extends StatelessWidget {
  const PhotoTile(this.photo, {super.key});

  final Photo photo;

  @override
  Widget build(BuildContext context) => Image(
    image: PhotoImage(photo, edge: 384),
    fit: BoxFit.cover,
    gaplessPlayback: true,
    frameBuilder: (_, child, frame, isInstant) => ColoredBox(
      color: Tone.panel,
      child: AnimatedOpacity(
        opacity: isInstant || frame != null ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: child,
      ),
    ),
    errorBuilder: (_, _, _) => const ColoredBox(
      color: Tone.panel,
      child: Center(child: Icon(Icons.broken_image_outlined, color: Tone.muted)),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.controller);

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final camera = controller.camera;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ListenableBuilder(
            listenable: Listenable.merge([camera]),
            builder: (context, _) {
              final destination = camera?[Prop.saveDestination];
              final staysOnCard = destination?.intValue == 0x10;
              return Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 16,
                children: [
                  const Icon(Icons.photo_library_outlined, size: 56, color: Tone.muted),
                  Text(
                    tr(
                      staysOnCard
                          ? 'The camera keeps its photos on the card. Send them here too?'
                          : 'Photos you take with Lensmote appear here.',
                    ),
                    textAlign: TextAlign.center,
                    style: Type.heading,
                  ),
                  if (staysOnCard && destination!.options.contains(0x11))
                    Choice(
                      tr('Phone and card'),
                      selected: true,
                      onTap: () => unawaited(
                        controller.act((camera) => camera.set(Prop.saveDestination, 0x11)),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One photo at a time: swipe between them, pinch to look closer.
class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer(this.gallery, this.initial);

  final Gallery gallery;
  final int initial;

  static Future<void> show(BuildContext context, Gallery gallery, int index) =>
      Navigator.of(context).push(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (_, _, _) => _PhotoViewer(gallery, index),
          transitionsBuilder: (_, animation, _, child) =>
              FadeTransition(opacity: animation, child: child),
        ),
      );

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final _pages = PageController(initialPage: widget.initial);
  late int _index = widget.initial;
  bool _isZoomed = false;
  bool _asksToDelete = false;

  void _turn(int step) => unawaited(
    _pages.animateToPage(
      _index + step,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    ),
  );

  Future<void> _delete(Photo photo) async {
    setState(() => _asksToDelete = false);
    try {
      await widget.gallery.delete(photo);
    } on PlatformException {
      return;
    }
    if (!mounted) return;
    final left = widget.gallery.photos.length;
    if (left == 0) return Navigator.of(context).pop();
    setState(() => _index = _index.clamp(0, left - 1));
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF101010),
    body: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _turn(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _turn(1),
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: widget.gallery,
          builder: (context, _) {
            final photos = widget.gallery.photos;
            if (photos.isEmpty) return const SizedBox.shrink();
            final photo = photos[_index.clamp(0, photos.length - 1)];
            return Stack(
              children: [
                PageView.builder(
                  controller: _pages,
                  physics: _isZoomed ? const NeverScrollableScrollPhysics() : null,
                  onPageChanged: (index) => setState(() {
                    _index = index;
                    _asksToDelete = false;
                  }),
                  itemCount: photos.length,
                  itemBuilder: (context, index) => _ZoomablePhoto(
                    photos[index],
                    key: ValueKey(photos[index].id),
                    onZoomed: (zoomed) {
                      if (zoomed != _isZoomed) setState(() => _isZoomed = zoomed);
                    },
                  ),
                ),
                Align(alignment: Alignment.topCenter, child: _header(photo)),
                Align(alignment: Alignment.bottomCenter, child: _actions(photo)),
              ],
            );
          },
        ),
      ),
    ),
  );

  Widget _header(Photo photo) => ColoredBox(
    color: Tone.scrim,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 20, 6),
        child: Row(
          spacing: 8,
          children: [
            IconTap(Icons.arrow_back, label: tr('Back'), onTap: () => Navigator.of(context).pop()),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(photo.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.body),
                  Text(
                    '${formatDay(photo.time)}, ${formatTime(photo.time)}   '
                    '${(photo.size / 1000000).toStringAsFixed(1)} MB',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.label,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _actions(Photo photo) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: _asksToDelete
          ? Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Tone.panel, borderRadius: BorderRadius.circular(16)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(
                    tr(
                      'Delete this photo from this device? Copies on the camera card are not touched.',
                    ),
                    textAlign: TextAlign.center,
                    style: Type.body,
                  ),
                  Wrap(
                    spacing: 10,
                    children: [
                      Choice(tr('Keep'), onTap: () => setState(() => _asksToDelete = false)),
                      Choice(tr('Delete'), selected: true, onTap: () => unawaited(_delete(photo))),
                    ],
                  ),
                ],
              ),
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 28,
              children: [
                if (!photo.isDemo)
                  OverlayTap(
                    Icons.ios_share,
                    label: tr('Share'),
                    size: 52,
                    onTap: () => unawaited(Platform.shareMedia(photo.id)),
                  ),
                OverlayTap(
                  Icons.delete_outline,
                  label: tr('Delete'),
                  size: 52,
                  onTap: () => setState(() => _asksToDelete = true),
                ),
              ],
            ),
    ),
  );
}

class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto(this.photo, {required this.onZoomed, super.key});

  final Photo photo;
  final ValueChanged<bool> onZoomed;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> {
  final _view = TransformationController();

  void _report() => widget.onZoomed(_view.value.getMaxScaleOnAxis() > 1.02);

  void _toggle(TapDownDetails details) {
    final isZoomed = _view.value.getMaxScaleOnAxis() > 1.02;
    const scale = 3.0;
    final at = details.localPosition;
    _view.value = isZoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(-at.dx * (scale - 1), -at.dy * (scale - 1), 0, 1)
            ..scaleByDouble(scale, scale, 1, 1));
    _report();
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: _toggle,
    onDoubleTap: () {},
    child: InteractiveViewer(
      transformationController: _view,
      maxScale: 8,
      onInteractionEnd: (_) => _report(),
      child: SizedBox.expand(
        child: Image(
          image: PhotoImage(widget.photo, edge: 2560),
          fit: BoxFit.contain,
          // The tile is already there while the large version loads.
          frameBuilder: (_, child, frame, _) => frame != null
              ? child
              : Image(
                  image: PhotoImage(widget.photo, edge: 384),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
          errorBuilder: (_, _, _) =>
              Center(child: Text(tr('This photo cannot be shown'), style: Type.body)),
        ),
      ),
    ),
  );
}
