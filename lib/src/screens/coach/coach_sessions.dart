part of 'coach_chat_screen.dart';

// ---------------------------------------------------------------------------
// Sessions sheet: all conversations, with "new" on top.
// ---------------------------------------------------------------------------
class _SessionsSheet extends StatelessWidget {
  const _SessionsSheet({
    required this.sessions,
    required this.loading,
    required this.activeSessionId,
    required this.onNew,
    required this.onSelect,
    required this.onDelete,
  });

  final List<ChatSession> sessions;
  final bool loading;
  final String? activeSessionId;
  final VoidCallback onNew;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.75;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Padding(
          // No own drag handle: showEatovaSheet sets showDragHandle.
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // On the 20 px gutter with the 24 px level-1 title of every
              // sheet; "New" is the app's accent soft pill.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: <Widget>[
                    Expanded(child: SheetTitle(l10n.coachSessionsTitle)),
                    const SizedBox(width: 10),
                    SoftPillButton(
                      key: const ValueKey('coach-sessions-new'),
                      icon: AppIcons.add,
                      label: l10n.coachSessionsNewLabel,
                      onTap: onNew,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: kSpace16),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: sessions.isEmpty && loading
                      ? const Center(child: AppSpinner(strokeWidth: 2))
                      : sessions.isEmpty
                      ? CalmState(
                          key: const ValueKey('coach-sessions-empty'),
                          icon: AppIcons.chatBubble,
                          text: l10n.coachSessionsEmpty,
                        )
                      // One grouped card; the hairlines start at the text
                      // column behind the 40 px badges.
                      : ListSection(
                          spacing: 0,
                          children: <Widget>[
                            for (final s in sessions)
                              _SessionTile(
                                session: s,
                                isActive: s.id == activeSessionId,
                                onTap: () => onSelect(s.id),
                                onDelete: () => _confirmDelete(context, s),
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, ChatSession s) {
    final l10n = context.l10n;
    showEatovaDialog<void>(
      context: context,
      builder: (ctx) => EatovaConfirmDialog(
        title: l10n.coachSessionDeleteTitle,
        body: l10n.coachSessionDeleteBody(_sessionTitle(s, l10n)),
        icon: AppIcons.delete,
        destructive: true,
        cancelLabel: l10n.commonCancel,
        onCancel: () => Navigator.of(ctx).pop(),
        confirmLabel: l10n.commonDelete,
        onConfirm: () {
          Navigator.of(ctx).pop();
          onDelete(s.id);
        },
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({
    required this.session,
    required this.isActive,
    required this.onTap,
    required this.onDelete,
  });

  final ChatSession session;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final l10n = context.l10n;
    // The list row's anatomy (ListRow cannot hold a second action): badge,
    // title and time, and the delete button at the end; from 1.6x text the
    // badge and the button sit above the text, as in ListRow. The open
    // conversation shows the accent badge with the filled glyph ("on"); a
    // screen reader learns it from the selected state.
    final stacked = listRowStacked(context);
    final badge = IconBadge(
      icon: isActive ? AppIcons.filled(AppIcons.chatBubble) : AppIcons.chatBubble,
      tone: isActive ? IconBadgeTone.accent : IconBadgeTone.neutral,
    );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          _sessionTitle(session, l10n),
          maxLines: stacked ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.rowTitle(t.ink),
        ),
        const SizedBox(height: 3),
        Text(
          _humanizeTimestamp(session.lastMessageAt, l10n),
          style: AppType.subhead(t.ink2),
        ),
      ],
    );
    // 48 px target: the floor for a destructive action.
    final delete = AppIconButton(
      icon: AppIcons.delete,
      semanticLabel: l10n.commonDelete,
      tone: IconButtonTone.plain,
      target: 48,
      onTap: onDelete,
    );
    return Semantics(
      key: ValueKey('coach-session-${session.id}'),
      container: true,
      selected: isActive,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(kCardInset, 10, 6, 10),
            child: stacked
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(children: <Widget>[badge, const Spacer(), delete]),
                      const SizedBox(height: kSpace8),
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: texts,
                      ),
                    ],
                  )
                : Row(
                    children: <Widget>[
                      badge,
                      const SizedBox(width: kRowLeadingGap),
                      Expanded(child: texts),
                      const SizedBox(width: kSpace4),
                      delete,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Display title: stored placeholders (schema default, older builds, the
/// other language) show as the localized default; real titles pass through.
String _sessionTitle(ChatSession session, AppLocalizations l10n) =>
    session.isDefaultTitle ? l10n.coachSessionDefaultTitle : session.title;

/// One-time init of the `intl` date symbols; own guard because this file and
/// `today_texts.dart` are separate libraries.
bool _coachDateSymbolsReady = false;
void _ensureCoachDateSymbols() {
  if (_coachDateSymbolsReady) return;
  initializeDateFormatting();
  _coachDateSymbolsReady = true;
}

String _humanizeTimestamp(DateTime ts, AppLocalizations l10n) {
  final diff = clock.now().difference(ts);
  if (diff.inMinutes < 1) return l10n.coachTimeJustNow;
  if (diff.inMinutes < 60) return l10n.coachTimeMinutesAgo(diff.inMinutes);
  if (diff.inHours < 24) return l10n.coachTimeHoursAgo(diff.inHours);
  if (diff.inDays < 7) return l10n.coachTimeDaysAgo(diff.inDays);
  // The month as a word ("Sep 28, 2026", "28. Sept. 2026"): unambiguous in
  // both languages, unlike '09/28' vs '28.09', and the date style of the
  // rest of the app.
  _ensureCoachDateSymbols();
  return DateFormat.yMMMd(l10n.localeName).format(ts);
}
