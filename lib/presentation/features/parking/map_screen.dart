import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
<<<<<<< HEAD
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/map_config.dart';
=======
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
>>>>>>> origin/main
import '../../park_controller.dart';
import '../../../shared/widgets/park_widgets.dart';
import 'map_load_state.dart';
import 'parking_screens.dart' show startParkingBooking;

class ParkingMapScreen extends StatefulWidget {
  const ParkingMapScreen({
    super.key,
    required this.repository,
    required this.tileProviderFactory,
  });
  final ParkController repository;
  final TileProvider Function() tileProviderFactory;
  @override
  State<ParkingMapScreen> createState() => _ParkingMapScreenState();
}

class _ParkingMapScreenState extends State<ParkingMapScreen> {
  final map = MapController();
<<<<<<< HEAD
  final _load = MapLoadState();
  final _resetTiles = StreamController<void>.broadcast();
  late final TileLayer _baseLayer;
  late final List<ParkingLot> _initialLots;
  bool _mapReady = false, _didFitLots = false;
  bool _reportScheduled = false, _tileSucceeded = false, _tileFailed = false;
  String? _previewId;

  List<ParkingLot> get _lots =>
      widget.repository.lots
          .where((l) => MapConfig.usableCoordinates(l.latitude, l.longitude))
          .toList();

  @override
  void initState() {
    super.initState();
    _initialLots = _lots;
    _didFitLots = _initialLots.isNotEmpty;
    _load.restart();
    // Keep the base layer/provider stable when Supabase refreshes markers or a
    // selection changes. TileLayer owns/disposes the provider.
    _baseLayer = TileLayer(
      urlTemplate: MapConfig.tileUrl,
      tileProvider: widget.tileProviderFactory(),
      userAgentPackageName: 'vn.smartpark.smartpark.customer',
      minZoom: 3,
      maxZoom: 18,
      maxNativeZoom: 19,
      retinaMode: false,
      panBuffer: 0,
      keepBuffer: 1,
      tileDisplay: const TileDisplay.instantaneous(),
      tileUpdateTransformer: TileUpdateTransformers.throttle(
        const Duration(milliseconds: 100),
      ),
      evictErrorTileStrategy: EvictErrorTileStrategy.notVisible,
      reset: _resetTiles.stream,
      errorTileCallback: (_, __, ___) => _reportTile(failed: true),
      tileBuilder: (context, child, tile) {
        if (tile.imageInfo != null && !tile.loadError) {
          _reportTile(failed: false);
        }
        return child;
      },
    );
  }

  @override
  void didUpdateWidget(covariant ParkingMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final lots = _lots;
    if (lots.isEmpty) _didFitLots = false;
    if (!lots.any((lot) => lot.id == _previewId)) _previewId = null;
    // Data can arrive after the first frame. Initial camera settings alone do
    // not move an already-created map.
    if (!_didFitLots && lots.isNotEmpty) {
      _didFitLots = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mapReady) _fitLots();
      });
    }
  }

  void _reportTile({required bool failed}) {
    if (!mounted) return;
    if (failed) {
      _tileFailed = true;
    } else {
      _tileSucceeded = true;
    }
    if (_reportScheduled) return;
    _reportScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reportScheduled = false;
      if (!mounted) return;
      if (_tileSucceeded) _load.imageLoaded();
      if (_tileFailed) _load.imageFailed();
      _tileSucceeded = _tileFailed = false;
    });
  }

  void _retryTiles() {
    _tileSucceeded = _tileFailed = false;
    _load.restart();
    _resetTiles.add(null);
  }

  void _fitLots() {
    if (!_mapReady) return;
    final lots = _lots;
    if (lots.isEmpty) return;
    if (lots.length == 1) {
      map.move(LatLng(lots.first.latitude!, lots.first.longitude!), 15);
    } else {
      map.fitCamera(_cameraFit(lots));
    }
  }

  CameraFit _cameraFit(List<ParkingLot> lots) => CameraFit.bounds(
    bounds: LatLngBounds.fromPoints([
      for (final lot in lots) LatLng(lot.latitude!, lot.longitude!),
    ]),
    padding: const EdgeInsets.fromLTRB(54, 70, 54, 54),
    maxZoom: 15,
  );

  void _zoom(double delta) {
    if (_mapReady) {
      map.move(map.camera.center, (map.camera.zoom + delta).clamp(3.0, 18.0));
    }
  }

  void _dismiss() {
    if (_previewId != null) setState(() => _previewId = null);
  }
=======
  LatLng? position;
  bool _locating = false;
  String? _locationError;
  bool _mapReady = false;

  List<ParkingLot> get _usableLots => widget.repository.lots
      .where((l) =>
          l.latitude != null &&
          l.longitude != null &&
          l.latitude! >= -90 &&
          l.latitude! <= 90 &&
          l.longitude! >= -180 &&
          l.longitude! <= 180 &&
          (l.latitude != 0 || l.longitude != 0))
      .toList();
>>>>>>> origin/main

  @override
  void dispose() {
    _load.dispose();
    unawaited(_resetTiles.close());
    map.dispose();
    super.dispose();
  }

<<<<<<< HEAD
  @override
  Widget build(BuildContext context) {
    final lots = _lots;
    final selected = lots.where((lot) => lot.id == _previewId).firstOrNull;
    final first = _initialLots.firstOrNull;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      bottomNavigationBar: const SafeArea(
        top: false,
        child: ParkBottomNav(active: 1),
      ),
      body: SafeArea(
        bottom: false,
        child: FlutterMap(
          mapController: map,
          options: MapOptions(
            initialCenter:
                first == null
                    ? const LatLng(16.0612, 108.2215)
                    : LatLng(first.latitude!, first.longitude!),
            initialZoom: 13,
            initialCameraFit:
                _initialLots.length > 1 ? _cameraFit(_initialLots) : null,
            minZoom: 3,
            maxZoom: 18,
            backgroundColor: colors.surfaceContainerHighest,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
=======
  void _fitLots() {
    if (!_mapReady) return;
    final lots = _usableLots;
    if (lots.isEmpty) return;
    if (lots.length == 1) {
      map.move(LatLng(lots.first.latitude!, lots.first.longitude!), 15);
    } else {
      map.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints([
            for (final lot in lots) LatLng(lot.latitude!, lot.longitude!),
          ]),
          padding: const EdgeInsets.all(48),
          maxZoom: 16,
        ),
      );
    }
  }

  void _zoom(double delta) {
    if (_mapReady) {
      map.move(map.camera.center, (map.camera.zoom + delta).clamp(3.0, 18.0));
    }
  }

  Future<void> locate() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _locationError = null;
    });

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const ParkFailure('Vui lòng bật dịch vụ vị trí (GPS) trên thiết bị.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw const ParkFailure('Chưa được cấp quyền vị trí. Bạn có thể chọn bãi trên bản đồ.');
      }

      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      setState(() => position = LatLng(p.latitude, p.longitude));
      if (_mapReady && position != null) {
        map.move(position!, 15);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _locationError = e is ParkFailure ? e.message : 'Không lấy được vị trí hiện tại.';
      });
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lots = _usableLots;
    final selected = widget.repository.lot;
    final firstLot = lots.firstOrNull;
    final colors = Theme.of(context).colorScheme;

    return ParkPage(
      bottom: const ParkBottomNav(active: 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('Bản đồ bãi đỗ', back: false),
          SizedBox(
            height: 380,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: map,
                  options: MapOptions(
                    initialCenter: firstLot == null
                        ? const LatLng(16.0544, 108.2022) // Đà Nẵng mặc định
                        : LatLng(firstLot.latitude!, firstLot.longitude!),
                    initialZoom: 13,
                    minZoom: 3,
                    maxZoom: 18,
                    onMapReady: () {
                      _mapReady = true;
                      if (lots.isNotEmpty) _fitLots();
                    },
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'vn.smartpark.smartpark.customer',
                      maxZoom: 19,
                      maxNativeZoom: 19,
                    ),
                    MarkerLayer(
                      markers: [
                        for (final l in lots)
                          Marker(
                            point: LatLng(l.latitude!, l.longitude!),
                            width: 120,
                            height: 48,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: selected.id == l.id ? colors.primary : colors.surface,
                                foregroundColor: selected.id == l.id ? colors.onPrimary : colors.onSurface,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                                elevation: selected.id == l.id ? 4 : 1,
                              ),
                              onPressed: () => widget.repository.update(
                                () => widget.repository.lot = l,
                              ),
                              child: Text(
                                l.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        if (position != null)
                          Marker(
                            point: position!,
                            width: 32,
                            height: 32,
                            child: const Icon(
                              Icons.my_location,
                              color: ParkColors.blue,
                              size: 28,
                            ),
                          ),
                      ],
                    ),
                    const _MapAttribution(),
                  ],
                ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: Material(
                    elevation: 3,
                    borderRadius: BorderRadius.circular(10),
                    color: colors.surface,
                    child: Column(
                      children: [
                        IconButton(
                          tooltip: 'Xem tất cả bãi',
                          onPressed: _fitLots,
                          icon: const Icon(Icons.fit_screen),
                        ),
                        IconButton(
                          tooltip: 'Phóng to',
                          onPressed: () => _zoom(1),
                          icon: const Icon(Icons.add),
                        ),
                        IconButton(
                          tooltip: 'Thu nhỏ',
                          onPressed: () => _zoom(-1),
                          icon: const Icon(Icons.remove),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
>>>>>>> origin/main
            ),
            onMapReady: () => _mapReady = true,
            onTap: (_, __) => _dismiss(),
          ),
<<<<<<< HEAD
          children: [
            _baseLayer,
            MarkerLayer(
              markers: [
                for (final lot in lots)
                  Marker(
                    point: LatLng(lot.latitude!, lot.longitude!),
                    alignment: Alignment.topCenter,
                    width: 44,
                    height: 44,
                    child: IconButton(
                      key: ValueKey('map-lot-${lot.id}'),
                      isSelected: selected == lot,
                      iconSize: 44,
                      padding: EdgeInsets.zero,
                      onPressed:
                          () => setState(() {
                            _previewId = selected == lot ? null : lot.id;
                          }),
                      icon: Semantics(
                        label: 'Chọn bãi ${lot.name}, ${lot.spaces} chỗ trống',
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            const Icon(
                              Icons.location_on,
                              size: 44,
                              color: Colors.white,
                              shadows: [
                                Shadow(
                                  color: Colors.black38,
                                  blurRadius: 5,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            Icon(
                              Icons.location_on,
                              size: 38,
                              color:
                                  selected == lot
                                      ? ParkColors.navy
                                      : ParkColors.blue,
                            ),
                            const Positioned(
                              top: 8,
                              child: CircleAvatar(
                                radius: 10,
                                backgroundColor: Colors.white,
                                child: Icon(
                                  Icons.local_parking_rounded,
                                  size: 15,
                                  color: ParkColors.navy,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const _MapAttribution(),
            Positioned(
              top: 36,
              right: 10,
              child: Material(
                elevation: 2,
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Hiện tất cả bãi',
                      onPressed: _fitLots,
                      icon: const Icon(Icons.fit_screen),
                    ),
                    IconButton(
                      tooltip: 'Phóng to',
                      onPressed: () => _zoom(1),
                      icon: const Icon(Icons.add),
                    ),
                    IconButton(
                      tooltip: 'Thu nhỏ',
                      onPressed: () => _zoom(-1),
                      icon: const Icon(Icons.remove),
                    ),
                  ],
                ),
              ),
=======
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton.icon(
                      onPressed: _locating ? null : locate,
                      icon: _locating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location, size: 18),
                      label: const Text('Vị trí của tôi'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pushReplacementNamed(
                        context,
                        '/parking/list',
                      ),
                      child: const Text('Danh sách bãi'),
                    ),
                  ],
                ),
                if (_locationError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      _locationError!,
                      style: TextStyle(color: colors.error, fontSize: 13),
                    ),
                  ),
                Text(
                  '${lots.length} bãi có toạ độ trên bản đồ',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                if (selected.id.isNotEmpty)
                  ParkingCard(
                    lot: selected,
                    onTap: () => Navigator.pushNamed(context, '/parking/detail'),
                  ),
                if (lots.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Chưa có bãi với toạ độ hợp lệ. Chủ bãi cần bổ sung vị trí.',
                      style: TextStyle(fontStyle: FontStyle.italic),
                    ),
                  ),
                const SizedBox(height: 12),
                const Text(
                  'Bản đồ cần kết nối mạng để tải ảnh vệ tinh. Danh sách bãi đã lưu vẫn xem được ngoại tuyến.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
>>>>>>> origin/main
            ),
            Positioned(
              top: 36,
              left: 8,
              right: 66,
              child: ListenableBuilder(
                listenable: _load,
                builder:
                    (context, _) =>
                        _MapStatus(status: _load.status, onRetry: _retryTiles),
              ),
            ),
            if (selected != null)
              _LotPreview(
                lot: selected,
                onClose: _dismiss,
                onBook: () {
                  final repository = widget.repository;
                  repository.update(() => repository.lot = selected);
                  startParkingBooking(context, repository);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _LotPreview extends StatelessWidget {
  const _LotPreview({
    required this.lot,
    required this.onClose,
    required this.onBook,
  });
  final ParkingLot lot;
  final VoidCallback onClose, onBook;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final point = camera.latLngToScreenOffset(
      LatLng(lot.latitude!, lot.longitude!),
    );
    final size = camera.nonRotatedSize;
    if (!size.contains(point) || size.width < 32) {
      return const SizedBox.shrink();
    }
    final width = (size.width - 24).clamp(0.0, 284.0);
    final above = point.dy > size.height / 2 + 36;
    final space = above ? point.dy - 80 : size.height - point.dy - 18;
    final colors = Theme.of(context).colorScheme;
    return Positioned(
      left: (point.dx - width / 2).clamp(12.0, size.width - width - 12),
      width: width,
      bottom: above ? size.height - point.dy + 46 : null,
      top: above ? null : point.dy + 6,
      child: Material(
        elevation: 6,
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: space.clamp(0.0, size.height)),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Txt(lot.name, size: 17, weight: FontWeight.w700),
                    ),
                    IconButton(
                      tooltip: 'Đóng thông tin bãi',
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
                Txt(lot.area, size: 13, color: ParkColors.muted),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Txt('Ô tô ${money(lot.hourlyRate)}/h', size: 13),
                    Txt('Xe máy ${money(lot.motorcycleRate)}/h', size: 13),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Txt(
                        '${lot.spaces} chỗ trống',
                        color: lot.spaces > 0 ? ParkColors.green : colors.error,
                        weight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: onBook,
                      child: const Text('Đặt chỗ'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MapAttribution extends StatelessWidget {
  const _MapAttribution();
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.only(bottomRight: Radius.circular(10)),
      textStyle: Theme.of(context).textTheme.bodySmall!.copyWith(fontSize: 11),
      child: Wrap(
        children: [
          InkWell(
            onTap:
                () => launchUrl(
                  Uri.parse('https://www.openstreetmap.org/copyright'),
                ),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              child: Text('© OpenStreetMap'),
            ),
          ),
          InkWell(
            onTap: () => launchUrl(Uri.parse(MapConfig.attributionUrl)),
            child: const Padding(
              padding: EdgeInsets.only(top: 5, bottom: 5, right: 8),
              child: Text(MapConfig.attribution),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MapStatus extends StatelessWidget {
  const _MapStatus({required this.status, required this.onRetry});
  final MapLoadStatus status;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    if (status == MapLoadStatus.ready) return const SizedBox.shrink();
    final loading = status == MapLoadStatus.loading;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading) const LinearProgressIndicator(),
            Text(
              loading
                  ? 'Đang tải bản đồ…'
                  : status == MapLoadStatus.partial
                  ? 'Một phần bản đồ chưa tải được.'
                  : 'Chưa tải được nền bản đồ. Kiểm tra kết nối và thử lại.',
            ),
            if (!loading)
              TextButton(
                onPressed: onRetry,
                child: const Text('Thử lại bản đồ'),
              ),
          ],
        ),
      ),
    );
  }
}

class _MapAttribution extends StatelessWidget {
  const _MapAttribution();
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomRight,
        child: Container(
          color: Colors.white.withOpacity(0.7),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: InkWell(
            onTap: () => launchUrl(
              Uri.parse('https://www.openstreetmap.org/copyright'),
            ),
            child: const Text(
              '© OpenStreetMap contributors',
              style: TextStyle(fontSize: 10, color: Colors.black87),
            ),
          ),
        ),
      );
}
