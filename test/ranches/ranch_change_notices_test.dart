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
