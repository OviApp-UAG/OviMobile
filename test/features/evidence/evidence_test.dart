import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:ovimobile/features/evidence/evidence_capture_page.dart';
import 'package:ovimobile/features/evidence/evidence_models.dart';
import 'package:ovimobile/features/evidence/evidence_source.dart';
import 'package:ovimobile/features/evidence/image_processor.dart';
import 'package:ovimobile/session/session_controller.dart';
import 'package:ovimobile/session/session_models.dart';

// Synthetic 24×12 images with two colored halves, and a single-pixel WebP.
final jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQEAYABgAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoHBwYIDAoMDAsK'
  'CwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQU'
  'FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAMABgD'
  'ASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUF'
  'BAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0'
  'NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKj'
  'pKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QA'
  'HwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEE'
  'BSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZH'
  'SElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0'
  'tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwD5'
  '0rgfir/zC/8Atr/7JXfVwPxV/wCYX/21/wDZKXgl/wAl/l3/AHF/9MVD+8PF/wD5IjH/APcP/wBP'
  'UzgKKKK/1UP81z//2Q==',
);
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAABgAAAAMCAYAAAB4MH11AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAABASURBVDhPlcgxDcBAEASx40/6A2BHllK48b2790eU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7ViU7VgUfZSFPd+V8F2hAAAAAElFTkSuQmCC',
);
final webp = base64Decode('UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==');

const processor = FlutterEvidenceImageProcessor();
const account = Account(id: 'account-a', name: 'Cuenta ficticia A');
const ranchA = Ranch(id: 'ranch-a', name: 'Rancho ficticio A');
const ranchB = Ranch(id: 'ranch-b', name: 'Rancho ficticio B');
const scope = (
  accountId: 'account-a',
  ranchId: 'ranch-a',
  resourceId: 'animal-a',
);

class MemorySource implements EvidenceSource {
  MemorySource(this.read);
  final Future<Uint8List?> Function(EvidenceScope) read;

  @override
  Future<Uint8List?> select(EvidenceScope scope) => read(scope);
}

class DeferredProcessor implements EvidenceImageProcessor {
  final result = Completer<ProcessedEvidenceImage>();
  int active = 0;
  int maxActive = 0;
  int calls = 0;

  @override
  Future<ProcessedEvidenceImage> process(Uint8List source) async {
    calls++;
    active++;
    if (active > maxActive) maxActive = active;
    try {
      if (calls == 1) return await result.future;
      return await processor.process(source);
    } finally {
      active--;
    }
  }
}

const otherAccount = Account(id: 'account-b', name: 'Cuenta ficticia B');

/// APP1 with TIFF Orientation=6 and a GPS IFD containing GPSLatitudeRef=N.
Uint8List jpegWithExif([Uint8List? source]) {
  final original = source ?? jpeg;
  final payload = <int>[
    ...ascii.encode('Exif\u0000\u0000'),
    73,
    73,
    42,
    0,
    8,
    0,
    0,
    0,
    2,
    0,
    18,
    1,
    3,
    0,
    1,
    0,
    0,
    0,
    6,
    0,
    0,
    0,
    37,
    136,
    4,
    0,
    1,
    0,
    0,
    0,
    38,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    1,
    0,
    2,
    0,
    2,
    0,
    0,
    0,
    78,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
  ];
  return Uint8List.fromList([
    ...original.take(2),
    255,
    225,
    0,
    payload.length + 2,
    ...payload,
    ...original.skip(2),
  ]);
}

Iterable<String> pngChunks(Uint8List bytes) sync* {
  final data = ByteData.sublistView(bytes);
  for (var offset = 8; offset < bytes.length;) {
    final size = data.getUint32(offset);
    yield ascii.decode(bytes.sublist(offset + 4, offset + 8));
    offset += size + 12;
  }
}

Future<ui.Image> decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<Uint8List> pngBytes(ui.Image image) async {
  final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

img.Image texturedImage(int width, int height, {bool transparent = false}) {
  final image = img.Image(
    width: width,
    height: height,
    numChannels: transparent ? 4 : 3,
  );
  final random = Random(14);
  for (final pixel in image) {
    // Colored panels with a high-entropy background make orientation and
    // detail independently observable without a real photograph.
    final x = pixel.x;
    final y = pixel.y;
    if (x >= width ~/ 8 &&
        x < width ~/ 4 &&
        y >= height ~/ 8 &&
        y < height ~/ 4) {
      pixel.setRgba(240, 12, 12, 255);
    } else if (x >= width * 3 ~/ 4 &&
        x < width * 7 ~/ 8 &&
        y >= height ~/ 8 &&
        y < height ~/ 4) {
      pixel.setRgba(12, 12, 240, 255);
    } else {
      pixel.setRgba(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
        transparent ? 128 + random.nextInt(128) : 255,
      );
    }
  }
  return image;
}

class TestProcessor implements EvidenceImageProcessor {
  const TestProcessor(this.convert);
  final ProcessedEvidenceImage Function(Uint8List) convert;

  @override
  Future<ProcessedEvidenceImage> process(Uint8List source) async =>
      convert(source);
}

void establish(SessionController session, {Account identity = account}) {
  session.establish(
    account: identity,
    activeRanchId: ranchA.id,
    memberships: [
      for (final ranch in [ranchA, ranchB])
        RanchMembership(
          ranch: ranch,
          profile: 'OWNER',
          permissions: const {},
          status: MembershipStatus.active,
        ),
    ],
  );
}

Future<void> mount(
  WidgetTester tester,
  SessionController session,
  EvidenceSource source, {
  EvidenceScope current = scope,
  EvidenceImageProcessor imageProcessor = processor,
}) => tester.pumpWidget(
  MaterialApp(
    home: EvidenceCapturePage(
      session: session,
      scope: current,
      source: source,
      processor: imageProcessor,
    ),
  ),
);

Future<void> select(WidgetTester tester) async {
  final callback = tester
      .widget<FilledButton>(find.byType(FilledButton))
      .onPressed!;
  await tester.runAsync(() => (callback as Future<void> Function())());
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, bytes, width, height) in [
    ('JPEG etiquetado como PNG', jpeg, 24, 12),
    ('PNG etiquetado como texto', png, 24, 12),
    ('WebP sin extensión', webp, 1, 1),
  ]) {
    test('decode and re-encode by actual content: $name', () async {
      final converted = await processor.process(bytes);
      expect(converted.contentType, 'image/png');
      expect(pngChunks(converted.bytes), containsAll(['IHDR', 'IDAT', 'IEND']));
      final image = await decode(converted.bytes);
      addTearDown(image.dispose);
      expect((image.width, image.height), (width, height));
      expect(converted.hash, sha256.convert(converted.bytes).toString());
    });
  }

  test('rejects false types, truncation and corrupt content with a plausible signature', () async {
    final corrupt = Uint8List.fromList(png)..fillRange(8, png.length - 12, 0);
    await expectLater(
      processor.process(Uint8List.fromList(utf8.encode('fake.png'))),
      throwsA(EvidenceProblem.unsupportedFormat),
    );
    for (final bytes in [jpeg.sublist(0, 12), webp.sublist(0, 25), corrupt]) {
      await expectLater(
        processor.process(bytes),
        throwsA(EvidenceProblem.damaged),
      );
    }
  });

  test('checks the exact decimal byte limit on final data', () {
    checkProcessedEvidenceSize(4999999);
    checkProcessedEvidenceSize(5000000);
    expect(
      () => checkProcessedEvidenceSize(5000001),
      throwsA(EvidenceProblem.outputTooLarge),
    );
  });

  test('applies EXIF orientation and drops source EXIF and location while encoding actual pixels', () async {
    final processed = await processor.process(jpegWithExif());
    expect(
      pngChunks(processed.bytes),
      isNot(contains(anyOf('eXIf', 'tEXt', 'zTXt', 'iTXt'))),
    );
    final image = await decode(processed.bytes);
    addTearDown(image.dispose);
    expect((image.width, image.height), (12, 24));
    final pixels = (await image.toByteData())!;
    int offset(int x, int y) => (y * image.width + x) * 4;
    expect(pixels.getUint8(offset(6, 3)), greaterThan(200)); // red becomes top
    expect(
      pixels.getUint8(offset(6, 20) + 2),
      greaterThan(200),
    ); // blue becomes bottom
  });

  test('a source over the upload limit can become a valid small PNG', () async {
    // Add legal JPEG comments without changing the image pixels.
    const segmentSize = 65537;
    const segmentCount = 77;
    final source = Uint8List(jpeg.length + segmentSize * segmentCount)
      ..setRange(0, 2, jpeg);
    for (
      var offset = 2;
      offset < 2 + segmentSize * segmentCount;
      offset += segmentSize
    ) {
      source.setRange(offset, offset + 4, const [255, 254, 255, 255]);
    }
    source.setRange(2 + segmentSize * segmentCount, source.length, jpeg, 2);
    expect(source.length, greaterThan(maxProcessedEvidenceBytes));
    final processed = await processor.process(source);
    expect(processed.bytes.length, lessThan(maxProcessedEvidenceBytes));
    final decoded = await decode(processed.bytes);
    addTearDown(decoded.dispose);
    expect((decoded.width, decoded.height), (24, 12));
  });

  test(
    'oversized photographic PNG falls back to oriented, metadata-free JPEG',
    () async {
      final source = jpegWithExif(
        img.encodeJpg(texturedImage(1800, 1250), quality: 94),
      );
      expect(latin1.decode(source), contains('Exif\u0000\u0000'));
      final original = await decode(source);
      expect(
        (await pngBytes(original)).length,
        greaterThan(maxProcessedEvidenceBytes),
      );
      original.dispose();

      final processed = await processor.process(source);
      expect(processed.contentType, 'image/jpeg');
      expect(
        processed.bytes.length,
        lessThanOrEqualTo(maxProcessedEvidenceBytes),
      );
      expect(processed.bytes.take(3), [0xff, 0xd8, 0xff]);
      expect(
        latin1.decode(processed.bytes),
        isNot(contains('Exif\u0000\u0000')),
      );
      expect(processed.hash, sha256.convert(processed.bytes).toString());
      expect(processed.hash, isNot(sha256.convert(source).toString()));
      final decoded = img.decodeJpg(processed.bytes)!;
      expect((decoded.width, decoded.height), (1250, 1800));
      final top = decoded.getPixel(1020, 330);
      final bottom = decoded.getPixel(1020, 1460);
      expect(top.r, greaterThan(200));
      expect(top.b, lessThan(40));
      expect(bottom.b, greaterThan(200));
      expect(bottom.r, lessThan(40));
    },
  );

  test(
    'oversized transparent PNG preserves transparency and proportions',
    () async {
      final source = img.encodePng(
        texturedImage(1550, 1050, transparent: true),
      );
      final original = await decode(source);
      expect(
        (await pngBytes(original)).length,
        greaterThan(maxProcessedEvidenceBytes),
      );
      original.dispose();
      final processed = await processor.process(source);
      expect(processed.contentType, 'image/png');
      expect(
        processed.bytes.length,
        lessThanOrEqualTo(maxProcessedEvidenceBytes),
      );
      final decoded = img.decodePng(processed.bytes)!;
      expect((decoded.width, decoded.height), (1240, 840));
      expect(decoded.getPixel(10, 10).a, lessThan(255));
    },
  );

  test(
    'rejects a real image that cannot fit within the reduction budget',
    () async {
      // Even after 20% reduction this transparent image has too much detail
      // to fit as a PNG. JPEG would discard transparency.
      final source = img.encodePng(
        texturedImage(2350, 1550, transparent: true),
      );
      final original = await decode(source);
      expect(
        (await pngBytes(original)).length,
        greaterThan(maxProcessedEvidenceBytes),
      );
      original.dispose();
      await expectLater(
        processor.process(source),
        throwsA(EvidenceProblem.outputTooLarge),
      );
    },
  );

  test('local selection identity does not establish a server file', () {
    const identity = LocalEvidenceIdentity(scope: scope, selectionId: 1);
    expect(identity.fileId, isNull);
    expect(ServerEvidenceStatus.values.map((status) => status.code), [
      'UPLOADING',
      'AVAILABLE',
      'REJECTED',
    ]);
  });

  testWidgets('a format error can be followed by a real local preview', (
    tester,
  ) async {
    final session = SessionController();
    addTearDown(session.dispose);
    establish(session);
    var calls = 0;
    final source = MemorySource((selectedScope) async {
      expect(selectedScope, scope);
      return ++calls == 1 ? Uint8List(4) : jpeg;
    });
    await mount(tester, session, source);
    await select(tester);
    expect(
      find.text('Selecciona una imagen JPEG, PNG o WebP.'),
      findsOneWidget,
    );
    expect(find.byType(RawImage), findsNothing);
    await select(tester);
    expect(find.byType(RawImage), findsOneWidget);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, 24);
    expect(find.text('Imagen local. Sin envío al servidor.'), findsOneWidget);
    expect(
      find.textContaining(
        RegExp('AVAILABLE|recibida|Disponible', caseSensitive: false),
      ),
      findsNothing,
    );
  });

  testWidgets('preview uses the final JPEG pixels, format, and byte count', (
    tester,
  ) async {
    final session = SessionController();
    addTearDown(session.dispose);
    establish(session);
    final finalImage = ProcessedEvidenceImage.jpeg(jpeg);
    await mount(
      tester,
      session,
      MemorySource((_) async => png),
      imageProcessor: TestProcessor((_) => finalImage),
    );
    await select(tester);
    expect(
      find.text('JPEG · ${finalImage.bytes.length} bytes'),
      findsOneWidget,
    );
    final preview = tester.widget<RawImage>(find.byType(RawImage)).image!;
    await tester.runAsync(() async {
      final expected = await decode(finalImage.bytes);
      try {
        final shownPixels = (await preview.toByteData())!.buffer.asUint8List();
        final finalPixels = (await expected.toByteData())!.buffer.asUint8List();
        expect(shownPixels, orderedEquals(finalPixels));
      } finally {
        expected.dispose();
      }
    });
    expect(finalImage.hash, sha256.convert(finalImage.bytes).toString());
    expect(find.text('Imagen local. Sin envío al servidor.'), findsOneWidget);
  });

  testWidgets('oversized output asks for another photo', (tester) async {
    final session = SessionController();
    addTearDown(session.dispose);
    establish(session);
    await mount(
      tester,
      session,
      MemorySource((_) async => png),
      imageProcessor: TestProcessor(
        (_) => throw EvidenceProblem.outputTooLarge,
      ),
    );
    await select(tester);
    expect(
      find.textContaining('Toma o selecciona otra fotografía'),
      findsOneWidget,
    );
    expect(find.byType(RawImage), findsNothing);
  });

  testWidgets('clears previews between resource, ranch and account contexts', (
    tester,
  ) async {
    final session = SessionController();
    addTearDown(session.dispose);
    establish(session);
    final source = MemorySource((_) async => jpeg);
    await mount(tester, session, source);
    await select(tester);
    expect(find.byType(RawImage), findsOneWidget);

    await mount(
      tester,
      session,
      source,
      current: (
        accountId: scope.accountId,
        ranchId: scope.ranchId,
        resourceId: 'animal-b',
      ),
    );
    expect(find.byType(RawImage), findsNothing);
    await select(tester);
    expect(find.byType(RawImage), findsOneWidget);
    session.selectRanch(ranchB.id);
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
    expect(find.byType(FilledButton), findsNothing);

    await mount(
      tester,
      session,
      source,
      current: (
        accountId: scope.accountId,
        ranchId: ranchB.id,
        resourceId: scope.resourceId,
      ),
    );
    await select(tester);
    expect(find.byType(RawImage), findsOneWidget);
    establish(
      session,
      identity: const Account(id: 'account-b', name: 'Cuenta ficticia B'),
    );
    await tester.pump();
    expect(find.byType(RawImage), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  for (final change in ['account', 'ranch', 'resource']) {
    testWidgets('waits for obsolete processing after a $change change', (
      tester,
    ) async {
      final session = SessionController();
      addTearDown(session.dispose);
      establish(session);
      final delayed = DeferredProcessor();
      var selections = 0;
      final source = MemorySource((_) async {
        selections++;
        return jpeg;
      });
      await mount(tester, session, source, imageProcessor: delayed);
      final oldAction = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(delayed.active, 1);
      expect(selections, 1);

      switch (change) {
        case 'account':
          establish(session, identity: otherAccount);
          establish(session); // Switch away and back before the next frame.
          await tester.pump();
        case 'ranch':
          session.selectRanch(ranchB.id);
          await mount(
            tester,
            session,
            source,
            current: (
              accountId: scope.accountId,
              ranchId: ranchB.id,
              resourceId: scope.resourceId,
            ),
            imageProcessor: delayed,
          );
        case 'resource':
          await mount(
            tester,
            session,
            source,
            current: (
              accountId: scope.accountId,
              ranchId: scope.ranchId,
              resourceId: 'animal-b',
            ),
            imageProcessor: delayed,
          );
      }

      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      oldAction();
      await tester.pump();
      expect(selections, 1);
      expect(delayed.calls, 1);
      expect(delayed.maxActive, 1);
      expect(find.byType(RawImage), findsNothing);

      final obsolete = await tester.runAsync(() => processor.process(webp));
      delayed.result.complete(obsolete!);
      await tester.pumpAndSettle();
      expect(delayed.active, 0);
      expect(find.byType(RawImage), findsNothing);

      await select(tester);
      expect(selections, 2);
      expect(delayed.calls, 2);
      expect(delayed.maxActive, 1);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, 24);
      expect(find.text('Imagen local. Sin envío al servidor.'), findsOneWidget);
      expect(
        find.textContaining(RegExp('AVAILABLE|recibida', caseSensitive: false)),
        findsNothing,
      );
    });
  }

  testWidgets(
    'a pending selector cannot overlap and late bytes are not processed',
    (tester) async {
      final session = SessionController();
      addTearDown(session.dispose);
      establish(session);
      final pending = Completer<Uint8List?>();
      var selections = 0;
      final source = MemorySource(
        (_) async => ++selections == 1 ? pending.future : jpeg,
      );
      final delayed = DeferredProcessor();
      await mount(tester, session, source, imageProcessor: delayed);
      final oldAction = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      await tester.tap(find.byType(FilledButton));
      await tester.pump();

      establish(session, identity: otherAccount);
      establish(session);
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      oldAction();
      expect(selections, 1);
      pending.complete(webp);
      await tester.pumpAndSettle();
      expect(delayed.calls, 0);
      expect(find.byType(RawImage), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );

      await mount(tester, session, source);
      await select(tester);
      expect(selections, 2);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, 24);
    },
  );

  for (final obsolete in [false, true]) {
    testWidgets(
      'processing exception releases selection (obsolete: $obsolete)',
      (tester) async {
        final session = SessionController();
        addTearDown(session.dispose);
        establish(session);
        final delayed = DeferredProcessor();
        final source = MemorySource((_) async => jpeg);
        await mount(tester, session, source, imageProcessor: delayed);
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        expect(delayed.active, 1);
        if (obsolete) {
          establish(session, identity: otherAccount);
          establish(session);
          await tester.pump();
        }

        delayed.result.completeError(StateError('private'));
        await tester.pumpAndSettle();
        expect(
          find.text('No se pudo procesar la imagen.'),
          obsolete ? findsNothing : findsOneWidget,
        );
        expect(find.textContaining('private'), findsNothing);
        expect(find.byType(RawImage), findsNothing);
        await select(tester);
        expect(delayed.calls, 2);
        expect(delayed.maxActive, 1);
        expect(find.byType(RawImage), findsOneWidget);
      },
    );
  }

  testWidgets('processing completion after unmount does not publish or throw', (
    tester,
  ) async {
    final session = SessionController();
    addTearDown(session.dispose);
    establish(session);
    final delayed = DeferredProcessor();
    await mount(
      tester,
      session,
      MemorySource((_) async => jpeg),
      imageProcessor: delayed,
    );
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(delayed.active, 1);
    await tester.pumpWidget(const SizedBox());
    final processed = await tester.runAsync(() => processor.process(jpeg));
    delayed.result.complete(processed!);
    await tester.pumpAndSettle();
    expect(delayed.active, 0);
    expect(tester.takeException(), isNull);
    expect(find.byType(RawImage), findsNothing);
  });
}
