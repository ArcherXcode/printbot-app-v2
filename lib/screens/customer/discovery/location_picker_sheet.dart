import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/discovery/location.dart';
import '../../../features/discovery/places.dart';
import '../../../ui/ui.dart';

const _listLimit = 200;

/// What was picked: the label to show, where it is, and its area, city and state.
typedef PlacePicked = void Function(String label, Coords coords, {String? area, String? city, String? state});

/// Change location (expoPrintbotApp components/home/LocationPickerSheet.tsx): the device location, a search across
/// every city, town and neighbourhood in India, recent places, or every city of a state. All place data comes from
/// public APIs (features/discovery/places.dart). The sheet closes itself before calling back.
///
/// [currentLabel] is what discovery uses now ("Jayanagar 4th Block, Bengaluru"), shown under "Use my current location".
/// [locating] (Home passes `locatingProvider`) shows "Finding you…" while the position is being found.
Future<void> showLocationPickerSheet(
  BuildContext context, {
  required VoidCallback onUseMyLocation,
  required PlacePicked onPick,
  String? currentLabel,
  ProviderListenable<bool>? locating,
}) {
  return openPbSheet<void>(
    context,
    (sheetContext) => LocationPickerSheet(
      currentLabel: currentLabel,
      locating: locating,
      onUseMyLocation: () {
        Navigator.of(sheetContext).pop();
        onUseMyLocation();
      },
      onPick: (label, coords, {area, city, state}) {
        Navigator.of(sheetContext).pop();
        onPick(label, coords, area: area, city: city, state: state);
      },
    ),
  );
}

final _placeSearchProvider = FutureProvider.autoDispose.family<List<PlaceSuggestion>, String>((ref, query) async {
  final cancel = CancelToken();
  ref.onDispose(cancel.cancel);
  return ref.watch(placesServiceProvider).searchPlaces(query, cancelToken: cancel);
}, retry: _retryPlaces);

final _statesProvider = FutureProvider.autoDispose<List<String>>((ref) => ref.watch(placesServiceProvider).fetchStates(), retry: _retryPlaces);

final _citiesProvider = FutureProvider.autoDispose.family<List<String>, String>((ref, state) => ref.watch(placesServiceProvider).fetchCities(state), retry: _retryPlaces);

/// `retry: 1` for the place lookups (they don't throw ApiError).
Duration? _retryPlaces(int count, Object error) => count >= 1 || error is DioException && error.type == DioExceptionType.cancel ? null : const Duration(seconds: 1);

class LocationPickerSheet extends ConsumerStatefulWidget {
  const LocationPickerSheet({super.key, required this.onUseMyLocation, required this.onPick, this.currentLabel, this.locating});
  final VoidCallback onUseMyLocation;
  final PlacePicked onPick;
  final String? currentLabel;
  final ProviderListenable<bool>? locating;

  @override
  ConsumerState<LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends ConsumerState<LocationPickerSheet> {
  final _query = TextEditingController();
  Timer? _debounce;
  String _search = '';
  String? _state;
  String? _pending;
  String? _pickError;

  bool get _searching => _state == null && _search.length >= 2;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onQuery(String next) {
    setState(() => _pickError = null);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _search = next.trim());
    });
  }

  Future<void> _choose(String key, Future<Place> Function() resolve) async {
    if (_pending != null) return;
    setState(() {
      _pending = key;
      _pickError = null;
    });
    try {
      final place = await resolve();
      if (!mounted) return;
      widget.onPick(placeLabel(area: place.area, city: place.city, state: place.state), place.coords, area: place.area, city: place.city, state: place.state);
    } catch (_) {
      if (mounted) setState(() => _pickError = "Couldn't set that place. Check your connection and try again.");
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  void _openState(String? name) {
    _debounce?.cancel();
    _query.clear();
    setState(() {
      _state = name;
      _search = '';
      _pickError = null;
    });
  }

  Widget _spinner(BuildContext context) => SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: context.pb.textSecondary));

  @override
  Widget build(BuildContext context) {
    final locating = widget.locating != null && ref.watch(widget.locating!);
    final recentPlaces = ref.watch(discoveryStoreProvider.select((s) => s.recentPlaces));
    final places = ref.read(placesServiceProvider);
    final state = _state;

    final top = state == null
        ? ListSection(children: [
            ListRow(
              icon: LucideIcons.locate_fixed,
              iconTone: TileTone.brand,
              tint: true,
              title: locating ? 'Finding you…' : 'Use my current location',
              subtitle: widget.currentLabel != null ? 'Now: ${widget.currentLabel}' : 'Sets your area and city from where you are',
              onPressed: widget.onUseMyLocation,
              disabled: locating || _pending != null,
              trailing: locating ? _spinner(context) : null,
              chevron: false,
            ),
          ])
        : ListSection(children: [ListRow(icon: LucideIcons.chevron_left, title: 'All states', onPressed: () => _openState(null), chevron: false)]);

    final search = Padding(
      padding: context.gutter,
      child: SearchField(controller: _query, placeholder: state != null ? 'Search cities in $state' : 'Search a city, town or area', onChanged: _onQuery),
    );

    final Widget body;
    if (state != null) {
      final cities = ref.watch(_citiesProvider(state));
      body = cities.when(
        skipLoadingOnReload: true,
        loading: () => _Loading(label: 'Loading cities in $state…'),
        error: (_, _) => EmptyState(
          icon: LucideIcons.wifi_off,
          tone: TileTone.danger,
          title: "Couldn't load the cities",
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(_citiesProvider(state)),
        ),
        data: (all) {
          final q = fold(_query.text.trim());
          final matches = q.isEmpty ? all : all.where((city) => fold(city).contains(q)).toList();
          if (matches.isEmpty) {
            return const EmptyState(icon: LucideIcons.map_pin_off, title: 'No city by that name', message: 'Try another spelling, or search all of India from the previous screen.');
          }
          return ListSection(
            header: '${matches.length} ${matches.length == 1 ? 'city' : 'cities'}',
            footer: matches.length > _listLimit ? 'Showing $_listLimit. Type to find the rest.' : null,
            children: [
              for (final city in matches.take(_listLimit))
                ListRow(
                  key: ValueKey('city:$city'),
                  title: city,
                  onPressed: () => _choose('city:$city', () => places.locateCity(city, state)),
                  disabled: _pending != null,
                  trailing: _pending == 'city:$city' ? _spinner(context) : null,
                  chevron: false,
                ),
            ],
          );
        },
      );
    } else if (_searching) {
      final results = ref.watch(_placeSearchProvider(_search));
      body = results.when(
        skipLoadingOnReload: true,
        loading: () => const _Loading(label: 'Searching…'),
        error: (_, _) => EmptyState(
          icon: LucideIcons.wifi_off,
          tone: TileTone.danger,
          title: "Search isn't working right now",
          message: 'Check your connection, or pick your state below.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(_placeSearchProvider(_search)),
        ),
        data: (found) => found.isEmpty
            ? const EmptyState(icon: LucideIcons.map_pin_off, title: 'No places found', message: "Try the city's name, or pick your state below to see all its cities.")
            : ListSection(header: 'Places', children: [
                for (final place in found)
                  ListRow(
                    key: ValueKey(place.key),
                    icon: place.kind == PlaceKind.area ? LucideIcons.map_pin : LucideIcons.map,
                    iconTone: TileTone.neutral,
                    title: place.name,
                    subtitle: [placeKindLabel(place.kind), if (place.kind == PlaceKind.area) place.city, place.state].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
                    onPressed: () => _choose(place.key, () => places.resolveSuggestion(place)),
                    disabled: _pending != null,
                    trailing: _pending == place.key ? _spinner(context) : null,
                    chevron: false,
                  ),
              ]),
      );
    } else {
      final states = ref.watch(_statesProvider);
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        if (recentPlaces.isNotEmpty)
          ListSection(header: 'Recent', children: [
            for (final place in recentPlaces)
              ListRow(
                key: ValueKey('recent:${place.label}'),
                icon: LucideIcons.rotate_ccw_clock,
                iconTone: TileTone.neutral,
                title: place.label,
                subtitle: place.state,
                onPressed: () => widget.onPick(place.label, place.coords, area: place.area, city: place.city, state: place.state),
                disabled: _pending != null,
                chevron: false,
              ),
          ]),
        states.when(
          skipLoadingOnReload: true,
          loading: () => const _Loading(label: 'Loading states…'),
          error: (_, _) => EmptyState(
            icon: LucideIcons.wifi_off,
            tone: TileTone.danger,
            title: "Couldn't load the list of states",
            message: 'You can still search for your city above.',
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(_statesProvider),
          ),
          data: (list) => ListSection(
            header: 'Browse cities by state',
            footer: 'Every state and union territory of India.',
            children: [for (final name in list) ListRow(key: ValueKey('state:$name'), title: name, onPressed: () => _openState(name), disabled: _pending != null)],
          ),
        ),
      ], 24));
    }

    return PbSheet(
      title: state ?? 'Location',
      children: [
        // Height changes (a state's cities, search results) ease instead of jumping.
        AnimatedSize(
          duration: Motion.of(context, const Duration(milliseconds: 200)),
          curve: Motion.ease,
          alignment: Alignment.topCenter,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            top,
            search,
            if (_pickError != null) Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: FadeSlideIn(child: Semantics(liveRegion: true, child: PbText(_pickError!, variant: TextVariant.footnote, tone: TextTone.dangerText)))),
            // Loading → list → no results swap with a quick cross-fade.
            SmoothSwitcher(child: KeyedSubtree(key: ValueKey('${state ?? ''}|${_searching ? _search : ''}|${body.runtimeType}'), child: body)),
          ], 24)),
        ),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: context.pb.textSecondary)),
            const SizedBox(width: 10),
            Flexible(child: PbText(label, variant: TextVariant.subhead, tone: TextTone.textSecondary)),
          ]),
        ),
      );
}
