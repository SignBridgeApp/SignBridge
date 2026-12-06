import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'main.dart' show themeMode;
import 'signwriting.dart';
import 'theme.dart';
import 'translation.dart';

/// Language, appearance and the optional SignWriting download, in an iOS-style grouped sheet.
class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key, required this.language, required this.onLanguage, required this.signWriting});

  final SpokenLanguage language;
  final ValueChanged<SpokenLanguage> onLanguage;
  final SignWritingManager signWriting;

  static Future<void> show(
    BuildContext context, {
    required SpokenLanguage language,
    required ValueChanged<SpokenLanguage> onLanguage,
    required SignWritingManager signWriting,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Palette.of(context).background,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
      builder: (_) => SettingsSheet(language: language, onLanguage: onLanguage, signWriting: signWriting),
    );
  }

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late SpokenLanguage _language = widget.language;

  Future<void> _pickLanguage() async {
    HapticFeedback.selectionClick();
    final picked = await showCupertinoModalPopup<SpokenLanguage>(
      context: context,
      builder: (c) => CupertinoActionSheet(
        title: const Text('Spoken language'),
        message: const Text('What you say or type is translated on your device.'),
        actions: [
          for (final l in languages)
            CupertinoActionSheetAction(
              isDefaultAction: l == _language,
              onPressed: () => Navigator.pop(c, l),
              child: Text(l.name),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
      ),
    );
    if (picked != null && picked != _language) {
      setState(() => _language = picked);
      widget.onLanguage(picked);
    }
  }

  Future<void> _confirmRemove() async {
    final yes = await showCupertinoDialog<bool>(
      context: context,
      builder: (c) => CupertinoAlertDialog(
        title: const Text('Delete SignWriting?'),
        content: Text('This frees ${widget.signWriting.sizeLabel}. You can download it again later.'),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          CupertinoDialogAction(isDestructiveAction: true, onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes == true) widget.signWriting.remove();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 5,
                decoration: BoxDecoration(color: p.tertiary, borderRadius: BorderRadius.circular(3)),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Text('Settings', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: p.label)),
                const Spacer(),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: () => Navigator.pop(context),
                  child: Text('Done', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.accent)),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _Group(children: [
              _Row(
                icon: CupertinoIcons.globe,
                title: 'Spoken language',
                onTap: _pickLanguage,
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(_language.name, style: TextStyle(fontSize: 17, color: p.secondary)),
                  const SizedBox(width: 6),
                  Icon(CupertinoIcons.chevron_right, size: 14, color: p.tertiary),
                ]),
              ),
            ]),
            const _Caption('Speech and text in this language are translated to English on your device, then signed.'),
            const SizedBox(height: 20),
            _Group(children: [
              ValueListenableBuilder<ThemeMode>(
                valueListenable: themeMode,
                builder: (context, mode, _) => Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<ThemeMode>(
                      groupValue: mode,
                      onValueChanged: (m) {
                        if (m != null) {
                          HapticFeedback.selectionClick();
                          themeMode.value = m;
                        }
                      },
                      children: {
                        for (final (m, label) in [(ThemeMode.system, 'Auto'), (ThemeMode.light, 'Light'), (ThemeMode.dark, 'Dark')])
                          m: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(label, style: TextStyle(fontSize: 15, color: p.label)),
                          ),
                      },
                    ),
                  ),
                ),
              ),
            ]),
            const _Caption('Appearance'),
            const SizedBox(height: 20),
            ListenableBuilder(
              listenable: widget.signWriting,
              builder: (context, _) => _signWritingGroup(p),
            ),
          ],
        ),
      ),
    );
  }

  Widget _signWritingGroup(Palette p) {
    final sw = widget.signWriting;
    final Widget row;
    switch (sw.status) {
      case SignWritingStatus.notInstalled:
        row = _Row(
          icon: CupertinoIcons.arrow_down_circle,
          title: 'Download SignWriting',
          onTap: sw.download,
          trailing: Text(sw.sizeLabel, style: TextStyle(fontSize: 17, color: p.accent)),
        );
      case SignWritingStatus.downloading:
        row = Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Downloading ${(sw.progress * 100).round()}%', style: TextStyle(fontSize: 17, color: p.label)),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: sw.progress,
                    minHeight: 4,
                    backgroundColor: p.fill,
                    valueColor: AlwaysStoppedAnimation(p.accent),
                  ),
                ),
              ]),
            ),
            CupertinoButton(
              onPressed: sw.cancelDownload,
              child: Text('Cancel', style: TextStyle(fontSize: 17, color: p.accent)),
            ),
          ]),
        );
      case SignWritingStatus.installed:
        row = _Row(
          icon: CupertinoIcons.hand_raised,
          title: 'Show SignWriting',
          trailing: CupertinoSwitch(value: sw.enabled, onChanged: (v) => sw.setEnabled(v)),
        );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Group(children: [
        row,
        if (sw.status == SignWritingStatus.installed)
          _Row(
            icon: CupertinoIcons.trash,
            title: 'Delete download',
            destructive: true,
            onTap: _confirmRemove,
            trailing: Text(sw.sizeLabel, style: TextStyle(fontSize: 17, color: p.secondary)),
          ),
      ]),
      if (sw.error != null) _Caption(sw.error!, color: p.red) else _Caption(_swCaption(sw)),
    ]);
  }

  String _swCaption(SignWritingManager sw) => sw.status == SignWritingStatus.installed
      ? 'Writes each sentence in SignWriting under the signer. Runs on your device.'
      : 'Optional. Writes each sentence in SignWriting under the signer. One-time ${sw.sizeLabel} download; it then works offline.';
}

class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 0.5, thickness: 0.5, indent: 52, color: p.tertiary),
          children[i],
        ],
      ]),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.trailing, this.onTap, this.destructive = false});

  final IconData icon;
  final String title;
  final Widget trailing;
  final VoidCallback? onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final color = destructive ? p.red : p.label;
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(children: [
          Icon(icon, size: 22, color: destructive ? p.red : p.accent),
          const SizedBox(width: 14),
          Expanded(child: Text(title, style: TextStyle(fontSize: 17, color: color))),
          trailing,
        ]),
      ),
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text, {this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Text(text, style: TextStyle(fontSize: 13, color: color ?? p.secondary)),
    );
  }
}
