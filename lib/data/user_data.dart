import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models.dart';
import 'settings.dart';

/// Everything the user creates locally: favorites, history, playlists, bookmarks, searches.
/// Persisted as JSON in SharedPreferences. Nothing leaves the device.
class UserData {
  const UserData({
    this.favorites = const [],
    this.history = const [],
    this.playlists = const [],
    this.bookmarks = const [],
    this.webHistory = const [],
    this.recentSearches = const [],
    this.recentFolders = const [],
    this.lyrics = const {},
  });

  final List<MediaItem> favorites;
  final List<HistoryEntry> history;
  final List<Playlist> playlists;
  final List<Bookmark> bookmarks;
  final List<WebHistoryEntry> webHistory;
  final List<String> recentSearches;
  final List<String> recentFolders;
  final Map<String, String> lyrics; // media uri -> lyrics text

  bool isFavorite(MediaItem i) => favorites.any((e) => e.uri == i.uri);
  HistoryEntry? historyFor(String uri) {
    for (final h in history) {
      if (h.item.uri == uri) return h;
    }
    return null;
  }

  UserData copyWith({
    List<MediaItem>? favorites,
    List<HistoryEntry>? history,
    List<Playlist>? playlists,
    List<Bookmark>? bookmarks,
    List<WebHistoryEntry>? webHistory,
    List<String>? recentSearches,
    List<String>? recentFolders,
    Map<String, String>? lyrics,
  }) =>
      UserData(
        favorites: favorites ?? this.favorites,
        history: history ?? this.history,
        playlists: playlists ?? this.playlists,
        bookmarks: bookmarks ?? this.bookmarks,
        webHistory: webHistory ?? this.webHistory,
        recentSearches: recentSearches ?? this.recentSearches,
        recentFolders: recentFolders ?? this.recentFolders,
        lyrics: lyrics ?? this.lyrics,
      );
}

class UserDataNotifier extends Notifier<UserData> {
  SharedPreferences get _p => ref.read(prefsProvider);

  List<T> _load<T>(String key, T Function(Map<String, dynamic>) f) {
    try {
      final s = _p.getString(key);
      if (s == null) return [];
      return (jsonDecode(s) as List).map((e) => f(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return [];
    }
  }

  @override
  UserData build() {
    Map<String, String> lyrics = {};
    try {
      final s = _p.getString('lyrics');
      if (s != null) lyrics = Map<String, String>.from(jsonDecode(s) as Map);
    } catch (_) {}
    return UserData(
      favorites: _load('favorites', MediaItem.fromJson),
      history: _load('history', HistoryEntry.fromJson),
      playlists: _load('playlists', Playlist.fromJson),
      bookmarks: _load('bookmarks', Bookmark.fromJson),
      webHistory: _load('webHistory', WebHistoryEntry.fromJson),
      recentSearches: _p.getStringList('recentSearches') ?? [],
      recentFolders: _p.getStringList('recentFolders') ?? [],
      lyrics: lyrics,
    );
  }

  void _save(String key, List<Map<String, dynamic>> l) => _p.setString(key, jsonEncode(l));

  // favorites
  void toggleFavorite(MediaItem i) {
    final l = [...state.favorites];
    final idx = l.indexWhere((e) => e.uri == i.uri);
    if (idx >= 0) {
      l.removeAt(idx);
    } else {
      l.insert(0, i);
    }
    state = state.copyWith(favorites: l);
    _save('favorites', l.map((e) => e.toJson()).toList());
  }

  // playback history
  void recordPlayback(MediaItem item, int positionMs) {
    if (!ref.read(settingsProvider).flag('saveHistory')) return;
    final l = state.history.where((e) => e.item.uri != item.uri).toList();
    l.insert(0, HistoryEntry(item: item, position: positionMs, time: DateTime.now().millisecondsSinceEpoch));
    if (l.length > 200) l.removeRange(200, l.length);
    state = state.copyWith(history: l);
    _save('history', l.map((e) => e.toJson()).toList());
  }

  void clearHistory({MediaKind? kind}) {
    final l = kind == null ? <HistoryEntry>[] : state.history.where((e) => e.item.kind != kind).toList();
    state = state.copyWith(history: l);
    _save('history', l.map((e) => e.toJson()).toList());
  }

  void removeHistory(String uri) {
    final l = state.history.where((e) => e.item.uri != uri).toList();
    state = state.copyWith(history: l);
    _save('history', l.map((e) => e.toJson()).toList());
  }

  // playlists
  Playlist createPlaylist(String name, [List<MediaItem> items = const []]) {
    final p = Playlist(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name, items: [...items]);
    _setPlaylists([...state.playlists, p]);
    return p;
  }

  void _setPlaylists(List<Playlist> l) {
    state = state.copyWith(playlists: l);
    _save('playlists', l.map((e) => e.toJson()).toList());
  }

  void addToPlaylist(String id, List<MediaItem> items) {
    final l = [...state.playlists];
    for (final p in l) {
      if (p.id == id) {
        for (final i in items) {
          if (!p.items.any((e) => e.uri == i.uri)) p.items.add(i);
        }
      }
    }
    _setPlaylists(l);
  }

  void removeFromPlaylist(String id, MediaItem item) {
    final l = [...state.playlists];
    for (final p in l) {
      if (p.id == id) p.items.removeWhere((e) => e.uri == item.uri);
    }
    _setPlaylists(l);
  }

  void renamePlaylist(String id, String name) {
    final l = [...state.playlists];
    for (final p in l) {
      if (p.id == id) p.name = name;
    }
    _setPlaylists(l);
  }

  void deletePlaylist(String id) => _setPlaylists(state.playlists.where((p) => p.id != id).toList());

  /// Removes deleted/renamed media from favorites, history and playlists.
  void forgetMedia(Set<String> uris) {
    final fav = state.favorites.where((e) => !uris.contains(e.uri)).toList();
    final hist = state.history.where((e) => !uris.contains(e.item.uri)).toList();
    final pls = [...state.playlists];
    for (final p in pls) {
      p.items.removeWhere((e) => uris.contains(e.uri));
    }
    state = state.copyWith(favorites: fav, history: hist, playlists: pls);
    _save('favorites', fav.map((e) => e.toJson()).toList());
    _save('history', hist.map((e) => e.toJson()).toList());
    _save('playlists', pls.map((e) => e.toJson()).toList());
  }

  // bookmarks
  bool isBookmarked(String url) => state.bookmarks.any((b) => b.url == url);
  void toggleBookmark(String title, String url) {
    final l = [...state.bookmarks];
    final i = l.indexWhere((b) => b.url == url);
    if (i >= 0) {
      l.removeAt(i);
    } else {
      l.insert(0, Bookmark(title.isEmpty ? url : title, url));
    }
    state = state.copyWith(bookmarks: l);
    _save('bookmarks', l.map((e) => e.toJson()).toList());
  }

  // web history
  void addWebHistory(String title, String url) {
    if (!ref.read(settingsProvider).flag('saveWebHistory')) return;
    final l = state.webHistory.where((e) => e.url != url).toList();
    l.insert(0, WebHistoryEntry(title.isEmpty ? url : title, url, DateTime.now().millisecondsSinceEpoch));
    if (l.length > 300) l.removeRange(300, l.length);
    state = state.copyWith(webHistory: l);
    _save('webHistory', l.map((e) => e.toJson()).toList());
  }

  void clearWebHistory() {
    state = state.copyWith(webHistory: []);
    _p.remove('webHistory');
  }

  // searches / folders
  void addSearch(String q) {
    q = q.trim();
    if (q.isEmpty) return;
    final l = [q, ...state.recentSearches.where((e) => e != q)].take(12).toList();
    state = state.copyWith(recentSearches: l);
    _p.setStringList('recentSearches', l);
  }

  void clearSearches() {
    state = state.copyWith(recentSearches: []);
    _p.remove('recentSearches');
  }

  void addRecentFolder(String path) {
    final l = [path, ...state.recentFolders.where((e) => e != path)].take(8).toList();
    state = state.copyWith(recentFolders: l);
    _p.setStringList('recentFolders', l);
  }

  // lyrics
  void setLyrics(String uri, String? text) {
    final m = Map<String, String>.from(state.lyrics);
    if (text == null || text.isEmpty) {
      m.remove(uri);
    } else {
      m[uri] = text;
    }
    state = state.copyWith(lyrics: m);
    _p.setString('lyrics', jsonEncode(m));
  }

  Future<void> clearAll() async {
    for (final k in ['favorites', 'history', 'playlists', 'bookmarks', 'webHistory', 'recentSearches', 'recentFolders', 'lyrics']) {
      await _p.remove(k);
    }
    state = const UserData();
  }
}

final userDataProvider = NotifierProvider<UserDataNotifier, UserData>(UserDataNotifier.new);
