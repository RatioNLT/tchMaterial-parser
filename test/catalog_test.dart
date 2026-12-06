import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/catalog.dart';

Map<String, ResourceNode> _tree() {
  final root = ResourceNode(id: 'books', displayName: '电子教材');
  final stage = ResourceNode(id: 'chuzhong', displayName: '初中');
  final subject = ResourceNode(id: 'yuwen', displayName: '语文');
  final edition = ResourceNode(id: 'rjb', displayName: '人教版');
  edition.children['a1'] = ResourceNode(
    id: 'a1',
    displayName: '义务教育教科书·语文 八年级 上册',
    contentId: 'a1',
  );
  edition.children['a2'] = ResourceNode(
    id: 'a2',
    displayName: '义务教育教科书·语文 八年级 下册',
    contentId: 'a2',
  );
  subject.children['rjb'] = edition;
  stage.children['yuwen'] = subject;
  root.children['chuzhong'] = stage;
  return <String, ResourceNode>{'books': root};
}

void main() {
  group('资源页面链接', () {
    test('普通电子课本生成 detail 链接', () {
      final leaf = _tree()['books']!.children['chuzhong']!.children['yuwen']!.children['rjb']!.children['a1']!;
      expect(
        leaf.resourceUrl(<String>['books', 'chuzhong', 'yuwen', 'rjb', 'a1']),
        'https://basic.smartedu.cn/tchMaterial/detail'
        '?contentType=assets_document&contentId=a1&catalogType=tchMaterial&subCatalog=tchMaterial',
      );
    });

    test('缺省类型回退到 assets_document 与路径末段 id', () {
      final leaf = ResourceNode(id: 'book-x', displayName: '未知资源');
      expect(
        leaf.resourceUrl(<String>['books', 'book-x']),
        contains('contentType=assets_document&contentId=book-x'),
      );
    });

    test('课件使用 syncClassroom 链接，prepare 根带 prepare 路径', () {
      final lesson = ResourceNode(
        id: 'l1',
        displayName: '课件',
        resourceTypeCode: 'teachingmaterials',
        contentId: 'l1',
      );
      expect(
        lesson.resourceUrl(<String>['__internal_national_lesson', 't1', 't2']),
        'https://basic.smartedu.cn/syncClassroom?defaultTag=t1%2Ft2',
      );
      expect(
        lesson.resourceUrl(<String>['__internal_prepare_lesson', 't1']),
        'https://basic.smartedu.cn/syncClassroom/prepare?defaultTag=t1',
      );
    });
  });

  group('筛选与计数', () {
    test('按完整分类路径筛选，保留祖先', () {
      final filtered = filterResourceItems(_tree(), '初中 语文 上册');
      final leaves = <String>[for (final (_, leaf) in iterLeaves(filtered)) leaf.displayName];
      expect(leaves, <String>['义务教育教科书·语文 八年级 上册']);
      expect(filtered['books']!.children.containsKey('chuzhong'), isTrue);
    });

    test('无匹配时返回空', () {
      expect(filterResourceItems(_tree(), '数学'), isEmpty);
    });

    test('空查询返回完整树', () {
      expect(countResourceItems(filterResourceItems(_tree(), '   ')), 2);
    });

    test('统计末级资源数量', () {
      expect(countResourceItems(_tree()), 2);
    });
  });

  group('遍历', () {
    test('iterLeaves 产出完整 id 路径', () {
      final paths = <String>[for (final (path, _) in iterLeaves(_tree())) path.join(':')];
      expect(paths, <String>['books:chuzhong:yuwen:rjb:a1', 'books:chuzhong:yuwen:rjb:a2']);
    });

    test('collectResourceUrls 与逐项生成一致', () {
      final urls = collectResourceUrls(_tree());
      expect(urls, hasLength(2));
      expect(urls.first, contains('contentId=a1'));
    });
  });
}
