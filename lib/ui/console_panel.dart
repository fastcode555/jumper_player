import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:jump_player/state/app_log.dart';
import 'package:jump_player/state/ui_providers.dart';

/// Floating log console: what folder restore, OP/ED detection, skipping and
/// cleanup did, newest at the bottom.
class ConsolePanel extends ConsumerWidget {
  const ConsolePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lines = ref.watch(appLogProvider);
    return Container(
      width: 720,
      height: 340,
      margin: const EdgeInsets.only(left: 12, bottom: 140),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 0),
          child: Row(children: [
            Expanded(
              child: Text('控制台（${lines.length} 条）',
                  style: const TextStyle(color: Colors.white, fontSize: 14)),
            ),
            IconButton(
              tooltip: '复制全部',
              color: Colors.white70,
              iconSize: 18,
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: lines.join('\n')));
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('日志已复制')));
              },
            ),
            IconButton(
              tooltip: '清空',
              color: Colors.white70,
              iconSize: 18,
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () => ref.read(appLogProvider.notifier).clear(),
            ),
            IconButton(
              tooltip: '关闭',
              color: Colors.white70,
              iconSize: 18,
              icon: const Icon(Icons.close),
              onPressed: () =>
                  ref.read(consolePanelVisibleProvider.notifier).state = false,
            ),
          ]),
        ),
        const Divider(height: 1, color: Colors.white24),
        Expanded(
          child: lines.isEmpty
              ? const Center(
                  child: Text('暂无日志',
                      style: TextStyle(color: Colors.white38)))
              : SelectionArea(
                  child: ListView.builder(
                    // Reversed so the view stays pinned to the newest line.
                    reverse: true,
                    padding: const EdgeInsets.all(8),
                    itemCount: lines.length,
                    itemBuilder: (_, i) => Text(
                      lines[lines.length - 1 - i],
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontFamily: 'Menlo',
                        fontFamilyFallback: ['Consolas', 'monospace'],
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
        ),
      ]),
    );
  }
}
