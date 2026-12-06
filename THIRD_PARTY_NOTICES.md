# Third-Party Notices

本项目以 **GPL-3.0-or-later** 发布。下列第三方作品与 GPL 兼容，其原始许可证继续适用。

## tchMaterial-parser（上游 Python 项目）

本项目的**功能与交互设计**参考自 [happycola233/tchMaterial-parser](https://github.com/happycola233/tchMaterial-parser)，
但代码为完全重写，未复制其源码。上游项目以 MIT 许可证发布：

Copyright (c) tchMaterial-parser contributors — MIT License，见
<https://github.com/happycola233/tchMaterial-parser/blob/main/LICENSE>

## pypdf

`lib/core/pdf/` 的 PDF 对象处理、加密（RC4 / AES-128 / AES-256）与书签结构实现，
在算法层面参考了 [pypdf](https://github.com/py-pdf/pypdf) 的实现方式，代码为 Dart 重写。

pypdf is licensed under the BSD 3-Clause License.
Copyright (c) 2006-2008, Mathieu Fenniak
Some contributions copyright (c) 2007, Ashish Kulkarni <kulkarni.ashish@gmail.com>
Some contributions copyright (c) 2014, Steve Witham <switham_github@mac-guyver.com>

BSD-3-Clause 与 GPL-3.0 兼容，完整文本见 <https://github.com/py-pdf/pypdf/blob/main/LICENSE>。

## Flutter 与 Dart 依赖

- Flutter / Dart（BSD-3-Clause）
- `crypto`（BSD-3-Clause）
- `pointycastle`（MIT）
- `path_provider`（BSD-3-Clause）

以上均为 GPL 兼容许可。
