// The fakes below stand in for sealed Firestore types.
// ignore_for_file: subtype_of_sealed_class

import 'package:chorezilla/data/chorezilla_repo.dart';
import 'package:chorezilla/logic/parent_name.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Json = Map<String, dynamic>;

/// Just enough Firestore to run one transaction over documents in [docs].
class _FakeFirestore extends Fake implements FirebaseFirestore {
  _FakeFirestore(this.docs);

  final Map<String, _Json> docs;

  @override
  DocumentReference<_Json> doc(String path) => _FakeDoc(path);

  @override
  CollectionReference<_Json> collection(String path) => _FakeCollection(path);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> handler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => handler(_FakeTransaction(docs));
}

class _FakeCollection extends Fake implements CollectionReference<_Json> {
  _FakeCollection(this.path);

  @override
  final String path;

  @override
  DocumentReference<_Json> doc([String? id]) => _FakeDoc('$path/$id');
}

class _FakeDoc extends Fake implements DocumentReference<_Json> {
  _FakeDoc(this.path);

  @override
  final String path;
}

class _FakeSnapshot<T extends Object?> extends Fake
    implements DocumentSnapshot<T> {
  _FakeSnapshot(this._data);

  final _Json? _data;

  @override
  T? data() => _data as T?;
}

class _FakeTransaction extends Fake implements Transaction {
  _FakeTransaction(this.docs);

  final Map<String, _Json> docs;
  bool _wrote = false;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> ref,
  ) async {
    expect(_wrote, isFalse, reason: 'Firestore rejects a read after a write');
    return _FakeSnapshot<T>(docs[ref.path]);
  }

  @override
  Transaction update(DocumentReference ref, Map<Object, Object?> data) {
    _wrote = true;
    docs[ref.path]!.addAll(data.cast<String, dynamic>());
    return this;
  }

  @override
  Transaction set<T>(DocumentReference<T> ref, T data, [SetOptions? options]) {
    _wrote = true;
    expect(options?.merge, isTrue);
    (docs[ref.path] ??= {}).addAll(data as _Json);
    return this;
  }
}

void main() {
  test('the family is named after the first word of the parent name', () {
    expect(defaultFamilyName('Sam Rivera'), "Sam's Family");
    expect(defaultFamilyName('  Sam   Rivera '), "Sam's Family");
    expect(defaultFamilyName('sam'), "sam's Family");
  });

  test('a missing name falls back without crashing', () {
    expect(defaultFamilyName(null), "Parent's Family");
    expect(defaultFamilyName('   '), "Parent's Family");
  });

  test('only names the app made up count as placeholders', () {
    expect(isPlaceholderFamilyName("Parent's Family"), isTrue);
    expect(isPlaceholderFamilyName("Sam's Family"), isFalse);
    expect(isPlaceholderFamilyName('The Parents'), isFalse);
    expect(isPlaceholderFamilyName(null), isFalse);

    expect(isPlaceholderParentName(null), isTrue);
    expect(isPlaceholderParentName(' '), isTrue);
    expect(isPlaceholderParentName('Parent'), isTrue);
    expect(isPlaceholderParentName('Sam Rivera'), isFalse);
  });

  group('replacePlaceholderParentName', () {
    const user = 'users/u1';
    const family = 'families/u1';
    const member = 'families/u1/members/u1';

    Future<Map<String, _Json>> repair(Map<String, _Json> docs) async {
      await ChorezillaRepo(
        firebaseDB: _FakeFirestore(docs),
      ).replacePlaceholderParentName('u1', 'Sam Rivera');
      return docs;
    }

    test('fixes all three names when the family was created first', () async {
      final docs = await repair({
        user: {'defaultFamilyId': 'u1', 'displayName': 'Parent'},
        family: {'name': "Parent's Family", 'ownerUid': 'u1'},
        member: {'displayName': 'Parent', 'role': 'parent'},
      });
      expect(docs[user]!['displayName'], 'Sam Rivera');
      expect(docs[family], {'name': "Sam's Family", 'ownerUid': 'u1'});
      expect(docs[member], {'displayName': 'Sam Rivera', 'role': 'parent'});
    });

    test('saves only the profile name when there is no family yet', () async {
      final docs = await repair({});
      expect(docs, {
        user: {'displayName': 'Sam Rivera'},
      });
    });

    test('never replaces names somebody chose', () async {
      final docs = await repair({
        user: {'defaultFamilyId': 'u1', 'displayName': 'Samantha'},
        family: {'name': 'Team Rivera'},
        member: {'displayName': 'Mom'},
      });
      expect(docs[user]!['displayName'], 'Samantha');
      expect(docs[family]!['name'], 'Team Rivera');
      expect(docs[member]!['displayName'], 'Mom');
    });

    test('leaves a family owned by someone else alone', () async {
      final docs = await repair({
        user: {'defaultFamilyId': 'other', 'displayName': 'Parent'},
        'families/other': {'name': "Parent's Family"},
      });
      expect(docs[user]!['displayName'], 'Sam Rivera');
      expect(docs['families/other']!['name'], "Parent's Family");
    });

    test('a doc with no name field does not stop the repair', () async {
      final docs = await repair({
        user: {'defaultFamilyId': 'u1'},
        family: {'ownerUid': 'u1'},
        member: {'role': 'parent'},
      });
      expect(docs[family], {'ownerUid': 'u1'});
      expect(docs[member]!['displayName'], 'Sam Rivera');
    });
  });
}
