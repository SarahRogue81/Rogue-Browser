import 'package:material_ui/material_ui.dart';

import '../../contracts/app_keys.dart';
import '../../contracts/extension_port.dart';
import '../../contracts/models.dart';
import '../../state/profile_repository.dart';
import '../../state/tab_manager.dart';

IconData profileIconData(String iconName) {
  switch (iconName) {
    case 'work':
      return Icons.work;
    case 'school':
      return Icons.school;
    case 'star':
      return Icons.star;
    case 'palette':
      return Icons.palette;
    case 'shield':
      return Icons.shield;
    case 'person':
    default:
      return Icons.person;
  }
}

Future<void> showProfilePopover({
  required BuildContext context,
  required ProfileRepository profileRepository,
  required TabManager tabManager,
  ExtensionServicePort? extensionService,
}) {
  final isCompact = MediaQuery.sizeOf(context).width < 420;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return Dialog(
        key: AppKeys.profilePopover,
        insetPadding: isCompact
            ? const EdgeInsets.all(12)
            : const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: _ProfilePopoverContent(
            profileRepository: profileRepository,
            tabManager: tabManager,
            extensionService: extensionService,
          ),
        ),
      );
    },
  );
}

class _ProfilePopoverContent extends StatefulWidget {
  const _ProfilePopoverContent({
    required this.profileRepository,
    required this.tabManager,
    this.extensionService,
  });

  final ProfileRepository profileRepository;
  final TabManager tabManager;
  final ExtensionServicePort? extensionService;

  @override
  State<_ProfilePopoverContent> createState() => _ProfilePopoverContentState();
}

class _ProfilePopoverContentState extends State<_ProfilePopoverContent> {
  Future<void> _switchProfile(UserProfile profile) async {
    await widget.profileRepository.switchProfile(profile.id);
    widget.tabManager.switchProfile(profile.id, ensureTab: true);
    try {
      await widget.extensionService?.syncNative(profile.id);
    } catch (_) {
      // Best-effort native sync.
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openProfileEditor({UserProfile? existing}) async {
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return _ProfileEditorDialog(
          profileRepository: widget.profileRepository,
          tabManager: widget.tabManager,
          extensionService: widget.extensionService,
          existing: existing,
        );
      },
    );
    // Creating a profile switches to it; close the popover as switching does.
    if (created == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmDelete(UserProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          scrollable: true,
          title: Text('Delete profile "${profile.name}"?'),
          content: const Text(
            'Bookmarks, history, downloads, and settings for this profile will be removed.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final deleted = await widget.profileRepository.deleteProfile(profile.id);
    if (!deleted) return;
    widget.tabManager.removeProfileTabs(profile.id);
    final nextProfileId = widget.profileRepository.activeProfileId;
    widget.tabManager.switchProfile(nextProfileId, ensureTab: true);
    try {
      await widget.extensionService?.syncNative(nextProfileId);
    } catch (_) {
      // Best-effort native sync.
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.profileRepository,
      builder: (context, _) {
        final theme = Theme.of(context);
        final active = widget.profileRepository.activeProfile;
        final profiles = widget.profileRepository.profiles;
        final canDelete = profiles.length > 1;

        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: <Widget>[
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: Color(active.avatarColorValue),
                      child: Icon(
                        profileIconData(active.avatarIcon),
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            active.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                          Text(
                            'Active profile',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edit profile',
                      icon: const Icon(Icons.edit, size: 18),
                      onPressed: () => _openProfileEditor(existing: active),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 20),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Profiles',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              for (final profile in profiles)
                ListTile(
                  key: AppKeys.profileSwitchItem(profile.id),
                  selected: profile.id == active.id,
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: Color(profile.avatarColorValue),
                    child: Icon(
                      profileIconData(profile.avatarIcon),
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                  title: Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: profile.id == active.id
                      ? const Text('Active')
                      : null,
                  onTap: () => _switchProfile(profile),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      IconButton(
                        tooltip: 'Edit ${profile.name}',
                        icon: const Icon(Icons.edit, size: 17),
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _openProfileEditor(existing: profile),
                      ),
                      IconButton(
                        tooltip: 'Delete ${profile.name}',
                        icon: const Icon(Icons.delete_outline, size: 17),
                        constraints: const BoxConstraints.tightFor(
                          width: 32,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: canDelete
                            ? () => _confirmDelete(profile)
                            : null,
                      ),
                    ],
                  ),
                ),
              const Divider(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: FilledButton.tonalIcon(
                  key: AppKeys.addProfileButton,
                  icon: const Icon(Icons.add),
                  label: const Text('Add profile'),
                  onPressed: () => _openProfileEditor(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ProfileEditorDialog extends StatefulWidget {
  const _ProfileEditorDialog({
    required this.profileRepository,
    required this.tabManager,
    this.extensionService,
    this.existing,
  });

  final ProfileRepository profileRepository;
  final TabManager tabManager;
  final ExtensionServicePort? extensionService;
  final UserProfile? existing;

  @override
  State<_ProfileEditorDialog> createState() => _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends State<_ProfileEditorDialog> {
  late final TextEditingController _nameController;
  late int _selectedColor;
  late String _selectedIcon;
  String? _nameError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _selectedColor = existing?.avatarColorValue ?? kProfileAvatarColors.first;
    _selectedIcon = existing?.avatarIcon ?? kProfileAvatarIcons.first;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final trimmed = _nameController.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _nameError = 'Profile name cannot be empty');
      return;
    }

    final existingId = widget.existing?.id;
    final duplicate = widget.profileRepository.profiles.any(
      (p) =>
          p.id != existingId &&
          p.name.trim().toLowerCase() == trimmed.toLowerCase(),
    );
    if (duplicate) {
      setState(() => _nameError = 'Profile name already exists');
      return;
    }

    setState(() {
      _nameError = null;
      _saving = true;
    });

    if (widget.existing == null) {
      final created = await widget.profileRepository.createProfile(
        name: trimmed,
        avatarColorValue: _selectedColor,
        avatarIcon: _selectedIcon,
        switchToProfile: true,
      );
      widget.tabManager.switchProfile(created.id, ensureTab: true);
      try {
        await widget.extensionService?.syncNative(created.id);
      } catch (_) {
        // Best-effort native sync.
      }
    } else {
      await widget.profileRepository.updateProfile(
        widget.existing!.id,
        name: trimmed,
        avatarColorValue: _selectedColor,
        avatarIcon: _selectedIcon,
      );
    }

    if (mounted) {
      Navigator.of(context).pop(widget.existing == null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      scrollable: true,
      title: Text(isEdit ? 'Edit profile' : 'Create profile'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _nameController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Profile name',
              border: const OutlineInputBorder(),
              errorText: _nameError,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16),
          Text(
            'Theme colour',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final colorValue in kProfileAvatarColors)
                InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => setState(() => _selectedColor = colorValue),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(colorValue),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _selectedColor == colorValue
                            ? Theme.of(context).colorScheme.onSurface
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: _selectedColor == colorValue
                        ? const Icon(Icons.check, size: 16, color: Colors.white)
                        : null,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Avatar icon',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final iconName in kProfileAvatarIcons)
                ChoiceChip(
                  selected: _selectedIcon == iconName,
                  label: Icon(profileIconData(iconName), size: 18),
                  onSelected: (_) => setState(() => _selectedIcon = iconName),
                ),
            ],
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(isEdit ? 'Save' : 'Create'),
        ),
      ],
    );
  }
}
