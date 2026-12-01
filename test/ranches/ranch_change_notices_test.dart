// Aviso de un solo uso que confirma un cambio de rancho o un alta.

import 'package:flutter_test/flutter_test.dart';
import 'package:ovimobile/ranches/ranch_change_notices.dart';
import 'package:ovimobile/session/session_controller.dart';

import '../support/fixtures.dart';

RanchChangeNotice noticeFor(String accountId, String ranchId) =>
    RanchChangeNotice(
      accountId: accountId,
      ranchId: ranchId,
      title: 'Ahora trabajas en un rancho ficticio.',
      message: 'Mensaje ficticio.',
    );

void main() {
  late SessionController session;
  late RanchChangeNotices notices;

  setUp(() {
    session = twoRanchSession()..selectRanch(ranchOne.id);
    notices = RanchChangeNotices(session);
  });

  tearDown(() {
    notices.dispose();
    session.dispose();
  });

  test('se entrega una sola vez a la cuenta y el rancho que confirma', () {
    final notice = noticeFor(fakeAccount.id, ranchTwo.id);
    notices.post(notice);
    // Antes del cambio no corresponde: el rancho activo es otro.
    expect(notices.take(), isNull);
    notices.post(notice);
    session.selectRanch(ranchTwo.id);
    expect(notices.take(), same(notice));
    expect(notices.take(), isNull);
  });

  test('se descarta si la sesión pasa a otra cuenta y no vuelve', () {
    notices.post(noticeFor(fakeAccount.id, ranchTwo.id));
    session.selectRanch(ranchTwo.id);
    session.establish(
      account: longAccount,
      memberships: [membership(ranchTwo)],
      activeRanchId: ranchTwo.id,
    );
    expect(notices.take(), isNull);
    session.establish(
      account: fakeAccount,
      memberships: [membership(ranchOne), membership(ranchTwo)],
      activeRanchId: ranchTwo.id,
    );
    expect(notices.take(), isNull);
  });

  test('se descarta al cerrar sesión o al cambiar otra vez de rancho', () {
    notices.post(noticeFor(fakeAccount.id, ranchTwo.id));
    session
      ..selectRanch(ranchTwo.id)
      ..selectRanch(ranchOne.id)
      ..selectRanch(ranchTwo.id);
    expect(notices.take(), isNull);

    notices.post(noticeFor(fakeAccount.id, ranchTwo.id));
    session.clear();
    expect(notices.take(), isNull);
  });

  test('peek lo muestra sin consumirlo y solo a quien corresponde', () {
    final notice = noticeFor(fakeAccount.id, ranchTwo.id);
    notices.post(notice);
    // Antes del cambio no corresponde: el rancho activo es otro.
    expect(notices.peek(), isNull);
    session.selectRanch(ranchTwo.id);
    expect(notices.peek(), same(notice));
    expect(notices.peek(), same(notice));
    // Sigue pendiente: el inicio todavía puede entregarlo.
    expect(notices.take(), same(notice));
    expect(notices.peek(), isNull);
  });

  test('solo el aviso de un alta trae texto para la pantalla sin acceso', () {
    expect(noticeFor(fakeAccount.id, ranchTwo.id).withoutAccess, isNull);
    const created = RanchChangeNotice(
      accountId: 'cuenta',
      ranchId: 'rancho',
      title: 'Rancho creado. Ahora trabajas en un rancho ficticio.',
      message: 'Mensaje ficticio.',
      withoutAccess: (title: 'El rancho se creó.', message: 'Sin acceso.'),
    );
    expect(created.withoutAccess?.title, 'El rancho se creó.');
  });

  test('un aviso visto con peek se retira al descartarlo', () {
    final notice = noticeFor(fakeAccount.id, ranchTwo.id);
    notices.post(notice);
    session.selectRanch(ranchTwo.id);
    expect(notices.peek(), same(notice));
    notices.withdraw(notice);
    expect(notices.peek(), isNull);
    expect(notices.take(), isNull);
  });

  test('withdraw retira solo el aviso indicado', () {
    final first = noticeFor(fakeAccount.id, ranchTwo.id);
    final second = noticeFor(fakeAccount.id, ranchTwo.id);
    notices
      ..post(first)
      ..post(second)
      ..withdraw(first);
    session.selectRanch(ranchTwo.id);
    expect(notices.take(), same(second));
  });
}
