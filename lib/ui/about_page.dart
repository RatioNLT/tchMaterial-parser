import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const String _projectUrl = 'https://github.com/happycola233/tchMaterial-parser';
const String _licenseUrl = 'https://github.com/happycola233/tchMaterial-parser/blob/main/LICENSE';
const String _appVersion = '4.4.0';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.menu_book, size: 30, color: Theme.of(context).colorScheme.onPrimaryContainer),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('国家中小学智慧教育平台 资源下载工具',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text('版本 $_appVersion · Flutter 重写版',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          const _Section(
            title: '功能',
            children: <String>[
              '批量解析电子课本页面并下载，自动按教材名称与分类命名',
              '可选地为 PDF 写入章节书签，在阅读器中可直接跳转',
              '支持 Access Token（按地址实时签名），提高私有资源下载成功率',
              '可搜索、勾选平台资源目录，无需手动复制网址',
              '下载管理：进度、速度、错误详情、重新下载与停止',
            ],
          ),
          _Section(
            title: '链接',
            children: const <String>[],
            extra: <Widget>[
              _copyTile(context, '项目地址', _projectUrl),
              _copyTile(context, 'GPL-3.0 许可证', _licenseUrl),
            ],
          ),
          const _Section(
            title: '声明',
            children: <String>[
              '本软件仅作为国家中小学智慧教育平台资源访问、解析与下载的辅助工具。',
              '本项目不对相关平台资源主张任何权利；相关资源的著作权及其他合法权利归资源提供者或其他相关权利人所有。',
              '用户应在法律法规、平台规则及权利人授权允许的范围内，将相关资源用于个人学习与教学参考。',
              '本项目为非官方第三方项目，与国家中小学智慧教育平台及其主管、运营单位不存在隶属、授权、认可或合作关系。',
              '本软件以 GNU General Public License v3.0 or later 开源；分发修改版时须同样以 GPL 开源。',
              'PDF 书签实现借鉴了 pypdf（BSD-3-Clause）的算法思路，代码为 Dart 重写。',
            ],
          ),
        ],
      ),
    );
  }

  Widget _copyTile(BuildContext context, String label, String url) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(fontSize: 13)),
      subtitle: Text(url, style: Theme.of(context).textTheme.bodySmall),
      trailing: IconButton(
        icon: const Icon(Icons.content_copy, size: 16),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: url));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('链接已复制')));
          }
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.extra});

  final String title;
  final List<String> children;
  final List<Widget>? extra;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          const SizedBox(height: 6),
          for (final line in children)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(line, style: Theme.of(context).textTheme.bodySmall),
            ),
          ...?extra,
        ],
      ),
    );
  }
}
