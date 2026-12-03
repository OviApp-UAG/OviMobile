import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/features/commercial/commercial_models.dart';

CommercialOfferDraft draft({
  OfferVisibility visibility = OfferVisibility.association,
  bool externalConfirmed = false,
  bool askingPrice = true,
  int? price = 2500,
  String? contact,
  bool contactConsent = true,
}) => CommercialOfferDraft(
  animalId: 'animal-public-id',
  description: 'Oveja adulta, descripción aprobada.',
  photoIds: const ['photo-1', 'photo-2'],
  publicFields: const [PublicOfferField.description, PublicOfferField.sex],
  visibility: visibility,
  askingPrice: askingPrice,
  priceMxn: price,
  municipality: 'Municipio aproximado',
  externalPublicationConfirmed: externalConfirmed,
  contactValue: contact ?? '5551234567',
  contactChannel: 'PHONE',
  contactConsent: contactConsent,
);

void main() {
  group('oferta comercial y privacidad', () {
    test('valida fotos, campos, alcance y precio o A consultar', () {
      final consult = draft();
      expect(consult.validationError, isNull);
      expect(consult.toOfferJson()['photo_ids'], ['photo-1', 'photo-2']);
      expect(consult.toOfferJson()['precio_mxn'], isNull);

      final mxn = draft(askingPrice: false, price: 2500);
      expect(mxn.validationError, isNull);
      expect(mxn.toOfferJson()['precio_mxn'], 2500);
    });

    test('no crea publicación externa sin elección expresa del dueño', () {
      expect(
        draft(visibility: OfferVisibility.external).validationError,
        contains('expresamente'),
      );
      expect(
        draft(
          visibility: OfferVisibility.external,
          externalConfirmed: true,
        ).validationError,
        isNull,
      );
    });

    test('serializa solo campos permitidos y omite datos privados', () {
      final json = draft(
        contact: '5551234567',
        contactConsent: true,
      ).toOfferJson();
      final encoded = json.toString();
      expect(
        json.keys,
        containsAll([
          'animal_id',
          'descripcion',
          'photo_ids',
          'precio_mxn',
          'municipio',
          'visibilidad',
          'contacto_autorizado',
        ]),
      );
      expect(encoded, isNot(contains('expediente')));
      expect(encoded, isNot(contains('direccion_exacta')));
      expect(encoded, isNot(contains('telefono_trabajador')));
      expect(json['contacto_autorizado'], containsPair('consentimiento', true));
      expect(
        draft(contact: '5551234567', contactConsent: false).validationError,
        contains('medio de contacto'),
      );
    });
  });

  group('disponibilidad vinculada', () {
    test('reconoce cierre que devuelve la API tras venta, muerte o salida', () {
      for (final event in ['venta', 'muerte', 'salida']) {
        final offer = CommercialOffer.tryParse({
          'id': 'offer-$event',
          'animal_id': 'animal-1',
          'version': 2,
          'status': 'CLOSED',
          'visibilidad': 'ASSOCIATION',
          'photo_ids': ['photo-1'],
          'precio_mxn': null,
          'motivo_cierre': event,
        });
        expect(offer?.status, OfferStatus.closed, reason: event);
      }
    });

    test('reserva permanece comercial y no representa movimiento ni cobro', () {
      final reserved = CommercialOffer.tryParse({
        'id': 'offer-reserved',
        'animal_id': 'animal-1',
        'version': 2,
        'status': 'RESERVED',
        'visibilidad': 'ASSOCIATION',
        'photo_ids': ['photo-1'],
        'precio_mxn': 2500,
      });
      expect(reserved?.status, OfferStatus.reserved);
      expect(reserved?.movementId, isNull);
      expect(reserved?.priceMxn, 2500);
    });
  });
}
