import 'dart:convert';
import 'dart:typed_data';

import 'package:chorezilla/components/proof_photo_page.dart';
import 'package:chorezilla/logic/photo_proof.dart';
import 'package:chorezilla/models/assignment.dart';
import 'package:chorezilla/models/chore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('readRequirePhoto', () {
    test('only an actual true turns the requirement on', () {
      expect(readRequirePhoto(null), isFalse);
      expect(readRequirePhoto(false), isFalse);
      expect(readRequirePhoto(true), isTrue);
      expect(readRequirePhoto('true'), isFalse);
      expect(readRequirePhoto(1), isFalse);
    });
  });

  group('chore and assignment documents', () {
    test('a missing field stays off for old docs and old cache', () {
      final chore = Chore.fromCacheMap({'id': 'c1', 'title': 'Dishes'});
      final assignment = Assignment.fromCacheMap({'id': 'a1'});

      expect(chore.requirePhoto, isFalse);
      expect(assignment.requirePhoto, isFalse);
      expect(chore.toMap()['requirePhoto'], isFalse);
      expect(chore.toCacheMap()['requirePhoto'], isFalse);
      expect(assignment.toCacheMap()['requirePhoto'], isFalse);
    });

    test('requirePhoto round-trips when a parent turns it on', () {
      const chore = Chore(
        id: 'c1',
        title: 'Make your bed',
        difficulty: 1,
        points: 10,
        active: true,
        requirePhoto: true,
      );
      final again = Chore.fromCacheMap(chore.toCacheMap());
      expect(again.requirePhoto, isTrue);
      expect(chore.toMap()['requirePhoto'], isTrue);

      const assignment = Assignment(
        id: 'a1',
        familyId: 'f',
        memberId: 'm',
        memberName: 'Kid',
        choreId: 'c1',
        choreTitle: 'Make your bed',
        difficulty: 1,
        xp: 10,
        coinAward: 5,
        requirePhoto: true,
      );
      expect(
        Assignment.fromCacheMap(assignment.toCacheMap()).requirePhoto,
        isTrue,
      );
      expect(assignment.toMap()['requirePhoto'], isTrue);
    });
  });

  group('photoProofPolicy', () {
    test('approval without the flag keeps the optional photo prompt', () {
      final policy = photoProofPolicy(
        requiresApproval: true,
        choreLoaded: true,
        choreRequirePhoto: false,
        assignmentRequirePhoto: false,
      );
      expect(policy.showPrompt, isTrue);
      expect(policy.allowSkip, isTrue);
      expect(policy.blockCompletionWithoutPhoto, isFalse);
    });

    test('no approval and no flag does not ask for a photo', () {
      final policy = photoProofPolicy(
        requiresApproval: false,
        choreLoaded: false,
        choreRequirePhoto: false,
        assignmentRequirePhoto: false,
      );
      expect(policy.showPrompt, isFalse);
      expect(policy.requirePhoto, isFalse);
    });

    test('a live chore that requires a photo cannot be skipped', () {
      final policy = photoProofPolicy(
        requiresApproval: false,
        choreLoaded: true,
        choreRequirePhoto: true,
        assignmentRequirePhoto: false,
      );
      expect(policy.showPrompt, isTrue);
      expect(policy.allowSkip, isFalse);
      expect(policy.blockCompletionWithoutPhoto, isTrue);
    });

    test('turning the chore off beats a stale assignment snapshot', () {
      final policy = photoProofPolicy(
        requiresApproval: true,
        choreLoaded: true,
        choreRequirePhoto: false,
        assignmentRequirePhoto: true,
      );
      expect(policy.requirePhoto, isFalse);
      expect(policy.allowSkip, isTrue);
    });

    test('a missing chore falls back to the assignment snapshot', () {
      final required = photoProofPolicy(
        requiresApproval: true,
        choreLoaded: false,
        choreRequirePhoto: false,
        assignmentRequirePhoto: true,
      );
      expect(required.requirePhoto, isTrue);
      expect(required.allowSkip, isFalse);

      final oldDoc = photoProofPolicy(
        requiresApproval: true,
        choreLoaded: false,
        choreRequirePhoto: true,
        assignmentRequirePhoto: false,
      );
      expect(oldDoc.requirePhoto, isFalse);
      expect(oldDoc.allowSkip, isTrue);
    });
  });

  testWidgets('a proof photo opens in a pinch-to-zoom viewer', (tester) async {
    final png = Uint8List.fromList(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => ProofPhotoPage(
                    image: MemoryImage(png),
                    note: 'bed is made',
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(viewer.panEnabled, isTrue);
    expect(viewer.scaleEnabled, isTrue);
    expect(viewer.minScale, 1);
    expect(viewer.maxScale, greaterThan(1));
    expect(find.text('"bed is made"'), findsOneWidget);

    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
  });
}
