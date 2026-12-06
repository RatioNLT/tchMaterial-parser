# Third-Party Notices

## pypdf

本项目的 PDF 书签写入实现（`lib/core/pdf/`）在数据模型、加密处理（RC4 / AES-128 / AES-256）
与目录（outline）结构上参考并移植了 [pypdf](https://github.com/py-pdf/pypdf) 的公开实现。

pypdf is licensed under the BSD 3-Clause License.
Copyright (c) 2006-2008, Mathieu Fenniak
Some contributions copyright (c) 2007, Ashish Kulkarni <kulkarni.ashish@gmail.com>
Some contributions copyright (c) 2014, Steve Witham <switham_github@mac-guyver.com>

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the conditions of the BSD 3-Clause License are met.
See <https://github.com/py-pdf/pypdf/blob/main/LICENSE> for the full text.

## Microsoft Fluent Emoji

原 Python 工具使用的图标来自 [Microsoft Fluent Emoji](https://github.com/microsoft/fluentui-emoji)（MIT）。
Flutter 版改为使用 Material 图标绘制，不再包含这些图片资源。
