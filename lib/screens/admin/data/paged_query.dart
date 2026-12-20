import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/api/json.dart';

typedef PageFetcher = Future<PageOf<Json>> Function(int page, int limit);

/// A paged admin list (admin hooks `usePagedList`, TanStack `useInfiniteQuery` with `keepPreviousData`): the previous
/// rows stay on screen while new filters load, pages are appended as the list scrolls, and it stops on a short page.
/// Answers to an older request are dropped.
class PagedQuery extends ChangeNotifier {
  PagedQuery({this.pageSize = 30, this.hasNext});

  final int pageSize;

  /// Whether there's another page after [last]; the default stops on a short page or once `total` rows are loaded.
  final bool Function(PageOf<Json> last, List<PageOf<Json>> all)? hasNext;

  Object? _key;
  PageFetcher? _fetcher;
  List<PageOf<Json>> _pages = const [];
  Object? _error;
  bool _loading = false;
  bool _fetchingNext = false;
  bool _fetchedOnce = false;
  int _generation = 0;
  bool _disposed = false;

  /// Rows of every loaded page, each id once.
  List<Json> get items {
    final seen = <String>{};
    final rows = <Json>[];
    for (final page in _pages) {
      for (final item in page.items) {
        final id = item['id'];
        if (id is String && !seen.add(id)) continue;
        rows.add(item);
      }
    }
    return rows;
  }

  /// `total` of the first page.
  int get total => _pages.isEmpty ? 0 : _pages.first.total;

  List<PageOf<Json>> get pages => _pages;
  Object? get error => _error;

  /// Nothing to show yet (the skeleton).
  bool get isLoading => _pages.isEmpty && _error == null && (_loading || !_fetchedOnce);

  /// Loading (page one or a refresh) while rows from before stay on screen.
  bool get isFetching => _loading || _fetchingNext;
  bool get isFetchingNextPage => _fetchingNext;

  /// The latest load failed.
  bool get isError => _error != null && !_loading;

  bool get hasNextPage {
    if (_pages.isEmpty) return false;
    final last = _pages.last;
    if (hasNext != null) return hasNext!(last, _pages);
    final loaded = _pages.fold<int>(0, (sum, page) => sum + page.items.length);
    if (last.items.length < pageSize) return false;
    if (last.total > 0 && loaded >= last.total) return false;
    return true;
  }

  /// Shows the list for [key] (the filters); loads it when the key changes. The rows of the old key stay meanwhile.
  void setQuery(Object key, PageFetcher fetcher) {
    _fetcher = fetcher;
    if (_started && key == _key) return;
    _started = true;
    _key = key;
    unawaited(refresh());
  }

  bool _started = false;

  /// Loads page one again (pull to refresh, after a change).
  Future<void> refresh() async {
    final fetcher = _fetcher;
    if (fetcher == null) return;
    final generation = ++_generation;
    final key = _key;
    _loading = true;
    _fetchingNext = false;
    _notify();
    try {
      final first = await fetcher(1, pageSize);
      if (generation != _generation) return;
      _pages = [first];
      _error = null;
    } catch (error) {
      if (generation != _generation) return;
      _error = error;
      // Rows of other filters would be misleading next to the error.
      if (_pagesKey != key) _pages = const [];
    } finally {
      if (generation == _generation) {
        _loading = false;
        _fetchedOnce = true;
        _pagesKey = key;
        _notify();
      }
    }
  }

  Object? _pagesKey;

  /// The next page, when there is one and nothing else is loading.
  Future<void> loadMore() async {
    final fetcher = _fetcher;
    if (fetcher == null || _loading || _fetchingNext || !hasNextPage) return;
    final generation = _generation;
    _fetchingNext = true;
    _notify();
    try {
      final next = await fetcher(_pages.length + 1, pageSize);
      if (generation != _generation) return;
      _pages = [..._pages, next];
    } catch (_) {
      // A failed next page stays quiet (`silentError`); scrolling asks again.
    } finally {
      if (generation == _generation) {
        _fetchingNext = false;
        _notify();
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Asks [query] for its next page when the list is scrolled within 40 % of a screen of its end (`onEndReached`
/// with `onEndReachedThreshold={0.4}`), and after each page while the list is still shorter than the screen.
void attachLoadMore(ScrollController controller, VoidCallback loadMore) {
  controller.addListener(() {
    if (!controller.hasClients) return;
    final position = controller.position;
    if (position.extentAfter < position.viewportDimension * 0.4) loadMore();
  });
}

/// After a frame, asks for more when the content doesn't fill the screen yet.
void loadMoreIfShort(ScrollController controller, VoidCallback loadMore) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!controller.hasClients) return;
    final position = controller.position;
    if (position.hasContentDimensions && position.extentAfter < position.viewportDimension * 0.4) loadMore();
  });
}
