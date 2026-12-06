import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/catalog.dart';
import '../core/config.dart';
import 'about_page.dart';
import 'download_page.dart';
import 'token_dialog.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController _urls = TextEditingController();
  final Set<String> _expanded = <String>{};
  final Set<String> _checked = <String>{};
  final ScrollController _treeScroll = ScrollController();

  String _query = '';
  bool _bookmarks = true;
  bool _parsingCopy = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _urls.addListener(_syncCheckedFromUrls);
    state.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePromptStorage());
  }

  /// 首次启动先索要“所有文件访问”；拒绝则退回 Download 或让用户用 SAF 选目录。
  Future<void> _maybePromptStorage() async {
    if (!state.needsStoragePrompt) return;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('选择教材保存位置'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const <Widget>[
            Text('默认保存到 “Documents/Textbooks”。'),
            SizedBox(height: 8),
            Text('写入公共文档目录需要「所有文件访问」权限；也可以自己选一个目录，或者改为保存到 Download。',
                style: TextStyle(fontSize: 12)),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop('download'),
            child: const Text('改用 Download'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('saf'),
            child: const Text('自己选目录'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop('grant'),
            child: const Text('去授权'),
          ),
        ],
      ),
    );
    switch (choice) {
      case 'grant':
        final granted = await state.requestDocumentsAccess();
        if (!granted && mounted) {
          _toast('未获得权限，已改为保存到 Download');
          await state.useDownloadDirectory();
        }
      case 'saf':
        final picked = await state.chooseSafDirectory();
        if (!picked && mounted) _toast('没有选择目录，已改为保存到 Download');
        if (!picked) await state.useDownloadDirectory();
      case 'download':
        await state.useDownloadDirectory();
      default:
        state.dismissStoragePrompt();
    }
  }

  /// 手动切换保存位置。
  Future<void> _changeStorage() async {
    if (!Platform.isAndroid) {
      // 桌面端：直接用系统目录选择器
      final changed = await state.chooseCustomDirectory();
      if (!changed && mounted) _toast('未选择目录');
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('保存位置'),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('grant'),
            child: const Text('申请「所有文件访问」，保存到 Documents'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('saf'),
            child: const Text('自己选一个目录（SAF）'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('download'),
            child: const Text('保存到 Download'),
          ),
        ],
      ),
    );
    switch (choice) {
      case 'grant':
        if (!await state.requestDocumentsAccess() && mounted) {
          _toast('未获得权限，请在系统设置中开启后重试');
        }
      case 'saf':
        if (!await state.chooseSafDirectory() && mounted) _toast('未选择目录');
      case 'download':
        await state.useDownloadDirectory();
    }
  }

  @override
  void dispose() {
    state.removeListener(_onStateChanged);
    _urls.removeListener(_syncCheckedFromUrls);
    _urls.dispose();
    _treeScroll.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------------ 链接

  List<String> get _urlLines {
    return _urls.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  void _syncCheckedFromUrls() {
    final current = _urlLines.toSet();
    final next = <String>{
      for (final (path, leaf) in iterLeaves(state.tree))
        if (current.contains(leaf.resourceUrl(path))) path.join(':'),
    };
    if (next.length != _checked.length || !next.every(_checked.contains)) {
      setState(() {
        _checked
          ..clear()
          ..addAll(next);
      });
    } else {
      setState(() {});
    }
  }

  void _appendUrls(List<String> urls) {
    final existing = _urlLines.toSet();
    final added = <String>[
      for (final url in urls)
        if (!existing.contains(url)) url,
    ];
    if (added.isEmpty) return;
    final text = _urls.text;
    final prefix = text.isEmpty || text.endsWith('\n') ? '' : '\n';
    _urls.text = '$text$prefix${added.join('\n')}';
    _urls.selection = TextSelection.collapsed(offset: _urls.text.length);
  }

  void _removeUrls(List<String> urls) {
    final removing = urls.toSet();
    final kept = <String>[
      for (final line in _urls.text.split('\n'))
        if (!removing.contains(line.trim())) line,
    ];
    _urls.text = kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  // ------------------------------------------------------------------ 树操作

  bool _isExpanded(List<String> path) => _query.isNotEmpty || _expanded.contains(path.join(':'));

  void _toggleExpanded(String id) {
    setState(() {
      if (!_expanded.remove(id)) _expanded.add(id);
    });
  }

  void _toggleLeaf(List<String> path, ResourceNode leaf) {
    final url = leaf.resourceUrl(path);
    final key = path.join(':');
    final checked = !_checked.contains(key);
    setState(() {
      if (checked) {
        _checked.add(key);
      } else {
        _checked.remove(key);
      }
    });
    if (checked) {
      _appendUrls(<String>[url]);
    } else {
      _removeUrls(<String>[url]);
    }
  }

  void _toggleCategory(List<String> path, ResourceNode node) {
    final leaves = <(List<String>, ResourceNode)>[...iterLeaves(node.children, path)];
    final keys = <String>[for (final (leafPath, _) in leaves) leafPath.join(':')];
    final allChecked = keys.isNotEmpty && keys.every(_checked.contains);
    setState(() {
      if (allChecked) {
        _checked.removeAll(keys);
      } else {
        _checked.addAll(keys);
      }
    });
    final urls = <String>[for (final (leafPath, leaf) in leaves) leaf.resourceUrl(leafPath)];
    if (allChecked) {
      _removeUrls(urls);
    } else {
      _appendUrls(urls);
    }
  }

  _CheckState _checkStateOf(List<String> path, ResourceNode node) {
    if (node.children.isEmpty) {
      return _checked.contains(path.join(':')) ? _CheckState.checked : _CheckState.unchecked;
    }
    final leaves = <(List<String>, ResourceNode)>[...iterLeaves(node.children, path)];
    if (leaves.isEmpty) return _CheckState.unchecked;
    final checkedCount = leaves.where((leaf) => _checked.contains(leaf.$1.join(':'))).length;
    if (checkedCount == 0) return _CheckState.unchecked;
    return checkedCount == leaves.length ? _CheckState.checked : _CheckState.partial;
  }

  // ------------------------------------------------------------------ 动作

  Future<void> _download() async {
    final urls = _urlLines;
    if (urls.isEmpty) {
      _toast('请先输入资源页面网址，或在左侧资源列表中勾选教材');
      return;
    }
    if (state.downloads.busy) {
      state.downloads.stopAll();
      return;
    }
    await state.downloads.start(urls: urls, bookmarks: _bookmarks);
    if (mounted) unawaited(_openDownloads());
  }

  Future<void> _parseAndCopy() async {
    final urls = _urlLines;
    if (urls.isEmpty || _parsingCopy) return;
    setState(() => _parsingCopy = true);
    try {
      final links = await state.collectDirectLinks(urls);
      if (links.isEmpty) {
        _toast('没有解析出可下载的链接');
        return;
      }
      await Clipboard.setData(ClipboardData(text: links.join('\n')));
      _toast('已复制 ${links.length} 条资源链接');
    } finally {
      if (mounted) setState(() => _parsingCopy = false);
    }
  }

  Future<void> _openDownloads() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => DownloadPage(state: state),
    ));
    if (mounted) setState(() {});
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message), behavior: SnackBarBehavior.floating));
  }

  // ------------------------------------------------------------------ 构建

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return DefaultTabController(
      length: wide ? 1 : 2,
      child: Scaffold(
        appBar: _buildAppBar(wide),
        body: wide
            ? Row(children: <Widget>[
                Expanded(flex: 4, child: _buildTreePane()),
                const VerticalDivider(width: 1),
                Expanded(flex: 5, child: _buildEditorPane()),
              ])
            : TabBarView(children: <Widget>[_buildTreePane(), _buildEditorPane()]),
        bottomNavigationBar: _buildBottomBar(),
      ),
    );
  }

  AppBar _buildAppBar(bool wide) {
    final pending = state.downloads.tasks.where((task) => !task.finished).length;
    return AppBar(
      title: const Text('资源下载工具', style: TextStyle(fontSize: 18)),
      actions: <Widget>[
        IconButton(
          tooltip: '设置 Access Token',
          icon: Icon(state.hasMacKey ? Icons.vpn_key : Icons.vpn_key_outlined),
          onPressed: () => showTokenDialog(context, state),
        ),
        IconButton(
          tooltip: '切换主题',
          icon: Icon(switch (state.settings.theme) {
            AppThemeMode.light => Icons.light_mode_outlined,
            AppThemeMode.dark => Icons.dark_mode_outlined,
            AppThemeMode.oled => Icons.contrast,
            AppThemeMode.system => Icons.brightness_auto_outlined,
          }),
          onPressed: () {
            final next = switch (state.settings.theme) {
              AppThemeMode.system => AppThemeMode.light,
              AppThemeMode.light => AppThemeMode.dark,
              AppThemeMode.dark => AppThemeMode.oled,
              AppThemeMode.oled => AppThemeMode.system,
            };
            unawaited(state.setTheme(next));
          },
        ),
        IconButton(
          tooltip: '关于',
          icon: const Icon(Icons.info_outline),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (context) => const AboutPage()),
          ),
        ),
        IconButton(
          tooltip: '下载管理',
          icon: Badge(
            isLabelVisible: pending > 0,
            label: Text('$pending'),
            child: const Icon(Icons.download_outlined),
          ),
          onPressed: _openDownloads,
        ),
        if (!wide) const SizedBox(width: 8),
      ],
      bottom: wide
          ? null
          : TabBar(tabs: <Widget>[
              const Tab(text: '资源列表'),
              Tab(text: '链接与下载${pending > 0 ? ' ($pending)' : ''}'),
            ]),
    );
  }

  Widget _buildBottomBar() {
    final downloads = state.downloads;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    downloads.statusText ?? '等待下载',
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton.icon(
                  onPressed: _openDownloads,
                  icon: const Icon(Icons.list_alt, size: 18),
                  label: const Text('下载管理'),
                ),
              ],
            ),
            const SizedBox(height: 2),
            LinearProgressIndicator(
              value: downloads.overall <= 0 ? 0 : downloads.overall / 100,
              minHeight: 4,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTreePane() {
    final filtered = filterResourceItems(state.tree, _query);
    final rows = _visibleRows(filtered);
    final total = countResourceItems(filtered);
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  decoration: InputDecoration(
                    hintText: '搜索教材（学段 / 学科 / 年级）',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () => setState(() => _query = ''),
                          ),
                  ),
                  onChanged: (value) => setState(() => _query = value.trim()),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                state.loadingTree ? '加载中…' : (total > 0 ? '$total 本' : ''),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        if (state.treeError != null)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(state.treeError!, textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: state.refreshCatalog,
                    child: const Text('重新加载'),
                  ),
                ],
              ),
            ),
          )
        else if (state.loadingTree && state.tree.isEmpty)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else
          Expanded(
            child: Scrollbar(
              controller: _treeScroll,
              child: ListView.builder(
                controller: _treeScroll,
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index];
                  return _buildTreeRow(row.name, row.path, row.node);
                },
              ),
            ),
          ),
      ],
    );
  }

  List<_TreeRow> _visibleRows(Map<String, ResourceNode> nodes) {
    final rows = <_TreeRow>[];
    void walk(Map<String, ResourceNode> branch, List<String> prefix) {
      for (final entry in branch.entries) {
        final path = <String>[...prefix, entry.key];
        rows.add(_TreeRow(path, entry.value));
        if (entry.value.children.isNotEmpty && _isExpanded(path)) {
          walk(entry.value.children, path);
        }
      }
    }

    walk(nodes, const <String>[]);
    return rows;
  }

  Widget _buildTreeRow(String name, List<String> path, ResourceNode node) {
    final check = _checkStateOf(path, node);
    final hasChildren = node.children.isNotEmpty;
    final expanded = _isExpanded(path);
    final indent = (path.length - 1) * 16.0;

    return InkWell(
      onTap: () => hasChildren ? _toggleExpanded(path.join(':')) : _toggleLeaf(path, node),
      child: Padding(
        padding: EdgeInsets.fromLTRB(8 + indent, 2, 8, 2),
        child: Row(
          children: <Widget>[
            if (hasChildren)
              Icon(expanded ? Icons.expand_more : Icons.chevron_right, size: 18)
            else
              const SizedBox(width: 18),
            _CheckBox(
              state: check,
              onTap: () => hasChildren ? _toggleCategory(path, node) : _toggleLeaf(path, node),
            ),
            const SizedBox(width: 8),
            if (node.thumbnail != null && node.thumbnail!.isNotEmpty) ...<Widget>[
              _Thumbnail(url: node.thumbnail!),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: hasChildren
                    ? const TextStyle(fontWeight: FontWeight.w600)
                    : Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorPane() {
    final running = state.downloads.busy;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Text('资源页面网址', style: TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('${_urlLines.length} 条', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: TextField(
              controller: _urls,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontSize: 13, height: 1.4),
              decoration: const InputDecoration(
                hintText: '每行一个网址，例如：\n'
                    'https://basic.smartedu.cn/tchMaterial/detail?contentType=assets_document&contentId=...',
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Switch(
                    value: _bookmarks,
                    onChanged: (value) => setState(() => _bookmarks = value),
                  ),
                  const Text('添加 PDF 书签'),
                ],
              ),
              TextButton.icon(
                onPressed: _parsingCopy ? null : _parseAndCopy,
                icon: _parsingCopy
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.content_copy, size: 18),
                label: const Text('解析并复制'),
              ),
              TextButton.icon(
                onPressed: _urls.text.isEmpty ? null : () => _urls.clear(),
                icon: const Icon(Icons.clear_all, size: 18),
                label: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              Expanded(
                child: InkWell(
                  onTap: _changeStorage,
                  child: Text(
                    '保存到：${state.downloadDir}',
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              TextButton(
                onPressed: _changeStorage,
                child: const Text('更改', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _download,
                icon: Icon(running ? Icons.stop : Icons.download),
                label: Text(running ? '停止下载' : '下载'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TreeRow {
  _TreeRow(this.path, this.node);

  final List<String> path;
  final ResourceNode node;

  String get name => node.displayName;
}

enum _CheckState { checked, partial, unchecked }

class _CheckBox extends StatelessWidget {
  const _CheckBox({required this.state, required this.onTap});

  final _CheckState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = switch (state) {
      _CheckState.checked => Icons.check_box,
      _CheckState.partial => Icons.indeterminate_check_box,
      _CheckState.unchecked => Icons.check_box_outline_blank,
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Icon(
        icon,
        size: 20,
        color: state == _CheckState.unchecked ? colors.outline : colors.primary,
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(3);
    return ClipRRect(
      borderRadius: radius,
      child: Image.network(
        url,
        width: 22,
        height: 28,
        fit: BoxFit.cover,
        cacheWidth: 66,
        errorBuilder: (context, error, stack) => const SizedBox(width: 22, height: 28),
      ),
    );
  }
}
