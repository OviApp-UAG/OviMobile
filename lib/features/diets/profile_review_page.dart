/// Revisión de una versión de perfil nutricional y su validación profesional
/// en línea (MOB-033; DOC-002 §1.6.8 `POST R/nutrition-profiles/{id}/
/// validate/`).
///
/// Muestra fuente, vigencia, condición y límites antes de ofrecer validar.
/// Solo se ofrece con la concesión `nutrition.validate`; el servidor exige
/// además acreditación profesional verificada.
library;

import 'package:material_ui/material_ui.dart';

import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show CalendarDate;
import 'api_diet_service.dart' show profileValidatePath;
import 'diet_evidence.dart';
import 'diet_grants.dart';
import 'diet_models.dart';
import 'diet_service.dart';
import 'diet_widgets.dart';
import 'pending_diet_writes.dart';
import 'validation_form.dart';

/// Destino de la escritura de validación de [profile].
String profileValidationTarget(NutritionProfileView profile) =>
    'profile:${profile.key}';

/// Por qué no se puede validar [profile] hoy; vacío si se puede.
/// [ingredientNames] nombra los ingredientes de sus restricciones: una
/// restricción cuyo ingrediente no se ve impide validar.
List<String> profileValidationBlockers(
  NutritionProfileView profile,
  CalendarDate today, {
  Map<String, String> ingredientNames = const {},
}) => [
  if (profile.status != NutritionStatus.draft)
    'Esta versión ya no es un borrador (${profile.status.label}). Una '
        'versión validada no se modifica; para cambiarla se crea otra.',
  if (!profile.showsSourceAndValidity)
    'El servidor no entregó la fuente o la vigencia de esta versión. No se '
        'valida sin verlas.',
  if (profile.validUntil != null && profile.validUntil!.isBefore(today))
    'Su vigencia ya terminó.',
  if (!profile.hasKnownLimits)
    'La versión no tiene límites conocidos para cada nutriente.',
  if (profile.restrictions.any(
    (r) => !ingredientNames.containsKey(r.ingredientId.toLowerCase()),
  ))
    'Hay restricciones de ingredientes cuyo ingrediente no se puede ver.',
];

class ProfileReviewPage extends StatefulWidget {
  const ProfileReviewPage({
    super.key,
    required this.account,
    required this.ranchId,
    required this.profile,
    this.ingredientNames = const {},
    required this.grants,
    required this.service,
    required this.writes,
    required this.today,
  });

  final Account account;
  final String ranchId;
  final NutritionProfileView profile;
  final Map<String, String> ingredientNames;
  final DietGrants grants;
  final DietService service;
  final PendingDietWrites writes;
  final CalendarDate today;

  @override
  State<ProfileReviewPage> createState() => _ProfileReviewPageState();
}

class _ProfileReviewPageState extends State<ProfileReviewPage> {
  bool _busy = false;
  bool _validated = false;
  DietNotice? _notice;

  NutritionProfileView get _profile => widget.profile;

  Future<void> _validate(String reason, String evidenceId) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    final outcome = await widget.writes.submit(
      service: widget.service,
      accountId: widget.account.id,
      ranchId: widget.ranchId,
      kind: DietWriteKind.profileValidation,
      target: profileValidationTarget(_profile),
      label: 'Validación del perfil ${profileTitle(_profile)}',
      path: profileValidatePath(widget.ranchId, _profile.id),
      content: {
        'base_version': _profile.version,
        'evidence_ids': [evidenceId],
        'motivo': reason,
      },
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _validated = outcome is DietWriteApplied;
      _notice =
          dietOutcomeNotice(outcome) ??
          const DietNotice(
            StatusKind.success,
            'El servidor registró la validación.',
            'Al volver, la lista muestra el estado que guardó el servidor.',
          );
    });
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final resourceId = profile.versionResourceId;
    final pending = widget.writes.forTarget(
      widget.account.id,
      widget.ranchId,
      profileValidationTarget(profile),
    );
    final blockers = [
      ...profileValidationBlockers(
        profile,
        widget.today,
        ingredientNames: widget.ingredientNames,
      ),
      if (!widget.writes.isLoaded(widget.account.id))
        'No se han podido leer las acciones guardadas en el teléfono.',
      if (pending != null)
        'Hay una validación de esta versión sin resultado conocido. '
            'Reintenta desde «Pendientes de nutrición».',
      if (_validated) 'Ya se envió la validación de esta versión.',
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Perfil nutricional')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            Text(
              profileTitle(profile),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            DietFact('Estado', profile.status.label),
            DietFact(
              'Fuente',
              profile.source ?? 'No entregada por el servidor',
            ),
            DietFact(
              'Vigencia',
              validityLabel(profile.validFrom, profile.validUntil),
            ),
            DietFact('Especie', profile.species ?? 'No indicada'),
            DietFact('Condición', profile.conditionLabel),
            if (profile.validatedAt != null)
              DietFact('Validada el', profile.validatedAt!),
            const DietSectionTitle('Límites por nutriente'),
            if (profile.limits.isEmpty) const Text('Sin límites.'),
            for (final limit in profile.limits)
              DietFact(
                '${limit.code} (${dietBaseLabel(limit.base)})',
                limitRangeLabel(limit.min, limit.max, limit.unit),
              ),
            ...restrictionFacts(profile, widget.ingredientNames),
            if (_notice != null) ...[
              const SizedBox(height: 12),
              _notice!.panel(),
            ],
            if (widget.grants.canValidate) ...[
              const DietSectionTitle('Validación profesional'),
              ProfessionalValidationForm(
                blockers: blockers,
                reviewedLabel:
                    'Revisé la fuente, la vigencia, la condición, todos los '
                    'límites y las restricciones de ingredientes de esta '
                    'versión.',
                summary: [
                  'Perfil: ${profileTitle(profile)}',
                  'Fuente: ${profile.source}',
                  'Vigencia: '
                      '${validityLabel(profile.validFrom, profile.validUntil)}',
                  'Condición: ${profile.conditionLabel}',
                ],
                buttonLabel: 'Validar esta versión',
                busy: _busy,
                document: resourceId != null
                    ? (
                        resourceId: resourceId,
                        purpose: DietReviewPurpose.profile,
                        accountId: widget.account.id,
                        ranchId: widget.ranchId,
                      )
                    : null,
                evidenceService: widget.service is DietReviewEvidenceService
                    ? widget.service as DietReviewEvidenceService
                    : null,
                onValidate: _validate,
              ),
            ] else if (profile.status == NutritionStatus.draft)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: StatusPanel(
                  kind: StatusKind.info,
                  title: 'Borrador sin validación profesional.',
                  message:
                      'Solo un profesional con la concesión de validación '
                      'nutricional puede validarlo.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
