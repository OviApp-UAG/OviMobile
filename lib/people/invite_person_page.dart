/// Formulario para invitar a una persona al rancho por teléfono
/// (`POST R/invitations/`, RF-04).
library;

import 'package:material_ui/material_ui.dart';

import '../api/operation_id.dart';
import '../session/session_models.dart';
import '../ui/status_views.dart';
import 'people_grants.dart';
import 'people_models.dart';
import 'people_service.dart';
import 'people_widgets.dart';

/// Envía una acción y entrega su resultado. Lo cumple la página de
/// personas con `PendingPeopleOperations`.
typedef PeopleSubmit = Future<PeopleWriteResult> Function(
  PeopleOperation operation,
);

/// Etiqueta del botón que revisa la invitación antes de enviarla.
const String reviewInvitationLabel = 'Revisar invitación';

/// Etiqueta del botón que confirma la invitación.
const String confirmInvitationLabel = 'Enviar invitación';

/// Explicación de una facultad que quien invita no puede conceder.
const String notHeldByGrantorMessage =
    'No la tienes en este rancho, así que no puedes concederla.';

/// Explicación de una facultad que la persona ya tiene y que quien edita no
/// puede cambiar.
const String keptPermissionMessage =
    'Ya la tiene y se conserva. No puedes cambiarla porque tú no la tienes.';

/// Aviso cuando el servidor no informó los límites del perfil elegido.
const String profileWithoutLimitsMessage =
    'El servidor no informó qué facultades admite este perfil, así que por '
    'ahora no se puede invitar con él.';

/// Invita a una persona al rancho [ranch].
///
/// Nada viene preseleccionado: quien invita elige el perfil y cada facultad.
/// Solo se ofrecen las facultades que el perfil admite hoy y que quien
/// invita puede conceder. Antes de enviar se muestra qué va a pasar.
///
/// Al terminar regresa con el [PeopleWriteResult] cuando la invitación se
/// registró o quedó en duda; un rechazo de datos se muestra aquí, junto al
/// campo.
class InvitePersonPage extends StatefulWidget {
  const InvitePersonPage({
    super.key,
    required this.ranch,
    required this.grantor,
    required this.profiles,
    required this.submit,
    required this.canStart,
  });

  final Ranch ranch;

  /// Vínculo de quien invita en [ranch].
  final RanchMembership grantor;
  final PermissionProfiles profiles;
  final PeopleSubmit submit;

  /// Indica si se puede iniciar una acción sobre un destino (ver
  /// `PendingPeopleOperations.canStart`).
  final bool Function(String targetKey) canStart;

  @override
  State<InvitePersonPage> createState() => _InvitePersonPageState();
}

class _InvitePersonPageState extends State<InvitePersonPage> {
  final _phone = TextEditingController();
  String? _profile;
  final Set<String> _selected = {};
  String? _phoneError;
  String? _profileError;
  String? _permissionsError;
  StatusPanel? _notice;
  bool _sending = false;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Map<String, PermissionOffer> get _offers {
    final profile = _profile;
    return profile == null
        ? const {}
        : permissionOffers(
            grantor: widget.grantor,
            targetProfile: profile,
            profiles: widget.profiles,
          );
  }

  void _chooseProfile(String? profile) {
    setState(() {
      _profile = profile;
      // Las facultades son del perfil elegido: al cambiarlo no se arrastra
      // ninguna de la selección anterior.
      _selected.clear();
      _profileError = null;
      _permissionsError = null;
    });
  }

  Future<void> _review() async {
    final phone = normalizeInvitationPhone(_phone.text);
    final profile = _profile;
    setState(() {
      _notice = null;
      _phoneError = phone == null
          ? 'Escribe el teléfono con + y código de país, hasta 15 dígitos.'
          : null;
      _profileError = profile == null
          ? 'Elige un perfil.'
          : widget.profiles.limitsFor(profile) == null
          ? profileWithoutLimitsMessage
          : null;
      _permissionsError = null;
    });
    if (phone == null || _profileError != null || profile == null) {
      return;
    }
    final operation = PeopleOperation.invite(
      operationId: newOperationId(),
      ranchId: widget.ranch.id,
      ranchName: widget.ranch.name,
      phone: phone,
      profile: profile,
      permissions: sortPermissions(_selected),
    );
    if (!widget.canStart(operation.targetKey)) {
      setState(() {
        _notice = const StatusPanel(
          kind: StatusKind.warning,
          title: 'Ya hay una acción sin resultado para ese teléfono.',
          message:
              'Regresa a «Personas» y consulta su resultado antes de invitar '
              'de nuevo: así no se registra dos veces.',
          liveRegion: true,
        );
      });
      return;
    }
    final confirmed = await confirmPeopleAction(
      context,
      title: 'Confirma la invitación',
      confirmLabel: confirmInvitationLabel,
      body: [
        Text(
          'Vas a invitar a $phone a ${widget.ranch.name} como '
          '${profileLabel(profile).toLowerCase()}.',
        ),
        const SizedBox(height: 12),
        const Text('Al aceptar podrá:'),
        const SizedBox(height: 4),
        PermissionSummary(
          permissions: operation.permissions!,
          emptyText:
              'Nada todavía: no elegiste facultades. Podrás concederlas '
              'después.',
        ),
        const SizedBox(height: 12),
        const Text(
          'La invitación vence en $invitationValidityDays días. '
          '$invitationChannelMessage',
        ),
      ],
    );
    if (!confirmed || !mounted) {
      return;
    }
    setState(() => _sending = true);
    final result = await widget.submit(operation);
    if (!mounted) {
      return;
    }
    setState(() => _sending = false);
    switch (result) {
      case PeopleWriteApplied():
        Navigator.of(context).pop<PeopleWriteResult>(result);
      case PeopleWriteFailed(kind: PeopleFailureKind.outcomeUnknown):
        // Quedó en duda: «Personas» la conserva y ofrece consultar su
        // resultado. Quedarse aquí invitaría a capturarla otra vez.
        Navigator.of(context).pop<PeopleWriteResult>(result);
      case PeopleWriteRejected(:final fieldMessages, :final generalMessages):
        setState(() {
          _phoneError = fieldMessages['telefono'];
          _profileError = fieldMessages['profile'];
          _permissionsError = fieldMessages['permissions'];
          _notice = generalMessages.isEmpty
              ? null
              : StatusPanel(
                  kind: StatusKind.error,
                  title: 'El servidor no aceptó la invitación.',
                  message: generalMessages.join('\n'),
                  liveRegion: true,
                );
        });
      case PeopleWriteFailed(:final message, :final supportReference):
        setState(() {
          _notice = StatusPanel(
            kind: StatusKind.error,
            title: message.title,
            message: '${message.action} No se registró la invitación.',
            supportReference: supportReference,
            liveRegion: true,
          );
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profiles = invitableProfiles(widget.grantor);
    final offers = _offers;
    final notice = _notice;
    return Scaffold(
      appBar: AppBar(title: const Text('Equipo')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                const SectionHeading('Invitar al rancho', large: true),
                const SizedBox(height: 4),
                Text(widget.ranch.name, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 12),
                Text(
                  invitationChannelMessage,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 16),
                if (notice != null) ...[notice, const SizedBox(height: 20)],
                TextField(
                  controller: _phone,
                  enabled: !_sending,
                  keyboardType: TextInputType.phone,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Teléfono de la persona',
                    helperText:
                        'Con + y código de país, por ejemplo +52 33 1234 5678.',
                    helperMaxLines: 3,
                    errorText: _phoneError,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) {
                    if (_phoneError != null) {
                      setState(() => _phoneError = null);
                    }
                  },
                ),
                const SizedBox(height: 20),
                DropdownButtonFormField<String>(
                  key: const ValueKey('perfil-invitado'),
                  initialValue: _profile,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Perfil',
                    helperMaxLines: 3,
                    errorText: _profileError,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                  ),
                  hint: const Text('Elige un perfil'),
                  items: [
                    for (final profile in profiles)
                      DropdownMenuItem(
                        value: profile,
                        child: Text(profileLabel(profile)),
                      ),
                  ],
                  onChanged: _sending ? null : _chooseProfile,
                ),
                const SizedBox(height: 20),
                const SectionHeading('Qué podrá hacer'),
                const SizedBox(height: 8),
                if (_profile == null)
                  Text(
                    'Elige primero el perfil para ver qué facultades admite.',
                    style: theme.textTheme.bodyMedium,
                  )
                else if (offers.isEmpty)
                  StatusPanel(
                    kind: StatusKind.warning,
                    title: 'No hay facultades que conceder para este perfil.',
                    message: widget.profiles.limitsFor(_profile!) == null
                        ? profileWithoutLimitsMessage
                        : 'El perfil no admite ninguna facultad por ahora. '
                              'Puedes enviar la invitación sin facultades.',
                  )
                else
                  PermissionChecklist(
                    offers: offers,
                    selected: _selected,
                    enabled: !_sending,
                    onChanged: (code, value) => setState(() {
                      value ? _selected.add(code) : _selected.remove(code);
                      _permissionsError = null;
                    }),
                  ),
                if (_permissionsError case final error?) ...[
                  const SizedBox(height: 8),
                  Text(
                    error,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (_sending)
                  const LoadingView(label: 'Enviando la invitación…')
                else
                  FilledButton.icon(
                    onPressed: _review,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: const Text(reviewInvitationLabel),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Casillas de las facultades que un perfil admite. Solo se pueden marcar
/// las que quien concede puede otorgar; las demás se muestran con su razón.
class PermissionChecklist extends StatelessWidget {
  const PermissionChecklist({
    super.key,
    required this.offers,
    required this.selected,
    required this.onChanged,
    this.kept = const {},
    this.enabled = true,
  });

  final Map<String, PermissionOffer> offers;
  final Set<String> selected;

  /// Facultades que la persona ya tiene y que quien edita no puede conceder
  /// ni retirar: se muestran marcadas y fijas, porque se conservan.
  final Set<String> kept;
  final void Function(String code, bool value) onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final unknown = offers.values
        .where((offer) => offer == PermissionOffer.unknownCode)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: code, value: offer) in offers.entries)
          if (permissionLabel(code) case final label?)
            CheckboxListTile(
              key: ValueKey('facultad-$code'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: selected.contains(code) || kept.contains(code),
              title: Text(label),
              subtitle: offer != PermissionOffer.notHeldByGrantor
                  ? null
                  : Text(
                      kept.contains(code)
                          ? keptPermissionMessage
                          : notHeldByGrantorMessage,
                    ),
              onChanged: enabled && offer == PermissionOffer.available
                  ? (value) => onChanged(code, value ?? false)
                  : null,
            ),
        if (unknown > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              unknown == 1
                  ? 'El perfil admite 1 facultad más que esta versión no '
                        'reconoce; no se puede conceder desde aquí.'
                  : 'El perfil admite $unknown facultades más que esta '
                        'versión no reconoce; no se pueden conceder desde '
                        'aquí.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
