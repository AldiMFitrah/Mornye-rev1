import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye/controllers/confirm_and_delete_tracks.dart'
    show trackDeletionResultMessage;
import 'package:mornye/l10n/l10n.dart';
import 'package:mornye/providers/deleted_library_files.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/providers/song_leftovers_provider.dart';
import 'package:mornye/services/downloaded_embedded_cover_resolver.dart';
import 'package:mornye/services/media_kind.dart';
import 'package:mornye/utils/file_access.dart';
import 'package:mornye/widgets/app_snack_bar.dart';
import 'package:path/path.dart' as p;

/// Returns the deletable local file path or Android SAF content URI for
/// [item], or null for streams, network tracks, CUE virtual tracks, non-song
/// media, or missing local files.
String? deletablePlayingSongSource(MediaItem item) {
  if (!mediaKindOf(item).isSong) return null;
  final raw = item.extras?['source']?.toString() ?? '';
  final trimmed = raw.startsWith('EXISTS:') ? raw.substring(7).trim() : raw.trim();
  if (trimmed.isEmpty ||
      trimmed.startsWith('network://') ||
      trimmed.startsWith('http://') ||
      trimmed.startsWith('https://') ||
      isCueVirtualPath(trimmed)) {
    return null;
  }
  if (isContentUri(trimmed)) {
    return trimmed;
  }
  final path = DownloadedEmbeddedCoverResolver.cleanFilePath(trimmed);
  if (path.isEmpty || !p.isAbsolute(path) || isCueVirtualPath(path)) {
    return null;
  }
  return File(path).existsSync() ? path : null;
}

/// Immediately moves playback off [item], deletes its audio file at [source]
/// (along with sidecar lyrics/empty folders via [songLeftoversProvider]),
/// removes it from the Library and play queue, and reports the result.
Future<bool> deletePlayingSongImmediately(
  BuildContext context,
  MediaItem item,
  String source,
) async {
  final l10n = context.l10n;
  final container = ProviderScope.containerOf(context, listen: false);
  await _leavePlayingSong(container, item);
  final deleted = await container.read(songLeftoversProvider).delete(source);
  if (deleted) {
    await removeDeletedLibraryFileEntries(container, {source});
    _dropSongFromQueue(container, item);
  }
  if (context.mounted) {
    showAppSnackBar(
      context,
      content: Text(
        trackDeletionResultMessage(l10n, deleted: deleted ? 1 : 0, requested: 1),
      ),
    );
  }
  return deleted;
}

Future<void> _leavePlayingSong(ProviderContainer container, MediaItem item) async {
  if (container.read(currentMediaItemProvider).value?.id != item.id) return;
  final player = container.read(musicPlayerControllerProvider);
  final queue = container.read(playQueueProvider).value ?? const <MediaItem>[];
  final hasNext = container.read(currentQueueIndexProvider) + 1 < queue.length;
  await (hasNext ? player.next() : player.endPlayback());
}

void _dropSongFromQueue(ProviderContainer container, MediaItem item) {
  final source = item.extras?['source']?.toString();
  if (source == null || source.isEmpty) return;
  final queue = container.read(playQueueProvider).value ?? const <MediaItem>[];
  final gone = [
    for (final entry in queue)
      if (entry.extras?['source']?.toString() == source) entry,
  ];
  if (gone.isEmpty) return;
  container.read(musicPlayerControllerProvider).removeQueuedItems(gone);
}

/// Soft red trash button shown next to the song title & artist when the user
/// enables delete mode from the Now Playing 3-dots menu.
class PlayerDeleteButton extends ConsumerStatefulWidget {
  const PlayerDeleteButton({
    super.key,
    required this.mediaItem,
    this.compact = false,
  });

  final MediaItem mediaItem;
  final bool compact;

  @override
  ConsumerState<PlayerDeleteButton> createState() => _PlayerDeleteButtonState();
}

class _PlayerDeleteButtonState extends ConsumerState<PlayerDeleteButton> {
  bool _deleting = false;

  Future<void> _handleDelete(String source) async {
    if (_deleting) return;
    setState(() => _deleting = true);
    try {
      await deletePlayingSongImmediately(context, widget.mediaItem, source);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showDelete = ref.watch(
      settingsProvider.select((s) => s.playerShowDelete),
    );
    if (!showDelete) return const SizedBox.shrink();
    final source = deletablePlayingSongSource(widget.mediaItem);
    if (source == null) return const SizedBox.shrink();

    final colorScheme = Theme.of(context).colorScheme;
    final buttonSize = widget.compact ? 40.0 : 44.0;
    final iconSize = widget.compact ? 20.0 : 22.0;

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 12),
      child: Tooltip(
        message: context.l10n.nowPlayingDeleteSongTooltip,
        child: Material(
          color: colorScheme.errorContainer.withValues(alpha: 0.72),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _deleting ? null : () => _handleDelete(source),
            child: SizedBox.square(
              dimension: buttonSize,
              child: Center(
                child: _deleting
                    ? SizedBox.square(
                        dimension: iconSize - 4,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.onErrorContainer,
                        ),
                      )
                    : Icon(
                        Icons.delete_outline,
                        size: iconSize,
                        color: colorScheme.onErrorContainer,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
