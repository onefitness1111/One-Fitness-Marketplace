import "dart:async";
import "dart:convert";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:lucide_flutter/lucide_flutter.dart";
import "../../../core/navigation/local_back_stack.dart";
import "../../../core/supabase/contact_reads.dart";
import "../../../core/supabase/supabase_service.dart";
import "../../../core/theme/app_colors.dart";
import "../../../core/utils/date_utils.dart";
import "../../../core/utils/domain_labels.dart";
import "../../../core/utils/photo_picker_utils.dart";
import "../../../core/widgets/password_actions.dart";
import "../../../core/widgets/widgets.dart";
import "../../../data/models/availability_block.dart";
import "../../../data/models/trainer.dart";
import "../../../data/providers/platform_settings_provider.dart";
import "availability_block_editor.dart";
import "unavailability_section.dart";
import "../../../core/utils/phone_guard.dart";

const _largeGroupDisciplines = {"hike", "outdoor-hiit"};

/// Shown when profile_contact_for does not come back. Save stays off so the
/// form does not blame the coach for an empty required field.
const trainerContactLoadError = "Couldn't load your contact info. Pull to refresh.";

bool _isRegularDiscipline(String d) => !_largeGroupDisciplines.contains(d);

bool _disciplineAllowedForType(String d, String st) {
  if (d == "stretch") return st == "one-on-one";
  if (_largeGroupDisciplines.contains(d)) return st == "large-group";
  return true;
}

class _BlockEditRequest {
  const _BlockEditRequest({
    required this.sessionType,
    required this.disciplineOptions,
    this.editIndex,
    this.isLargeGroup = false,
  });
  final String sessionType;
  final List<String> disciplineOptions;
  final int? editIndex; // null = adding a new block
  final bool isLargeGroup;
}

/// Mirrors TrainerForm.jsx's self-edit (`isOwnerEdit: false`) and
/// owner-edit (`isOwnerEdit: true`) paths — the same shared form on the web,
/// differing only in commission rate (owner-only) and delete (owner-only).
/// Trimmed per plan: no 6-month availability lock/override, no
/// booking-conflict-on-narrowed-availability prompt, no assessment
/// availability scheduling UI, no 2FA section,
/// Before & After uses a plain picker (no dedicated crop/rotate step).
class TrainerEditForm extends StatefulWidget {
  const TrainerEditForm({
    super.key,
    required this.initial,
    required this.isOwnerEditing,
    required this.onCancel,
    required this.onSave,
    this.onDelete,
    this.loadContact,
  });

  final Trainer? initial;
  final bool isOwnerEditing; // whether commission rate + delete are shown
  final VoidCallback onCancel;

  /// Contact read for an existing coach whose email or phone is not in
  /// memory yet. Defaults to profile_contact_for, which answers only for
  /// that coach or the owner. Tests pass their own.
  final Future<ProfileContact> Function(String profileId)? loadContact;

  /// [password] is only ever non-null on the create-new-trainer path
  /// (`initial == null`) — editing an existing trainer never passes one.
  final void Function(Trainer trainer, String? password) onSave;
  final VoidCallback? onDelete;

  @override
  State<TrainerEditForm> createState() => _TrainerEditFormState();
}

class _TrainerEditFormState extends State<TrainerEditForm> {
  late final _name = TextEditingController(text: widget.initial?.name ?? "");
  // One box. Clients only ever see coach_name, so that is what this saves.
  // Older rows may only have the legacy title filled in.
  late final _title = TextEditingController(
    text: () {
      final coach = (widget.initial?.coachName ?? "").trim();
      if (coach.isNotEmpty) return coach;
      return (widget.initial?.title ?? "").trim();
    }(),
  );
  late final _secondaryCoachName = TextEditingController(text: widget.initial?.secondaryCoachName ?? "");
  late final _email = TextEditingController(text: widget.initial?.email ?? "");
  late final _phone = TextEditingController(text: widget.initial?.phone ?? "");
  late final _bio = TextEditingController(text: widget.initial?.bio ?? "");
  late final _coachCode = TextEditingController(text: widget.initial?.coachCode ?? "");
  late String _payoutMode = widget.initial?.payoutMode ?? "perSession";
  late final _payoutRate = TextEditingController(
    text: (((widget.initial?.payoutRateCents ?? 0)) / 100).toStringAsFixed(2),
  );
  late final _referralPercent = TextEditingController(
    text: "${widget.initial?.referralCommissionPercent ?? 0}",
  );
  final _pw = TextEditingController();
  final _pw2 = TextEditingController();

  String? _photoDataUrl; // null = keep widget.initial?.photo as-is
  bool _pickingPhoto = false;
  late final Set<String> _disciplines = {
    ...(widget.initial?.disciplines ?? const []),
  };
  late final Set<String> _sessionTypes = {
    ...(widget.initial?.sessionTypes ?? const []),
  };
  late List<AvailabilityBlock> _availability = [
    ...(widget.initial?.availability ?? const []),
  ];
  late List<TrainerLocation> _locations = [
    ...(widget.initial?.locations ?? const []),
  ];
  late List<TrainerBeforeAfter> _beforeAfters = [
    ...(widget.initial?.beforeAfters ?? const []),
  ];
  late List<TrainerUnavailability> _unavailability = [
    ...(widget.initial?.unavailability ?? const []),
  ];

  String _tab = "profile"; // "profile" | "availability"
  _BlockEditRequest? _editingBlock;
  String? _error;
  bool _contactLoading = false;
  bool _contactFailed = false;

  bool get _contactMissing =>
      widget.initial != null && (_email.text.trim().isEmpty || _phone.text.trim().isEmpty);

  bool get _saveBlocked => _contactLoading || _contactFailed;

  @override
  void initState() {
    super.initState();
    if (_contactMissing) {
      _contactLoading = true;
      unawaited(_loadMissingContact());
    }
  }

  /// Fills a blank email or phone before Save is allowed. A failed read
  /// keeps Save off and does not report the fields as "required".
  Future<void> _loadMissingContact() async {
    final id = widget.initial?.id;
    if (id == null || id.isEmpty) return;
    if (!_contactLoading) {
      setState(() {
        _contactLoading = true;
        if (_error == trainerContactLoadError) _error = null;
      });
    }
    try {
      final load = widget.loadContact ?? SupabaseService.loadProfileContact;
      final contact = await load(id);
      if (!mounted) return;
      setState(() {
        _contactLoading = false;
        _contactFailed = false;
        if (_email.text.trim().isEmpty && (contact.email ?? "").isNotEmpty) {
          syncControllerText(_email, contact.email!);
        }
        if (_phone.text.trim().isEmpty && (contact.phone ?? "").isNotEmpty) {
          syncControllerText(_phone, contact.phone!);
        }
        if (_error == trainerContactLoadError) _error = null;
      });
    } catch (e) {
      debugPrint("[TrainerEditForm] profile_contact_for failed: $e");
      if (!mounted) return;
      setState(() {
        _contactLoading = false;
        _contactFailed = true;
        _error = trainerContactLoadError;
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _secondaryCoachName.dispose();
    _email.dispose();
    _phone.dispose();
    _bio.dispose();
    _coachCode.dispose();
    _payoutRate.dispose();
    _referralPercent.dispose();
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    setState(() => _pickingPhoto = true);
    final dataUrl = await pickProfilePhotoDataUrl(context);
    if (!mounted) return;
    setState(() {
      _pickingPhoto = false;
      if (dataUrl != null) _photoDataUrl = dataUrl;
    });
  }

  void _toggleDiscipline(String d) {
    setState(() {
      if (_disciplines.contains(d)) {
        _disciplines.remove(d);
      } else {
        _disciplines.add(d);
      }
      final hasRegular = _disciplines.any(_isRegularDiscipline);
      _sessionTypes.removeWhere((st) => isRetiredSessionType(st) || !hasRegular);
      _error = null;
    });
  }

  void _toggleSessionType(String st) {
    setState(() {
      _sessionTypes.contains(st)
          ? _sessionTypes.remove(st)
          : _sessionTypes.add(st);
      _error = null;
    });
  }

  void _submit() {
    if (_saveBlocked) return;
    final name = _name.text.trim();
    final email = _email.text.trim();
    final phone = _phone.text.trim();
    if (name.isEmpty) return setState(() => _error = "Full name is required.");
    if (email.isEmpty)
      return setState(() => _error = "A valid email is required.");
    if (phone.isEmpty)
      return setState(() => _error = "Phone number is required.");
    final gymErr = gymNumberError(context, phone);
    if (gymErr != null) return setState(() => _error = gymErr);
    if (_disciplines.isEmpty)
      return setState(() => _error = "Choose at least one discipline.");
    final hasRegular = _disciplines.any(_isRegularDiscipline);
    final regularTypesChosen = _sessionTypes
        .where((st) => !isRetiredSessionType(st))
        .toList();
    if (hasRegular && regularTypesChosen.isEmpty) {
      return setState(() => _error = "Choose at least one session type.");
    }
    if (widget.initial == null) {
      if (_pw.text.length < 6)
        return setState(
          () => _error = "Password must be at least 6 characters.",
        );
      if (_pw.text != _pw2.text)
        return setState(() => _error = "Passwords don't match.");
    }
    setState(() => _error = null);
    final publicName = _title.text.trim();
    widget.onSave(
      Trainer(
        id:
            widget.initial?.id ??
            "trainer-${DateTime.now().microsecondsSinceEpoch}",
        name: name,
        // Leave the legacy title column as it was. The box above writes
        // coach_name, which is the name clients see.
        title: widget.initial?.title,
        coachName: publicName.isEmpty ? null : publicName,
        secondaryCoachName: widget.isOwnerEditing
            ? (_secondaryCoachName.text.trim().isEmpty ? null : _secondaryCoachName.text.trim())
            : widget.initial?.secondaryCoachName,
        email: email,
        phone: phone,
        photo: _photoDataUrl ?? widget.initial?.photo,
        disciplines: _disciplines.toList(),
        sessionTypes: _sessionTypes.toList(),
        locations: _locations,
        bio: _bio.text.trim().isEmpty ? null : _bio.text.trim(),
        beforeAfters: _beforeAfters,
        availability: _availability,
        commissionRate: widget.initial?.commissionRate ?? 0,
        payoutMode: _payoutMode,
        payoutRateCents: ((double.tryParse(_payoutRate.text.trim()) ?? 0) * 100).round(),
        referralCommissionPercent:
            num.tryParse(_referralPercent.text.trim()) ??
            (widget.initial?.referralCommissionPercent ?? 0),
        // Locked after creation — never taken from the (disabled-when-
        // editing) text field once a trainer already exists.
        coachCode: widget.initial != null
            ? widget.initial!.coachCode
            : (_coachCode.text.trim().isEmpty ? null : _coachCode.text.trim()),
        unavailability: _unavailability,
      ),
      widget.initial == null ? _pw.text : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_editingBlock != null) {
      final req = _editingBlock!;
      return LocalBackScope(
        isOpen: true,
        onBack: () => setState(() => _editingBlock = null),
        child: AvailabilityBlockEditor(
          sessionType: req.sessionType,
          disciplineOptions: req.disciplineOptions,
          initial: req.editIndex != null ? _availability[req.editIndex!] : null,
          isLargeGroup: req.isLargeGroup,
          onCancel: () => setState(() => _editingBlock = null),
          onSave: (block) => setState(() {
            if (req.editIndex != null) {
              _availability = [..._availability];
              _availability[req.editIndex!] = block;
            } else {
              _availability = [..._availability, block];
            }
            _editingBlock = null;
          }),
        ),
      );
    }

    final hasRegularDiscipline = _disciplines.any(_isRegularDiscipline);
    final largeGroupDisciplines = _disciplines
        .where(_largeGroupDisciplines.contains)
        .toList();
    final regularSessionTypesChosen = _sessionTypes
        .where((st) => !isRetiredSessionType(st))
        .toList();

    final form = SingleChildScrollView(
      key: const Key("trainer-edit-scroll"),
      physics: _contactFailed ? const AlwaysScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BackBar(
            onBack: widget.onCancel,
            title: widget.initial != null ? "Edit trainer" : "Add trainer",
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _TabChip(label: "Profile", selected: _tab == "profile", onTap: () => setState(() => _tab = "profile")),
              const SizedBox(width: 8),
              _TabChip(label: "Availability", selected: _tab == "availability", onTap: () => setState(() => _tab = "availability")),
              // Back from Availability returns to Profile before leaving the form.
              LocalBackScope(
                isOpen: _tab == "availability",
                onBack: () => setState(() => _tab = "profile"),
                child: const SizedBox.shrink(),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_tab == "profile") ...[
          Row(
            children: [
              TapHighlight(
                onTap: _pickingPhoto ? null : _pickPhoto,
                shape: BoxShape.circle,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.line, width: 2),
                    image: _photoDataUrl != null
                        ? DecorationImage(
                            image: MemoryImage(
                              base64Decode(
                                _photoDataUrl!.substring(
                                  _photoDataUrl!.indexOf(",") + 1,
                                ),
                              ),
                            ),
                            fit: BoxFit.cover,
                          )
                        : null,
                  ),
                  child: _photoDataUrl == null
                      ? Avatar(
                          src: widget.initial?.photo,
                          name: _name.text,
                          size: 56,
                        )
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextButton.icon(
                  onPressed: _pickingPhoto ? null : _pickPhoto,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.gold,
                    alignment: Alignment.centerLeft,
                  ),
                  icon: const Icon(LucideIcons.image, size: 14),
                  label: Text(
                    _pickingPhoto
                        ? "Opening…"
                        : ((_photoDataUrl ?? widget.initial?.photo) != null
                              ? "Change photo"
                              : "Add photo"),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FieldLabeled(
            label: "Full name *",
            child: AppField(kind: FieldKind.name,
              controller: _name,
              placeholder: "First Last",
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Title",
            child: AppField(kind: FieldKind.name,
              controller: _title,
              placeholder: "Coach Chris",
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              "This is the only name clients see, e.g. Coach Chris.",
              style: TextStyle(fontSize: 11, color: AppColors.mute),
            ),
          ),
          if (widget.isOwnerEditing) ...[
            const SizedBox(height: 10),
            FieldLabeled(
              label: "Secondary coach name",
              child: AppField(
                kind: FieldKind.name,
                controller: _secondaryCoachName,
                placeholder: "Optional — only you can see this",
                onChanged: (_) => setState(() => _error = null),
              ),
            ),
          ],
          const SizedBox(height: 10),
          if (_contactLoading)
            Padding(
              key: const Key("trainer-contact-loading"),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.gold),
                  ),
                  const SizedBox(width: 8),
                  Text("Loading contact info…", style: TextStyle(fontSize: 12, color: AppColors.mute)),
                ],
              ),
            )
          else if (_contactFailed)
            Text(
              trainerContactLoadError,
              key: const Key("trainer-contact-error"),
              style: TextStyle(color: AppColors.errorText, fontSize: 12, height: 1.4),
            )
          else ...[
            FieldLabeled(
              label: "Email *",
              child: AppField(
                key: const Key("trainer-email"),
                controller: _email,
                placeholder: "name@email.com",
                keyboardType: TextInputType.emailAddress,
                onChanged: (_) => setState(() => _error = null),
              ),
            ),
            const SizedBox(height: 10),
            FieldLabeled(
              label: "Phone *",
              child: AppField(
                key: const Key("trainer-phone"),
                controller: _phone,
                keyboardType: TextInputType.phone,
                onChanged: (_) => setState(() => _error = null),
              ),
            ),
          ],
          // Directly under the contact details, where someone dealing with a
          // locked-out coach will look for it.
          PasswordActions(
            profileId: widget.initial?.id,
            email: _email.text.trim(),
            name: widget.initial?.name ?? "this coach",
          ),
          const SizedBox(height: 10),
          FieldLabeled(
            label: "Disciplines * (choose one or more)",
            child: Consumer(builder: (context, ref, _) {
              // Only what the gym still offers (Customize Platform → Services).
              final settings = ref.watch(platformSettingsProvider);
              return Wrap(
              spacing: 6,
              runSpacing: 6,
              // The gym's own list (Customize Platform → Services), so a
              // discipline the owner added appears here too.
              children: settings.offeredDisciplines
                  .map(
                    (d) => _Chip(
                      label: disciplineLabel(d),
                      on: _disciplines.contains(d),
                      onTap: () => _toggleDiscipline(d),
                    ),
                  )
                  .toList(),
            );
            }),
          ),
          if (hasRegularDiscipline) ...[
            const SizedBox(height: 10),
            FieldLabeled(
              label: "Session types * (choose one or more)",
              child: Consumer(builder: (context, ref, _) {
                final settings = ref.watch(platformSettingsProvider);
                return Wrap(
                spacing: 6,
                runSpacing: 6,
                // Every offered type except Large Group, whose availability is
                // set separately below — including types the owner added.
                children: settings.activeSessionTypes
                    .where((t) => t != "large-group")
                    .map(
                      (st) => _Chip(
                        label: sessionTypeLabel(st),
                        on: _sessionTypes.contains(st),
                        onTap: () => _toggleSessionType(st),
                      ),
                    )
                    .toList(),
              );
              }),
            ),
            if (largeGroupDisciplines.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  "Hike and Outdoor HIIT are large group sessions — their availability is set separately below and does not use ${sessionTypeLabel("semi-private")} or One-on-One.",
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.mute,
                    height: 1.4,
                  ),
                ),
              ),
          ],
          ], // end profile tab (identity/offering fields)
          if (_tab == "availability") ...[
          if (hasRegularDiscipline ||
              regularSessionTypesChosen.any((st) => !sessionTypeUsesDiscipline(st))) ...[
            const SizedBox(height: 16),
            Text(
              "AVAILABILITY SCHEDULE",
              style: TextStyle(
                fontSize: 11,
                color: AppColors.mute,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            if (regularSessionTypesChosen.isEmpty)
              Text(
                "Pick session types and disciplines first, then add availability blocks.",
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.mute,
                  fontStyle: FontStyle.italic,
                ),
              )
            else
              ...regularSessionTypesChosen.map((st) {
                final usesDiscipline = sessionTypeUsesDiscipline(st);
                final disciplineOptions = usesDiscipline
                    ? _disciplines
                        .where(
                          (d) =>
                              _isRegularDiscipline(d) &&
                              _disciplineAllowedForType(d, st),
                        )
                        .toList()
                    : const <String>[];
                if (usesDiscipline && disciplineOptions.isEmpty) return const SizedBox.shrink();
                final entries = <MapEntry<int, AvailabilityBlock>>[];
                for (var i = 0; i < _availability.length; i++) {
                  final b = _availability[i];
                  if (b.sessionType != st) continue;
                  if (usesDiscipline &&
                      (_largeGroupDisciplines.contains(b.discipline) ||
                          !_disciplineAllowedForType(b.discipline, st))) {
                    continue;
                  }
                  entries.add(MapEntry(i, b));
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (regularSessionTypesChosen.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Icon(
                                LucideIcons.calendar,
                                size: 13,
                                color: AppColors.gold,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                "${sessionTypeLabel(st)} schedule",
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.gold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ...entries.map(
                        (entry) => _BlockRow(
                          block: entry.value,
                          showDisciplineTag: usesDiscipline && disciplineOptions.length > 1 && !isBlankDiscipline(entry.value.discipline),
                          onEdit: () => setState(
                            () => _editingBlock = _BlockEditRequest(
                              sessionType: st,
                              disciplineOptions: disciplineOptions,
                              editIndex: entry.key,
                            ),
                          ),
                          onRemove: () => setState(
                            () =>
                                _availability = [..._availability]
                                  ..removeAt(entry.key),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(
                          () => _editingBlock = _BlockEditRequest(
                            sessionType: st,
                            disciplineOptions: disciplineOptions,
                          ),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.gold,
                          side: BorderSide(color: AppColors.goldDim),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                        ),
                        icon: const Icon(LucideIcons.plus, size: 13),
                        label: Text(
                          "Add ${usesDiscipline && disciplineOptions.length > 1 ? 'discipline/' : ''}days for ${sessionTypeLabel(st)}",
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                _disciplines.length > 1
                    ? "Each block covers one discipline's days/times — add one per discipline if they run on different schedules."
                    : "Tap a day, then tap times for that day. Add more days the same way.",
                style: TextStyle(fontSize: 11, color: AppColors.mute),
              ),
            ),
          ],
          if (largeGroupDisciplines.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              "LARGE GROUP AVAILABILITY",
              style: TextStyle(
                fontSize: 11,
                color: AppColors.mute,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.03),
                border: Border.all(color: AppColors.goldDim),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                "Hike and Outdoor HIIT are large group sessions — 1 hour, capacity 15, starting on the hour every hour with a 15-minute buffer before and after. Not bookable as ${sessionTypeLabel("semi-private")} or One-on-One.",
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.mute,
                  height: 1.5,
                ),
              ),
            ),
            ...largeGroupDisciplines.map((d) {
              final entries = <MapEntry<int, AvailabilityBlock>>[];
              for (var i = 0; i < _availability.length; i++) {
                final b = _availability[i];
                if (b.sessionType == "large-group" && b.discipline == d)
                  entries.add(MapEntry(i, b));
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          LucideIcons.calendar,
                          size: 13,
                          color: AppColors.gold,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          "${disciplineLabel(d)} schedule",
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.gold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...entries.map(
                      (entry) => _BlockRow(
                        block: entry.value,
                        showDisciplineTag: false,
                        onEdit: () => setState(
                          () => _editingBlock = _BlockEditRequest(
                            sessionType: "large-group",
                            disciplineOptions: [d],
                            editIndex: entry.key,
                            isLargeGroup: true,
                          ),
                        ),
                        onRemove: () => setState(
                          () =>
                              _availability = [..._availability]
                                ..removeAt(entry.key),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => setState(
                        () => _editingBlock = _BlockEditRequest(
                          sessionType: "large-group",
                          disciplineOptions: [d],
                          isLargeGroup: true,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.gold,
                        side: BorderSide(color: AppColors.goldDim),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                      ),
                      icon: const Icon(LucideIcons.plus, size: 13),
                      label: Text(
                        "Add days for ${disciplineLabel(d)}",
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          const SizedBox(height: 18),
          UnavailabilityHost(
            trainerId: widget.initial?.id,
            entries: _unavailability,
            onChange: (v) => setState(() => _unavailability = v),
          ),
          ], // end availability tab
          if (_tab == "profile") ...[
          const SizedBox(height: 18),
          Text(
            "WHERE YOU TRAIN — PICK A LOCATION OR CREATE YOUR OWN",
            style: TextStyle(
              fontSize: 11,
              color: AppColors.mute,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 8),
          LocationsEditor(
            value: _locations,
            onChange: (v) => setState(() => _locations = v),
          ),
          const SizedBox(height: 14),
          FieldLabeled(
            label: "Coach Code",
            child: widget.initial != null
                ? AppCard(
                    child: Text(
                      widget.initial!.coachCode?.isNotEmpty == true ? widget.initial!.coachCode! : "Not set",
                      style: TextStyle(fontSize: 14, color: AppColors.mute),
                    ),
                  )
                : AppField(kind: FieldKind.code, controller: _coachCode, placeholder: "e.g. JESS10"),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              widget.initial != null
                  ? "Set once at signup and can't be changed."
                  : "A unique code this coach gives clients at signup to link referrals to them.",
              style: TextStyle(fontSize: 11, color: AppColors.mute),
            ),
          ),
          if (widget.isOwnerEditing) ...[
            const SizedBox(height: 14),
            Text(
              "PAY PER SESSION WORKED",
              style: TextStyle(fontSize: 11, color: AppColors.mute, fontWeight: FontWeight.w700, letterSpacing: 0.5),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: const [
                ("perClient", "Per client"),
                ("perHour", "Per hour"),
                ("perSession", "Per session"),
              ].map((opt) {
                final selected = _payoutMode == opt.$1;
                return TapHighlight(
                  onTap: () => setState(() => _payoutMode = opt.$1),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: selected ? AppColors.gold : AppColors.line),
                      color: selected ? AppColors.gold : AppColors.bg,
                    ),
                    child: Text(opt.$2, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selected ? AppColors.onGold : AppColors.txt)),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            FieldLabeled(
              label: switch (_payoutMode) {
                "perClient" => "Rate per client (\$)",
                "perHour" => "Rate per hour (\$)",
                _ => "Base rate per session (\$)",
              },
              child: AppField(controller: _payoutRate, kind: FieldKind.decimal),
            ),
            const SizedBox(height: 10),
            FieldLabeled(
              label: "Referral commission (%)",
              child: AppField(controller: _referralPercent, kind: FieldKind.decimal),
            ),
            Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                "Percent of every membership/package purchase by a client this coach referred (via their Coach Code) — charged to the client as a surcharge and paid to this coach.",
                style: TextStyle(fontSize: 11, color: AppColors.mute),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            "BIO (OPTIONAL, BUT RECOMMENDED)",
            style: TextStyle(
              fontSize: 11,
              color: AppColors.mute,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 6),
          AppField(
            controller: _bio,
            placeholder:
                "Tell clients about your background, training style, certifications, and what makes you a great coach…",
            minLines: 4,
            maxLines: 8,
            maxLength: 750,
            onChanged: (_) => setState(() {}),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  "A strong bio helps clients choose you.",
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
                Text(
                  "${_bio.text.length}/750",
                  style: TextStyle(
                    fontSize: 11,
                    color: _bio.text.length > 700
                        ? AppColors.warning
                        : AppColors.mute,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            "BEFORE & AFTER (OPTIONAL)",
            style: TextStyle(
              fontSize: 11,
              color: AppColors.mute,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              "Show client transformations. Add a Before and After photo for each frame. Up to 6 sets.",
              style: TextStyle(
                fontSize: 11,
                color: AppColors.mute,
                height: 1.5,
              ),
            ),
          ),
          BeforeAfterEditor(
            value: _beforeAfters,
            onChange: (v) => setState(() => _beforeAfters = v),
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: AppColors.line),
          const SizedBox(height: 14),
          if (widget.initial == null) ...[
            FieldLabeled(
              label: "Create password *",
              child: AppField(kind: FieldKind.password, controller: _pw, obscureText: true),
            ),
            const SizedBox(height: 10),
            FieldLabeled(
              label: "Confirm password",
              child: AppField(kind: FieldKind.password, controller: _pw2, obscureText: true),
            ),
          ],
          ], // end profile tab (location/coach-code/payout/bio/before-after/password)
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: AppColors.errorText, fontSize: 12),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: BtnGold(
                  key: const Key("trainer-save"),
                  onPressed: _saveBlocked ? null : _submit,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.check, size: 15),
                      const SizedBox(width: 6),
                      Text(
                        widget.initial != null ? "Save changes" : "Add trainer",
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              BtnGhost(onPressed: widget.onCancel, child: const Text("Cancel")),
            ],
          ),
          if (widget.onDelete != null) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: widget.onDelete,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.errorText,
              ),
              child: const Text("Remove trainer"),
            ),
          ],
        ],
      ),
    );
    if (!_contactFailed) return form;
    return RefreshIndicator(
      color: AppColors.gold,
      onRefresh: _loadMissingContact,
      child: form,
    );
  }
}

class _TabChip extends StatelessWidget {
  const _TabChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? AppColors.gold : AppColors.line),
          color: selected ? AppColors.gold : AppColors.bg,
        ),
        child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: selected ? AppColors.onGold : AppColors.mute)),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TapHighlight(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: on ? AppColors.gold : AppColors.line),
          color: on ? AppColors.gold : AppColors.bg,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: on ? AppColors.onGold : AppColors.mute,
          ),
        ),
      ),
    );
  }
}

class _BlockRow extends StatelessWidget {
  const _BlockRow({
    required this.block,
    required this.showDisciplineTag,
    required this.onEdit,
    required this.onRemove,
  });
  final AvailabilityBlock block;
  final bool showDisciplineTag;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  static const _weekdayOrder = [1, 2, 3, 4, 5, 6];
  static const _weekdayShort = {
    1: "Mon",
    2: "Tue",
    3: "Wed",
    4: "Thu",
    5: "Fri",
    6: "Sat",
  };

  @override
  Widget build(BuildContext context) {
    final dayLines = <Widget>[];
    for (final d in _weekdayOrder) {
      final slots = [...(block.byDay[d] ?? const <int>[])]..sort();
      if (slots.isEmpty) continue;
      dayLines.add(
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: "${_weekdayShort[d]} ",
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.txt,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TextSpan(
                  text: slots.map(fmtSlotShort).join(" "),
                  style: TextStyle(fontSize: 11, color: AppColors.mute),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppColors.bg,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showDisciplineTag)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Tag(
                      text: disciplineLabel(block.discipline),
                      gold: true,
                    ),
                  ),
                if (dayLines.isEmpty)
                  Text(
                    "No times set",
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.mute,
                      fontStyle: FontStyle.italic,
                    ),
                  )
                else
                  ...dayLines,
              ],
            ),
          ),
          Column(
            children: [
              IconButton(
                onPressed: onEdit,
                icon: Icon(
                  LucideIcons.pencil,
                  size: 14,
                  color: AppColors.mute,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
              IconButton(
                onPressed: onRemove,
                icon: Icon(
                  LucideIcons.trash2,
                  size: 14,
                  color: AppColors.danger,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
