import 'package:material_ui/material_ui.dart';

import '../../affiliations/affiliation_models.dart';
import '../../affiliations/affiliation_scope.dart';
import '../../affiliations/affiliation_service.dart';
import '../../api/connection_status.dart';
import '../../api/operation_id.dart';
import '../../session/session_controller.dart';
import '../../ui/status_views.dart';
import '../animals/animal_models.dart';
import '../animals/animal_service.dart';
import '../evidence/evidence_models.dart';
import '../pending_reviews/pending_review_scope.dart';
import 'commercial_models.dart';
import 'commercial_scope.dart';
import 'commercial_service.dart';

const String commercialPermissionRead = 'movement.read';
const String commercialPermissionPrepare = 'movement.draft';
const String commercialPermissionPublish = 'movement.confirm';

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
    if (!owner &&
        !prepare &&
        !membership.permissions.contains(commercialPermissionRead) &&
        !membership.permissions.contains(commercialPermissionPublish)) {
      return const SizedBox.shrink();
    }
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
  final _folio = TextEditingController();
  AnimalRecord? _animal;
  final _description = TextEditingController();
  final _photos = <String>[];
  ({ProcessedEvidenceImage image, String fileId, String operationId})?
  _pendingPhoto;
  bool _photoAttempted = false;
  final _price = TextEditingController();
  final _municipality = TextEditingController();
  final _contact = TextEditingController();
  final _fields = <PublicOfferField>{PublicOfferField.description};
  bool _askingPrice = true;
  bool _contactConsent = false;
  String _contactChannel = 'PHONE';
  bool _busy = false;
  String? _notice;
  List<CommercialOffer> _offers = const [];
  CommercialOffer? _createdDraft;
  CommercialOfferDraft? _pendingDraft;
  final _operationIds = <(String, int, String), String>{};
  final _confirmedFields = <(String, int), List<PublicOfferField>>{};

  String _operation(CommercialOffer offer, String action) => _operationIds
      .putIfAbsent((offer.id, offer.version, action), newOperationId);

  void _settle(CommercialOffer offer, String action, CommercialResult result) {
    if (result is! CommercialFailed || !result.unknownOutcome) {
      _operationIds.remove((offer.id, offer.version, action));
      if (action == 'publish') {
        _confirmedFields.remove((offer.id, offer.version));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _folio.dispose();
    _description.dispose();
    _price.dispose();
    _municipality.dispose();
    _contact.dispose();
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

  bool get _canManage =>
      _owner ||
      (_session?.effectivePermissions.contains(commercialPermissionPublish) ??
          false);

  bool get _canRead =>
      _session?.effectivePermissions.contains(commercialPermissionRead) ??
      false;

  bool get _canUploadPhotos =>
      _session?.effectivePermissions.contains(commercialPermissionPrepare) ??
      false;

  CommercialService? get _service => CommercialServiceScope.maybeOf(context);

  String? get _ranchId => _session?.activeRanch?.id;

  Future<void> _load() async {
    final service = _service;
    final ranchId = _ranchId;
    if (service == null || ranchId == null || !_online || !_canRead || _busy) {
      return;
    }
    final before = _session;
    setState(() => _busy = true);
    final result = await service.listOffers(ranchId: ranchId);
    if (!mounted || !identical(_session, before)) return;
    setState(() {
      _busy = false;
      if (result is CommercialListLoaded) _offers = result.offers;
      if (result is CommercialFailed) _notice = result.message;
    });
  }

  Future<void> _findAnimal() async {
    final animalService = AnimalServiceScope.maybeOf(context);
    final ranchId = _ranchId;
    final folio = _folio.text.trim().toUpperCase();
    if (animalService == null ||
        ranchId == null ||
        !_online ||
        _busy ||
        folio.isEmpty) {
      return;
    }
    final before = _session;
    setState(() {
      _busy = true;
      _animal = null;
      _photos.clear();
      _pendingPhoto = null;
      _photoAttempted = false;
      _notice = null;
    });
    final found = await animalService.listAnimals(
      ranchId: ranchId,
      folio: folio,
    );
    if (!mounted || !identical(_session, before)) return;
    final matches = found is AnimalListLoaded && !found.fromDevice
        ? found.animals
              .where(
                (animal) =>
                    animal.folio.toUpperCase() == folio &&
                    animal.inventory == InventoryState.active,
              )
              .toList()
        : const <AnimalRecord>[];
    setState(() {
      _busy = false;
      _animal = matches.length == 1 ? matches.single : null;
      if (_animal == null) {
        _notice =
            'No se encontró un ovino activo con ese folio en este rancho.';
      }
    });
  }

  Future<void> _uploadPhoto() async {
    final animal = _animal;
    final controller = SessionScope.of(context);
    final before = controller.state;
    final service = _service;
    final platform = PendingReviewScope.maybeOf(context);
    final source = platform?.evidenceSource;
    if (animal == null ||
        before is! ActiveSession ||
        before.activeRanch == null ||
        service is! CommercialPhotoUploader ||
        platform == null ||
        source == null ||
        !_canUploadPhotos ||
        !_online ||
        _busy ||
        _photos.length >= 10) {
      return;
    }
    final uploader = service as CommercialPhotoUploader;
    bool canSend() =>
        mounted && identical(controller.state, before) && _animal == animal;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      if (_pendingPhoto == null) {
        final bytes = await source.select((
          accountId: before.account.id,
          ranchId: before.activeRanch!.id,
          resourceId: animal.id,
        ));
        if (bytes == null || !canSend()) return;
        final image = await platform.imageProcessor.process(bytes);
        if (!canSend()) return;
        _pendingPhoto = (
          image: image,
          fileId: newOperationId(),
          operationId: newOperationId(),
        );
        // La selección puede exigir volver a desbloquear la app. El
        // usuario confirma el envío en un gesto separado.
        return;
      }
      final pending = _pendingPhoto!;
      _photoAttempted = true;
      final accepted = await uploader.uploadCommercialPhoto(
        animalId: animal.id,
        fileId: pending.fileId,
        operationId: pending.operationId,
        image: pending.image,
        canSend: canSend,
      );
      if (!canSend()) return;
      setState(() {
        if (accepted) {
          _photos.add(pending.fileId);
          _pendingPhoto = null;
          _photoAttempted = false;
        } else {
          _notice =
              'No se confirmó la foto. Comprueba la conexión y reintenta.';
        }
      });
    } on Exception {
      if (canSend()) setState(() => _notice = 'No se pudo adjuntar la foto.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  CommercialOfferDraft? _readDraft() {
    final animal = _animal;
    if (animal == null) {
      setState(() => _notice = 'Busca un ovino activo por su folio.');
      return null;
    }
    final priceText = _price.text.trim().replaceAll(',', '.');
    final rawPrice = RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(priceText)
        ? num.parse(priceText)
        : null;
    final offer = CommercialOfferDraft(
      animalId: animal.id,
      description: _description.text,
      photoIds: _photos,
      publicFields: _fields,
      visibility: OfferVisibility.association,
      askingPrice: _askingPrice,
      priceMxn: _askingPrice ? null : rawPrice,
      municipality: _municipality.text.trim().isEmpty
          ? null
          : _municipality.text,
      externalPublicationConfirmed: false,
      contactChannel: _contactChannel,
      contactValue: _contact.text.trim().isEmpty ? null : _contact.text,
      contactConsent: _contactConsent,
    );
    if (offer.validationError case final error?) {
      setState(() => _notice = error);
      return null;
    }
    if (!_askingPrice && rawPrice == null) {
      setState(() => _notice = 'El precio admite hasta dos decimales en MXN.');
      return null;
    }
    return offer;
  }

  Future<void> _createDraft() async {
    if (!_online) {
      setState(
        () => _notice = 'Conéctate para crear o publicar una oferta.',
      );
      return;
    }
    if (!_canPrepare || _busy) return;
    final before = _session;
    final draft = _pendingDraft ?? _readDraft();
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
    if (!mounted || !identical(_session, before)) return;
    if (created is! CommercialSucceeded) {
      setState(() {
        _busy = false;
        final failure = created as CommercialFailed;
        _pendingDraft = failure.unknownOutcome ? draft : null;
        _notice = failure.message;
      });
      return;
    }
    final finalOffer = created.offer;
    setState(() {
      _busy = false;
      _pendingDraft = null;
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
    final ranchId = _ranchId;
    final affiliations = AffiliationScope.maybeOf(context)?.service;
    if (!_online || !_canPublish || _busy || ranchId == null) return;
    if (offer.photoIds.isEmpty) {
      setState(
        () => _notice = 'La oferta necesita una foto comercial confirmada antes de publicar.',
      );
      return;
    }
    if (affiliations == null) {
      setState(
        () => _notice = 'No se pudo consultar la afiliación del rancho.',
      );
      return;
    }
    final before = _session;
    final key = (offer.id, offer.version);
    final fields = _confirmedFields[key] ?? _fields.toList(growable: false);
    setState(() {
      _busy = true;
      _notice = null;
    });
    String? associationId;
    var page = 1;
    while (mounted && identical(_session, before)) {
      final result = await affiliations.listAffiliations(ranchId, page: page);
      if (result is! AffiliationListLoaded) break;
      for (final a in result.affiliations) {
        if (a.status == AffiliationStatus.active) {
          associationId = a.associationId;
          break;
        }
      }
      if (associationId != null || !result.hasNext || page >= 100) break;
      page++;
    }
    if (!mounted || !identical(_session, before)) return;
    if (associationId == null) {
      setState(() {
        _busy = false;
        _notice =
            'Confirma que el rancho tiene una afiliación activa para publicar.';
      });
      return;
    }
    setState(() => _busy = false);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmar publicación'),
        content: Text(
          'Alcance: ${offer.visibility.label}.\n\n'
          'Se mostrarán la descripción, las fotos, el municipio y el '
          'contacto autorizado. ${fields.where((field) => field != PublicOfferField.description).map((field) => field.label).join(', ')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Publicar oferta'),
          ),
        ],
      ),
    );
    if (!mounted || !identical(_session, before)) return;
    if (confirmed != true || !_canPublish || !_online) return;
    setState(() => _busy = true);
    _confirmedFields[key] = fields;
    final result = await _service!.publish(
      ranchId: ranchId,
      offerId: offer.id,
      baseVersion: offer.version,
      associationId: associationId,
      operationId: _operation(offer, 'publish'),
      confirmedFields: fields,
      confirmedAudience: offer.visibility,
      ownerConfirmed: true,
      online: _online,
    );
    if (!mounted || !identical(_session, before)) return;
    _settle(offer, 'publish', result);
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
    if (!_online || !_canManage || _busy) return;
    final before = _session;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await _service!.reserve(
      ranchId: _ranchId!,
      offerId: offer.id,
      baseVersion: offer.version,
      operationId: _operation(offer, 'reserve'),
      online: _online,
    );
    if (!mounted || !identical(_session, before)) return;
    _settle(offer, 'reserve', result);
    _applyAction(result, offer);
  }

  Future<void> _pause(CommercialOffer offer) async {
    if (!_online || !_canManage || _busy) return;
    final before = _session;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await _service!.pause(
      ranchId: _ranchId!,
      offerId: offer.id,
      baseVersion: offer.version,
      operationId: _operation(offer, 'pause'),
      reason: 'Pausa solicitada por el dueño',
      online: _online,
    );
    if (!mounted || !identical(_session, before)) return;
    _settle(offer, 'pause', result);
    _applyAction(result, offer);
  }

  Future<void> _close(CommercialOffer offer) async {
    if (!_online || !_canManage || _busy) return;
    final before = _session;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final result = await _service!.close(
      ranchId: _ranchId!,
      offerId: offer.id,
      baseVersion: offer.version,
      operationId: _operation(offer, 'close'),
      reason: 'Retiro de la oferta comercial',
      online: _online,
    );
    if (!mounted || !identical(_session, before)) return;
    _settle(offer, 'close', result);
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
    if (service == null || (!_canPrepare && !_canRead && !_canManage)) {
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
          SectionHeading(session.activeMembership!.ranch.name, large: true),
          if (!_online) ...[
            const SizedBox(height: 12),
            const StatusPanel(
              kind: StatusKind.warning,
              title: 'Sin conexión',
              message: 'Conéctate para publicar, reservar o cambiar una oferta.',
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
          if (_canPrepare && _pendingDraft == null) ...[
            const SizedBox(height: 16),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('Preparar una oferta'),
              subtitle: const Text('Selecciona el ovino y guarda un borrador'),
              children: [
                TextField(
                  key: const ValueKey('offer-folio'),
                  controller: _folio,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) {
                    if (!_busy && _online) _findAnimal();
                  },
                  onChanged: (_) => setState(() {
                    _animal = null;
                    _photos.clear();
                    _pendingPhoto = null;
                    _photoAttempted = false;
                  }),
                  decoration: const InputDecoration(
                    labelText: 'Folio del ovino',
                    border: OutlineInputBorder(),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _busy || !_online ? null : _findAnimal,
                  icon: const Icon(Icons.search),
                  label: const Text('Buscar ovino'),
                ),
                if (_animal case final selected?)
                  Text('Ovino seleccionado: ${selected.folio}'),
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
                if (_canUploadPhotos &&
                    PendingReviewScope.maybeOf(context)?.evidenceSource != null)
                  OutlinedButton.icon(
                    onPressed:
                        _busy || !_online || _animal == null || _photos.length >= 10
                        ? null
                        : _uploadPhoto,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: Text(
                      _pendingPhoto == null
                          ? 'Adjuntar foto'
                          : _photoAttempted
                          ? 'Reintentar foto'
                          : 'Enviar foto',
                    ),
                  )
                else
                  const Text(
                    'Para publicar, adjunta una foto desde una cuenta y un dispositivo autorizados.',
                  ),
                if (_photos.isNotEmpty) Text('${_photos.length} fotos confirmadas'),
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
                const SectionHeading('Información visible en la asociación'),
                for (final field in PublicOfferField.values.where(
                  (field) => field != PublicOfferField.description,
                ))
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _fields.contains(field),
                    title: Text(field.label),
                    onChanged: (value) => setState(
                      () => value == true
                          ? _fields.add(field)
                          : _fields.remove(field),
                    ),
                  ),
                const Divider(),
                const SectionHeading('Contacto y precio'),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Precio a consultar'),
                  value: _askingPrice,
                  onChanged: (value) => setState(() => _askingPrice = value),
                ),
                if (!_askingPrice)
                  TextField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Precio en MXN',
                      prefixText: r'$ ',
                      border: OutlineInputBorder(),
                    ),
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _contactChannel,
                  decoration: const InputDecoration(
                    labelText: 'Canal de contacto',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'PHONE',
                      child: Text('Teléfono propio'),
                    ),
                    DropdownMenuItem(
                      value: 'EMAIL',
                      child: Text('Correo propio'),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _contactChannel = value ?? 'PHONE'),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('contact-value'),
                  controller: _contact,
                  keyboardType: _contactChannel == 'EMAIL'
                      ? TextInputType.emailAddress
                      : TextInputType.phone,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Contacto propio autorizado',
                    helperText:
                        'No publiques teléfonos de trabajadores u otras personas.',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_contact.text.trim().isNotEmpty)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _contactConsent,
                    title: const Text('Autorizo publicar este contacto propio.'),
                    onChanged: (value) =>
                        setState(() => _contactConsent = value ?? false),
                  ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy || !_online ? null : _createDraft,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Guardar borrador'),
                ),
              ],
            ),
          ],
          if (_pendingDraft != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy || !_online ? null : _createDraft,
              child: const Text('Reintentar el mismo borrador'),
            ),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              const Expanded(
                child: SectionHeading('Ofertas del rancho'),
              ),
              IconButton(
                onPressed: _busy || !_online || !_canRead ? null : _load,
                tooltip: 'Actualizar ofertas',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_offers.isEmpty && !_busy)
            const StatusPanel(
              kind: StatusKind.empty,
              title: 'Sin ofertas disponibles',
              message: 'Aquí podrás consultar las ofertas que estén a tu alcance.',
            ),
          for (final offer in _offers) _offerRow(offer),
          const Text(
            'La disponibilidad cambia al registrar una venta, salida o baja, '
            'o cuando se retira el acceso.',
          ),
        ],
      ),
    );
  }

  Widget _offerRow(CommercialOffer offer) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            offer.publicFolio == null
                ? (offer.description.isEmpty
                      ? 'Oferta de ovino'
                      : offer.description)
                : 'Ovino ${offer.publicFolio}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text('${offer.status.label} · ${offer.visibility.label}'),
          if (!offer.available &&
              (offer.status == OfferStatus.published ||
                  offer.status == OfferStatus.reserved))
            const Text('Esta oferta ya no está disponible.'),
          Text(
            offer.priceOnRequest
                ? 'Precio a consultar'
                : 'Precio: \$${offer.priceMxn} MXN',
          ),
          if (offer.publicFolio != null && offer.description.isNotEmpty)
            Text(offer.description),
          if (_canPublish &&
              (offer.ranchId == _ranchId || offer.id == _createdDraft?.id) &&
              (offer.status == OfferStatus.draft ||
                  offer.status == OfferStatus.paused))
            OutlinedButton(
              onPressed: _busy || !_online || offer.photoIds.isEmpty
                  ? null
                  : () => _publishDraft(offer),
              child: const Text('Confirmar y publicar borrador'),
            ),
          if (_canManage &&
              offer.ranchId == _ranchId &&
              (offer.status == OfferStatus.published ||
                  offer.status == OfferStatus.reserved ||
                  offer.status == OfferStatus.paused))
            Wrap(
              spacing: 8,
              children: [
                if (offer.status == OfferStatus.published && offer.available)
                  TextButton(
                    onPressed: _busy || !_online ? null : () => _reserve(offer),
                    child: const Text('Reservar'),
                  ),
                if (offer.status != OfferStatus.paused)
                  TextButton(
                    onPressed: _busy || !_online ? null : () => _pause(offer),
                    child: const Text('Pausar'),
                  ),
                TextButton(
                  onPressed: _busy || !_online ? null : () => _close(offer),
                  child: const Text('Retirar oferta'),
                ),
              ],
            ),
          if (offer.status == OfferStatus.reserved)
            const Text(
              'La reserva no transfiere la propiedad ni cobra dinero.',
            ),
        ],
      ),
    ),
  );
}
