import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets.dart';
import '../../data/settings.dart';
import '../../data/user_data.dart';
import '../../localization/l10n.dart';
import '../../navigation/nav_providers.dart';
import '../../services/native_bridge.dart';
import '../../theme/app_theme.dart';
import '../downloads/downloads_screen.dart';

const Map<String, String> kSearchEngines = {
  'google': 'https://www.google.com/search?q=',
  'bing': 'https://www.bing.com/search?q=',
  'yahoo': 'https://search.yahoo.com/search?p=',
  'duckduckgo': 'https://duckduckgo.com/?q=',
  'brave': 'https://search.brave.com/search?q=',
};

/// Turns address-bar input into a URL or a search query URL.
String resolveInput(String raw, String engine) {
  final s = raw.trim();
  if (s.isEmpty) return '';
  final u = Uri.tryParse(s);
  if (u != null && (u.scheme == 'http' || u.scheme == 'https') && u.host.isNotEmpty) return s;
  final looksLikeHost = !s.contains(' ') && s.contains('.') && !s.endsWith('.');
  if (looksLikeHost) return 'https://$s';
  return '${kSearchEngines[engine] ?? kSearchEngines['google']!}${Uri.encodeQueryComponent(s)}';
}

class _Tab {
  _Tab(this.id, this.url, {this.private = false, this.desktop = false});
  final int id;
  String url;
  String title = '';
  double progress = 0;
  bool loading = false;
  bool canBack = false;
  bool canForward = false;
  bool private;
  bool desktop;
  String? error;
  InAppWebViewController? controller;
}

class BrowserScreen extends ConsumerStatefulWidget {
  const BrowserScreen({super.key});
  @override
  ConsumerState<BrowserScreen> createState() => BrowserScreenState();
}

class BrowserScreenState extends ConsumerState<BrowserScreen> {
  final List<_Tab> _tabs = [];
  int _current = 0;
  int _nextId = 1;
  final _addr = TextEditingController();
  final _addrFocus = FocusNode();
  bool _find = false;
  final _findCtl = TextEditingController();
  int _findCount = 0;
  int _findActive = 0;

  _Tab get _tab => _tabs[_current];

  @override
  void initState() {
    super.initState();
    _newTab();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = ref.read(browserUrlProvider);
      if (pending != null) {
        ref.read(browserUrlProvider.notifier).state = null;
        _go(pending);
      }
    });
    _addrFocus.addListener(() {
      if (_addrFocus.hasFocus) _addr.selection = TextSelection(baseOffset: 0, extentOffset: _addr.text.length);
    });
  }

  @override
  void dispose() {
    _addr.dispose();
    _addrFocus.dispose();
    _findCtl.dispose();
    super.dispose();
  }

  /// Called by the shell on the Android back button. Returns true if consumed.
  bool handleBack() {
    if (_find) {
      _closeFind();
      return true;
    }
    if (_tab.canBack) {
      _tab.controller?.goBack();
      return true;
    }
    if (_tabs.length > 1) {
      _closeTab(_current);
      return true;
    }
    return false;
  }

  String get _home => ref.read(settingsProvider).str('homePage');

  void _newTab({String? url, bool private = false}) {
    final s = ref.read(settingsProvider);
    final t = _Tab(_nextId++, url ?? _home, private: private, desktop: s.flag('desktopDefault'));
    setState(() {
      _tabs.add(t);
      _current = _tabs.length - 1;
      _addr.text = t.url;
    });
  }

  void _closeTab(int i) {
    setState(() {
      _tabs.removeAt(i);
      if (_tabs.isEmpty) {
        _newTab();
        return;
      }
      if (_current >= _tabs.length) _current = _tabs.length - 1;
      _addr.text = _tab.url;
    });
  }

  void _go(String input) {
    final engine = ref.read(settingsProvider).str('searchEngine');
    final url = resolveInput(input, engine);
    if (url.isEmpty) return;
    _addrFocus.unfocus();
    _tab.controller?.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    setState(() {
      _tab.error = null;
      _tab.url = url;
      _addr.text = url;
    });
  }

  void _toast(String k) => toast(context, context.t(k));

  Future<void> _toggleDesktop() async {
    final t = _tab;
    t.desktop = !t.desktop;
    await t.controller?.setSettings(settings: InAppWebViewSettings(preferredContentMode: t.desktop ? UserPreferredContentMode.DESKTOP : UserPreferredContentMode.RECOMMENDED));
    await t.controller?.reload();
    setState(() {});
    if (mounted) _toast(t.desktop ? 'desktop_on' : 'desktop_off');
  }

  void _openFind() => setState(() => _find = true);
  void _closeFind() {
    _tab.controller?.clearMatches();
    setState(() {
      _find = false;
      _findCount = 0;
      _findCtl.clear();
    });
  }

  Future<void> _clearData() async {
    final ok = await confirm(context, title: context.t('clear_browsing_data'), message: context.t('clear_browsing_data_msg'), yes: context.t('clear'));
    if (!ok) return;
    try {
      await InAppWebViewController.clearAllCache();
      await CookieManager.instance().deleteAllCookies();
      await WebStorageManager.instance().deleteAllData();
      for (final t in _tabs) {
        await t.controller?.clearHistory();
      }
    } catch (_) {}
    ref.read(userDataProvider.notifier).clearWebHistory();
    if (mounted) _toast('cleared');
  }

  void _menu() {
    final data = ref.read(userDataProvider);
    final bookmarked = data.bookmarks.any((b) => b.url == _tab.url);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: const Icon(Icons.add_box_outlined), title: Text(ctx.t('new_tab')), onTap: () {
              Navigator.pop(ctx);
              _newTab();
            }),
            ListTile(leading: const Icon(Icons.visibility_off_outlined), title: Text(ctx.t('new_private_tab')), onTap: () {
              Navigator.pop(ctx);
              _newTab(private: true);
            }),
            ListTile(
              leading: Icon(bookmarked ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined),
              title: Text(bookmarked ? ctx.t('remove_bookmark') : ctx.t('add_bookmark')),
              onTap: () {
                Navigator.pop(ctx);
                ref.read(userDataProvider.notifier).toggleBookmark(_tab.title, _tab.url);
              },
            ),
            ListTile(leading: const Icon(Icons.bookmarks_outlined), title: Text(ctx.t('bookmarks')), onTap: () async {
              Navigator.pop(ctx);
              final u = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const BookmarksScreen()));
              if (u != null) _go(u);
            }),
            ListTile(leading: const Icon(Icons.history_rounded), title: Text(ctx.t('browsing_history')), onTap: () async {
              Navigator.pop(ctx);
              final u = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const WebHistoryScreen()));
              if (u != null) _go(u);
            }),
            ListTile(
              leading: const Icon(Icons.desktop_windows_outlined),
              title: Text(ctx.t('desktop_site')),
              trailing: Switch(value: _tab.desktop, onChanged: (_) {
                Navigator.pop(ctx);
                _toggleDesktop();
              }),
              onTap: () {
                Navigator.pop(ctx);
                _toggleDesktop();
              },
            ),
            ListTile(leading: const Icon(Icons.find_in_page_outlined), title: Text(ctx.t('find_in_page')), onTap: () {
              Navigator.pop(ctx);
              _openFind();
            }),
            ListTile(leading: const Icon(Icons.share_outlined), title: Text(ctx.t('share_page')), onTap: () {
              Navigator.pop(ctx);
              NativeBridge.instance.share(_tab.url);
            }),
            ListTile(leading: const Icon(Icons.copy_rounded), title: Text(ctx.t('copy_url')), onTap: () {
              Navigator.pop(ctx);
              Clipboard.setData(ClipboardData(text: _tab.url));
              _toast('copied');
            }),
            ListTile(leading: const Icon(Icons.cleaning_services_outlined), title: Text(ctx.t('clear_browsing_data')), onTap: () {
              Navigator.pop(ctx);
              _clearData();
            }),
          ]),
        ),
      ),
    );
  }

  void _tabsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                title: Text(ctx.t('tabs_n', {'n': _tabs.length}), style: const TextStyle(fontWeight: FontWeight.w800)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(icon: const Icon(Icons.visibility_off_outlined), tooltip: ctx.t('new_private_tab'), onPressed: () {
                    Navigator.pop(ctx);
                    _newTab(private: true);
                  }),
                  IconButton(icon: const Icon(Icons.add_rounded), tooltip: ctx.t('new_tab'), onPressed: () {
                    Navigator.pop(ctx);
                    _newTab();
                  }),
                ]),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _tabs.length,
                  itemBuilder: (c, i) {
                    final t = _tabs[i];
                    return ListTile(
                      selected: i == _current,
                      selectedTileColor: Brand.of(c).accent.withValues(alpha: 0.12),
                      leading: Icon(t.private ? Icons.visibility_off_rounded : Icons.public_rounded),
                      title: Text(t.title.isEmpty ? t.url : t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(t.url, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () {
                        _closeTab(i);
                        if (_tabs.isEmpty) Navigator.pop(ctx);
                        set(() {});
                      }),
                      onTap: () {
                        setState(() {
                          _current = i;
                          _addr.text = _tab.url;
                        });
                        Navigator.pop(ctx);
                      },
                    );
                  },
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _linkSheet(String url) async {
    await showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(url, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
          ListTile(leading: const Icon(Icons.open_in_new_rounded), title: Text(ctx.t('open_new_tab')), onTap: () {
            Navigator.pop(ctx);
            _newTab(url: url, private: _tab.private);
          }),
          ListTile(leading: const Icon(Icons.copy_rounded), title: Text(ctx.t('copy_link')), onTap: () {
            Navigator.pop(ctx);
            Clipboard.setData(ClipboardData(text: url));
            _toast('copied');
          }),
          ListTile(leading: const Icon(Icons.download_rounded), title: Text(ctx.t('download_link')), onTap: () {
            Navigator.pop(ctx);
            startDownload(context, ref, url: url);
          }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(context);
    final s = ref.watch(settingsProvider);
    ref.listen<String?>(browserUrlProvider, (prev, next) {
      if (next != null) {
        ref.read(browserUrlProvider.notifier).state = null;
        _go(next);
      }
    });
    final tab = _tab;
    final secure = tab.url.startsWith('https://');
    final bookmarked = ref.watch(userDataProvider.select((d) => d.bookmarks.any((b) => b.url == tab.url)));
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          // address bar
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _addr,
                  focusNode: _addrFocus,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  onSubmitted: _go,
                  decoration: InputDecoration(
                    hintText: context.t('address_hint'),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    prefixIcon: Icon(tab.private ? Icons.visibility_off_rounded : (secure ? Icons.lock_rounded : Icons.lock_open_rounded), size: 18, color: tab.private ? brand.accentText : (secure ? null : Colors.orangeAccent)),
                    suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(bookmarked ? Icons.star_rounded : Icons.star_border_rounded, color: bookmarked ? brand.accent : null),
                        onPressed: () => ref.read(userDataProvider.notifier).toggleBookmark(tab.title, tab.url),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: Icon(tab.loading ? Icons.close_rounded : Icons.refresh_rounded),
                        onPressed: () => tab.loading ? tab.controller?.stopLoading() : tab.controller?.reload(),
                      ),
                    ]),
                  ),
                ),
              ),
            ]),
          ),
          if (tab.loading) LinearProgressIndicator(value: tab.progress == 0 ? null : tab.progress, minHeight: 2.5) else const SizedBox(height: 2.5),
          if (_find)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _findCtl,
                    autofocus: true,
                    decoration: InputDecoration(isDense: true, hintText: context.t('find_in_page'), contentPadding: const EdgeInsets.symmetric(vertical: 10)),
                    onChanged: (v) => v.isEmpty ? tab.controller?.clearMatches() : tab.controller?.findAllAsync(find: v),
                  ),
                ),
                Text(_findCount == 0 ? '0' : '${_findActive + 1}/$_findCount', style: const TextStyle(fontSize: 12)),
                IconButton(icon: const Icon(Icons.keyboard_arrow_up_rounded), onPressed: () => tab.controller?.findNext(forward: false)),
                IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => tab.controller?.findNext(forward: true)),
                IconButton(icon: const Icon(Icons.close_rounded), onPressed: _closeFind),
              ]),
            ),
          Expanded(
            child: IndexedStack(
              index: _current,
              children: [for (final t in _tabs) _buildWeb(t, s)],
            ),
          ),
          // toolbar
          Container(
            decoration: BoxDecoration(color: Theme.of(context).navigationBarTheme.backgroundColor, border: Border(top: BorderSide(color: Theme.of(context).dividerColor))),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: tab.canBack ? () => tab.controller?.goBack() : null),
              IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: tab.canForward ? () => tab.controller?.goForward() : null),
              IconButton(icon: const Icon(Icons.home_rounded), onPressed: () => _go(_home)),
              InkWell(
                onTap: _tabsSheet,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(border: Border.all(color: brand.accentText, width: 2), borderRadius: BorderRadius.circular(8)),
                  child: Text('${_tabs.length}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: brand.accentText)),
                ),
              ),
              IconButton(icon: const Icon(Icons.more_vert_rounded), onPressed: _menu),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _buildWeb(_Tab t, Settings s) {
    return Stack(children: [
      InAppWebView(
        key: ValueKey('tab-${t.id}'),
        initialUrlRequest: URLRequest(url: WebUri(t.url)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: s.flag('jsEnabled'),
          incognito: t.private,
          cacheEnabled: !t.private,
          useShouldOverrideUrlLoading: true,
          useOnDownloadStart: true,
          supportMultipleWindows: true,
          javaScriptCanOpenWindowsAutomatically: false,
          mediaPlaybackRequiresUserGesture: true,
          allowsInlineMediaPlayback: true,
          supportZoom: true,
          builtInZoomControls: true,
          displayZoomControls: false,
          preferredContentMode: t.desktop ? UserPreferredContentMode.DESKTOP : UserPreferredContentMode.RECOMMENDED,
          mixedContentMode: MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
          thirdPartyCookiesEnabled: !t.private,
          saveFormData: false,
        ),
        onWebViewCreated: (c) => t.controller = c,
        onLoadStart: (c, url) {
          if (!mounted) return;
          setState(() {
            t.loading = true;
            t.error = null;
            if (url != null) t.url = url.toString();
            if (identical(t, _tab)) _addr.text = t.url;
          });
        },
        onLoadStop: (c, url) async {
          final title = await c.getTitle() ?? '';
          final back = await c.canGoBack();
          final fwd = await c.canGoForward();
          if (!mounted) return;
          setState(() {
            t.loading = false;
            t.title = title;
            t.canBack = back;
            t.canForward = fwd;
            if (url != null) t.url = url.toString();
            if (identical(t, _tab)) _addr.text = t.url;
          });
          if (!t.private && t.error == null && url != null) ref.read(userDataProvider.notifier).addWebHistory(title, url.toString());
        },
        onProgressChanged: (c, p) {
          if (mounted) setState(() => t.progress = p / 100);
        },
        onUpdateVisitedHistory: (c, url, isReload) async {
          final back = await c.canGoBack();
          final fwd = await c.canGoForward();
          if (!mounted) return;
          setState(() {
            t.canBack = back;
            t.canForward = fwd;
            if (url != null) t.url = url.toString();
            if (identical(t, _tab) && !_addrFocus.hasFocus) _addr.text = t.url;
          });
        },
        onTitleChanged: (c, title) {
          if (mounted) setState(() => t.title = title ?? '');
        },
        onReceivedError: (c, request, error) {
          if (request.isForMainFrame == true && mounted) setState(() => t.error = error.description);
        },
        shouldOverrideUrlLoading: (c, action) async {
          final u = action.request.url;
          if (u == null) return NavigationActionPolicy.ALLOW;
          if (u.scheme == 'http' || u.scheme == 'https' || u.scheme == 'about' || u.scheme == 'data' || u.scheme == 'blob') {
            return NavigationActionPolicy.ALLOW;
          }
          if (mounted) toast(context, context.t('blocked_scheme'));
          return NavigationActionPolicy.CANCEL;
        },
        onCreateWindow: (c, action) async {
          final u = action.request.url;
          if (u != null) _newTab(url: u.toString(), private: t.private);
          return true;
        },
        onDownloadStartRequest: (c, req) {
          startDownload(context, ref,
              url: req.url.toString(),
              fileName: req.suggestedFilename,
              mime: req.mimeType,
              size: (req.contentLength > 0) ? req.contentLength : -1);
        },
        onLongPressHitTestResult: (c, r) {
          final type = r.type;
          final extra = r.extra;
          if (extra != null &&
              (type == InAppWebViewHitTestResultType.SRC_ANCHOR_TYPE ||
                  type == InAppWebViewHitTestResultType.SRC_IMAGE_ANCHOR_TYPE ||
                  type == InAppWebViewHitTestResultType.IMAGE_TYPE)) {
            _linkSheet(extra);
          }
        },
        onPermissionRequest: (c, request) async => PermissionResponse(resources: request.resources, action: PermissionResponseAction.DENY),
        onFindResultReceived: (c, active, count, done) {
          if (mounted && identical(t, _tab)) {
            setState(() {
              _findActive = active;
              _findCount = count;
            });
          }
        },
      ),
      if (t.error != null)
        Positioned.fill(
          child: Container(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: EmptyState(
              icon: Icons.wifi_off_rounded,
              title: context.t('page_error'),
              message: context.t('page_error_hint'),
              actions: [FilledButton.icon(onPressed: () {
                setState(() => t.error = null);
                t.controller?.reload();
              }, icon: const Icon(Icons.refresh_rounded), label: Text(context.t('retry')))],
            ),
          ),
        ),
    ]);
  }
}

class BookmarksScreen extends ConsumerWidget {
  const BookmarksScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(userDataProvider).bookmarks;
    return Scaffold(
      appBar: AppBar(title: Text(context.t('bookmarks'))),
      body: list.isEmpty
          ? EmptyState(icon: Icons.bookmarks_outlined, title: context.t('no_bookmarks'), message: context.t('no_bookmarks_hint'))
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (c, i) => ListTile(
                leading: const Icon(Icons.star_rounded),
                title: Text(list[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(list[i].url, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () => ref.read(userDataProvider.notifier).toggleBookmark(list[i].title, list[i].url)),
                onTap: () => Navigator.pop(c, list[i].url),
              ),
            ),
    );
  }
}

class WebHistoryScreen extends ConsumerWidget {
  const WebHistoryScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(userDataProvider).webHistory;
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(context.t('browsing_history')), actions: [
        if (list.isNotEmpty) IconButton(icon: const Icon(Icons.delete_sweep_outlined), onPressed: ref.read(userDataProvider.notifier).clearWebHistory),
      ]),
      body: list.isEmpty
          ? EmptyState(icon: Icons.history_rounded, title: context.t('no_history'))
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (c, i) => ListTile(
                leading: const Icon(Icons.public_rounded),
                title: Text(list[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${list[i].url}\n${l.dateTime(DateTime.fromMillisecondsSinceEpoch(list[i].time))}', maxLines: 2, overflow: TextOverflow.ellipsis),
                isThreeLine: true,
                onTap: () => Navigator.pop(c, list[i].url),
              ),
            ),
    );
  }
}
