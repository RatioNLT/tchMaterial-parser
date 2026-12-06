/// 解析单个资源页面：标题、下载直链、文件格式与章节目录。
library;

import 'dart:async';

import 'models.dart';
import 'network.dart';

const String _fileHost = 'https://s-file-1.ykt.cbern.com.cn';
const String _privateCdn = 'https://r1-ndr-private.ykt.cbern.com.cn';

/// 官网用 source 的格式判断资源是不是音频，真正的播放地址不是 source。
const Set<String> _audioFormats = <String>{'mp3', 'wav', 'wma', 'ogg', 'aac', 'flac', 'm4a'};
const List<String> _audioPlaybackFlags = <String>['href', 'href-clip'];

/// 资源树分类层级：学段、学科、版别。
const List<String> _tagDimensions = <String>['zxxxd', 'zxxxk', 'zxxbb'];

/// 解析失败（网络、格式或鉴权）时抛出，由调用方记为“解析失败”任务。
class ResourceParseException implements Exception {
  ResourceParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ResourceParser {
  ResourceParser(this.client);

  final NetworkClient client;

  /// 解析一个页面链接；无法识别或没有可下载资源时返回空列表。
  Future<List<ResourceInfo>> parse(String url, {bool bookmarks = false}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) throw ResourceParseException('链接格式不正确');

    final params = uri.queryParameters;
    String? contentId = params['contentId'];
    String? contentType;

    final path = uri.path;
    if (contentId == null) {
      if (path.contains('/syncClassroom/classActivity')) {
        contentType = 'national_lesson';
        contentId = params['activityId'];
        if (contentId == null) return const <ResourceInfo>[];
      } else if (path.contains('/syncClassroom/prepare/detail')) {
        contentType = 'prepare_sub_type';
        contentId = params['resourceId'];
        if (contentId == null) return const <ResourceInfo>[];
      } else if (path.contains('/syncClassroom/detail')) {
        contentId = params['resourceId'];
        final type = params['resourceType'];
        if (contentId == null || type == null) return const <ResourceInfo>[];
        contentType = type;
      } else if (path.contains('/qualityCourse')) {
        contentType = 'quality_course';
        contentId = params['courseId'];
        if (contentId == null) return const <ResourceInfo>[];
      } else {
        return const <ResourceInfo>[];
      }
    }
    contentType ??= params['contentType'] ?? 'assets_document';

    final data = await _fetchDetail(uri, path, contentId, contentType);
    if (data is! Map<String, dynamic>) {
      throw ResourceParseException('资源详情格式不正确');
    }

    final rootEdition = _editionName(data);
    final rootDir = _relativeDir(data);
    final rootTitle = data['title'] is String ? data['title'] as String : null;

    Future<ResourceInfo?> build(
      Map<String, dynamic> resource, {
      String? inheritedTitle,
      String? inheritedEdition,
    }) async {
      final resourceTitle = _resourceTitle(resource);
      final title = _combineTitle(inheritedTitle, resourceTitle);
      var format = 'pdf';
      String? resourceUrl;

      final audio = _selectAudioPlayback(_asList(resource['ti_items']));
      if (audio != null) {
        resourceUrl = audio.$1;
        format = audio.$2;
      }

      final items = _tiItems(resource);
      if (resourceUrl == null) {
        for (final item in items) {
          if (item['ti_is_source_file'] != true) continue;
          format = (item['ti_format'] as String?) ?? 'pdf';
          if (format == 'folder') continue;
          resourceUrl = _storageUrl(item);
          if (resourceUrl != null) break;
        }
      }
      if (resourceUrl == null) {
        // 使用不同的判断条件寻找源文件
        for (final item in items) {
          final flag = item['ti_file_flag'];
          if (!const <String>{'source', 'pdf', 'ppt', 'pptx', 'doc', 'docx'}.contains(flag)) continue;
          format = (item['ti_format'] as String?) ?? 'pdf';
          if (format == 'folder') continue;
          resourceUrl = _storageUrl(item);
          if (resourceUrl != null) break;
        }
      }
      if (resourceUrl == null) return null;

      var chapters = const <Chapter>[];
      if (bookmarks && format == 'pdf') {
        chapters = await _fetchChapters(items);
      }

      return ResourceInfo(
        title: title,
        url: resourceUrl,
        fileFormat: format,
        chapters: chapters,
        edition: inheritedEdition ?? _editionName(resource),
        relativeDir: _relativeDir(resource).isNotEmpty ? _relativeDir(resource) : rootDir,
      );
    }

    final result = <ResourceInfo>[];
    if (contentType == 'thematic_course') {
      final list = await client.fetchJson(
        Uri.parse('$_fileHost/zxx/ndrs/special_edu/thematic_course/$contentId/resources/list.json'),
      );
      for (final resource in _asList(list)) {
        final info = await build(resource, inheritedTitle: rootTitle, inheritedEdition: rootEdition);
        if (info != null) result.add(info);
      }
    } else if (data['relations'] is Map) {
      final relations = data['relations'] as Map<String, dynamic>;
      for (final group in relations.values) {
        for (final resource in _asList(group)) {
          final info = await build(resource, inheritedTitle: rootTitle, inheritedEdition: rootEdition);
          if (info != null) result.add(info);
        }
      }
    } else {
      final info = await build(data);
      if (info != null) result.add(info);

      if (contentType == 'assets_document') {
        // 教材可能带有配套音频（如英语听力）；失败时直接跳过。
        try {
          final audios = await client.fetchJson(
            Uri.parse('$_fileHost/zxx/ndrs/resources/$contentId/relation_audios.json'),
          );
          for (final audio in _asList(audios)) {
            final audioInfo = await build(audio, inheritedTitle: rootTitle, inheritedEdition: rootEdition);
            if (audioInfo != null) result.add(audioInfo);
          }
        } on Exception {
          // 音频资源不是必需的
        }
      }
    }
    return result;
  }

  Future<Object?> _fetchDetail(Uri uri, String path, String contentId, String contentType) {
    if (path.contains('/tchMaterial/detail') && contentType == 'assets_document') {
      return client.fetchJson(Uri.parse('$_fileHost/zxx/ndrv2/resources/tch_material/details/$contentId.json'));
    }
    switch (contentType) {
      case 'national_lesson':
        return client.fetchJson(
          Uri.parse('$_fileHost/zxx/ndrv2/national_lesson/resources/details/$contentId.json'),
        );
      case 'quality_course':
        return client.fetchJson(Uri.parse('$_fileHost/zxx/ndrv2/resources/$contentId.json'));
      case 'prepare_sub_type':
        return client.fetchJson(
          Uri.parse('$_fileHost/zxx/ndrv2/prepare_sub_type/resources/details/$contentId.json'),
        );
    }
    if (path.contains('/syncClassroom/detail')) {
      return client.fetchJson(
        Uri.parse('$_fileHost/zxx/ndrv2/$contentType/resources/details/$contentId.json'),
      );
    }
    // 专题课程（含电子课本、视频等）与其他类型资源
    return client.fetchJson(
      Uri.parse('$_fileHost/zxx/ndrs/special_edu/resources/details/$contentId.json'),
    );
  }

  /// 通过 ebook_mapping + tree 接口组合出章节目录，任何一步失败都退回空目录。
  Future<List<Chapter>> _fetchChapters(List<Map<String, dynamic>> items) async {
    try {
      String? mappingUrl;
      for (final item in items) {
        if (item['ti_file_flag'] != 'ebook_mapping') continue;
        mappingUrl = _storageUrl(item);
        break;
      }
      if (mappingUrl == null) return const <Chapter>[];

      final mappingUri = Uri.parse(mappingUrl);
      final mapping = await client.fetchJson(mappingUri, sign: true);
      if (mapping is! Map<String, dynamic>) return const <Chapter>[];

      final pages = <String, int>{};
      for (final entry in _asList(mapping['mappings'])) {
        final nodeId = entry['node_id'];
        if (nodeId is! String) continue;
        pages[nodeId] = _asInt(entry['page_number']) ?? 1;
      }

      final ebookId = mapping['ebook_id'];
      if (ebookId is String && ebookId.isNotEmpty) {
        final tree = await client.fetchJson(
          Uri.parse('$_fileHost/zxx/ndrv2/national_lesson/trees/$ebookId.json'),
        );
        final nodes = tree is List ? tree : (tree is Map<String, dynamic> ? tree['child_nodes'] : null);
        final chapters = _buildTree(_asList(nodes), pages);
        if (chapters.isNotEmpty) return chapters;
      }

      // 兜底：只用 mapping 生成纯页码索引
      final sorted = pages.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
      return <Chapter>[
        for (var i = 0; i < sorted.length; i++)
          Chapter(title: '第 ${i + 1} 节 (P${sorted[i].value})', pageIndex: sorted[i].value),
      ];
    } on Exception {
      return const <Chapter>[];
    }
  }

  List<Chapter> _buildTree(List<Map<String, dynamic>> nodes, Map<String, int> pages) {
    final result = <Chapter>[];
    for (final node in nodes) {
      final id = node['id'];
      final title = node['title'];
      if (id is! String || title is! String) continue;
      final children = _buildTree(_asList(node['child_nodes']), pages);
      result.add(Chapter(title: title, pageIndex: pages[id], children: children));
    }
    return result;
  }
}

// ------------------------------------------------------------------ 工具函数

List<Map<String, dynamic>> _tiItems(Map<String, dynamic> resource) {
  return _asList(resource['ti_items']);
}

List<Map<String, dynamic>> _asList(Object? value) {
  if (value is! List) return const <Map<String, dynamic>>[];
  return <Map<String, dynamic>>[
    for (final item in value)
      if (item is Map) Map<String, dynamic>.from(item),
  ];
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

/// 读取资源分类中的教材版别，例如 “人教版”“北师大版”。
String? _editionName(Map<String, dynamic> data) {
  for (final tag in _asList(data['tag_list'])) {
    if (tag['tag_dimension_id'] == 'zxxbb' && tag['tag_name'] is String) {
      return tag['tag_name'] as String;
    }
  }
  return null;
}

/// 按资源树层级归类（学段 / 学科 / 版别），用于批量下载时分类存放。
List<String> _relativeDir(Map<String, dynamic> data) {
  final names = <String, String>{};
  for (final tag in _asList(data['tag_list'])) {
    final dimension = tag['tag_dimension_id'];
    final name = tag['tag_name'];
    if (dimension is String && _tagDimensions.contains(dimension) && name is String) {
      names.putIfAbsent(dimension, () => name);
    }
  }
  return <String>[
    for (final dimension in _tagDimensions)
      if (names[dimension] != null) names[dimension]!,
  ];
}

String _resourceTitle(Map<String, dynamic> resource) {
  final titleData = resource['global_title'];
  if (titleData is Map) {
    final zh = titleData['zh-CN'];
    if (zh is String && zh.isNotEmpty) return zh;
    final en = titleData['en'];
    if (en is String && en.isNotEmpty) return en;
  } else if (titleData is String && titleData.isNotEmpty) {
    return titleData;
  }
  final title = resource['title'];
  if (title is String && title.isNotEmpty) return title;
  final id = resource['id'];
  return id is String ? id : '(未知资源)';
}

/// 组合专题标题与实际资源标题，并避免平台重复标题造成超长文件名。
String _combineTitle(String? rootTitle, String resourceTitle) {
  if (rootTitle == null || rootTitle.isEmpty) return resourceTitle;
  String normalize(String value) => value.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  if (normalize(rootTitle) == normalize(resourceTitle)) return resourceTitle;
  return '$rootTitle - $resourceTitle';
}

/// 把平台存储地址换成 r1 私有 CDN；已经是 https 的地址保持原样。
String? _storageUrl(Map<String, dynamic> item) {
  final storage = item['ti_storage'];
  if (storage is String && storage.isNotEmpty) {
    return storage.replaceAll('cs_path:\${ref-path}', _privateCdn);
  }
  final storages = item['ti_storages'];
  if (storages is List) {
    for (final url in storages) {
      if (url is String && url.isNotEmpty) return url;
    }
  }
  return null;
}

/// 按官网音频播放器的顺序选择可播放文件；不是音频资源时返回空。
(String, String)? _selectAudioPlayback(List<Map<String, dynamic>> items) {
  Map<String, dynamic>? source;
  for (final item in items) {
    if (item['ti_file_flag'] == 'source') {
      source = item;
      break;
    }
  }
  final sourceFormat = source?['ti_format'];
  final playable = <Map<String, dynamic>>[
    for (final item in items)
      if (_audioPlaybackFlags.contains(item['ti_file_flag']) && _audioFormats.contains(item['ti_format']))
        item,
  ];
  if (!_audioFormats.contains(sourceFormat) && playable.isEmpty) return null;

  for (final flag in _audioPlaybackFlags) {
    for (final item in playable) {
      if (item['ti_file_flag'] != flag) continue;
      final url = _storageUrl(item);
      if (url != null) return (url, (item['ti_format'] as String?) ?? 'mp3');
    }
  }
  if (source != null && _audioFormats.contains(sourceFormat)) {
    final url = _storageUrl(source);
    if (url != null) return (url, sourceFormat as String);
  }
  return null;
}
