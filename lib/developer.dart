import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import 'account.dart' show CropPage, maxDisplayNameLength, pickProfilePicture;
import 'app_commands.dart';
import 'data/links.dart' show botInviteLink;
import 'data/models.dart';
import 'data/scope.dart';
import 'l10n/l10n.dart';
import 'space_admin.dart';
import 'theme.dart';
import 'widgets/avatar.dart';
import 'widgets/chrome.dart';
import 'widgets/glass.dart';
import 'widgets/picture_edit.dart';
import 'widgets/rows.dart';
import 'widgets/sheets.dart' show LoadingSkeleton, placeholderNames, placeholderRows;
import 'widgets/skeleton.dart' show Bone;

// The developer portal, as the desktop's Settings → Developer: teams, their
// members and invites, their applications and the applications' bots. Only a
// team's owner changes anything in it here, as on the desktop, so the rest see
// it read-only.

/// Copies the link that adds the bot to a Space.
void copyBotInvite(BuildContext context, String botUserId) {
  Clipboard.setData(ClipboardData(text: botInviteLink(botUserId)));
  adminToast(context, context.l10n.devInviteLinkCopied);
}

/// The user's teams, and the invites to others waiting on them.
class DeveloperPage extends StatefulWidget {
  const DeveloperPage({super.key});

  @override
  State<DeveloperPage> createState() => _DeveloperPageState();
}

class _DeveloperPageState extends State<DeveloperPage> {
  late Future<List<DevTeam>> _teams;
  StreamSubscription<DevTeam>? _changed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _teams = context.repository.teams();
    // A team handed on, here or elsewhere: its owner as the list says.
    _changed ??= context.repository.teamChanged.listen((_) {
      if (mounted) _reload();
    });
  }

  @override
  void dispose() {
    _changed?.cancel();
    super.dispose();
  }

  void _reload() => setState(() {
    _teams = context.repository.teams();
  });

  Future<void> _open(DevTeam team) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TeamPage(team: team)));
    if (mounted) _reload();
  }

  Future<void> _new() async {
    final got = await askName<void>(context, title: context.l10n.devNewTeam, action: context.l10n.commonCreate);
    if (got == null || !mounted) return;
    final repository = context.repository;
    try {
      final team = await repository.createTeam(got.$1);
      if (mounted) await _open(team);
    } catch (e) {
      if (mounted) adminToast(context, e is ActionFailed ? e.message : context.l10n.devTeamCreateFailed);
    }
  }

  Future<void> _answer(TeamInvite invite, {required bool accept}) async {
    final repository = context.repository;
    final done = await adminTry(
      context,
      accept ? context.l10n.devTeamJoinFailed(invite.teamName) : context.l10n.devInviteDeclineFailed,
      () => accept ? repository.acceptTeamInvite(invite.id) : repository.declineTeamInvite(invite.id),
    );
    if (done && accept && mounted) {
      adminToast(context, context.l10n.devTeamJoined(invite.teamName));
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final repository = context.repository;
    final me = repository.profile.value?.id;
    final colors = context.theme.colors;
    return ListenableBuilder(
      listenable: repository.teamInvites,
      builder: (context, _) => FutureBuilder(
        future: _teams,
        builder: (context, snapshot) {
          final invites = repository.teamInvites.value;
          final teams = snapshot.data;
          return AdminPage(
            title: context.l10n.settingsGroupDeveloper,
            actions: [IconAction(icon: FLucideIcons.plus, label: context.l10n.devNewTeam, onPressed: _new)],
            children: [
              if (invites.isNotEmpty) ...[
                Overline(context.l10n.devTeamInvites),
                AdminPanel(
                  children: [
                    for (final invite in invites)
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
                                    Text(invite.teamName, style: DuvetType.rowTitle.copyWith(color: colors.foreground)),
                                    Text(
                                      context.l10n.settingsTeamInvitedBy(invite.invitedBy),
                                      style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              DuvetButton(
                                label: context.l10n.callDecline,
                                onPressed: () => _answer(invite, accept: false),
                              ),
                              const SizedBox(width: 8),
                              DuvetButton(
                                label: context.l10n.callAccept,
                                variant: ButtonVariant.primary,
                                onPressed: () => _answer(invite, accept: true),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              Overline(context.l10n.settingsTeamsTitle),
              if (snapshot.hasError)
                ListNote(context.l10n.devTeamsLoadFailed)
              else if (teams == null)
                LoadingSkeleton(
                  label: context.l10n.devTeamsLoading,
                  children: [
                    AdminPanel(
                      children: [
                        for (final name in placeholderNames.take(2))
                          GlassRow(icon: FLucideIcons.users, label: name, onPressed: () {}),
                      ],
                    ),
                  ],
                )
              else if (teams.isEmpty)
                ListNote(context.l10n.devTeamsNone)
              else
                AdminPanel(
                  children: [
                    for (final team in teams)
                      GlassRow(
                        icon: FLucideIcons.users,
                        label: team.name,
                        detail: team.ownerId == me ? context.l10n.commonOwner : null,
                        onPressed: () => _open(team),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

/// A team's members and applications; its owner manages both.
class TeamPage extends StatefulWidget {
  final DevTeam team;
  const TeamPage({required this.team, super.key});

  @override
  State<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends State<TeamPage> {
  late DevTeam _team = widget.team;
  late String _name = widget.team.name;
  late Future<(List<Member>, List<DevApp>)> _data;
  StreamSubscription<DevTeam>? _changed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _data = _load();
    // Handed on, here or elsewhere (TEAM_UPDATE): the new owner manages it from then on.
    _changed ??= context.repository.teamChanged.listen((team) {
      if (team.id != _team.id || !mounted) return;
      setState(() {
        _team = team;
        _name = team.name;
      });
    });
  }

  @override
  void dispose() {
    _changed?.cancel();
    super.dispose();
  }

  Future<(List<Member>, List<DevApp>)> _load() {
    final repository = context.repository;
    return (repository.teamMembers(widget.team.id), repository.applications(widget.team.id)).wait;
  }

  void _reload() => setState(() {
    _data = _load();
  });

  bool get _owner => _team.ownerId == context.repository.profile.value?.id;

  Future<void> _options() async {
    final picked = await showGlassSheet<String>(
      context,
      label: _name,
      builder: (context, scroll) => ListView(
        controller: scroll,
        children: [
          SheetTitle(title: _name),
          GlassRow(
            icon: FLucideIcons.pencil,
            label: context.l10n.commonRename,
            onPressed: () => Navigator.of(context).pop('rename'),
          ),
          GlassRow(
            icon: FLucideIcons.trash2,
            label: context.l10n.devDeleteTeam,
            destructive: true,
            onPressed: () => Navigator.of(context).pop('delete'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    final repository = context.repository;
    switch (picked) {
      case 'rename':
        final got = await askName<void>(context, title: context.l10n.commonRenameNamed(_name), initial: _name);
        if (got == null || !mounted) return;
        if (await adminTry(
          context,
          context.l10n.devTeamRenameFailed,
          () => repository.renameTeam(widget.team.id, got.$1),
        )) {
          setState(() => _name = got.$1);
        }
      case 'delete':
        final sure = await confirmDestructive(
          context,
          title: context.l10n.spaceDeleteNamed(_name),
          body: context.l10n.devDeleteTeamBody,
          action: context.l10n.devDeleteTeam,
        );
        if (!sure || !mounted) return;
        if (await adminTry(context, context.l10n.devTeamDeleteFailed, () => repository.deleteTeam(widget.team.id)) &&
            mounted) {
          Navigator.of(context).pop();
        }
    }
  }

  Future<void> _invite() async {
    final got = await askName<void>(
      context,
      title: context.l10n.devInviteToTeam(_name),
      label: context.l10n.authEmailLabel,
      action: context.l10n.commonInvite,
    );
    if (got == null || !mounted) return;
    final repository = context.repository;
    if (await adminTry(context, context.l10n.devInviteFailed, () => repository.inviteToTeam(widget.team.id, got.$1)) &&
        mounted) {
      adminToast(context, context.l10n.settingsTeamInviteSent);
    }
  }

  /// What the owner does with a member: hands the team on to them, or takes them out of it.
  Future<void> _memberOptions(Member m) async {
    final picked = await showGlassSheet<String>(
      context,
      label: m.displayName,
      builder: (context, scroll) => ListView(
        controller: scroll,
        children: [
          SheetTitle(title: m.displayName),
          GlassRow(
            icon: FLucideIcons.crown,
            label: context.l10n.settingsTeamTransfer,
            onPressed: () => Navigator.of(context).pop('transfer'),
          ),
          GlassRow(
            icon: FLucideIcons.userMinus,
            label: context.l10n.devRemoveFromTeam,
            destructive: true,
            onPressed: () => Navigator.of(context).pop('remove'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (picked) {
      case 'transfer':
        await _transfer(m);
      case 'remove':
        await _remove(m);
    }
  }

  Future<void> _transfer(Member m) async {
    final sure = await confirmDestructive(
      context,
      title: context.l10n.devTransferTitle(_name, m.displayName),
      body: context.l10n.devTransferBody,
      action: context.l10n.devTransfer,
    );
    if (!sure || !mounted) return;
    final repository = context.repository;
    if (await adminTry(context, context.l10n.devTransferFailed, () => repository.transferTeam(_team.id, m.userId)) &&
        mounted) {
      adminToast(context, context.l10n.settingsTeamTransferDone(m.displayName, _name));
    }
  }

  Future<void> _remove(Member m) async {
    final sure = await confirmDestructive(
      context,
      title: context.l10n.e2eDeviceRemoveTitle(m.displayName),
      body: context.l10n.devRemoveMemberBody(_name),
      action: context.l10n.commonRemove,
    );
    if (!sure || !mounted) return;
    final repository = context.repository;
    await adminTry(
      context,
      context.l10n.devRemoveMemberFailed,
      () => repository.removeTeamMember(widget.team.id, m.userId),
    );
    if (mounted) _reload();
  }

  Future<void> _newApp() async {
    final got = await askName<void>(context, title: context.l10n.devNewApplication, action: context.l10n.commonCreate);
    if (got == null || !mounted) return;
    final repository = context.repository;
    try {
      final app = await repository.createApplication(widget.team.id, got.$1);
      if (mounted) await _openApp(app);
    } catch (e) {
      if (mounted) adminToast(context, e is ActionFailed ? e.message : context.l10n.devAppCreateFailed);
    }
    if (mounted) _reload();
  }

  Future<void> _openApp(DevApp app) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ApplicationPage(app: app)));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final owner = _owner;
    return FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        final data = snapshot.data;
        return AdminPage(
          title: _name,
          actions: [
            if (owner) IconAction(icon: FLucideIcons.ellipsis, label: context.l10n.devTeamOptions, onPressed: _options),
          ],
          children: [
            if (snapshot.hasError)
              ListNote(context.l10n.devTeamLoadFailed)
            else if (data == null)
              LoadingSkeleton(
                label: context.l10n.devTeamLoading,
                children: [
                  Overline(context.l10n.peopleMembersTitle),
                  AdminPanel(children: placeholderRows(avatar: 40).take(2).toList()),
                ],
              )
            else ...[
              Overline(context.l10n.peopleMembersTitle),
              AdminPanel(
                children: [
                  for (final m in data.$1)
                    ListRow(
                      leading: ExcludeSemantics(
                        child: UserAvatar(name: m.displayName, url: m.avatarUrl, size: 40),
                      ),
                      title: m.displayName,
                      snippet: m.userId == _team.ownerId ? context.l10n.settingsTeamAdmin : '@${m.username}',
                      detail: owner && m.userId != _team.ownerId ? context.l10n.peopleDoubleTapOptions : null,
                      onTap: owner && m.userId != _team.ownerId ? () => _memberOptions(m) : null,
                    ),
                ],
              ),
              // A panel of its own: a GlassRow among ListRows takes the panel's semantics node.
              if (owner) ...[
                const SizedBox(height: 8),
                AdminPanel(
                  children: [
                    GlassRow(icon: FLucideIcons.mail, label: context.l10n.devInviteByEmail, onPressed: _invite),
                  ],
                ),
              ],
              Overline(context.l10n.settingsAppsTitle),
              if (data.$2.isEmpty && !owner)
                ListNote(context.l10n.settingsAppsNone)
              else
                AdminPanel(
                  children: [
                    for (final app in data.$2)
                      owner
                          ? GlassRow(
                              icon: app.botUserId == null ? FLucideIcons.appWindow : FLucideIcons.bot,
                              label: app.name,
                              detail: app.botUserId == null ? null : context.l10n.devBot,
                              onPressed: () => _openApp(app),
                            )
                          // Members can't change it, but may add a private app's bot: its link to copy.
                          : ListRow(
                              title: app.name,
                              snippet: app.description,
                              detail: app.botUserId == null ? null : context.l10n.devCopyBotInviteHint,
                              onTap: switch (app.botUserId) {
                                final id? => () => copyBotInvite(context, id),
                                null => null,
                              },
                            ),
                    if (owner)
                      GlassRow(icon: FLucideIcons.plus, label: context.l10n.devNewApplication, onPressed: _newApp),
                  ],
                ),
            ],
          ],
        );
      },
    );
  }
}

/// An application, and its bot: for the team's owner alone.
class ApplicationPage extends StatefulWidget {
  final DevApp app;
  const ApplicationPage({required this.app, super.key});

  @override
  State<ApplicationPage> createState() => _ApplicationPageState();
}

class _ApplicationPageState extends State<ApplicationPage> {
  late DevApp _app = widget.app;
  Future<Member>? _bot;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadBot();
  }

  void _loadBot() {
    _bot = switch (_app.botUserId) {
      final id? => context.repository.botProfile(id),
      null => null,
    };
  }

  /// The app again, as the server has it: its bot made or deleted.
  Future<void> _refresh() async {
    final repository = context.repository;
    try {
      final apps = await repository.applications(_app.teamId);
      if (!mounted) return;
      setState(() {
        _app = apps.firstWhere((a) => a.id == _app.id, orElse: () => _app);
        _loadBot();
      });
    } catch (e) {
      debugPrint('application: $e');
    }
  }

  Future<void> _update({String? name, String? description, bool? public}) async {
    final repository = context.repository;
    try {
      final app = await repository.updateApplication(_app, name: name, description: description, public: public);
      if (mounted) setState(() => _app = app);
    } catch (e) {
      if (mounted) adminToast(context, e is ActionFailed ? e.message : context.l10n.devAppChangeFailed);
    }
  }

  Future<void> _rename() async {
    final got = await askName<void>(context, title: context.l10n.commonRenameNamed(_app.name), initial: _app.name);
    if (got != null && mounted) await _update(name: got.$1);
  }

  Future<void> _describe() async {
    final got = await askDescription(context, title: context.l10n.commonDescription, initial: _app.description ?? '');
    if (got != null && mounted) await _update(description: got);
  }

  Future<void> _delete() async {
    final sure = await confirmDestructive(
      context,
      title: context.l10n.spaceDeleteNamed(_app.name),
      body: context.l10n.devDeleteAppBody,
      action: context.l10n.devDeleteApplication,
    );
    if (!sure || !mounted) return;
    final repository = context.repository;
    if (await adminTry(context, context.l10n.devAppDeleteFailed, () => repository.deleteApplication(_app)) && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _showToken(String token) => showSecretOnce(
    context,
    title: context.l10n.devBotToken,
    body: context.l10n.devBotTokenBody,
    secret: token,
    copyLabel: context.l10n.devCopyToken,
  );

  Future<void> _createBot() async {
    final repository = context.repository;
    try {
      final token = await repository.createBot(_app);
      if (mounted) await _showToken(token);
    } catch (e) {
      if (mounted) adminToast(context, e is ActionFailed ? e.message : context.l10n.devBotCreateFailed);
    }
    if (mounted) await _refresh();
  }

  Future<void> _resetToken() async {
    final sure = await confirmDestructive(
      context,
      title: context.l10n.devResetTokenTitle,
      body: context.l10n.devResetTokenBody,
      action: context.l10n.roomWebhookResetToken,
    );
    if (!sure || !mounted) return;
    final repository = context.repository;
    try {
      final token = await repository.resetBotToken(_app);
      if (mounted) await _showToken(token);
    } catch (e) {
      if (mounted) adminToast(context, e is ActionFailed ? e.message : context.l10n.devResetTokenFailed);
    }
  }

  Future<void> _deleteBot() async {
    final sure = await confirmDestructive(
      context,
      title: context.l10n.devDeleteBotTitle,
      body: context.l10n.devDeleteBotBody,
      action: context.l10n.settingsBotDelete,
    );
    if (!sure || !mounted) return;
    final repository = context.repository;
    await adminTry(context, context.l10n.devBotDeleteFailed, () => repository.deleteBot(_app));
    if (mounted) await _refresh();
  }

  /// Changes the bot, then shows it as it is now.
  Future<void> _updateBot(
    String failure, {
    String? username,
    String? alias,
    bool clearAlias = false,
    String? avatarPath,
    String? bannerPath,
    bool removeAvatar = false,
    bool removeBanner = false,
  }) async {
    final repository = context.repository;
    await adminTry(
      context,
      failure,
      () => repository.updateBot(
        _app,
        username: username,
        alias: alias,
        clearAlias: clearAlias,
        avatarPath: avatarPath,
        bannerPath: bannerPath,
        removeAvatar: removeAvatar,
        removeBanner: removeBanner,
      ),
    );
    if (mounted) setState(_loadBot);
  }

  /// The picture's or the banner's sheet: a new one goes at once, as the
  /// bot's other changes do; or the one there goes.
  Future<void> _editPicture(Member bot, {required bool banner}) async {
    final has = (banner ? bot.bannerUrl : bot.avatarUrl) != null;
    final choice = await showPictureSheet(
      context,
      title: banner ? context.l10n.spaceOverviewBanner : context.l10n.devPicture,
      remove: has ? (banner ? context.l10n.devRemoveBanner : context.l10n.devRemovePicture) : null,
    );
    if (choice == null || !mounted) return;
    if (choice != PictureChoice.remove) return _picture(banner: banner, camera: choice == PictureChoice.take);
    await (banner
        ? _updateBot(context.l10n.devRemoveBannerFailed, removeBanner: true)
        : _updateBot(context.l10n.devRemovePictureFailed, removeAvatar: true));
  }

  /// A new picture or banner, cropped here: the API stores what it's sent, whole.
  Future<void> _picture({required bool banner, bool camera = false}) async {
    final path = await (camera ? takePhoto() : pickProfilePicture());
    if (path == null || !mounted) return;
    final crop = await Navigator.of(context).push<CropRect>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CropPage(path: path, aspect: banner ? bannerAspect : 1),
      ),
    );
    if (crop == null || !mounted) return;
    final String cropped;
    try {
      cropped = banner ? await saveBannerImage(path, crop) : await saveSquareImage(path, crop, avatarSide);
    } catch (e) {
      debugPrint('bot picture: $e');
      if (mounted) adminToast(context, context.l10n.mediaPictureReadFailed);
      return;
    }
    if (!mounted) return;
    try {
      await (banner
          ? _updateBot(context.l10n.devChangeBannerFailed, bannerPath: cropped)
          : _updateBot(context.l10n.devChangePictureFailed, avatarPath: cropped));
    } finally {
      // Best effort: the page needn't wait for it.
      unawaited(File(cropped).delete().then((_) {}, onError: (Object e) => debugPrint('bot picture: $e')));
    }
  }

  Future<void> _username(Member bot) async {
    final got = await askName<void>(
      context,
      title: context.l10n.authUsernameLabel,
      label: context.l10n.authUsernameLabel,
      initial: bot.username,
    );
    if (got != null && mounted) await _updateBot(context.l10n.devChangeUsernameFailed, username: got.$1);
  }

  Future<void> _alias(Member bot) async {
    final got = await askName<void>(
      context,
      title: context.l10n.settingsDisplayName,
      label: context.l10n.settingsDisplayName,
      initial: bot.alias ?? '',
      maxLength: maxDisplayNameLength,
    );
    if (got != null && mounted) await _updateBot(context.l10n.devChangeDisplayNameFailed, alias: got.$1);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return AdminPage(
      title: _app.name,
      children: [
        Overline(context.l10n.devApplication),
        AdminPanel(
          children: [
            GlassRow(icon: FLucideIcons.pencil, label: context.l10n.commonName, detail: _app.name, onPressed: _rename),
            GlassRow(
              icon: FLucideIcons.fileText,
              label: context.l10n.commonDescription,
              detail: _app.description?.isNotEmpty == true ? _app.description : context.l10n.commonNone,
              onPressed: _describe,
            ),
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
                          Text(context.l10n.devPublic, style: DuvetType.rowTitle.copyWith(color: colors.foreground)),
                          Text(
                            _app.public ? context.l10n.devPublicOn : context.l10n.devPublicOff,
                            style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    DuvetSwitch(
                      label: context.l10n.devPublic,
                      value: _app.public,
                      onChanged: (on) => _update(public: on),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        Overline(context.l10n.chatCommandsLabel),
        AdminPanel(
          children: [
            GlassRow(
              icon: FLucideIcons.squareSlash,
              label: context.l10n.chatCommandsLabel,
              detail: context.l10n.devCommandsDetail,
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CommandsPage(app: _app))),
            ),
          ],
        ),
        Overline(context.l10n.devBot),
        if (_bot == null)
          AdminPanel(
            children: [GlassRow(icon: FLucideIcons.bot, label: context.l10n.settingsBotCreate, onPressed: _createBot)],
          )
        else
          FutureBuilder(
            future: _bot,
            builder: (context, snapshot) {
              final bot = snapshot.data;
              if (snapshot.hasError) return ListNote(context.l10n.devBotLoadFailed);
              if (bot == null) {
                return LoadingSkeleton(
                  label: context.l10n.peopleBotInviteLoading,
                  children: [
                    AdminPanel(
                      children: [
                        for (final name in placeholderNames)
                          GlassRow(leading: const Bone.circle(size: 48), label: name, onPressed: () {}),
                      ],
                    ),
                  ],
                );
              }
              final rows = [
                GlassRow(
                  icon: FLucideIcons.atSign,
                  label: context.l10n.authUsernameLabel,
                  detail: bot.username,
                  onPressed: () => _username(bot),
                ),
                GlassRow(
                  icon: FLucideIcons.pencil,
                  label: context.l10n.settingsDisplayName,
                  detail: bot.alias ?? context.l10n.commonNone,
                  onPressed: () => _alias(bot),
                ),
                if (bot.alias != null)
                  GlassRow(
                    icon: FLucideIcons.eraser,
                    label: context.l10n.devRemoveDisplayName,
                    onPressed: () => _updateBot(context.l10n.devRemoveDisplayNameFailed, clearAlias: true),
                  ),
                GlassRow(
                  icon: FLucideIcons.link,
                  label: context.l10n.devCopyInviteLink,
                  detail: context.l10n.devCopyInviteLinkDetail,
                  onPressed: () => copyBotInvite(context, bot.userId),
                ),
                GlassRow(
                  icon: FLucideIcons.refreshCw,
                  label: context.l10n.roomWebhookResetToken,
                  detail: context.l10n.devResetTokenDetail,
                  onPressed: _resetToken,
                ),
                GlassRow(
                  icon: FLucideIcons.trash2,
                  label: context.l10n.settingsBotDelete,
                  destructive: true,
                  onPressed: _deleteBot,
                ),
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdminPanel(
                    children: [
                      PictureRow(
                        label: context.l10n.devPicture,
                        set: bot.avatarUrl != null,
                        onPressed: () => _editPicture(bot, banner: false),
                        thumb: ExcludeSemantics(
                          child: UserAvatar(name: bot.displayName, url: bot.avatarUrl, size: 48),
                        ),
                      ),
                      PictureRow(
                        label: context.l10n.spaceOverviewBanner,
                        set: bot.bannerUrl != null,
                        onPressed: () => _editPicture(bot, banner: true),
                        thumb: PictureThumb(
                          picture: bot.bannerUrl,
                          width: 144,
                          height: 48,
                          radius: BorderRadius.circular(8),
                          empty: Icon(FLucideIcons.image, size: 24, color: colors.mutedForeground),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Text(
                      context.l10n.devBotShownWhere,
                      style: DuvetType.caption.copyWith(color: colors.mutedForeground),
                    ),
                  ),
                  AdminPanel(children: rows),
                ],
              );
            },
          ),
        const SizedBox(height: 16),
        AdminPanel(
          children: [
            GlassRow(
              icon: FLucideIcons.trash2,
              label: context.l10n.devDeleteApplication,
              destructive: true,
              onPressed: _delete,
            ),
          ],
        ),
      ],
    );
  }
}
