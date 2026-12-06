/// 平台资源目录树：拉取、按分类路径筛选、计数与生成资源页面链接。
library;

import 'dart:async';

import 'network.dart';

const String _fileHost = 'https://s-file-1.ykt.cbern.com.cn';

/// 资源树节点：分类节点只有 [children]，末级节点带资源数据。
class ResourceNode {
  ResourceNode({required this.id, required this.displayName, this.resourceTypeCode, this.contentId, this.thumbnail});

  final String id;
  final String displayName;
  final String? resourceTypeCode;
  final String? contentId;
  final String? thumbnail;

  /// 子节点，键为平台 tag_id 或资源 id；保持平台返回顺序。
  final Map<String, ResourceNode> children = <String, ResourceNode>{};

  bool get isLeaf => children.isEmpty;

  /// 末级资源对应的页面链接；[path] 为从根到本节点的 id 路径。
  String resourceUrl(List<String> path) {
    final type = resourceTypeCode ?? 'assets_document';
    final id = contentId ?? (path.isEmpty ? this.id : path.last);
    final root = path.isEmpty ? this.id : path.first;
    if (type == 'teachingmaterials') {
      final tagPath = path.skip(1).join('%2F');
      final prepare = root == '__internal_prepare_lesson' ? '/prepare' : '';
      return 'https://basic.smartedu.cn/syncClassroom$prepare?defaultTag=$tagPath';
    }
    return 'https://basic.smartedu.cn/tchMaterial/detail'
        '?contentType=$type&contentId=$id&catalogType=tchMaterial&subCatalog=tchMaterial';
  }
}

/// 遍历分类子树，产出（节点 id 路径，末级节点）。
Iterable<(List<String>, ResourceNode)> iterLeaves(Map<String, ResourceNode> nodes,
    [List<String> prefix = const <String>[]]) sync* {
  for (final entry in nodes.entries) {
    final path = <String>[...prefix, entry.key];
    if (entry.value.children.isEmpty) {
      yield (path, entry.value);
    } else {
      yield* iterLeaves(entry.value.children, path);
    }
  }
}

/// 递归收集分类子树中所有末级资源的链接。
List<String> collectResourceUrls(Map<String, ResourceNode> nodes) {
  return <String>[
    for (final (path, leaf) in iterLeaves(nodes)) leaf.resourceUrl(path),
  ];
}

/// 统计资源树中的末级资源数量。
int countResourceItems(Map<String, ResourceNode> nodes) {
  var total = 0;
  for (final node in nodes.values) {
    total += node.children.isEmpty ? 1 : countResourceItems(node.children);
  }
  return total;
}

/// 按完整分类路径筛选资源树：关键词需全部出现在 “学段 学科 版别 标题” 中。
Map<String, ResourceNode> filterResourceItems(Map<String, ResourceNode> nodes, String query) {
  final keywords = query.trim().toLowerCase().split(RegExp(r'\s+')).where((k) => k.isNotEmpty).toList();
  if (keywords.isEmpty) return nodes;

  Map<String, ResourceNode> filterBranch(Map<String, ResourceNode> branch, List<String> parentNames) {
    final matched = <String, ResourceNode>{};
    for (final entry in branch.entries) {
      final node = entry.value;
      final names = <String>[...parentNames, node.displayName];
      if (node.children.isNotEmpty) {
        final children = filterBranch(node.children, names);
        if (children.isNotEmpty) {
          matched[entry.key] = _cloneWithChildren(node, children);
        }
      } else {
        final haystack = names.join(' ').toLowerCase();
        if (keywords.every(haystack.contains)) {
          matched[entry.key] = node;
        }
      }
    }
    return matched;
  }

  return filterBranch(nodes, const <String>[]);
}

ResourceNode _cloneWithChildren(ResourceNode source, Map<String, ResourceNode> children) {
  final clone = ResourceNode(
    id: source.id,
    displayName: source.displayName,
    resourceTypeCode: source.resourceTypeCode,
    contentId: source.contentId,
    thumbnail: source.thumbnail,
  );
  clone.children.addAll(children);
  return clone;
}

/// 拉取电子课本资源树（学段 → 学科 → 版别 → 年级 → 教材）。
class CatalogService {
  CatalogService(this.client);

  final NetworkClient client;

  Future<Map<String, ResourceNode>> fetchResourceList() async {
    final tags = await client.fetchJson(Uri.parse('$_fileHost/zxx/ndrs/tags/tch_material_tag.json'));
    final roots = _parseHierarchy(_hierarchies(tags));

    final version = await client.fetchJson(
      Uri.parse('$_fileHost/zxx/ndrs/resources/tch_material/version/data_version.json'),
    );
    final urls = (version is Map && version['urls'] is String)
        ? (version['urls'] as String).split(',').where((u) => u.isNotEmpty).toList()
        : const <String>[];

    for (final url in urls) {
      final list = await client.fetchJson(Uri.parse(url));
      if (list is! List) continue;
      for (final raw in list) {
        if (raw is! Map) continue;
        final book = Map<String, dynamic>.from(raw);
        final tagPaths = book['tag_paths'];
        if (tagPaths is! List || tagPaths.isEmpty || tagPaths.first is! String) continue;

        final segments = (tagPaths.first as String).split('/');
        if (segments.length < 2) continue;
        var current = roots[segments[1]];
        for (final segment in segments.skip(2)) {
          final next = current?.children[segment];
          if (next == null) break;
          current = next;
        }
        if (current == null) continue;

        final id = (book['id'] ?? book['content_id'])?.toString();
        if (id == null || id.isEmpty) continue;
        current.children[id] = ResourceNode(
          id: id,
          displayName: (book['title'] ?? book['name'])?.toString() ?? '(未知电子课本 $id)',
          resourceTypeCode: book['resource_type_code'] as String?,
          contentId: (book['content_id'] ?? id).toString(),
          thumbnail: _thumbnailOf(book),
        );
      }
    }
    return roots;
  }

  List<Map<String, dynamic>> _hierarchies(Object? tags) {
    if (tags is Map && tags['hierarchies'] is List) {
      return <Map<String, dynamic>>[
        for (final item in tags['hierarchies'] as List)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
    }
    return const <Map<String, dynamic>>[];
  }

  /// 平台层级数据是 [{children:[{tag_id, tag_name, hierarchies:[...]}]}] 的嵌套结构。
  Map<String, ResourceNode> _parseHierarchy(List<Map<String, dynamic>> hierarchy) {
    final parsed = <String, ResourceNode>{};
    for (final group in hierarchy) {
      final children = group['children'];
      if (children is! List) continue;
      for (final child in children) {
        if (child is! Map) continue;
        final tagId = child['tag_id']?.toString();
        final name = child['tag_name']?.toString();
        if (tagId == null || name == null) continue;
        final node = ResourceNode(id: tagId, displayName: name);
        final nested = child['hierarchies'];
        if (nested is List) {
          node.children.addAll(_parseHierarchy(<Map<String, dynamic>>[
            for (final item in nested)
              if (item is Map) Map<String, dynamic>.from(item),
          ]));
        }
        parsed[tagId] = node;
      }
    }
    return parsed;
  }

  String? _thumbnailOf(Map<String, dynamic> book) {
    final properties = book['custom_properties'];
    if (properties is! Map) return null;
    final thumbnails = properties['thumbnails'];
    if (thumbnails is List && thumbnails.isNotEmpty && thumbnails.first is String) {
      return thumbnails.first as String;
    }
    return null;
  }
}
