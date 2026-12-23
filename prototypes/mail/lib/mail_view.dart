// SPDX-License-Identifier: AGPL-3.0-or-later
/// Shows a [RenderedMail] with ordinary widgets. Nothing here can load anything.
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'blocks.dart';
import 'lines.dart';

class MailView extends StatelessWidget {
  const MailView(this.mail, {super.key, this.controller, this.onLink});
  final RenderedMail mail;
  final ScrollController? controller;
  final void Function(Link)? onLink;

  @override
  Widget build(BuildContext context) => ListView.builder(
        controller: controller,
        itemCount: mail.lines.length,
        itemBuilder: (context, i) => _LineView(mail.lines[i], onLink),
      );
}

class _LineView extends StatelessWidget {
  const _LineView(this.line, this.onLink);
  final Line line;
  final void Function(Link)? onLink;

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).dividerColor;
    Widget child = _BlockView(line.block, onLink);
    if (line.indent > 0) {
      child = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 24.0 * line.indent.clamp(0, 6), child: Text('${line.marker ?? ''} ', textAlign: TextAlign.end)),
        Expanded(child: child),
      ]);
    }
    for (var i = 0; i < line.quotes.clamp(0, 6); i++) {
      child = Container(
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: divider, width: 2))),
        child: child,
      );
    }
    return Padding(padding: EdgeInsets.only(top: line.continues ? 0 : 10), child: child);
  }
}

class _BlockView extends StatelessWidget {
  const _BlockView(this.block, this.onLink);
  final Block block;
  final void Function(Link)? onLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    switch (block) {
      case TextBlock(:final spans, :final heading):
        final base = switch (heading) {
          0 => theme.textTheme.bodyMedium,
          1 => theme.textTheme.headlineSmall,
          2 => theme.textTheme.titleLarge,
          _ => theme.textTheme.titleMedium,
        };
        return Text.rich(TextSpan(style: base, children: [
          for (final span in spans)
            // Links have no recognizer here; the real component handles focus and keyboard.
            TextSpan(
              text: span.text,
              style: TextStyle(
                fontWeight: span.bold ? FontWeight.bold : null,
                fontStyle: span.italic ? FontStyle.italic : null,
                fontFamily: span.code ? 'Menlo' : null,
                color: span.link == null ? null : theme.colorScheme.primary,
                decoration: TextDecoration.combine([
                  if (span.link != null) TextDecoration.underline,
                  if (span.strike) TextDecoration.lineThrough,
                ]),
              ),
            ),
        ]));
      case ImageBlock(:final bytes?, :final alt):
        return Align(alignment: Alignment.centerLeft, child: SafeImage(bytes, alt: alt));
      case ImageBlock(:final alt, :final remote):
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: theme.dividerColor)),
          child: Text(remote == null ? alt : 'Picture not loaded: ${alt.isEmpty ? remote.host : alt}'),
        );
      case RuleBlock():
        return const Divider();
      case TableBlock(:final rows):
        return Column(children: [
          for (final row in rows)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final cell in row)
                Expanded(
                  flex: cell.columns,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.dividerColor))),
                    child: _blocks(cell.children),
                  ),
                ),
            ]),
        ]);
      case QuoteBlock(:final children):
        return _blocks(children);
      case ListBlock(:final items):
        return _blocks([for (final item in items) ...item]);
    }
  }

  Widget _blocks(List<Block> blocks) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final b in blocks) _BlockView(b, onLink)]);
}

/// Reads the size of a picture before decoding it and decodes no more than fits the screen.
class SafeImage extends StatefulWidget {
  const SafeImage(this.bytes, {super.key, this.alt = ''});
  final Uint8List bytes;
  final String alt;
  static const maxPixels = 50000000;

  @override
  State<SafeImage> createState() => _SafeImageState();
}

class _SafeImageState extends State<SafeImage> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  Future<void> _decode() async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(widget.bytes);
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width * descriptor.height > SafeImage.maxPixels) return;
      final codec = await descriptor.instantiateCodec(targetWidth: descriptor.width.clamp(1, 1200));
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      descriptor.dispose();
      if (!mounted) return image.dispose();
      setState(() => _image = image);
    } on Exception {
      // A broken picture stays a placeholder.
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _image == null ? Text(widget.alt) : RawImage(image: _image);
}
