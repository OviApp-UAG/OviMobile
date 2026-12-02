import 'package:material_ui/material_ui.dart';

import '../../api/connection_status.dart';
import '../../session/session_controller.dart';
import '../../ui/status_views.dart';
import 'commercial_models.dart';
import 'commercial_scope.dart';
import 'commercial_service.dart';

const String commercialPermissionPrepare = 'commercial.prepare';
const String commercialPermissionPublish = 'commercial.publish';

/// Entrada compartida por Inicio y Cuenta y rancho.
class CommercialEntryButton extends StatelessWidget {
  const CommercialEntryButton({super.key});

  @override
  Widget build(BuildContext context) {
    final service = CommercialServiceScope.maybeOf(context);
    final state = SessionScope.of(context).state;
    if (service == null || state is! ActiveSession) {
      return const SizedBox.shrink();
    }
    final membership = state.activeMembership;
    if (membership == null) return const SizedBox.shrink();
    final owner = membership.profile == 'OWNER';
    final prepare = membership.permissions.contains(
      commercialPermissionPrepare,
    );
    if (!owner && !prepare) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const CommercialPage()),
      ),
      icon: const Icon(Icons.storefront_outlined),
      label: const Text('Ofertas comerciales'),
    );
  }
}

class CommercialPage extends StatefulWidget {
  const CommercialPage({super.key});

  @override
  State<CommercialPage> createState() => _CommercialPageState();
}

class _CommercialPageState extends State<CommercialPage> {
  final _animal = TextEditingController();
  final _description = TextEditingController();
  final _photos = TextEditingController();
  final _price = TextEditingController();
  final _municipality = TextEditingController();
  final _contact = TextEditingController();
  final _movement = TextEditingController();
  final _fields = <PublicOfferField>{PublicOfferField.description};
  OfferVisibility _visibility = OfferVisibility.association;
  bool _askingPrice = true;
  bool _externalConfirmed = false;
  bool _contactConsent = false;
  String _contactChannel = 'PHONE';
  bool _busy = false;
  String? _notice;
  List<CommercialOffer> _offers = const [];
  CommercialOffer? _createdDraft;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _animal.dispose();
    _description.dispose();
    _photos.dispose();
    _price.dispose();
    _municipality.dispose();
    _contact.dispose();
    _movement.dispose();
    super.dispose();
  }

  ActiveSession? get _session {
    final state = SessionScope.of(context).state;
    return state is ActiveSession ? state : null;
  }

  bool get _online => ConnectionScope.of(context).status is ConnectionAvailable;

  bool get _owner => _session?.activeMembership?.profile == 'OWNER';

  bool get _canPrepare =>
      _owner ||
      (_session?.effectivePermissions.contains(commercialPermissionPrepare) ??
          false);

  bool get _canPublish =>
      _owner &&
      (_session?.effectivePermissions.contains(commercialPermissionPublish) ??
          false);

  CommercialService? get _service => CommercialServiceScope.maybeOf(context);

  String? get _ranchId => _session?.activeRanch?.id;

  Future<void> _load() async {
    final service = _service;
    final ranchId = _ranchId;
    if (service == null || ranchId == null || !_online) return;
    setState(() => _busy = true);
    final result = await service.listOffers(ranchId: ranchId);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result is CommercialListLoaded) _offers = result.offers;
      if (result is CommercialFailed) _notice = result.message;
    });
  }

  CommercialOfferDraft? _readDraft() {
    final rawPrice = int.tryParse(_price.text.trim());
    final offer = CommercialOfferDraft(
      animalId: _animal.text,
      description: _description.text,
      photoIds: _photos.text
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty),
      publicFields: _fields,
      visibility: _visibility,
      askingPrice: _askingPrice,
      priceMxn: _askingPrice ? null : rawPrice,
      municipality: _municipality.text.trim().isEmpty
          ? null
          : _municipality.text,
      externalPublicationConfirmed: _externalConfirmed,
      contactChannel: _contactChannel,
      contactValue: _contact.text.trim().isEmpty ? null : _contact.text,
      contactConsent: _contactConsent,
    );
    if (offer.validationError case final error?) {
      setState(() => _notice = error);
      return null;
    }
    if (!_askingPrice && rawPrice == null) {
      setState(() => _notice = 'El precio debe ser un importe entero en MXN.');
      return null;
    }
    return offer;
  }

  Future<void> _createAndPublish() async {
    if (!_online) {
      setState(
        () => _notice = 'Conéctate a OviAPI para crear o publicar una oferta.',
      );
      return;
    }
    if (!_canPrepare) return;
    final draft = _readDraft();
    if (draft == null) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final service = _service!;
    final ranchId = _ranchId!;
    final created = await service.createDraft(
      ranchId: ranchId,
      draft: draft,
      online: _online,
    );
    if (!mounted) return;
    if (created is! CommercialSucceeded) {
      setState(() {
        _busy = false;
        _notice = (created as CommercialFailed).message;
      });
      return;
    }
    var finalOffer = created.offer;
    if (_canPublish && _owner) {
      final published = await service.publish(
        ranchId: ranchId,
        offerId: finalOffer.id,
        confirmedFields: draft.publicFields,
        confirmedAudience: draft.visibility,
        ownerConfirmed: true,
        online: _online,
      );
      if (published is CommercialSucceeded) {
        finalOffer = published.offer;
      } else {
        setState(() {
          _busy = false;
          _createdDraft = finalOffer;
          _notice = (published as CommercialFailed).message;
        });
        return;
      }
    }
    setState(() {
      _busy = false;
      _createdDraft = finalOffer.status == OfferStatus.draft
          ? finalOffer
          : null;
      _offers = [
        finalOffer,
        ..._offers.where((offer) => offer.id != finalOffer.id),
      ];
      _notice = finalOffer.status == OfferStatus.published
          ? 'Oferta publicada. La API mantiene la disponibilidad vinculada al animal.'
          : 'Borrador creado. El dueño debe confirmar su publicación en línea.';
    });
  }

  Future<void> _publishDraft(CommercialOffer offer) async {
    if (!_online || !_owner) return;
    final fields = _fields.toList();
    if (fields.isEmpty) {
      setState(() => _notice = 'Elige los campos públicos antes de publicar.');
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await _service!.publish(
      ranchId: _ranchId!,
      offerId: offer.id,
      confirmedFields: fields,
      confirmedAudience: _visibility,
      ownerConfirmed: true,
      online: _online,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result is CommercialSucceeded) {
        _offers = [
          result.offer,
          ..._offers.where((item) => item.id != offer.id),
        ];
        _createdDraft = null;
        _notice = 'Oferta publicada.';
      } else {
        _notice = (result as CommercialFailed).message;
      }
    });
  }

  Future<void> _reserve(CommercialOffer offer) async {
    if (!_online) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await _service!.reserve(
      ranchId: _ranchId!,
      offerId: offer.id,
      online: _online,
    );
    _applyAction(result, offer);
  }

  Future<void> _pause(CommercialOffer offer) async {
    if (!_online) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await _service!.pause(
      ranchId: _ranchId!,
      offerId: offer.id,
      reason: 'Pausa solicitada por el dueño',
      online: _online,
    );
    _applyAction(result, offer);
  }

  Future<void> _close(CommercialOffer offer) async {
    if (!_online) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final movementId = _movement.text.trim();
    final result = await _service!.close(
      ranchId: _ranchId!,
      offerId: offer.id,
      reason: movementId.isEmpty ? 'Retirada por el dueño' : 'Venta confirmada',
      movementId: movementId.isEmpty ? null : movementId,
      online: _online,
    );
    _applyAction(result, offer);
  }

  void _applyAction(CommercialResult result, CommercialOffer previous) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result is CommercialSucceeded) {
        _offers = [
          result.offer,
          ..._offers.where((offer) => offer.id != previous.id),
        ];
        _notice = result.offer.status == OfferStatus.reserved
            ? 'Reserva comercial registrada. No cambió la propiedad ni se creó un cobro.'
            : 'Estado de la oferta actualizado.';
      } else {
        _notice = (result as CommercialFailed).message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final service = _service;
    if (session == null || session.activeMembership == null) {
      return const Scaffold(
        body: StatusPanel(
          kind: StatusKind.info,
          title: 'No hay un rancho activo.',
          message: 'Elige un rancho para consultar sus ofertas.',
        ),
      );
    }
    if (service == null || !_canPrepare) {
      return const Scaffold(
        body: StatusPanel(
          kind: StatusKind.warning,
          title: 'Sin permiso comercial.',
          message: 'El dueño debe conceder permiso comercial en este rancho.',
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Ofertas comerciales')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        children: [
          const StatusPanel(
            kind: StatusKind.info,
            title: 'Publicación y disponibilidad',
            message: 'La publicación y los cambios requieren conexión. El servidor cierra la disponibilidad al registrar venta, muerte, sacrificio, salida o retiro del permiso.',
          ),
          if (!_online) ...[
            const SizedBox(height: 12),
            const StatusPanel(
              kind: StatusKind.warning,
              title: 'Sin conexión activa.',
              message: 'No puedes publicar, reservar ni cambiar ofertas sin respuesta vigente de OviAPI.',
            ),
          ],
          if (_notice != null) ...[
            const SizedBox(height: 12),
            StatusPanel(
              kind: StatusKind.info,
              title: 'Estado de la oferta',
              message: _notice!,
              liveRegion: true,
            ),
          ],
          const SizedBox(height: 16),
          const SectionHeading('Preparar oferta', large: true),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('animal-id'),
            controller: _animal,
            decoration: const InputDecoration(
              labelText: 'ID del animal activo',
              helperText: 'Selecciona el animal de este rancho; OviAPI vuelve a validar que siga disponible.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('description'),
            controller: _description,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Descripción visible',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('photo-ids'),
            controller: _photos,
            decoration: const InputDecoration(
              labelText: 'IDs de fotos autorizadas',
              helperText: 'Separa los IDs de archivos autorizados con comas.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('municipality'),
            controller: _municipality,
            decoration: const InputDecoration(
              labelText: 'Municipio aproximado',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          const Text('Campos públicos que confirmas'),
          for (final field in PublicOfferField.values)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _fields.contains(field),
              title: Text(field.label),
              onChanged: (value) => setState(
                () =>
                    value == true ? _fields.add(field) : _fields.remove(field),
              ),
            ),
          const Divider(),
          const Text('Visibilidad'),
          DropdownButtonFormField<OfferVisibility>(
            initialValue: _visibility,
            decoration: const InputDecoration(labelText: 'Alcance visible'),
            items: [
              for (final visibility in OfferVisibility.values)
                DropdownMenuItem(
                  value: visibility,
                  child: Text(visibility.label),
                ),
            ],
            onChanged: (value) => setState(() {
              _visibility = value ?? OfferVisibility.association;
              if (_visibility == OfferVisibility.association) {
                _externalConfirmed = false;
              }
            }),
          ),
          if (_visibility == OfferVisibility.external)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _externalConfirmed,
              title: const Text(
                'Confirmo expresamente, como dueño, la publicación fuera de la asociación y los campos anteriores.',
              ),
              onChanged: (value) =>
                  setState(() => _externalConfirmed = value ?? false),
            ),
          const Divider(),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Precio a consultar'),
            value: _askingPrice,
            onChanged: (value) => setState(() => _askingPrice = value),
          ),
          if (!_askingPrice)
            TextField(
              controller: _price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Precio en MXN',
                prefixText: r'$ ',
                border: OutlineInputBorder(),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('contact-value'),
            controller: _contact,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Contacto propio autorizado',
              helperText:
                  'No publiques teléfonos de trabajadores u otras personas.',
              border: OutlineInputBorder(),
            ),
          ),
          if (_contact.text.trim().isNotEmpty) ...[
            DropdownButtonFormField<String>(
              initialValue: _contactChannel,
              decoration: const InputDecoration(labelText: 'Canal de contacto'),
              items: const [
                DropdownMenuItem(
                  value: 'PHONE',
                  child: Text('Teléfono propio'),
                ),
                DropdownMenuItem(value: 'EMAIL', child: Text('Correo propio')),
              ],
              onChanged: (value) =>
                  setState(() => _contactChannel = value ?? 'PHONE'),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _contactConsent,
              title: const Text('Autorizo publicar este contacto propio.'),
              onChanged: (value) =>
                  setState(() => _contactConsent = value ?? false),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy || !_online ? null : _createAndPublish,
            icon: const Icon(Icons.publish),
            label: Text(
              _canPublish
                  ? 'Crear borrador y publicar'
                  : 'Crear borrador para el dueño',
            ),
          ),
          if (_createdDraft != null && _canPublish) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy || !_online
                  ? null
                  : () => _publishDraft(_createdDraft!),
              child: const Text('Confirmar y publicar borrador'),
            ),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              const Expanded(
                child: SectionHeading('Ofertas del ámbito', large: true),
              ),
              IconButton(
                onPressed: _busy || !_online ? null : _load,
                tooltip: 'Actualizar ofertas',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_offers.isEmpty && !_busy)
            const Text('No hay ofertas disponibles para mostrar.'),
          for (final offer in _offers) _offerCard(offer),
        ],
      ),
    );
  }

  Widget _offerCard(CommercialOffer offer) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Animal ${offer.animalId}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text('${offer.status.label} · ${offer.visibility.label}'),
          Text(
            offer.priceOnRequest
                ? 'Precio a consultar'
                : 'Precio: \$${offer.priceMxn} MXN',
          ),
          if (offer.status == OfferStatus.published)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy || !_online ? null : () => _reserve(offer),
                  child: const Text('Reservar'),
                ),
                TextButton(
                  onPressed: _busy || !_online ? null : () => _pause(offer),
                  child: const Text('Pausar'),
                ),
                TextButton(
                  onPressed: _busy || !_online ? null : () => _close(offer),
                  child: const Text('Cerrar'),
                ),
              ],
            ),
          if (offer.status == OfferStatus.reserved)
            const Text(
              'La reserva no transfiere la propiedad ni cobra dinero.',
            ),
          if (offer.status == OfferStatus.published ||
              offer.status == OfferStatus.reserved)
            TextField(
              controller: _movement,
              decoration: const InputDecoration(
                labelText:
                    'ID de movimiento MOB-037 (solo al cerrar por venta)',
                helperText: 'La venta requiere el movimiento formal confirmado. Vacío cierra por retiro, no por venta.',
              ),
            ),
        ],
      ),
    ),
  );
}
