/// «Perfiles y dietas» (MOB-033): revisión y validación profesional de
/// perfiles nutricionales y versiones de fórmula, y asignación de dietas
/// autorizadas por condición o a un animal.
///
/// Se abre desde «Animales», dentro del navegador que protege la puerta de
/// sesión de MOB-006: queda bajo el bloqueo local de 5 minutos (ADR-004) y
/// se cierra con cualquier cambio de sesión.
///
/// Todo es en línea (reglas 4.1: «Publicación/validación profesional en
/// línea»). La aplicación no calcula raciones ni da por validado lo que el
/// servidor no marca como validado.
library;

import 'package:material_ui/material_ui.dart';

import '../../session/session_controller.dart';
import '../../session/session_models.dart';
import '../../ui/status_views.dart';
import '../animals/animal_fields.dart' show CalendarDate;
import '../animals/animal_service.dart';
import 'animal_diets_page.dart';
import 'assign_diet_page.dart';
import 'diet_grants.dart';
import 'diet_models.dart';
import 'diet_service.dart';
import 'diet_widgets.dart';
import 'formula_review_page.dart';
import 'pending_diet_writes.dart';
import 'profile_review_page.dart';

/// Texto del acceso a «Perfiles y dietas».
const String dietsEntryLabel = 'Perfiles y dietas';

/// Texto del acceso cuando la cuenta ya no tiene concesiones de nutrición
/// pero conserva acciones sin resultado en este rancho.
const String dietsPendingEntryLabel = 'Ver acciones de nutrición pendientes';

/// Acceso a «Perfiles y dietas» para colocar en otra pantalla.
///
/// Se dibuja si el vínculo activo tiene alguna concesión de nutrición, sea
/// cual sea su perfil, o si la cuenta conserva en este rancho acciones sin
/// resultado: perder la concesión no las esconde.
class DietsEntryButton extends StatelessWidget {
  const DietsEntryButton({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    if (session is! ActiveSession) return const SizedBox.shrink();
    final membership = session.activeMembership;
    if (membership == null) return const SizedBox.shrink();
    final writes = PendingDietWritesScope.maybeOf(context);
    final accountId = session.account.id;
    // Lee lo guardado de la cuenta para que, tras reiniciar, sus acciones
    // pendientes sigan dando acceso aunque haya perdido las concesiones.
    // Si la lectura falló, se reintenta al abrir «Perfiles y dietas».
    if (writes != null &&
        !writes.isLoaded(accountId) &&
        !writes.loadFailed(accountId)) {
      writes.load(accountId);
    }
    final grants = DietGrants.of(membership);
    final pending =
        writes != null &&
        writes.pendingFor(session.account.id, membership.ranch.id).isNotEmpty;
    if (!grants.any && !pending) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: OutlinedButton.icon(
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const DietsPage()),
        ),
        icon: const Icon(Icons.grass_outlined),
        label: Text(grants.any ? dietsEntryLabel : dietsPendingEntryLabel),
      ),
    );
  }
}

class DietsPage extends StatelessWidget {
  const DietsPage({super.key, this.today});

  /// Reloj para las pruebas; por omisión, el del teléfono.
  final DateTime Function()? today;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context).state;
    Widget info(String title, String message) => ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        StatusPanel(kind: StatusKind.info, title: title, message: message),
      ],
    );
    final Widget body;
    switch (session) {
      case NoSession():
        body = info(
          'Todavía no hay una sesión iniciada.',
          'Inicia sesión y elige un rancho.',
        );
      case ActiveSession(activeMembership: null):
        body = info(
          'No hay un rancho activo.',
          'Elige el rancho con el que vas a trabajar en «Cuenta y rancho».',
        );
      case ActiveSession(:final account, activeMembership: final membership?):
        final service = DietServiceScope.maybeOf(context);
        final writes = PendingDietWritesScope.maybeOf(context);
        if (service == null || writes == null) {
          body = info(
            'Esta versión no tiene configurado el servidor de OviApp.',
            'Revisar perfiles y asignar dietas se hace en línea. Pide a '
                'quien te entregó la aplicación que la configure.',
          );
        } else {
          body = _DietsView(
            key: ValueKey('${account.id}\u0000${membership.ranch.id}'),
            account: account,
            membership: membership,
            service: service,
            writes: writes,
            animals: AnimalServiceScope.maybeOf(context),
            today: today ?? DateTime.now,
          );
        }
    }
    return Scaffold(
      appBar: AppBar(title: const Text(dietsEntryLabel)),
      body: SafeArea(child: body),
    );
  }
}

class _DietsView extends StatefulWidget {
  const _DietsView({
    super.key,
    required this.account,
    required this.membership,
    required this.service,
    required this.writes,
    required this.animals,
    required this.today,
  });

  final Account account;
  final RanchMembership membership;
  final DietService service;
  final PendingDietWrites writes;
  final AnimalService? animals;
  final DateTime Function() today;

  @override
  State<_DietsView> createState() => _DietsViewState();
}

class _DietsViewState extends State<_DietsView> {
  DietListResult<NutritionProfileView>? _profiles;
  DietListResult<FormulaVersionView>? _formulas;

  /// Nombres de ingredientes para las restricciones de los perfiles. Si no
  /// se pueden consultar, la restricción se muestra sin nombre y no se
  /// ofrece validar ese perfil.
  Map<String, String> _ingredientNames = const {};
  final Map<String, DietNotice> _retryNotices = {};

  String get _accountId => widget.account.id;
  String get _ranchId => widget.membership.ranch.id;
  DietGrants get _grants => DietGrants.of(widget.membership);

  @override
  void initState() {
    super.initState();
    widget.writes.load(_accountId);
    _reload();
  }

  Future<void> _reload() async {
    if (!_grants.canView) return;
    setState(() {
      _profiles = null;
      _formulas = null;
    });
    final results = await Future.wait([
      widget.service.listProfiles(ranchId: _ranchId),
      widget.service.listFormulas(ranchId: _ranchId),
      widget.service.listIngredients(ranchId: _ranchId),
    ]);
    if (!mounted) return;
    setState(() {
      _profiles = results[0] as DietListResult<NutritionProfileView>;
      _formulas = results[1] as DietListResult<FormulaVersionView>;
      _ingredientNames = switch (results[2]) {
        DietListLoaded<IngredientNameView>(:final items) => ingredientNames(
          items,
        ),
        _ => const {},
      };
    });
  }

  List<NutritionProfileView> get _profileItems => switch (_profiles) {
    DietListLoaded(:final items) => items,
    _ => const [],
  };

  List<FormulaVersionView> get _formulaItems => switch (_formulas) {
    DietListLoaded(:final items) => items,
    _ => const [],
  };

  Map<String, NutritionProfileView> get _profilesByKey => {
    for (final profile in _profileItems) profile.key: profile,
  };

  Map<String, FormulaVersionView> get _formulasByKey => {
    for (final formula in _formulaItems) formula.key: formula,
  };

  Future<void> _open(Widget page) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: (_) => page));
    if (mounted) await _reload();
  }

  Future<void> _retry(DietWrite write) async {
    final outcome = await widget.writes.retry(widget.service, write);
    if (!mounted) return;
    setState(() {
      _retryNotices[write.operationId] =
          dietOutcomeNotice(outcome) ??
          const DietNotice(
            StatusKind.success,
            'El servidor aplicó la acción.',
            'La lista se actualizó con lo que registró el servidor.',
          );
    });
    if (outcome is DietWriteApplied) await _reload();
  }

  CalendarDate get _today => CalendarDate.fromDateTime(widget.today());

  @override
  Widget build(BuildContext context) {
    final grants = _grants;
    final writes = widget.writes;
    final pending = writes.pendingFor(_accountId, _ranchId);
    final children = <Widget>[
      const StatusPanel(
        kind: StatusKind.info,
        title: 'Validar y asignar se hace en línea.',
        message:
            'Solo una versión validada por un profesional se presenta como '
            'aprobada. La aplicación no calcula ni sugiere raciones.',
      ),
    ];

    if (writes.loadFailed(_accountId)) {
      children.add(
        StatusPanel(
          kind: StatusKind.error,
          title: 'No se pudieron leer las acciones guardadas en el teléfono.',
          message:
              'Hasta leerlas no se puede validar ni asignar, para no repetir '
              'una acción que quizá ya llegó.',
          actionLabel: 'Reintentar',
          actionIcon: Icons.refresh,
          onAction: () => writes.load(_accountId),
        ),
      );
    }

    if (pending.isNotEmpty || _retryNotices.isNotEmpty) {
      children.add(const DietSectionTitle('Pendientes de nutrición'));
      for (final notice in _retryNotices.values) {
        children.add(notice.panel());
      }
      for (final write in pending) {
        children.add(
          PendingDietWriteCard(
            write: write,
            sending: writes.isInFlight(write.operationId),
            onRetry: () => _retry(write),
          ),
        );
      }
    }

    if (!grants.canView) {
      children.add(
        const StatusPanel(
          kind: StatusKind.info,
          title: 'Tu cuenta no puede consultar nutrición en este rancho.',
          message:
              'Para revisar perfiles, fórmulas o dietas hace falta la '
              'concesión de consulta nutricional. Pídela al dueño.',
        ),
      );
    } else {
      final ready = writes.isLoaded(_accountId);
      if (grants.canAssign) {
        children.add(const DietSectionTitle('Asignar dietas autorizadas'));
        for (final individual in [false, true]) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: FilledButton.tonalIcon(
                onPressed:
                    ready &&
                        _profiles is DietListLoaded &&
                        _formulas is DietListLoaded
                    ? () => _open(
                        AssignDietPage(
                          account: widget.account,
                          membership: widget.membership,
                          service: widget.service,
                          writes: writes,
                          animals: widget.animals,
                          formulas: _formulaItems,
                          profiles: _profilesByKey,
                          individual: individual,
                          today: widget.today,
                        ),
                      )
                    : null,
                icon: Icon(
                  individual ? Icons.person_outline : Icons.groups_outlined,
                ),
                label: Text(
                  individual ? 'Asignar a un animal' : 'Asignar por condición',
                ),
              ),
            ),
          );
        }
      }
      children.add(
        OutlinedButton.icon(
          onPressed: _formulas is DietListLoaded
              ? () => _open(
                  AnimalDietsPage(
                    ranchId: _ranchId,
                    service: widget.service,
                    animals: widget.animals,
                    formulas: _formulasByKey,
                    profiles: _profilesByKey,
                  ),
                )
              : null,
          icon: const Icon(Icons.pets_outlined),
          label: const Text('Consultar dietas de un animal'),
        ),
      );

      children.add(const DietSectionTitle('Perfiles nutricionales'));
      children.addAll(_profileSection(grants));
      children.add(const DietSectionTitle('Versiones de fórmula'));
      children.addAll(_formulaSection(grants));
    }

    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: children,
      ),
    );
  }

  List<Widget> _profileSection(DietGrants grants) {
    final result = _profiles;
    if (result == null) {
      return const [LoadingView(label: 'Cargando perfiles…')];
    }
    if (result is! DietListLoaded<NutritionProfileView>) {
      return [
        dietListProblem(
          result,
          withheldTitle: 'No puedes consultar los perfiles de este rancho.',
          onRetry: _reload,
        ),
      ];
    }
    if (result.items.isEmpty) {
      return const [Text('No hay perfiles nutricionales en este rancho.')];
    }
    return [
      for (final profile in result.items)
        Card(
          child: ListTile(
            title: Text(profileTitle(profile)),
            subtitle: Text(
              '${profile.status.label}\n'
              'Fuente: ${profile.source ?? 'no entregada por el servidor'}\n'
              '${validityLabel(profile.validFrom, profile.validUntil)}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(
              ProfileReviewPage(
                account: widget.account,
                ranchId: _ranchId,
                profile: profile,
                ingredientNames: _ingredientNames,
                grants: grants,
                service: widget.service,
                writes: widget.writes,
                today: _today,
              ),
            ),
          ),
        ),
      if (result.hasMore)
        const Text('Se muestran los primeros 100 perfiles del rancho.'),
    ];
  }

  List<Widget> _formulaSection(DietGrants grants) {
    final result = _formulas;
    if (result == null) {
      return const [LoadingView(label: 'Cargando fórmulas…')];
    }
    if (result is! DietListLoaded<FormulaVersionView>) {
      return [
        dietListProblem(
          result,
          withheldTitle: 'No puedes consultar las fórmulas de este rancho.',
          onRetry: _reload,
        ),
      ];
    }
    if (result.items.isEmpty) {
      return const [Text('No hay fórmulas en este rancho.')];
    }
    final profiles = _profilesByKey;
    return [
      for (final formula in result.items)
        Card(
          child: ListTile(
            title: Text(formulaTitle(formula)),
            subtitle: Text(
              '${formula.status.label}\n'
              '${formula.profileKey == null ? 'Sin perfil destino indicado' : 'Perfil: ${profiles[formula.profileKey] == null ? 'no visible' : profileTitle(profiles[formula.profileKey]!)}'}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(
              FormulaReviewPage(
                account: widget.account,
                ranchId: _ranchId,
                formula: formula,
                profile: formula.profileKey == null
                    ? null
                    : profiles[formula.profileKey],
                ingredientNames: _ingredientNames,
                grants: grants,
                service: widget.service,
                writes: widget.writes,
                today: _today,
              ),
            ),
          ),
        ),
      if (result.hasMore)
        const Text('Se muestran las primeras 100 versiones del rancho.'),
    ];
  }
}
