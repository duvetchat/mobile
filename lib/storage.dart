// Moving files between storages, for the user's Attachments page and a Space's Storage page: what the desktop's
// StorageTransferCard, MoveFilesDialog, BucketFilesDialog and StorageTransferFailures do.
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import 'account.dart' show formatBytes;
import 'data/models.dart';
import 'data/repository.dart' show ChatRepository;
import 'data/scope.dart';
import 'space_admin.dart' show AdminPanel, adminToast;
import 'theme.dart';
import 'widgets/chrome.dart';
import 'widgets/glass.dart';
import 'widgets/rows.dart';
import 'l10n/l10n.dart';

/// How a transfer's sentences name one of its storages: the default storage in their own words (`default`), a bucket
/// by its name (`named`), or another bucket, whose name isn't known (`other`).
({String to, String name}) _storageCase(String? bucketId, String? Function(String bucketId) nameOf) {
  if (bucketId == null) return (to: 'default', name: '');
  final name = nameOf(bucketId);
  return name == null ? (to: 'other', name: '') : (to: 'named', name: name);
}

BoxDecoration _card(BuildContext context) => BoxDecoration(
  color: context.theme.colors.card,
  borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
  boxShadow: context.duvet.shadowRaised,
);

/// A transfer under way: where its files go, how far it is, and Cancel.
class TransferCard extends StatefulWidget {
  final StorageTransfer transfer;

  /// A bucket's name, when it's known.
  final String? Function(String bucketId) bucketName;

  /// Who started it, when that's someone else.
  final String? startedBy;
  const TransferCard({required this.transfer, required this.bucketName, this.startedBy, super.key});

  @override
  State<TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends State<TransferCard> {
  // The transfer whose Cancel was pressed: it stops after the file it's on, and says so until then.
  String? _cancelled;

  Future<void> _cancel() async {
    final transfer = widget.transfer;
    setState(() => _cancelled = transfer.id);
    try {
      await context.repository.cancelTransfer(transfer);
    } catch (e) {
      if (!mounted) return;
      setState(() => _cancelled = null);
      adminToast(context, e is ActionFailed ? e.message : context.l10n.storageTransferCancelFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final l10n = context.l10n;
    final t = widget.transfer;
    final to = _storageCase(t.targetBucketId, widget.bucketName);
    final from = _storageCase(t.sourceBucketId, widget.bucketName);
    final heading = t.status == TransferStatus.queued
        ? l10n.storageTransferWaiting(to.to, to.name)
        : l10n.storageTransferMoving(to.to, to.name);
    final progress = l10n.storageTransferProgress(t.filesDone, t.totalFiles, t.percent);
    final bytes = [
      l10n.storageTransferBytes(from.to, from.name, formatBytes(t.movedBytes), formatBytes(t.totalBytes)),
      if (widget.startedBy case final name?) l10n.storageTransferStartedBy(name),
    ].join(' · ');
    final cancelling = _cancelled == t.id;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
      decoration: _card(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            container: true,
            label: '$heading, $progress. $bytes',
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.secondary,
                    borderRadius: BorderRadius.circular(DuvetTokens.radiusField),
                  ),
                  child: Icon(FLucideIcons.arrowRightLeft, size: 20, color: colors.foreground),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(heading, style: DuvetType.rowTitle.copyWith(color: colors.foreground)),
                      const SizedBox(height: 2),
                      Text(progress, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
                      Text(bytes, style: DuvetType.caption.copyWith(color: colors.mutedForeground)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Container(
              height: 8,
              decoration: BoxDecoration(
                color: colors.secondary,
                borderRadius: BorderRadius.circular(DuvetTokens.radiusChip),
              ),
              clipBehavior: Clip.antiAlias,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: t.percent / 100,
                child: Container(color: colors.foreground),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextAction(
              label: cancelling ? l10n.storageTransferCancelling : l10n.commonCancel,
              onPressed: cancelling ? null : _cancel,
            ),
          ),
        ],
      ),
    );
  }
}

/// What became of a transfer that ended: the desktop's end notice (transferEndNotice).
String _endText(AppLocalizations l10n, StorageTransfer t, String? Function(String bucketId) bucketName) {
  final to = _storageCase(t.targetBucketId, bucketName);
  return switch (t.status) {
    TransferStatus.done when t.failedFiles == 0 && t.skippedFiles == 0 => l10n.storageTransferDone(
      to.to,
      to.name,
      t.movedFiles,
    ),
    TransferStatus.done => l10n.storageTransferDonePartly(to.to, to.name, t.movedFiles, t.totalFiles),
    TransferStatus.failed => switch (t.error) {
      final reason? => l10n.storageTransferFailedReason(to.to, to.name, reason, t.movedFiles, t.totalFiles),
      null => l10n.storageTransferFailed(to.to, to.name, t.movedFiles, t.totalFiles),
    },
    _ => l10n.storageTransferCancelled(to.to, to.name, t.movedFiles, t.totalFiles),
  };
}

/// A transfer that ended while the page watched it, until it's dismissed: what moved, what stayed, and the files that
/// didn't move.
class TransferEndCard extends StatelessWidget {
  final StorageTransfer transfer;
  final String? Function(String bucketId) bucketName;
  final VoidCallback onDismiss;
  const TransferEndCard({required this.transfer, required this.bucketName, required this.onDismiss, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final l10n = context.l10n;
    final t = transfer;
    final left = [
      if (t.failedFiles > 0) l10n.storageTransferFailedCount(t.failedFiles),
      if (t.skippedFiles > 0) l10n.storageTransferSkippedCount(t.skippedFiles),
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
      decoration: _card(context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Said as it shows: the transfer ended while the page was open.
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      [_endText(l10n, t, bucketName), if (left.isNotEmpty) left].join('\n'),
                      style: DuvetType.snippet.copyWith(color: colors.foreground),
                    ),
                  ),
                  if (t.failedFiles > 0)
                    Transform.translate(
                      offset: const Offset(-8, 0),
                      child: TextAction(
                        label: l10n.storageTransferShowFailed,
                        onPressed: () => showTransferFailures(context, t),
                      ),
                    )
                  else
                    const SizedBox(height: 8),
                ],
              ),
            ),
          ),
          IconAction(
            icon: FLucideIcons.x,
            label: l10n.commonDismiss,
            color: colors.mutedForeground,
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

/// The files a transfer didn't move, a page at a time, each with why.
Future<void> showTransferFailures(BuildContext context, StorageTransfer transfer) {
  final repository = context.repository;
  return showGlassSheet<void>(
    context,
    label: context.l10n.storageTransferFailuresTitle,
    builder: (context, scroll) => _Failures(repository: repository, transfer: transfer, scroll: scroll),
  );
}

class _Failures extends StatefulWidget {
  final ChatRepository repository;
  final StorageTransfer transfer;
  final ScrollController scroll;
  const _Failures({required this.repository, required this.transfer, required this.scroll});

  @override
  State<_Failures> createState() => _FailuresState();
}

class _FailuresState extends State<_Failures> {
  final _files = <TransferFile>[];
  bool _loading = true;
  bool _more = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _page();
  }

  Future<void> _page() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.repository.failedTransferFiles(
        widget.transfer,
        after: _files.isEmpty ? null : _files.last.id,
      );
      if (!mounted) return;
      setState(() {
        _files.addAll(page);
        _more = page.length == failedFilesPage;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final l10n = context.l10n;
    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Semantics(
          header: true,
          child: Text(l10n.storageTransferFailuresTitle, style: DuvetType.title.copyWith(color: colors.foreground)),
        ),
        const SizedBox(height: 4),
        // In the ink: secondary text over the glass is too faint where busy rows show through it.
        Text(
          l10n.storageTransferFailuresStay(widget.transfer.failedFiles),
          style: DuvetType.snippet.copyWith(color: colors.foreground),
        ),
        const SizedBox(height: 16),
        if (_files.isNotEmpty)
          // On a panel: what's under the glass doesn't show through each file's line of why.
          AdminPanel(
            children: [
              for (final f in _files)
                Semantics(
                  container: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(f.name, style: DuvetType.rowTitle.copyWith(fontSize: 15, color: colors.foreground)),
                              Text(
                                [formatBytes(f.size), ?f.error].join(' · '),
                                style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        if (_loading)
          ListNote(l10n.storageFilesLoading)
        else if (_failed)
          ListNote(l10n.storageTransferFailuresLoadFailed)
        else if (_files.isEmpty)
          ListNote(l10n.storageTransferFailuresEmpty),
        if (!_loading && (_failed || _more)) ...[
          const SizedBox(height: 8),
          DuvetButton(label: l10n.storageLoadMore, expand: true, onPressed: _page),
        ],
      ],
    );
  }
}

/// Which storage's files a list shows: every storage's (null), or one's, of [choices].
class StorageLocations extends StatelessWidget {
  final List<StorageChoice> choices;
  final String? selected;
  final ValueChanged<String?> onSelected;

  /// Around the chips, which scroll to the screen's edge on a page whose list has none.
  final EdgeInsetsGeometry padding;
  const StorageLocations({
    required this.choices,
    required this.selected,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    super.key,
  });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: padding,
    child: Row(
      children: [
        DuvetChip(label: context.l10n.storageAllFiles, selected: selected == null, onTap: () => onSelected(null)),
        for (final c in choices) ...[
          const SizedBox(width: 8),
          DuvetChip(label: c.name, selected: selected == c.id, onTap: () => onSelected(c.id)),
        ],
      ],
    ),
  );
}

/// The files picked to move: how many and what they take, Clear, and Move to…, which [note] says why it's off.
class PickBar extends StatelessWidget {
  final int count;
  final int bytes;
  final VoidCallback onClear;
  final VoidCallback? onMove;
  final String? note;
  const PickBar({
    required this.count,
    required this.bytes,
    required this.onClear,
    required this.onMove,
    this.note,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final l10n = context.l10n;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 16),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(DuvetTokens.radiusCard),
        boxShadow: context.duvet.shadowFloat,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    note ?? '${l10n.storagePicked(count)} · ${formatBytes(bytes)}',
                    style: DuvetType.snippet.copyWith(color: note == null ? colors.foreground : colors.mutedForeground),
                  ),
                ),
              ),
              TextAction(label: l10n.commonClear, onPressed: onClear),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: DuvetButton(
              label: l10n.storageMoveTo,
              icon: FLucideIcons.arrowRightLeft,
              variant: ButtonVariant.primary,
              expand: true,
              onPressed: onMove,
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks where [files] go from [source], one of [choices], then starts moving them as [pick] takes them; true once
/// they're on their way. With [spaceId] they're that Space's, whose storages are its buckets.
Future<bool> showMoveSheet(
  BuildContext context, {
  String? spaceId,
  required List<StorageChoice> choices,
  required String source,
  required List<MyFile> files,
  required Pick pick,
}) async =>
    await showGlassDialogSheet<bool>(
      context,
      label: context.l10n.storageMoveCount(files.length),
      builder: (context) => _MoveSheet(spaceId: spaceId, choices: choices, source: source, files: files, pick: pick),
    ) ==
    true;

class _MoveSheet extends StatefulWidget {
  final String? spaceId;
  final List<StorageChoice> choices;
  final String source;
  final List<MyFile> files;
  final Pick pick;
  const _MoveSheet({
    required this.spaceId,
    required this.choices,
    required this.source,
    required this.files,
    required this.pick,
  });

  @override
  State<_MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends State<_MoveSheet> {
  late final StorageChoice? _source = widget.choices.where((c) => c.id == widget.source).firstOrNull;
  late final List<StorageChoice> _targets = [
    for (final c in widget.choices)
      if (c.id != widget.source) c,
  ];

  // The storage that keeps the uploads, when it isn't the source; else the first other one.
  late String? _target = (_targets.where((c) => c.active).firstOrNull ?? _targets.firstOrNull)?.id;
  bool _keepSource = false;

  // On when every file of the source moves, which leaves it empty.
  late bool _makeActive = widget.pick.ids == null && widget.pick.kinds == null;
  bool _starting = false;
  String? _error;

  StorageChoice? get _targetChoice => _targets.where((c) => c.id == _target).firstOrNull;

  Future<void> _start() async {
    final target = _targetChoice!;
    final repository = context.repository;
    final l10n = context.l10n;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      await repository.startTransfer(
        spaceId: widget.spaceId,
        source: widget.source,
        target: target.id,
        ids: widget.pick.ids,
        kinds: widget.pick.kinds,
        keepSource: (_source?.isBucket ?? false) && _keepSource,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = switch (e) {
          NotEnoughRoom(:final reason, :final missingBytes) => l10n.storageMoveMoreNeeded(
            reason,
            formatBytes(missingBytes),
          ),
          ActionFailed(:final message) => message,
          _ => l10n.storageMoveStartFailed,
        };
      });
      return;
    }
    // Moving changes nothing of where the uploads go: the switch does, now that the files are on their way.
    if (_makeActive && !target.active) {
      try {
        await _activate(repository, target);
      } catch (e) {
        if (mounted) {
          adminToast(
            context,
            l10n.storageMoveActivateFailed(
              target.isBucket ? 'other' : 'default',
              target.name,
              e is ActionFailed ? e.message : l10n.bucketChangeFailed,
            ),
          );
        }
      }
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  // Makes [target] the storage that keeps the uploads: activates a bucket, or, for the user's default storage, turns
  // their active bucket off.
  Future<void> _activate(ChatRepository repository, StorageChoice target) async {
    if (widget.spaceId case final spaceId?) return repository.setSpaceBucketActive(spaceId, target.id, true);
    if (target.isBucket) return repository.setMyBucketActive(target.id, true);
    if (widget.choices.where((c) => c.isBucket && c.active).firstOrNull case final active?) {
      await repository.setMyBucketActive(active.id, false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final l10n = context.l10n;
    final source = _source;
    final target = _targetChoice;
    final total = widget.files.fold(0, (sum, f) => sum + f.sizeBytes);
    final room = target == null ? null : targetRoom(target, widget.files);
    // In the ink: secondary text over the glass is too faint where busy rows show through it.
    final caption = DuvetType.caption.copyWith(color: colors.foreground);
    final canStart = !_starting && room != null && room.files > 0 && room.fits;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.storageMoveCount(widget.files.length),
              style: DuvetType.title.copyWith(color: colors.foreground),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.storageMoveFrom(
              (source?.isBucket ?? true) ? 'other' : 'default',
              source?.name ?? '',
              formatBytes(total),
            ),
            style: DuvetType.snippet.copyWith(color: colors.foreground),
          ),
          if (_targets.isEmpty) ...[
            const SizedBox(height: 16),
            Text(l10n.storageMoveNoTarget, style: DuvetType.snippet.copyWith(color: colors.foreground)),
          ] else ...[
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 4),
              child: OverlineText(l10n.storageMoveTarget, style: DuvetType.overline.copyWith(color: colors.foreground)),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final c in _targets)
                  DuvetChip(
                    label: c.active ? l10n.storageMoveTargetActive(c.name) : c.name,
                    selected: c.id == _target,
                    onTap: _starting ? () {} : () => setState(() => _target = c.id),
                  ),
              ],
            ),
            if (target != null && room != null) ...[
              const SizedBox(height: 4),
              _Said(
                warning: room.files == 0 || !room.fits,
                style: caption,
                text: switch (room) {
                  (files: 0, :final skipped, bytes: _, free: _, fits: _) when skipped > 0 => l10n.storageMoveNoneFit(
                    target.isBucket ? 'other' : 'default',
                    target.name,
                    formatBytes(target.fileLimit ?? 0),
                  ),
                  (free: null, :final bytes, files: _, skipped: _, fits: _) => l10n.storageMoveSizeNoLimit(
                    formatBytes(bytes),
                  ),
                  (fits: true, :final bytes, :final free?, files: _, skipped: _) => l10n.storageMoveSizeFree(
                    formatBytes(bytes),
                    formatBytes(free),
                  ),
                  (:final bytes, :final free, files: _, skipped: _, fits: _) => l10n.storageMoveSizeTooBig(
                    formatBytes(bytes),
                    formatBytes(free ?? 0),
                  ),
                },
              ),
              if (room.skipped > 0 && room.files > 0) ...[
                const SizedBox(height: 4),
                Text(l10n.storageMoveSkipped(room.skipped, formatBytes(target.fileLimit ?? 0)), style: caption),
              ],
            ],
            if ((source?.isBucket ?? false) || (target != null && !target.active)) ...[
              const SizedBox(height: 16),
              AdminPanel(
                children: [
                  if (source case final source? when source.isBucket)
                    SettingToggle(
                      label: l10n.storageMoveKeepOriginals(source.name),
                      detail: l10n.storageMoveKeepOriginalsNote,
                      value: _keepSource,
                      onChanged: (on) => setState(() => _keepSource = on),
                    ),
                  if (target != null && !target.active)
                    SettingToggle(
                      label: l10n.storageMoveMakeActive(target.isBucket ? 'other' : 'default', target.name),
                      detail: l10n.storageMoveMakeActiveNote,
                      value: _makeActive,
                      onChanged: (on) => setState(() => _makeActive = on),
                    ),
                ],
              ),
            ],
            if (source case final source? when source.isBucket) ...[
              const SizedBox(height: 12),
              Text(l10n.storageMoveEgressNote(source.name), style: caption),
            ],
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            _Said(
              warning: true,
              style: DuvetType.snippet.copyWith(color: colors.foreground),
              text: error,
            ),
          ],
          const SizedBox(height: 24),
          if (_targets.isNotEmpty) ...[
            DuvetButton(
              label: l10n.storageMoveCount(room?.files ?? 0),
              variant: ButtonVariant.primary,
              expand: true,
              busy: _starting,
              onPressed: canStart ? _start : null,
            ),
            const SizedBox(height: 12),
          ],
          DuvetButton(
            label: l10n.commonCancel,
            expand: true,
            onPressed: _starting ? null : () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}

/// What became of a bucket whose deletion was refused for its files.
enum BucketFilesChoice { move, deleted }

/// A bucket's deletion refused for its [files]: they move to another storage first, or go with it through
/// [deleteWithFiles], which the sheet waits for, saying why it failed. Null when it's closed. A Space's ([inSpace])
/// loses the emojis and stickers made from them too.
Future<BucketFilesChoice?> showBucketFilesSheet(
  BuildContext context, {
  required String bucket,
  required int files,
  required Future<void> Function() deleteWithFiles,
  bool inSpace = false,
}) => showGlassDialogSheet<BucketFilesChoice>(
  context,
  label: context.l10n.storageBucketFilesTitle(files),
  builder: (context) =>
      _BucketFilesSheet(bucket: bucket, files: files, inSpace: inSpace, deleteWithFiles: deleteWithFiles),
);

class _BucketFilesSheet extends StatefulWidget {
  final String bucket;
  final int files;
  final bool inSpace;
  final Future<void> Function() deleteWithFiles;
  const _BucketFilesSheet({
    required this.bucket,
    required this.files,
    required this.inSpace,
    required this.deleteWithFiles,
  });

  @override
  State<_BucketFilesSheet> createState() => _BucketFilesSheetState();
}

class _BucketFilesSheetState extends State<_BucketFilesSheet> {
  bool _deleting = false;
  String? _error;

  Future<void> _delete() async {
    final failed = context.l10n.bucketDeleteFailed;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      // The API answers once each file is deleted, however long their number takes.
      await widget.deleteWithFiles();
    } catch (e) {
      if (mounted) {
        setState(() {
          _deleting = false;
          _error = e is ActionFailed ? e.message : failed;
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(BucketFilesChoice.deleted);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final l10n = context.l10n;
    return PopScope(
      canPop: !_deleting,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.storageBucketFilesTitle(widget.files), style: DuvetType.title.copyWith(color: colors.foreground)),
            const SizedBox(height: 12),
            Text(
              widget.inSpace
                  ? l10n.storageBucketFilesBodySpace(widget.files, widget.bucket)
                  : l10n.storageBucketFilesBody(widget.files, widget.bucket),
              // In the ink: secondary text over the glass is too faint where busy rows show through it.
              style: DuvetType.snippet.copyWith(color: colors.foreground),
            ),
            if (_error case final error?) ...[
              const SizedBox(height: 12),
              _Said(
                warning: true,
                style: DuvetType.snippet.copyWith(color: colors.foreground),
                text: error,
              ),
            ],
            const SizedBox(height: 24),
            DuvetButton(
              label: l10n.storageBucketFilesMove,
              variant: ButtonVariant.primary,
              expand: true,
              onPressed: _deleting ? null : () => Navigator.of(context).pop(BucketFilesChoice.move),
            ),
            const SizedBox(height: 12),
            DuvetButton(
              label: l10n.storageBucketFilesDelete,
              variant: ButtonVariant.destructive,
              expand: true,
              busy: _deleting,
              onPressed: _delete,
            ),
            const SizedBox(height: 12),
            DuvetButton(
              label: l10n.commonCancel,
              expand: true,
              onPressed: _deleting ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

/// A line screen readers say as it changes; a [warning] or a refusal beside a red sign, its text in the ink, as red
/// text over the glass is too faint where busy rows show through it.
class _Said extends StatelessWidget {
  final String text;
  final TextStyle style;
  final bool warning;
  const _Said({required this.text, required this.style, this.warning = false});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: warning
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 8),
                child: Icon(FLucideIcons.circleAlert, size: 16, color: context.theme.colors.destructive),
              ),
              Expanded(child: Text(text, style: style)),
            ],
          )
        : Text(text, style: style),
  );
}
