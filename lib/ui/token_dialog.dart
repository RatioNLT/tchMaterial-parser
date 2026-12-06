import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/auth.dart';

const String _loginUrl = 'https://auth.smartedu.cn/uias/login';

/// 浏览器控制台脚本：只读取 ND_UC_AUTH-...&token 这一项，避免误读账号缓存。
const String accessTokenScript = r'''(function () {
  const authKey = Object.keys(localStorage).find(
    key => /^ND_UC_AUTH-[^&]+&[^&]+&token$/.test(key),
  );
  if (!authKey) {
    console.error("未找到登录凭据，请确保已登录！");
    return;
  }
  const tokenData = JSON.parse(localStorage.getItem(authKey));
  const { access_token, mac_key, diff } = JSON.parse(tokenData.value);
  const credentials = JSON.stringify({ access_token, mac_key, diff });
  console.log(
    "%c请复制下面整段 JSON 并粘贴到下载工具：",
    "color: green; font-weight: bold",
  );
  console.log(credentials);
})();''';

Future<void> showTokenDialog(BuildContext context, AppState state) async {
  final controller = TextEditingController(
    text: state.credentials.accessToken.isEmpty ? '' : formatTokenJson(state.credentials),
  );
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('设置 Access Token'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '把浏览器控制台输出的整段 JSON 粘贴到下方。凭据仅保存在本机；留空并保存即可清除。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              maxLines: 7,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: const InputDecoration(hintText: '{"access_token": "...", "mac_key": "...", "diff": 0}'),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(const ClipboardData(text: accessTokenScript));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('脚本已复制，请粘贴到浏览器控制台运行')),
                    );
                  }
                },
                icon: const Icon(Icons.terminal, size: 18),
                label: const Text('复制取 Token 脚本'),
              ),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('如何获取 Token？', style: TextStyle(fontSize: 14)),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: <Widget>[
                _step(context, '1', '登录平台',
                    '在浏览器打开 $ _loginUrl 并使用平台账号登录。'),
                _step(context, '2', '打开控制台',
                    '按 F12 或 Ctrl+Shift+I，切换到“控制台（Console）”。'),
                _step(context, '3', '运行脚本',
                    '点击上方“复制取 Token 脚本”，粘贴到控制台回车；若提示禁止粘贴，按提示手动输入 allow pasting 或 允许粘贴 后再粘贴。'),
                _step(context, '4', '复制结果',
                    '复制控制台输出的整段 JSON（含花括号），回到这里粘贴并保存。'),
              ],
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () async {
            try {
              final message = await state.saveToken(controller.text);
              if (context.mounted) {
                Navigator.of(context).pop();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
              }
            } on TokenInputError catch (error) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
              }
            }
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
  controller.dispose();
}

Widget _step(BuildContext context, String number, String title, String description) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 20,
          child: Text(number, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              Text(description, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ],
    ),
  );
}
